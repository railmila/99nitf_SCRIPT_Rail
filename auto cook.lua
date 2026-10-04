-- 99 Nights Hub | Modul: Auto Cook v4 (Luau, Obsidian UI)
-- Aus TeleportFoodToPot / GetAllCookingStations des Original-Scripts. Braucht das Core-Modul.
-- Änderungen v4: Pumpkin wird nicht mehr gekocht (geht jetzt zum Biofuel Processor),
-- Items kommen aus dem Core-Index (kein GetChildren auf Workspace.Items), die Stationen werden
-- nur alle 5 s neu gesucht und nur, wenn überhaupt Essen herumliegt.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Workspace = game:GetService("Workspace")
    local U = ctx.Util
    if not (U and U.Collect) then
        Library:Notify("Auto Cook: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local FoodNames = {
        ["Morsel"] = true, ["Steak"] = true, ["Cooked Morsel"] = true, ["Cooked Steak"] = true,
        ["Carrot"] = true, ["Corn"] = true, ["Apple"] = true,
    }

    local function scanStations()
        local stations = {}
        local structures = Workspace:FindFirstChild("Structures")
        if not structures then return stations end

        for _, child in ipairs(structures:GetChildren()) do
            local name = child.Name
            local targetPos = nil

            if name == "Crock Pot" or name == "CrockPot" then
                local lid = child:FindFirstChild("Lid")
                local mesh = lid and lid:FindFirstChild("Meshes/crockpot_Cylinder.002")
                if mesh and mesh:IsA("BasePart") then targetPos = mesh.Position end
            elseif name == "Chefs Station" or name == "Chef Station" or name == "ChefStation" then
                local lid = child:FindFirstChild("Lid")
                local mesh = lid and lid:FindFirstChild("Meshes/chef station_Cylinder.004")
                if mesh and mesh:IsA("BasePart") then targetPos = mesh.Position end
            end

            if not targetPos and (name:find("Crock") or name:find("Chef")) then
                if child:IsA("Model") then
                    targetPos = child:GetPivot().Position
                elseif child:IsA("BasePart") then
                    targetPos = child.Position
                end
            end

            if targetPos then table.insert(stations, targetPos) end
        end
        return stations
    end

    local stations, stationsAt = {}, -math.huge
    local function getStations()
        if os.clock() - stationsAt > 5 then
            stations = scanStations()
            stationsAt = os.clock()
        end
        return stations
    end

    local Start, Stop = U.Start, U.Stop

    local function TeleportFoodToPot()
        local foodItems, n = U.Collect(FoodNames)
        if n == 0 then return end

        local list = getStations()
        if #list == 0 then U.Log("Cook", "keine Kochstation gefunden") return end
        U.Log("Cook", n, "Items ->", #list, "Stationen")

        for index = 1, n do
            local item = foodItems[index]
            local potPos = list[((index - 1) % #list) + 1]
            pcall(function()
                if Start then Start:FireServer(item) end

                local targetCFrame = CFrame.new(potPos + Vector3.new(0, 1.5, 0))
                if item:IsA("Model") then
                    item:PivotTo(targetCFrame)
                elseif item:IsA("BasePart") then
                    item.CFrame = targetCFrame
                end

                if Stop then Stop:FireServer(item) end
            end)
            task.wait(0.05)
        end
    end

    local start = U.Loop("AutoCook", function() return Options.CookDelay.Value end, TeleportFoodToPot)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddLeftGroupbox("Auto Cook")
    Box:AddToggle("AutoCook", {
        Text = "Auto-Cook (Essen -> Pots)",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("CookDelay", { Text = "Pause", Default = 0.4, Min = 0.2, Max = 5, Rounding = 1, Suffix = "s" })
    Box:AddButton({ Text = "Einmal ausführen", Func = function() task.spawn(function() pcall(TeleportFoodToPot) end) end })
end
