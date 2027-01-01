-- 99 Nights Hub | Modul: Auto Collect Mahlzeiten v5 (Luau, Obsidian UI)
-- Aus CollectStewRemote des Original-Scripts. Braucht das Core-Modul.
-- Änderungen v5: lässt fremde Anteile von Auto Share Stew liegen (U.MealAllowed); Option "Nur in meiner Nähe".
-- Änderungen v4: sammelt jetzt Stew, Pumpkin Soup und Steak Dinner (Priorität in dieser Reihenfolge),
-- Items kommen aus dem Core-Index (kein GetChildren auf Workspace.Items).
-- Ablauf: Mahlzeit greifen -> in die Hotbar legen -> loslassen (ohne Teleport).

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local U = ctx.Util
    if not (U and U.FirstItem) then
        Library:Notify("Auto Collect: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local RequestStartDragging = U.Start
    local StopDragging = U.Stop
    local RequestHotbar = ReplicatedStorage:FindFirstChild("RequestHotbarItem", true)
    U.Log("Collect", "Remotes:", RequestStartDragging, RequestHotbar, StopDragging)

    local function CollectMealRemote(Meal)
        if not Meal or not Meal.Parent then return end

        if RequestStartDragging then
            if U.Call then U.Call(RequestStartDragging, Meal) else pcall(function() RequestStartDragging:FireServer(Meal) end) end
            task.wait(0.03)
        end

        if RequestHotbar then
            pcall(function()
                if U.Call then
                    U.Call(RequestHotbar, Meal)
                elseif RequestHotbar:IsA("RemoteFunction") then
                    RequestHotbar:InvokeServer(Meal)
                elseif RequestHotbar:IsA("RemoteEvent") then
                    RequestHotbar:FireServer(Meal)
                end
            end)
            task.wait(0.03)
        end

        if StopDragging then
            if U.Call then U.Call(StopDragging) else pcall(function() StopDragging:FireServer() end) end -- laut Referenz ohne Argument
        end
    end

    local function isNear(meal)
        local t = Toggles.CollectNearOnly
        if not (t and t.Value) then return true end
        local char = game:GetService("Players").LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local cf = U.CFrameOf(meal)
        return root ~= nil and cf ~= nil and (cf.Position - root.Position).Magnitude <= Options.CollectRadius.Value
    end

    -- erste erlaubte Mahlzeit in der Reihenfolge von U.MealOrder
    local function nextMeal()
        for _, name in ipairs(U.MealOrder) do
            local meals, n = U.Collect({ [name] = true })
            for i = 1, n do
                local meal = meals[i]
                if (not U.MealAllowed or U.MealAllowed(meal)) and isNear(meal) then return meal end
            end
        end
        return nil
    end

    local function step()
        local meal = nextMeal()
        if not meal then return end
        U.Log("Collect", "sammle", meal.Name)
        CollectMealRemote(meal)
    end

    local start = U.Loop("AutoCollect", function() return Options.CollectDelay.Value end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddLeftGroupbox("Auto Collect")
    Box:AddToggle("AutoCollect", {
        Text = "Silent Auto-Collect (Stew / Suppe / Steak)",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("CollectDelay", { Text = "Pause", Default = 0.4, Min = 0.1, Max = 5, Rounding = 1, Suffix = "s" })
    Box:AddToggle("CollectNearOnly", {
        Text = "Nur in meiner Nähe",
        Default = false,
        Tooltip = "Für Mitspieler, wenn jemand anderes Auto Share Stew nutzt: sammelt nur, was vor dir liegt",
    })
    Box:AddSlider("CollectRadius", { Text = "Radius", Default = 10, Min = 4, Max = 50, Rounding = 0, Suffix = " studs" })
    Box:AddButton({ Text = "Einmal ausführen", Func = function() task.spawn(function() pcall(step) end) end })
end
