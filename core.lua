-- 99 Nights Hub | Modul: Core v4 (Luau)
-- MUSS als ERSTES Modul geladen werden. Stellt gemeinsame Helfer in ctx.Util bereit.
-- Optimiert: Workspace.Items wird einmal indexiert (ChildAdded/ChildRemoved) statt dauernd
-- per GetChildren() durchsucht; Positionen werden gecacht; Loops schlafen statt zu pollen.

return function(ctx)
    local Library, Toggles = ctx.Library, ctx.Toggles
    local RS = game:GetService("ReplicatedStorage")
    local WS = game:GetService("Workspace")
    local RunService = game:GetService("RunService")

    local U = ctx.Util or {}
    ctx.Util = U

    U.Items = WS:WaitForChild("Items", 10)
    U.Start = RS:FindFirstChild("RequestStartDraggingItem", true)
    U.Stop = RS:FindFirstChild("StopDraggingItem", true)
    U.Y_OFFSET = 10 -- SCRAPPER_Y_OFFSET aus dem Original

    -- Mahlzeiten, die wie Stew behandelt werden (Priorität = Reihenfolge)
    U.Meals = { ["Stew"] = true, ["Pumpkin Soup"] = true, ["Steak Dinner"] = true }
    U.MealOrder = { "Stew", "Pumpkin Soup", "Steak Dinner" }
    U.GemItems = { ["Cultist Gem"] = true, ["Gem of the Forest Fragment"] = true, ["Gem of the Forest"] = true }

    local function signal(conn)
        if Library.GiveSignal then Library:GiveSignal(conn) end
        return conn
    end
    U.Signal = signal

    function U.Log(tag, ...)
        local t = Toggles.DebugLog
        if t and t.Value then print("[99N][" .. tostring(tag) .. "]", ...) end
    end

    -- Cleanup-Hooks (werden vom Performance-Modul jede Minute aufgerufen)
    U.Cleanups = {}
    function U.RegisterCleanup(fn) table.insert(U.Cleanups, fn) end

    ------------------------------------------------------------------
    -- Item-Index: Name -> Set der Items
    ------------------------------------------------------------------
    local Index = {}
    U.Index = Index

    local function track(item)
        local set = Index[item.Name]
        if not set then
            set = {}
            Index[item.Name] = set
        end
        set[item] = true
    end

    if U.Items then
        for _, item in ipairs(U.Items:GetChildren()) do track(item) end
        signal(U.Items.ChildAdded:Connect(track))
        signal(U.Items.ChildRemoved:Connect(function(item)
            local set = Index[item.Name]
            if set then set[item] = nil end
        end))
    else
        Library:Notify("Core: Workspace.Items nicht gefunden", 5)
    end

    U.RegisterCleanup(function() -- verwaiste Einträge entfernen
        for name, set in pairs(Index) do
            for item in pairs(set) do
                if not item.Parent then set[item] = nil end
            end
            if next(set) == nil then Index[name] = nil end
        end
    end)

    -- Snapshot-Array aller Items, deren Name in namesSet steht (sicher bei Yield). Gibt (array, anzahl) zurück.
    -- forBring = true: nur Items, die gebracht werden dürfen (U.CanBring)
    function U.Collect(namesSet, forBring)
        local out, n = {}, 0
        for name in pairs(namesSet) do
            local set = Index[name]
            if set then
                for item in pairs(set) do
                    if item.Parent and not (forBring and not U.CanBring(item)) then
                        n += 1
                        out[n] = item
                    end
                end
            end
        end
        return out, n
    end

    -- Erstes vorhandenes Item aus einer Namensliste (Reihenfolge = Priorität)
    function U.FirstItem(orderList)
        for _, name in ipairs(orderList) do
            local set = Index[name]
            if set then
                for item in pairs(set) do
                    if item.Parent then return item end
                end
            end
        end
        return nil
    end

    ------------------------------------------------------------------
    -- Pfade & Positionen (gecacht)
    ------------------------------------------------------------------
    function U.Path(root, ...)
        local obj = root
        for _, name in ipairs({ ... }) do
            obj = obj and obj:FindFirstChild(name)
        end
        return obj
    end

    function U.CFrameOf(object)
        if not object then return nil end
        if object:IsA("BasePart") then return object.CFrame end
        if object:IsA("Model") then return object:GetPivot() end
        local part = object:FindFirstChildWhichIsA("BasePart", true)
        return part and part.CFrame or nil
    end

    local cache = {}
    local function cachedCFrame(key, path)
        local obj = cache[key]
        if not (obj and obj.Parent) then
            obj = U.Path(WS, table.unpack(path))
            cache[key] = obj
        end
        return U.CFrameOf(obj)
    end

    local SCRAPPER_PATH = { "Map", "Campground", "Scrapper", "GlowEffect" }
    local CAMPFIRE_PATH = { "Map", "Campground", "MainFire", "InnerTouchZone" }

    function U.GetScrapperCFrame() return cachedCFrame("scrapper", SCRAPPER_PATH) end
    function U.GetCampfireCFrame() return cachedCFrame("campfire", CAMPFIRE_PATH) end

    ------------------------------------------------------------------
    -- Stronghold: liegt eine Position im Gebäude?
    -- Aus 4 Dumps gemessen: das Gebäude ist in jeder Welt gleich, nur um 90° gedreht. Die Richtung vom Stronghold
    -- zum Teilmodell "Building" ist immer (22, 96) und verrät die Drehung. Das klappt auch, wenn das Gebäude erst
    -- teilweise geladen ist. Danach bleibt die Lage gemerkt, sie ändert sich im Server nicht mehr.
    ------------------------------------------------------------------
    local BUILDING_X, BUILDING_Z = 22, 96
    local SH_MIN, SH_MAX = Vector3.new(-11, -8, -26), Vector3.new(100, 80, 101)
    local SH_RADIUS = 145 -- studs, gilt nur, solange die Drehung noch unbekannt ist
    local shPos, shCos, shSin

    local function findStronghold()
        local model = U.Path(WS, "Map", "Landmarks", "Stronghold")
        local origin = U.CFrameOf(model)
        if not origin then return end
        shPos = origin.Position
        local building = U.CFrameOf(model:FindFirstChild("Building"))
        if not building then return end
        local x, z = building.Position.X - shPos.X, building.Position.Z - shPos.Z
        local length = x * x + z * z
        if math.abs(math.sqrt(length) - math.sqrt(BUILDING_X ^ 2 + BUILDING_Z ^ 2)) > 3 then return end
        shCos = (BUILDING_X * x + BUILDING_Z * z) / length
        shSin = (BUILDING_Z * x - BUILDING_X * z) / length
    end

    function U.InStronghold(position)
        if not shCos then findStronghold() end
        if not shPos then return false end
        local x, y, z = position.X - shPos.X, position.Y - shPos.Y, position.Z - shPos.Z
        if not shCos then return x * x + z * z <= SH_RADIUS * SH_RADIUS end
        x, z = x * shCos - z * shSin, x * shSin + z * shCos
        return x >= SH_MIN.X and x <= SH_MAX.X and y >= SH_MIN.Y and y <= SH_MAX.Y and z >= SH_MIN.Z and z <= SH_MAX.Z
    end

    -- Darf dieses Item gebracht werden? Schalter "Items aus dem Stronghold bringen" im Modul Bring Item.
    function U.CanBring(item)
        local toggle = Toggles.BringStronghold
        if not toggle or toggle.Value then return true end
        local cf = U.CFrameOf(item)
        return not (cf and U.InStronghold(cf.Position))
    end

    ------------------------------------------------------------------
    -- Item-Teleport
    ------------------------------------------------------------------
    function U.TeleportItem(item, targetCFrame)
        if not item or not item.Parent or not targetCFrame then return end
        pcall(function()
            if U.Start then
                U.Start:FireServer(item)
                task.wait(0.03)
            end
            if item:IsA("Model") then
                item:PivotTo(targetCFrame)
            elseif item:IsA("BasePart") then
                item.CFrame = targetCFrame
            end
            if U.Stop then U.Stop:FireServer(item) end
        end)
    end

    function U.TeleportItemToScrapper(item, scrapperCFrame)
        U.TeleportItem(item, scrapperCFrame + Vector3.new(0, U.Y_OFFSET, 0))
    end

    -- Alle Items aus namesSet zum Scrapper bringen; gibt die Anzahl zurück (nil = Scrapper fehlt)
    function U.BringToScrapper(namesSet, delay)
        local items, n = U.Collect(namesSet, true)
        if n == 0 then return 0 end
        local scrapperCFrame = U.GetScrapperCFrame()
        if not scrapperCFrame then return nil end
        for i = 1, n do
            U.TeleportItemToScrapper(items[i], scrapperCFrame)
            task.wait(delay or 0.05)
        end
        return n
    end

    function U.BringGems()
        return U.BringToScrapper(U.GemItems, 0.1)
    end

    -- Abstand Spieler <-> Objekt in studs (nil = nicht geladen)
    function U.DistanceTo(object)
        local char = game:GetService("Players").LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local cf = U.CFrameOf(object)
        return root and cf and (root.Position - cf.Position).Magnitude or nil
    end

    ------------------------------------------------------------------
    -- Flug: jeden Frame ein Stück Richtung Ziel, am Ziel wird die Position gehalten. Der Charakter wird nicht
    -- verankert, sonst bekommt der Server die Bewegung nicht mit. Kollision ist währenddessen aus.
    -- Es fliegt immer nur ein Modul: solange U.Flying gesetzt ist, warten die anderen.
    ------------------------------------------------------------------
    function U.StartFlight(root, humanoid, getSpeed)
        local flight = { goal = root.CFrame }
        local solid = {}
        humanoid.Sit = false
        U.Flying = true
        local connections = {
            RunService.Stepped:Connect(function()
                for _, part in ipairs(root.Parent and root.Parent:GetDescendants() or {}) do
                    if part:IsA("BasePart") and part.CanCollide then
                        solid[part] = true
                        part.CanCollide = false
                    end
                end
            end),
            RunService.Heartbeat:Connect(function(dt)
                if not root.Parent then return end
                local way = flight.goal.Position - root.Position
                local stepSize = getSpeed() * dt
                root.AssemblyLinearVelocity = Vector3.zero
                root.AssemblyAngularVelocity = Vector3.zero
                if way.Magnitude <= stepSize then
                    root.CFrame = flight.goal
                else
                    root.CFrame = flight.goal.Rotation + root.Position + way.Unit * stepSize
                end
            end),
        }
        function flight.alive() return root.Parent ~= nil and humanoid.Health > 0 end
        -- check (optional) beendet den Flug vorzeitig. Rückgabe: Ergebnis von check oder true, nil = gestorben
        function flight.to(goal, check)
            flight.goal = goal
            while flight.alive() do
                local value = check and check()
                if value then return value end
                if (root.Position - goal.Position).Magnitude < 1 then return true end
                task.wait()
            end
            return nil
        end
        function flight.stop()
            U.Flying = false
            for _, connection in ipairs(connections) do connection:Disconnect() end
            for part in pairs(solid) do
                if part.Parent then part.CanCollide = true end
            end
        end
        return flight
    end

    ------------------------------------------------------------------
    -- Loop-Runner: fn sofort beim Einschalten, danach alle getInterval() Sekunden,
    -- solange der Toggle `id` an ist. Fehler stoppen die Schleife nicht.
    ------------------------------------------------------------------
    function U.Loop(id, getInterval, fn)
        local gen = 0
        local busy = false
        return function()
            gen += 1
            local my = gen
            task.spawn(function()
                local function alive()
                    local t = Toggles[id]
                    return t and t.Value and my == gen and not Library.Unloaded
                end
                while alive() do
                    if not busy then
                        busy = true
                        local ok, err = pcall(fn)
                        busy = false
                        if not ok then U.Log(id, "Fehler:", err) end
                    end
                    local interval = math.max(getInterval(), 0.03)
                    if interval <= 1 then
                        task.wait(interval)
                    else
                        local waited = 0
                        while waited < interval and alive() do
                            task.wait(0.5)
                            waited += 0.5
                        end
                    end
                end
            end)
        end
    end

    -- Label nur aktualisieren, wenn sich der Text geändert hat und das Menü sichtbar ist
    function U.SetLabel(label, text)
        if label == nil or label.__lastText == text then return end
        if Library.Toggled == false then return end
        label.__lastText = text
        pcall(function() label:SetText(text) end)
    end
end
