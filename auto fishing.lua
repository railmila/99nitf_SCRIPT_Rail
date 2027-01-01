-- 99 Nights Hub | Modul: Auto Fishing (Luau, Obsidian UI)
-- Braucht das Core-Modul.
--
-- Remote-basiert, überspringt Wurf-Animation und Minigame. Aus dem Rod-Code + Cobalt-Logs:
--   StartCatchTimer (RemoteFunction)  InvokeServer(Rute, Wasser-Part, Vector3-Position)
--        1 = Players.LocalPlayer.Inventory["<Rute>"]   (z. B. "Strong Rod")
--        2 = Part mit dem Tag "Water" (Name "Water")
--        3 = Punkt auf der Wasseroberfläche
--        Rückgabe: Tabelle { Item = <Fisch>, Difficulty = 1..5 }  (kommt erst, wenn es "beißt")
--   ConfirmCatchItem (RemoteEvent)    FireServer()   -> Fang bestätigen (Minigame geschafft)
--   EndCatching      (RemoteEvent)    FireServer()   -> Fang abbrechen / aufräumen
--
-- Ablauf pro Zyklus:
--   1) Rute finden (Inventory-Item mit "Rod" im Namen) und ausrüsten (Hotbar-Taste), falls nötig
--   2) Wasserziel: zuletzt von dir selbst geworfenes Ziel (per Hook gelernt) ODER nächster
--      Part mit Tag "Water" in Wurfweite
--   3) StartCatchTimer aufrufen und auf den Biss warten
--   4) Minigame-Zeit abwarten (schnell: feste Verzögerung | realistisch: nach Schwierigkeit)
--   5) ConfirmCatchItem feuern, Fisch optional zum Spieler ziehen
--
-- Gist-Dateiname: "auto fishing"
-- Tab: Survival

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local CollectionService = game:GetService("CollectionService")
    local VirtualInputManager = game:GetService("VirtualInputManager")
    local Workspace = game:GetService("Workspace")
    local Player = Players.LocalPlayer
    local PlayerGui = Player:WaitForChild("PlayerGui")
    local U = ctx.Util
    if not (U and U.Loop and U.Log) then
        Library:Notify("Auto Fishing: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    ------------------------------------------------------------------
    -- Konfiguration
    ------------------------------------------------------------------
    local BITE_TIMEOUT = 45          -- max. Sekunden auf den Biss warten
    local MAX_CONSECUTIVE_FAILS = 6  -- danach schaltet sich das Modul ab
    -- geschätzte Mindestdauer des Minigames je Schwierigkeit (Treffer / (2 * Speed), +10 %)
    local MIN_TIME = { 2.2, 3.1, 4.2, 6.4, 7.4 }
    local NumberKeys = {
        Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three,
        Enum.KeyCode.Four, Enum.KeyCode.Five, Enum.KeyCode.Six,
        Enum.KeyCode.Seven, Enum.KeyCode.Eight, Enum.KeyCode.Nine,
    }

    local env = (getgenv and getgenv()) or _G

    local function isOn()
        local t = Toggles.AutoFishing
        return t and t.Value and not Library.Unloaded
    end

    ------------------------------------------------------------------
    -- Hook: merkt sich das Wurfziel, das das Spiel selbst an StartCatchTimer schickt
    ------------------------------------------------------------------
    do
        if type(hookmetamethod) == "function" and type(newcclosure) == "function"
            and type(getnamecallmethod) == "function" then
            if not env.__99Nights_FishHookInstalled then
                env.__99Nights_FishHookInstalled = true
                local old
                old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
                    local method = getnamecallmethod()
                    if method == "InvokeServer" and typeof(self) == "Instance" and self.Name == "StartCatchTimer" then
                        local rod, water, pos = ...
                        if typeof(water) == "Instance" and typeof(pos) == "Vector3"
                            and not (checkcaller and checkcaller()) then
                            env.__99Nights_FishTarget = { rod = rod, water = water, pos = pos }
                        end
                    end
                    if setnamecallmethod then setnamecallmethod(method) end
                    return old(self, ...)
                end))
            end
        else
            U.Log("Fishing", "hookmetamethod fehlt - Ziel wird nur per Wasser-Tag gesucht")
        end
    end

    ------------------------------------------------------------------
    -- Remotes (gecacht)
    ------------------------------------------------------------------
    local cache = {}
    local function findRemote(name)
        local r = cache[name]
        if r and r.Parent then return r end
        r = ReplicatedStorage:FindFirstChild(name, true)
        if r and (r:IsA("RemoteEvent") or r:IsA("RemoteFunction")) then
            cache[name] = r
            return r
        end
        return nil
    end

    local function fire(remote, ...)
        if U and U.Call then return U.Call(remote, ...) end
        if remote:IsA("RemoteFunction") then
            return pcall(remote.InvokeServer, remote, ...)
        end
        return pcall(remote.FireServer, remote, ...)
    end

    ------------------------------------------------------------------
    -- Hotbar / Rute ausrüsten
    ------------------------------------------------------------------
    local hotbar, hotbarTry = nil, -math.huge
    local function getHotbar()
        if hotbar and hotbar.Parent then return hotbar end
        if os.clock() - hotbarTry < 2 then return nil end
        hotbarTry = os.clock()
        for _, object in ipairs(PlayerGui:GetDescendants()) do
            if object.Name == "Hotbar" and object:IsA("GuiObject") then
                hotbar = object
                return hotbar
            end
        end
        return nil
    end

    local function getHotbarNames()
        local bar = getHotbar()
        if not bar then return {} end
        local buttons = {}
        for _, object in ipairs(bar:GetChildren()) do
            if object:IsA("GuiButton") and object.Name:sub(1, 6) == "Button" then
                local clean = object.Name:sub(7)
                if clean ~= "Template" and clean ~= "" then
                    buttons[#buttons + 1] = { order = object.LayoutOrder, name = clean }
                end
            end
        end
        table.sort(buttons, function(a, b) return a.order < b.order end)
        local names = {}
        for i, b in ipairs(buttons) do names[i] = b.name end
        return names
    end

    local function findSlot(names, itemName)
        for i, name in ipairs(names) do
            if name == itemName then return i end
        end
        return nil
    end

    local function pressSlot(slot)
        local key = slot and NumberKeys[slot]
        if not key then return false end
        pcall(function()
            VirtualInputManager:SendKeyEvent(true, key, false, game)
            task.wait(0.03)
            VirtualInputManager:SendKeyEvent(false, key, false, game)
        end)
        return true
    end

    -- Das Spiel legt die ausgerüstete Rute als "ToolHandle" in den Character (nicht unter ihrem Namen).
    -- Eine Angel erkennt man an den Kindern "Bobber" / "RopeAttach" (siehe Rod-Code).
    local function isRodHeld()
        local char = Player.Character
        if not char then return false end
        local handle = char:FindFirstChild("ToolHandle")
        return handle ~= nil and (handle:FindFirstChild("Bobber") ~= nil or handle:FindFirstChild("RopeAttach") ~= nil)
    end

    local function isRodItem(inst)
        return typeof(inst) == "Instance" and inst.Parent ~= nil
            and string.find(string.lower(inst.Name), "rod", 1, true) ~= nil
    end

    local function getRod()
        local inventory = Player:FindFirstChild("Inventory")
        if not inventory then return nil end

        local rods = {}
        for _, item in ipairs(inventory:GetChildren()) do
            if isRodItem(item) then rods[#rods + 1] = item end
        end
        if #rods == 0 then return nil end
        if #rods == 1 then return rods[1] end

        local function inList(inst)
            for _, r in ipairs(rods) do
                if r == inst then return true end
            end
            return false
        end

        -- Hinweise, welche Rute gemeint ist: die, mit der du zuletzt selbst geworfen hast,
        -- dann die zuletzt ausgerüstete (Equip-Hook aus Kill Aura), dann eine aus der Hotbar
        local learned = env.__99Nights_FishTarget
        if learned and inList(learned.rod) then return learned.rod end
        local equipped = env.__99Nights_EquippedItem
        if isRodHeld() and inList(equipped) then return equipped end

        local names = getHotbarNames()
        for _, r in ipairs(rods) do
            if findSlot(names, r.Name) then return r end
        end
        return rods[1]
    end

    local function equipRod(rod)
        if isRodHeld() then return true end
        for _ = 1, 3 do
            local slot = findSlot(getHotbarNames(), rod.Name)
            if not slot then return false, "Rute nicht in der Hotbar" end
            pressSlot(slot)
            task.wait(0.6)
            if isRodHeld() then return true end
        end

        -- Erkennung hat nicht gegriffen: Debug-Info, und wenn überhaupt ein ToolHandle da ist, weitermachen
        local char = Player.Character
        if char then
            local kids = {}
            for _, c in ipairs(char:GetChildren()) do kids[#kids + 1] = c.Name end
            U.Log("Fishing", "Character-Kinder:", table.concat(kids, ", "))
            local handle = char:FindFirstChild("ToolHandle")
            if handle then
                local sub = {}
                for _, c in ipairs(handle:GetChildren()) do sub[#sub + 1] = c.Name end
                U.Log("Fishing", "ToolHandle-Kinder:", table.concat(sub, ", "))
                U.Log("Fishing", "Rute nicht eindeutig erkannt, mache trotzdem weiter")
                return true
            end
        end
        return false, "Rute konnte nicht ausgerüstet werden"
    end

    ------------------------------------------------------------------
    -- Wasserziel
    ------------------------------------------------------------------
    local FLAT = Vector3.new(1, 0, 1)
    local function horizDist(a, b) return ((a - b) * FLAT).Magnitude end

    local function getTarget(root)
        local maxDist = Options.FishMaxDist and Options.FishMaxDist.Value or 50

        -- 1) zuletzt selbst geworfenes Ziel
        local learned = env.__99Nights_FishTarget
        if learned and Toggles.FishUseLearned and Toggles.FishUseLearned.Value
            and typeof(learned.water) == "Instance" and learned.water.Parent
            and typeof(learned.pos) == "Vector3"
            and horizDist(learned.pos, root.Position) <= maxDist then
            return learned.water, learned.pos, "gelernt"
        end

        -- 2) nächster Part mit Tag "Water": nächster Punkt auf der Oberfläche
        local bestPart, bestPos, bestD
        for _, part in ipairs(CollectionService:GetTagged("Water")) do
            if part:IsA("BasePart") and part:IsDescendantOf(Workspace) then
                local cf, half = part.CFrame, part.Size / 2
                local rel = cf:PointToObjectSpace(root.Position)
                local hx, hz = math.max(half.X - 1, 0), math.max(half.Z - 1, 0)
                local x = math.clamp(rel.X, -hx, hx)
                local z = math.clamp(rel.Z, -hz, hz)
                local wp = cf:PointToWorldSpace(Vector3.new(x, half.Y, z))
                local d = horizDist(wp, root.Position)
                if not bestD or d < bestD then bestPart, bestPos, bestD = part, wp, d end
            end
        end
        if bestPart and bestD <= maxDist then
            return bestPart, bestPos, "Tag"
        end
        return nil, nil, bestD
    end

    ------------------------------------------------------------------
    -- Ein Zyklus
    ------------------------------------------------------------------
    local catches, fails = 0, 0
    local StatusLabel

    local function setStatus(text)
        if StatusLabel then U.SetLabel(StatusLabel, text) end
    end

    local function registerFail(reason)
        fails += 1
        setStatus("Auto Fishing: " .. reason .. " (" .. fails .. "/" .. MAX_CONSECUTIVE_FAILS .. ")")
        U.Log("Fishing", reason)
        if fails >= MAX_CONSECUTIVE_FAILS then
            local t = Toggles.AutoFishing
            if t then pcall(function() t:SetValue(false) end) end
            Library:Notify("Auto Fishing gestoppt: " .. reason, 6)
            setStatus("Auto Fishing: gestoppt (" .. reason .. ")")
            fails = 0
        end
    end

    local function endCatching()
        local r = findRemote("EndCatching")
        if r then fire(r) end
    end

    local function pullItem(item, root)
        local target = CFrame.new(root.Position + Vector3.new(0, 2, 0))
        pcall(function()
            if item:IsA("Model") then
                item:PivotTo(target)
            elseif item:IsA("BasePart") then
                item.CFrame = target
            end
            if U.Items then item.Parent = U.Items end
        end)
    end

    local function step()
        local char = Player.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if not root then return end

        local startRemote = findRemote("StartCatchTimer")
        local confirmRemote = findRemote("ConfirmCatchItem")
        if not (startRemote and confirmRemote) then
            registerFail("Remote fehlt (StartCatchTimer / ConfirmCatchItem)")
            return
        end

        -- 1) Rute
        local rod = getRod()
        if not rod then
            registerFail("keine Rute im Inventory")
            return
        end
        local okEquip, why = equipRod(rod)
        if not okEquip then
            registerFail(why)
            return
        end
        if not isOn() then return end

        -- 2) Wasser
        local water, pos, source = getTarget(root)
        if not water then
            setStatus("Auto Fishing: kein Wasser in Wurfweite" .. (type(source) == "number" and (" (" .. math.floor(source) .. " studs)") or ""))
            return -- kein Fehlschlag: einfach weiter warten, bis du am Wasser stehst
        end

        -- 3) StartCatchTimer (blockiert bis zum Biss) in eigenem Thread, mit Timeout
        setStatus("Auto Fishing: warte auf Biss...")
        local result, done = nil, false
        task.spawn(function()
            local ok, res = fire(startRemote, rod, water, pos)
            result = ok and res or nil
            done = true
        end)
        local t0 = os.clock()
        while not done and os.clock() - t0 < BITE_TIMEOUT and isOn() do
            task.wait(0.1)
        end
        if not done then
            endCatching()
            if isOn() then registerFail("kein Biss (Timeout)") end
            return
        end

        local item = type(result) == "table" and result.Item
        if not item then
            endCatching()
            registerFail("StartCatchTimer ohne Fisch")
            return
        end
        local difficulty = tonumber(result.Difficulty) or 1

        -- 4) Minigame-Zeit
        local waitTime
        if Toggles.FishRealistic and Toggles.FishRealistic.Value then
            waitTime = MIN_TIME[difficulty] or 4
        else
            waitTime = Options.FishConfirmDelay and Options.FishConfirmDelay.Value or 0.6
        end
        setStatus("Auto Fishing: Fang " .. tostring(item.Name) .. " (Stufe " .. difficulty .. ")")
        local t1 = os.clock()
        while os.clock() - t1 < waitTime and isOn() do task.wait(0.05) end
        if not isOn() then
            endCatching()
            return
        end

        -- 5) bestätigen
        local ok = fire(confirmRemote)
        if not ok then
            registerFail("ConfirmCatchItem fehlgeschlagen")
            return
        end

        if Toggles.FishPullItem and Toggles.FishPullItem.Value then
            task.wait(0.3)
            local rootNow = char:FindFirstChild("HumanoidRootPart")
            if rootNow then pullItem(item, rootNow) end
        end

        fails = 0
        catches += 1
        setStatus("Auto Fishing: " .. catches .. " Fänge | zuletzt " .. tostring(item.Name) .. " (Stufe " .. difficulty .. ")")
        U.Log("Fishing", "Fang", catches, item.Name, "Stufe", difficulty, "Ziel:", source)
    end

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local start = U.Loop("AutoFishing", function() return Options.FishPause.Value end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddLeftGroupbox("Auto Fishing")
    Box:AddToggle("AutoFishing", {
        Text = "Auto Fishing",
        Default = false,
        Tooltip = "Rüstet die Rute aus, startet den Fang per Remote und bestätigt ihn automatisch. Du musst am Wasser stehen",
        Callback = function(v)
            if v then
                fails = 0
                start()
            else
                endCatching()
                setStatus("Auto Fishing: aus (" .. catches .. " Fänge)")
            end
        end,
    })
    Box:AddToggle("FishRealistic", {
        Text = "Minigame-Zeit realistisch abwarten",
        Default = false,
        Tooltip = "Wartet je Schwierigkeit so lange, wie das Minigame mindestens dauern würde (sicherer, langsamer)",
    })
    Box:AddSlider("FishConfirmDelay", {
        Text = "Bestätigung nach (schnell)",
        Default = 0.6,
        Min = 0,
        Max = 8,
        Rounding = 1,
        Suffix = "s",
    })
    Box:AddSlider("FishPause", {
        Text = "Pause zwischen Fängen",
        Default = 0.8,
        Min = 0.5,
        Max = 5,
        Rounding = 1,
        Suffix = "s",
    })
    Box:AddSlider("FishMaxDist", {
        Text = "Max. Wurfweite",
        Default = 50,
        Min = 10,
        Max = 100,
        Rounding = 0,
        Suffix = " studs",
    })
    Box:AddToggle("FishUseLearned", {
        Text = "Letztes eigenes Wurfziel nutzen",
        Default = true,
        Tooltip = "Wirf einmal selbst, das Modul merkt sich Wasser-Part und Position",
    })
    Box:AddToggle("FishPullItem", {
        Text = "Fang zum Spieler ziehen",
        Default = true,
    })
    StatusLabel = Box:AddLabel("Auto Fishing: Bereit", true)
end
