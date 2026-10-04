-- 99 Nights Hub | Modul: Auto Collect Mahlzeiten v4 (Luau, Obsidian UI)
-- Aus CollectStewRemote des Original-Scripts. Braucht das Core-Modul.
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
            pcall(function() RequestStartDragging:FireServer(Meal) end)
            task.wait(0.03)
        end

        if RequestHotbar then
            pcall(function()
                if RequestHotbar:IsA("RemoteFunction") then
                    RequestHotbar:InvokeServer(Meal)
                elseif RequestHotbar:IsA("RemoteEvent") then
                    RequestHotbar:FireServer(Meal)
                end
            end)
            task.wait(0.03)
        end

        if StopDragging then
            pcall(function() StopDragging:FireServer() end) -- laut Referenz ohne Argument
        end
    end

    local function step()
        local meal = U.FirstItem(U.MealOrder)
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
    Box:AddButton({ Text = "Einmal ausführen", Func = function() task.spawn(function() pcall(step) end) end })
end
