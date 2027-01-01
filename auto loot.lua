-- 99 Nights Hub | Modul: Auto Loot v2 (Luau, Obsidian UI)
-- Braucht das Core-Modul. Öffnet alle Chests und sammelt alle Coins ein. Der Spieler bewegt sich nie.
--
-- Mit dem Recorder im Spiel gemessen (31.12.2026):
--   RequestOpenItemChest:FireServer(<Chest>), nach rund 60 ms setzt der Server <UserId>Opened = true
--     38 von 38 Chests gingen auf, die weiteste auf der Karte aus rund 1200 studs, dazu die Chests in den Höhlen
--   RequestCollectCoints:InvokeServer(<Coin Stack>), nach rund 100 ms steigt Coins und der Stapel verschwindet
--     9 von 9 Stapeln gingen, der weiteste aus rund 1100 studs
-- Die Entfernung ist also egal, es muss keine Gegend geladen werden. Gesperrte Chests (Locked) werden ausgelassen.
-- Der Inhalt fällt bei der Chest heraus und bleibt dort liegen.

return function(ctx)
    local Library, Toggles = ctx.Library, ctx.Toggles
    local Player = game:GetService("Players").LocalPlayer
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local U = ctx.Util
    if not (U and U.Loop and U.Collect and U.Index) then
        Library:Notify("Auto Loot: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    local CONFIRM = 1.5      -- s, bis der Erfolg sichtbar sein muss
    local RETRY_AFTER = 60   -- s, bis ein Ziel nach einem Fehlversuch wieder dran ist

    local retryAt = setmetatable({}, { __mode = "k" })
    local opened, stacks = 0, 0
    local openNow, coinNow = "-", "-"
    local Status

    local function show()
        U.SetLabel(Status, string.format("Chests geöffnet: %d (%s)\nCoin-Stapel: %d (%s)", opened, openNow, stacks, coinNow))
    end

    -- schickt ein Ziel ab und wartet, bis done() den Erfolg meldet
    local function send(remoteName, target, done)
        local remote = ReplicatedStorage:FindFirstChild(remoteName, true)
        if not remote then return false end
        task.spawn(function()
            if U.Call then U.Call(remote, target) return end
            pcall(function()
                if remote:IsA("RemoteFunction") then
                    remote:InvokeServer(target)
                else
                    remote:FireServer(target)
                end
            end)
        end)
        local t0 = os.clock()
        while os.clock() - t0 < CONFIRM do
            if done() then return true end
            task.wait(0.03)
        end
        retryAt[target] = os.clock() + RETRY_AFTER
        return false
    end

    local function due(target)
        return target.Parent == U.Items and os.clock() >= (retryAt[target] or 0)
    end

    ------------------------------------------------------------------
    -- Chests
    ------------------------------------------------------------------
    local function isOpened(chest)
        return chest:GetAttribute(Player.UserId .. "Opened") == true or chest:GetAttribute("LocalOpened") == true
    end

    local function openChests()
        local list = {}
        for name, set in pairs(U.Index) do
            if string.find(string.lower(name), "chest", 1, true) then
                for chest in pairs(set) do
                    if chest:GetAttribute("Interaction") == "ItemChest" and chest:GetAttribute("Locked") ~= true
                        and not isOpened(chest) then
                        list[#list + 1] = chest
                    end
                end
            end
        end
        local left = #list
        for _, chest in ipairs(list) do
            if not Toggles.AutoChests.Value or Library.Unloaded then break end
            if due(chest) and send("RequestOpenItemChest", chest, function() return isOpened(chest) end) then
                opened += 1
                left -= 1
            end
            openNow = left .. " offen"
            show()
        end
        openNow = left == 0 and "alle offen" or left .. " gehen nicht auf"
        show()
    end

    ------------------------------------------------------------------
    -- Coins
    ------------------------------------------------------------------
    local function collectCoins()
        local list, n = U.Collect({ ["Coin Stack"] = true })
        local left = 0
        for i = 1, n do
            local stack = list[i]
            local owner = stack:GetAttribute("LocalToPlayer")
            if owner == nil or tostring(owner) == tostring(Player.UserId) then
                if not Toggles.AutoCoins.Value or Library.Unloaded then break end
                if due(stack) and send("RequestCollectCoints", stack, function() return stack.Parent ~= U.Items end) then
                    stacks += 1
                elseif stack.Parent == U.Items then
                    left += 1
                end
                coinNow = "sammelt"
                show()
            end
        end
        coinNow = left == 0 and "alle geholt" or left .. " gehen nicht"
        show()
    end

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local startChests = U.Loop("AutoChests", function() return 2 end, openChests)
    local startCoins = U.Loop("AutoCoins", function() return 2 end, collectCoins)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Auto Loot")
    Box:AddToggle("AutoChests", {
        Text = "Alle Chests öffnen",
        Default = false,
        Tooltip = "Geht aus jeder Entfernung, auch in den Höhlen. Gesperrte Chests werden ausgelassen",
        Callback = function(v) if v then table.clear(retryAt) startChests() end end,
    })
    Box:AddToggle("AutoCoins", {
        Text = "Coins einsammeln",
        Default = false,
        Tooltip = "Geht aus jeder Entfernung",
        Callback = function(v) if v then table.clear(retryAt) startCoins() end end,
    })
    Status = Box:AddLabel("Auto Loot: -", true)
    show()
end
