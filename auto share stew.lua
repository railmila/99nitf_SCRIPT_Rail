-- 99 Nights Hub | Modul: Auto Share Stew v1 (Luau, Obsidian UI)
-- Braucht das Core-Modul und Auto Collect ab v5.
-- Verteilt jede neue Mahlzeit (Stew / Pumpkin Soup / Steak Dinner) gleichmäßig auf alle Spieler, auch auf dich.
--   * Jede Mahlzeit geht an den Spieler, der bisher am wenigsten bekommen hat (bei Gleichstand zuerst an andere).
--   * Für andere: die Mahlzeit wird direkt vor den Spieler gelegt, ohne Umweg über dein Inventar.
--   * Für dich: sie bleibt liegen und wird von Silent Auto-Collect eingesammelt.
--   * Auto Collect nimmt währenddessen nur deinen Anteil (U.MealAllowed).
--   * Wer tot oder nicht geladen ist, wird übersprungen und holt später auf. Neue Spieler starten mit dem
--     kleinsten aktuellen Stand, damit sie nicht alles auf einmal bekommen.
-- Pro Runde darf nur EIN Spieler dieses Modul anhaben, sonst ziehen beide an derselben Mahlzeit.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Players = game:GetService("Players")
    local LocalPlayer = Players.LocalPlayer
    local U = ctx.Util
    if not (U and U.Collect and U.TeleportItem and U.Meals) then
        Library:Notify("Auto Share Stew: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local owner = setmetatable({}, { __mode = "k" }) -- Mahlzeit -> UserId des Empfängers
    local counts = {}                                -- UserId -> Anzahl
    local Status

    U.MealAllowed = nil
    local function mealAllowed(item)
        local t = Toggles.AutoShareStew
        if Library.Unloaded or not (t and t.Value) then return true end
        return owner[item] == LocalPlayer.UserId
    end

    local function rootOf(player)
        local char = player.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 then return nil end
        return char:FindFirstChild("HumanoidRootPart")
    end

    local function syncPlayers()
        local present, lowest = {}, nil
        for _, player in ipairs(Players:GetPlayers()) do
            present[player.UserId] = true
            local n = counts[player.UserId]
            if n and (not lowest or n < lowest) then lowest = n end
        end
        for id in pairs(counts) do
            if not present[id] then counts[id] = nil end
        end
        for id in pairs(present) do
            if not counts[id] then counts[id] = lowest or 0 end
        end
        for item, id in pairs(owner) do -- Empfänger weg: Mahlzeit neu verteilen
            if not present[id] then owner[item] = nil end
        end
    end

    local function nextReceiver()
        local best, bestRoot
        for _, player in ipairs(Players:GetPlayers()) do
            local isMe = player == LocalPlayer
            local root = rootOf(player)
            if isMe or root then
                local n = counts[player.UserId]
                local bestN = best and counts[best.UserId]
                if not best or n < bestN or (n == bestN and best == LocalPlayer) then
                    best, bestRoot = player, root
                end
            end
        end
        return best, bestRoot
    end

    local function describe()
        local parts = {}
        for _, player in ipairs(Players:GetPlayers()) do
            parts[#parts + 1] = player.DisplayName .. ": " .. tostring(counts[player.UserId] or 0)
        end
        return table.concat(parts, " | ")
    end

    local function step()
        syncPlayers()
        local meals, n = U.Collect(U.Meals)
        for i = 1, n do
            local meal = meals[i]
            if not Toggles.AutoShareStew.Value then break end
            if meal.Parent and not owner[meal] then
                local player, root = nextReceiver()
                if player then
                    owner[meal] = player.UserId
                    counts[player.UserId] += 1
                    if player ~= LocalPlayer then
                        U.TeleportItem(meal, root.CFrame * CFrame.new(0, 1, -Options.ShareDistance.Value))
                        task.wait(0.1)
                    end
                    U.Log("Share", meal.Name, "->", player.Name)
                end
            end
        end
        U.SetLabel(Status, "Verteilt: " .. describe())
    end

    local start = U.Loop("AutoShareStew", function() return 0.5 end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddLeftGroupbox("Auto Share Stew")
    Box:AddToggle("AutoShareStew", {
        Text = "Mahlzeiten gerecht verteilen",
        Default = false,
        Tooltip = "Nur EIN Spieler pro Runde darf das anhaben",
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("ShareDistance", { Text = "Abstand vor dem Spieler", Default = 4, Min = 2, Max = 10, Rounding = 0, Suffix = " studs" })
    Box:AddButton({ Text = "Zähler zurücksetzen", Func = function() table.clear(counts) end })
    Status = Box:AddLabel("Verteilt: -", true)

    U.MealAllowed = mealAllowed
end
