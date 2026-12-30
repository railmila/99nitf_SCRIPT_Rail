-- 99 Nights Hub | Modul: Auto Share Stew v2 (Luau, Obsidian UI)
-- Braucht das Core-Modul und Auto Collect ab v5 (Auto Collect muss an sein).
-- Verteilt jede neue Mahlzeit (Stew / Pumpkin Soup / Steak Dinner) gleichmäßig auf alle Spieler, auch auf dich.
-- v2: nichts wird mehr direkt vom Crock Pot zu anderen teleportiert (das macht dessen Hitbox kaputt). Ablauf:
--   1) Auto Collect holt jede Mahlzeit per Remote in dein Inventar.
--   2) Ist sie für jemand anderen, wird sie per RequestDropItem bei dir gedroppt.
--   3) Erst die gedroppte Mahlzeit wird vor den anderen Spieler gelegt. Auto Collect lässt sie liegen.
--   * Jede Mahlzeit geht an den, der bisher am wenigsten bekommen hat (bei Gleichstand zuerst an andere).
--   * Mahlzeiten, die beim Einschalten schon im Inventar sind, bleiben deine.
--   * Wer tot oder nicht geladen ist, wird übersprungen und holt später auf. Neue Spieler starten mit dem
--     kleinsten aktuellen Stand.
--   * Klappt das Droppen 3-mal in Folge nicht, stoppt das Verteilen und alles bleibt in deinem Inventar.
-- NICHT bekannt: das Argument von RequestDropItem. Angenommen wird das Item (wie bei RequestConsumeItem).
-- Pro Runde darf nur EIN Spieler dieses Modul anhaben.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local LocalPlayer = Players.LocalPlayer
    local U = ctx.Util
    if not (U and U.Collect and U.TeleportItem and U.Meals) then
        Library:Notify("Auto Share Stew: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local DROP_REMOTE = "RequestDropItem"
    local DROP_TIMEOUT = 2      -- s, bis die gedroppte Mahlzeit in workspace.Items auftauchen muss
    local SETTLE = 0.3          -- s Pause zwischen Drop und Weitertransport
    local MAX_FAILS = 3

    -- Argument für den Drop-Remote
    local function buildDropArgs(item)
        return item
    end

    local owner = setmetatable({}, { __mode = "k" }) -- Mahlzeit -> UserId des Empfängers
    local counts = {}                                -- UserId -> Anzahl
    local Status
    local dropping = false   -- während eines Drops fasst Auto Collect nichts an
    local fails, blocked = 0, false
    local lastResult = "-"

    U.MealAllowed = nil
    local function mealAllowed(item)
        local t = Toggles.AutoShareStew
        if Library.Unloaded or not (t and t.Value) then return true end
        if dropping then return false end
        local id = owner[item]
        return id == nil or id == LocalPlayer.UserId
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
        local best
        for _, player in ipairs(Players:GetPlayers()) do
            local isMe = player == LocalPlayer
            local root = rootOf(player)
            if isMe or root then
                local n = counts[player.UserId]
                local bestN = best and counts[best.UserId]
                if not best or n < bestN or (n == bestN and best == LocalPlayer) then
                    best = player
                end
            end
        end
        return best
    end

    local function describe()
        local parts = {}
        for _, player in ipairs(Players:GetPlayers()) do
            parts[#parts + 1] = player.DisplayName .. ": " .. tostring(counts[player.UserId] or 0)
        end
        return table.concat(parts, " | ")
    end

    -- Mahlzeiten im Inventar
    local function inventoryMeals()
        local out = {}
        local inventory = LocalPlayer:FindFirstChild("Inventory")
        if inventory then
            for _, item in ipairs(inventory:GetChildren()) do
                if U.Meals[item.Name] then out[#out + 1] = item end
            end
        end
        return out
    end

    -- Droppt eine Mahlzeit aus dem Inventar. Gibt die Instanz in workspace.Items zurück, sonst nil.
    -- Eine andere, gerade fertig gekochte Mahlzeit darf hier nie erwischt werden: gezählt wird nur dieselbe
    -- Instanz oder eine neue mit LastOwner = du.
    local function dropMeal(item)
        local remote = ReplicatedStorage:FindFirstChild(DROP_REMOTE, true)
        if not remote then return nil end
        local name = item.Name
        local before = {}
        for _, meal in ipairs((U.Collect({ [name] = true }))) do before[meal] = true end

        if remote:IsA("RemoteFunction") then
            task.spawn(function() pcall(remote.InvokeServer, remote, buildDropArgs(item)) end)
        else
            pcall(remote.FireServer, remote, buildDropArgs(item))
        end

        local t0 = os.clock()
        while os.clock() - t0 < DROP_TIMEOUT do
            task.wait(0.05)
            if item.Parent == U.Items then return item end
            for _, meal in ipairs((U.Collect({ [name] = true }))) do
                if not before[meal] and tonumber(meal:GetAttribute("LastOwner")) == LocalPlayer.UserId then
                    return meal
                end
            end
        end
        return nil
    end

    -- Drop mit gesperrtem Auto Collect; danach gehört die Mahlzeit receiverId
    local function safeDrop(item, receiverId)
        dropping = true
        local ok, dropped = pcall(dropMeal, item)
        if ok and dropped then owner[dropped] = receiverId end
        dropping = false
        return ok and dropped or nil
    end

    local function deliver(item, player)
        local me = LocalPlayer.UserId
        owner[item] = player.UserId
        local dropped = safeDrop(item, player.UserId)
        if not dropped then
            owner[item] = me
            fails += 1
            lastResult = "Drop nicht erkannt (" .. fails .. "/" .. MAX_FAILS .. ")"
            if fails >= MAX_FAILS then
                blocked = true
                lastResult = "gestoppt: Droppen klappt nicht, alles bleibt bei dir"
                Library:Notify("Auto Share Stew: " .. lastResult, 8)
            end
            return false
        end
        fails = 0
        task.wait(SETTLE)
        local root = rootOf(player) -- Spieler kann sich bewegt haben, gestorben oder gegangen sein
        if not root or not player.Parent then
            owner[dropped] = nil     -- Auto Collect holt sie zurück, dann wird neu verteilt
            lastResult = player.DisplayName .. " nicht erreichbar, wird neu verteilt"
            return false
        end
        U.TeleportItem(dropped, root.CFrame * CFrame.new(0, 1, -Options.ShareDistance.Value))
        lastResult = dropped.Name .. " -> " .. player.DisplayName
        return true
    end

    local function step()
        syncPlayers()
        if not blocked then
            for _, item in ipairs(inventoryMeals()) do
                if not Toggles.AutoShareStew.Value or blocked then break end
                if item.Parent and not owner[item] then
                    local player = nextReceiver()
                    if player == LocalPlayer then
                        owner[item] = player.UserId
                        counts[player.UserId] += 1
                    elseif player then
                        if deliver(item, player) and counts[player.UserId] then
                            counts[player.UserId] += 1
                        elseif owner[item] == LocalPlayer.UserId then
                            counts[LocalPlayer.UserId] += 1 -- Drop gescheitert: du behältst sie
                        end
                    end
                    U.Log("Share", item.Name, lastResult)
                end
            end
        end
        local hint = ""
        if not (Toggles.AutoCollect and Toggles.AutoCollect.Value) then hint = "\nAuto Collect ist AUS, bitte einschalten" end
        U.SetLabel(Status, "Verteilt: " .. describe() .. "\n" .. lastResult .. hint)
    end

    local run = U.Loop("AutoShareStew", function() return 0.5 end, step)
    local function start()
        fails, blocked, lastResult = 0, false, "-"
        for _, item in ipairs(inventoryMeals()) do owner[item] = LocalPlayer.UserId end
        run()
    end

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddLeftGroupbox("Auto Share Stew")
    Box:AddToggle("AutoShareStew", {
        Text = "Mahlzeiten gerecht verteilen",
        Default = false,
        Tooltip = "Nur EIN Spieler pro Runde darf das anhaben",
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("ShareDistance", { Text = "Abstand vor dem Spieler", Default = 4, Min = 2, Max = 10, Rounding = 0, Suffix = " studs" })
    Box:AddButton({ Text = "Test: eine Mahlzeit vor dir droppen", Func = function()
        task.spawn(function()
            local item = inventoryMeals()[1]
            if not item then
                Library:Notify("Auto Share Stew: keine Mahlzeit im Inventar", 5)
                return
            end
            local ok = safeDrop(item, LocalPlayer.UserId) ~= nil
            Library:Notify("Auto Share Stew: Drop " .. (ok and "klappt" or "NICHT erkannt"), 6)
        end)
    end })
    Box:AddButton({ Text = "Zähler zurücksetzen", Func = function() table.clear(counts) end })
    Status = Box:AddLabel("Verteilt: -", true)

    U.MealAllowed = mealAllowed
end
