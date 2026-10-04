-- 99 Nights Hub | Modul: Auto Eat v4 (Luau, Obsidian UI)
-- Aus EatStewCombined des Original-Scripts. Braucht das Core-Modul.
-- Änderungen v4:
--  * isst jetzt Stew, Pumpkin Soup und Steak Dinner (die erste Mahlzeit in der Hotbar),
--  * Hotbar und Hunger-Bar werden gecacht (vorher: GetDescendants() über das ganze PlayerGui alle 0,25 s),
--  * das zuletzt gehaltene Item wird per Character.ChildAdded gemerkt statt per Dauer-Polling,
--  * Prüfung alle 0,5 s statt 0,25 s.
-- Hunger-Bar nicht gefunden -> es wird NICHT gegessen.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local Workspace = game:GetService("Workspace")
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

    local NumberKeys = {
        Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three,
        Enum.KeyCode.Four, Enum.KeyCode.Five, Enum.KeyCode.Six,
        Enum.KeyCode.Seven, Enum.KeyCode.Eight, Enum.KeyCode.Nine,
    }
    local HUNGER_PATH = { "Interface", "StatBars", "HungerBar", "Bar" }

    local lastEatTime = 0
    local eating = false
    local lastKnownEquippedItem = nil

    ------------------------------------------------------------------
    -- Hotbar (gecacht)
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

    -- erste Mahlzeit in der Hotbar: Slot, Name
    local function findMealSlot(names)
        for i, name in ipairs(names) do
            if Meals[name] then return i, name end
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
    -- Zuletzt gehaltenes (Nicht-Mahlzeit-)Item merken: Event statt Polling
    ------------------------------------------------------------------
    local charConn
    local function onCharacterChild(child)
        if eating then return end
        local name = child.Name
        if Meals[name] then return end
        local inventory = Player:FindFirstChild("Inventory")
        if inventory and inventory:FindFirstChild(name) then
            lastKnownEquippedItem = name
        end
    end

    local function hookCharacter(char)
        if charConn then charConn:Disconnect() charConn = nil end
        if not char then return end
        charConn = U.Signal(char.ChildAdded:Connect(onCharacterChild))
        for _, child in ipairs(char:GetChildren()) do onCharacterChild(child) end
    end
    hookCharacter(Player.Character)
    U.Signal(Player.CharacterAdded:Connect(hookCharacter))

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

    ------------------------------------------------------------------
    -- Essen
    ------------------------------------------------------------------
    local function EatMeal()
        if eating then return end
        if tick() - lastEatTime < 1.5 then return end -- Schutz: min. 1,5 s zwischen zwei Essvorgängen

        local names = getHotbarNames()
        local mealSlot, mealName = findMealSlot(names)
        if not mealSlot then U.Log("Eat", "keine Mahlzeit in der Hotbar") return end

        local previousItem = lastKnownEquippedItem
        U.Log("Eat", "esse", mealName, "| vorher gehalten:", previousItem or "nichts")
        eating = true
        lastEatTime = tick()

        SelectHotbarSlot(mealSlot)
        task.wait(0.20)

        local Camera = Workspace.CurrentCamera
        if Camera then
            local size = Camera.ViewportSize
            local cornerX, cornerY = size.X - 5, size.Y - 5
            pcall(function()
                VirtualInputManager:SendMouseButtonEvent(cornerX, cornerY, 0, true, game, 0)
                task.wait(0.05)
                VirtualInputManager:SendMouseButtonEvent(cornerX, cornerY, 0, false, game, 0)
            end)
        end

        task.wait(0.40)

        if previousItem then
            task.wait(0.10)
            local newSlot = findSlot(getHotbarNames(), previousItem)
            if newSlot then
                SelectHotbarSlot(newSlot)
                task.wait(0.15)
                local Character = Player.Character
                if Character and not Character:FindFirstChild(previousItem) then
                    local again = findSlot(getHotbarNames(), previousItem)
                    SelectHotbarSlot(again)
                end
            end
        else
            task.wait(0.10)
            local newMealSlot = findMealSlot(getHotbarNames())
            if newMealSlot then
                SelectHotbarSlot(newMealSlot) -- erneut wählen = ablegen
            elseif UnequipHandle then
                pcall(function()
                    if UnequipHandle:IsA("RemoteFunction") then
                        UnequipHandle:InvokeServer()
                    elseif UnequipHandle:IsA("RemoteEvent") then
                        UnequipHandle:FireServer()
                    end
                end)
            end
        end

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
