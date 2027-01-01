-- 99 Nights Hub | Modul: Auto Eat v5 (Luau, Obsidian UI)
-- Braucht das Core-Modul.
-- Änderungen v5:
--  * Essen läuft über Remote (kein Linksklick / kein Maus-Event mehr),
--  * zuletzt gehaltenes Item wird beim Essen direkt aus dem Character gelesen
--    (statt über ein Event, das nie geleert wurde / am Inventory-Namen scheiterte),
--  * hält der Spieler nach dem Essen die Mahlzeit, wird das vorherige Item wieder
--    ausgerüstet; hielt er vorher nichts, wird die Mahlzeit per Unequip-Remote abgelegt.
-- Hunger-Bar nicht gefunden -> es wird NICHT gegessen.
--
-- Remote (aus Cobalt): RequestConsumeItem, Argument 1 = die Mahlzeit (Instance, z. B. Stew).

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local VirtualInputManager = game:GetService("VirtualInputManager")
    local Player = Players.LocalPlayer
    local PlayerGui = Player:WaitForChild("PlayerGui")
    local U = ctx.Util
    if not (U and U.Meals) then
        Library:Notify("Auto Eat: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local Meals = U.Meals
    local UnequipHandle = ReplicatedStorage:FindFirstChild("UnequipItemHandle", true)

    ------------------------------------------------------------------
    -- Remote-Konfiguration
    ------------------------------------------------------------------
    local EAT_REMOTE_NAME = "RequestConsumeItem"

    -- Argument für den Remote: die Mahlzeit-Instance (item), name = ihr Name.
    local function buildEatArgs(item, name)
        return item
    end

    local NumberKeys = {
        Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three,
        Enum.KeyCode.Four, Enum.KeyCode.Five, Enum.KeyCode.Six,
        Enum.KeyCode.Seven, Enum.KeyCode.Eight, Enum.KeyCode.Nine,
    }
    local HUNGER_PATH = { "Interface", "StatBars", "HungerBar", "Bar" }

    local lastEatTime = 0
    local eating = false
    local warnedRemote = false

    ------------------------------------------------------------------
    -- Remote (gecacht)
    ------------------------------------------------------------------
    local eatRemote
    local function getEatRemote()
        if eatRemote and eatRemote.Parent then return eatRemote end
        local r = ReplicatedStorage:FindFirstChild(EAT_REMOTE_NAME, true)
        if r and (r:IsA("RemoteEvent") or r:IsA("RemoteFunction")) then
            eatRemote = r
            return r
        end
        return nil
    end

    local function fireEat(item, name)
        local remote = getEatRemote()
        if not remote then return false end
        local args = buildEatArgs(item, name)
        if remote:IsA("RemoteFunction") then
            -- InvokeServer kann blockieren -> eigener Thread, damit "eating" nie hängen bleibt
            task.spawn(function()
                local ok, err
                if U.Call then ok, err = U.Call(remote, args) else ok, err = pcall(remote.InvokeServer, remote, args) end
                if not ok then U.Log("Eat", "Remote-Fehler:", err) end
            end)
            return true
        end
        local ok, err
        if U.Call then ok, err = U.Call(remote, args) else ok, err = pcall(remote.FireServer, remote, args) end
        if not ok then U.Log("Eat", "Remote-Fehler:", err) end
        return ok
    end

    ------------------------------------------------------------------
    -- Hotbar (gecacht) - nur noch zum Wiederausrüsten des vorherigen Items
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

    -- sortierte Liste der Itemnamen in der Hotbar (Index = Slot)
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

    local function SelectHotbarSlot(slotIndex)
        local key = slotIndex and NumberKeys[slotIndex]
        if not key then return false end
        pcall(function()
            VirtualInputManager:SendKeyEvent(true, key, false, game)
            task.wait(0.03)
            VirtualInputManager:SendKeyEvent(false, key, false, game)
        end)
        return true
    end

    ------------------------------------------------------------------
    -- Was hält der Spieler gerade? (direkt aus dem Character gelesen)
    ------------------------------------------------------------------
    local function isItemName(name, hotbarNames)
        local inventory = Player:FindFirstChild("Inventory")
        if inventory and inventory:FindFirstChild(name) then return true end
        return findSlot(hotbarNames, name) ~= nil
    end

    -- gibt (nicht-Mahlzeit-Item | nil, Mahlzeit | nil) zurück
    local function getHeld()
        local char = Player.Character
        if not char then return nil, nil end
        local hotbarNames = getHotbarNames()
        local heldItem, heldMeal
        for _, child in ipairs(char:GetChildren()) do
            local name = child.Name
            if Meals[name] then
                heldMeal = name
            elseif not heldItem and (child:IsA("Tool") or isItemName(name, hotbarNames)) then
                heldItem = name
            end
        end
        return heldItem, heldMeal
    end

    ------------------------------------------------------------------
    -- Hunger (Bar gecacht), nil = Bar nicht gefunden
    ------------------------------------------------------------------
    local hungerBar
    local function GetHunger()
        if not (hungerBar and hungerBar.Parent) then
            local obj = PlayerGui
            for _, name in ipairs(HUNGER_PATH) do
                obj = obj and obj:FindFirstChild(name)
            end
            hungerBar = obj
        end
        if hungerBar then return math.clamp(hungerBar.Size.X.Scale, 0, 1) end
        return nil
    end

    -- erste Mahlzeit im Inventory (sonst die, die gerade gehalten wird): Instanz, Name
    local function findMeal()
        local inventory = Player:FindFirstChild("Inventory")
        if inventory then
            for _, item in ipairs(inventory:GetChildren()) do
                if Meals[item.Name] then return item, item.Name end
            end
        end
        local char = Player.Character
        if char then
            for _, item in ipairs(char:GetChildren()) do
                if Meals[item.Name] then return item, item.Name end
            end
        end
        return nil, nil
    end

    ------------------------------------------------------------------
    -- Essen
    ------------------------------------------------------------------
    local function restoreEquip(previousItem)
        task.wait(0.15)
        local char = Player.Character
        if not char then return end

        local _, heldMeal = getHeld()

        if previousItem then
            -- vorheriges Item wieder ausrüsten (bis zu 3 Versuche, mit Prüfung)
            for _ = 1, 3 do
                if char:FindFirstChild(previousItem) then return end
                local slot = findSlot(getHotbarNames(), previousItem)
                if not slot then
                    U.Log("Eat", "vorheriges Item nicht in der Hotbar:", previousItem)
                    return
                end
                SelectHotbarSlot(slot)
                task.wait(0.25)
            end
        elseif heldMeal then
            -- vorher nichts gehalten -> Mahlzeit ablegen
            if UnequipHandle then
                pcall(function()
                    if U.Call then
                        U.Call(UnequipHandle)
                    elseif UnequipHandle:IsA("RemoteFunction") then
                        UnequipHandle:InvokeServer()
                    elseif UnequipHandle:IsA("RemoteEvent") then
                        UnequipHandle:FireServer()
                    end
                end)
            else
                local slot = findSlot(getHotbarNames(), heldMeal)
                SelectHotbarSlot(slot) -- erneut wählen = ablegen
            end
        end
    end

    local function EatMeal()
        if eating then return end
        if tick() - lastEatTime < 1.5 then return end -- Schutz: min. 1,5 s zwischen zwei Essvorgängen

        local item, mealName = findMeal()
        if not item then U.Log("Eat", "keine Mahlzeit im Inventory") return end

        if not getEatRemote() then
            if not warnedRemote then
                warnedRemote = true
                Library:Notify("Auto Eat: Remote '" .. EAT_REMOTE_NAME .. "' nicht gefunden", 6)
            end
            return
        end

        -- Vorher gehaltenes Item JETZT aus dem Character lesen
        local previousItem = getHeld()
        U.Log("Eat", "esse", mealName, "| vorher gehalten:", previousItem or "nichts")

        eating = true
        lastEatTime = tick()

        fireEat(item, mealName)
        task.wait(0.40)

        restoreEquip(previousItem)

        task.wait(0.20)
        eating = false
    end

    local function check()
        local hunger = GetHunger()
        if hunger == nil then U.Log("Eat", "Hunger-Bar nicht gefunden") return end
        if not eating and hunger <= (Options.EatLimit.Value / 100) then
            local ok, err = pcall(EatMeal)
            if not ok then
                eating = false
                U.Log("Eat", "Fehler:", err)
            end
        end
    end

    local gen = 0
    local function start()
        gen += 1
        local my = gen
        task.spawn(function()
            while Toggles.AutoEat.Value and my == gen and not Library.Unloaded do
                pcall(check)
                task.wait(0.5)
            end
        end)
    end

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Auto Eat")
    Box:AddToggle("AutoEat", {
        Text = "Auto-Eat (Stew / Suppe / Steak)",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("EatLimit", { Text = "Essen ab Hunger", Default = 10, Min = 1, Max = 100, Rounding = 0, Suffix = "%" })
    Box:AddButton({ Text = "Jetzt essen (Test)", Func = function()
        task.spawn(function()
            lastEatTime = 0
            local ok, err = pcall(EatMeal)
            if not ok then eating = false U.Log("Eat", "Fehler:", err) end
        end)
    end })
end
