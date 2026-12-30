-- 99 Nights Hub | Modul: Auto Kinder v2 (Luau, Obsidian UI)
-- Braucht das Core-Modul und einen Sack im Inventar.
-- Holt die 4 vermissten Kinder: hinfliegen, in den Sack stecken, zur Base fliegen, dort droppen.
--
-- Bekannt aus den Dumps (30.12.2026):
--   workspace.Map.MissingKids hat pro Kind ein Attribut mit der Position (DinoKid, KrakenKid, SquidKid, KoalaKid),
--     schon ab Rundenstart. Y ist dort immer 0, die Kinder sitzen in einem Keller darunter.
--   NoticeBoard.MissingKidTracker.<Kind> hat das Attribut Found
--   Die Kinder stehen in workspace.Characters und tragen KidId = <Kind>
--   Einstecken: RequestBagStoreItem:InvokeServer(<Sack>, <Item>), der Sack zählt mit NumberItems / Capacity
-- NICHT gemessen: die Argumente von RequestBagDropItem. Es werden (Sack, Kind) und (Sack, Kind, true) probiert, es
--   zählt nur, wenn das Kind danach wirklich wieder in der Welt steht. Klappt beides nicht, bleibt es im Sack.
-- Aus der Ferne laden die Kinder nicht (im Spiel getestet), deshalb fliegt der Spieler hin.
-- Weg: gerade Linien durch Wände und Boden, Reihenfolge mit dem kürzesten Gesamtweg (alle Möglichkeiten gerechnet).
-- Höchstens MAX_TRIES Flüge pro Kind, danach erst wieder, wenn das Lagerfeuer eine Stufe steigt.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local RunService = game:GetService("RunService")
    local Player = Players.LocalPlayer
    local U = ctx.Util
    if not (U and U.Start and U.Stop and U.CFrameOf and U.Path and U.Loop) then
        Library:Notify("Auto Kinder: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    local ORDER = { "DinoKid", "KrakenKid", "SquidKid", "KoalaKid" }
    local SEARCH_RADIUS = 60   -- studs waagerecht um die gespeicherte Position
    local LOAD_WAIT = 10       -- s, bis das Kind vor Ort geladen sein muss
    local STORE_WAIT = 1.5     -- s, bis das Einstecken sichtbar sein muss
    local STORE_TRIES = 3
    local DROP_WAIT = 1.5      -- s, bis das Kind wieder in der Welt stehen muss
    local FOUND_WAIT = 4       -- s, bis das Spiel die Rettung zählen muss
    local CALL_TIMEOUT = 5     -- s, so lange wird auf eine Antwort vom Server gewartet
    local DROP_OFFSET = Vector3.new(-10, 3, 0) -- Standort neben dem Lagerfeuer
    local MAX_TRIES = 2
    local RETRY_AFTER = 20     -- s zwischen zwei Durchgängen

    local results, tries = {}, {}
    local lastProgress, nextTry = nil, 0
    local busy = false
    local bagDropFailed = false
    local Status

    ------------------------------------------------------------------
    -- Spielzustand
    ------------------------------------------------------------------
    local function getPosition(id)
        local folder = U.Path(workspace, "Map", "MissingKids")
        local value = folder and folder:GetAttribute(id)
        if typeof(value) == "CFrame" then return value.Position end
        return typeof(value) == "Vector3" and value or nil
    end

    local function getTracker()
        return U.Path(workspace, "Map", "Campground", "NoticeBoard", "MissingKidTracker")
    end

    -- einmal gerettet bleibt gerettet, auch wenn das Lager gerade nicht geladen ist
    local rescuedKids = {}
    local function isFound(id)
        local tracker = getTracker()
        local entry = tracker and tracker:FindFirstChild(id)
        if entry and entry:GetAttribute("Found") == true then rescuedKids[id] = true end
        return rescuedKids[id] == true
    end

    local function getRescueCFrame()
        local zone = U.Path(workspace, "Map", "Campground", "NPCWaypoints", "RescueZone")
        if zone then return CFrame.new(zone.Position) end
        local fire = U.GetCampfireCFrame()
        return fire and CFrame.new(fire.Position + Vector3.new(0, 4, 0)) or nil
    end

    local function flatDistance(a, b)
        return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
    end

    local function findKid(id, position)
        local characters = workspace:FindFirstChild("Characters")
        if not characters then return nil end
        local fallback
        for _, model in ipairs(characters:GetChildren()) do
            if not model:FindFirstChildWhichIsA("BasePart", true) then
                continue -- nur die leere Hülle ist da, der Körper ist nicht geladen
            elseif model:GetAttribute("KidId") == id then
                return model
            elseif model:GetAttribute("KidId") == nil and string.find(model.Name, "^Lost Child") then
                local cf = U.CFrameOf(model)
                if cf and flatDistance(cf.Position, position) <= SEARCH_RADIUS then fallback = model end
            end
        end
        return fallback
    end

    local function getSack()
        local inventory = Player:FindFirstChild("Inventory")
        local best
        for _, item in ipairs(inventory and inventory:GetChildren() or {}) do
            local size = item:GetAttribute("ToolName") == "Item Bag" and tonumber(item:GetAttribute("Capacity"))
            if size and (not best or size > best:GetAttribute("Capacity")) then best = item end
        end
        return best
    end
    local function freeSlots(sack)
        return sack:GetAttribute("Capacity") - (tonumber(sack:GetAttribute("NumberItems")) or 0)
    end

    -- Kinder, die im Sack stecken (liegen irgendwo unter dem Spieler), auch von Hand eingesteckte
    local bagged = {} -- [id] = Kind
    local function getBagged()
        for _, folder in ipairs(Player:GetChildren()) do
            if folder.Name ~= "PlayerGui" and folder.Name ~= "PlayerScripts" then
                for _, object in ipairs(folder:GetDescendants()) do
                    local id = object:IsA("Model") and object:GetAttribute("KidId")
                    if id then bagged[id] = object end
                end
            end
        end
        for id, kid in pairs(bagged) do
            if isFound(id) or kid:IsDescendantOf(workspace) then bagged[id] = nil end
        end
        return bagged
    end

    ------------------------------------------------------------------
    -- Anzeige
    ------------------------------------------------------------------
    local function text()
        local lines, found = {}, 0
        for _, id in ipairs(ORDER) do
            local state = results[id] or "offen"
            if isFound(id) then
                found += 1
                if not string.find(state, "^gerettet") then state = "gerettet" end
            end
            lines[#lines + 1] = id .. ": " .. state
        end
        table.insert(lines, 1, string.format("Kinder: %d/%d", found, #ORDER))
        return table.concat(lines, "\n")
    end
    local function set(id, state)
        results[id] = state
        U.Log("Kids", id, state)
        U.SetLabel(Status, text())
    end

    ------------------------------------------------------------------
    -- Holen
    ------------------------------------------------------------------
    local function waitFor(seconds, check)
        local t0 = os.clock()
        while true do
            local value = check()
            if value then return value end
            if os.clock() - t0 >= seconds then return nil end
            task.wait(0.05)
        end
    end

    local function call(name, ...)
        local remote = ReplicatedStorage:FindFirstChild(name, true)
        if not remote then return end
        local args, done = table.pack(...), false
        task.spawn(function()
            pcall(function()
                if remote:IsA("RemoteFunction") then
                    remote:InvokeServer(table.unpack(args, 1, args.n))
                else
                    remote:FireServer(table.unpack(args, 1, args.n))
                end
            end)
            done = true
        end)
        waitFor(CALL_TIMEOUT, function() return done end)
    end

    -- Flug: jeden Frame ein Stück Richtung Ziel, am Ziel wird die Position gehalten. Der Charakter wird nicht
    -- verankert, sonst bekommt der Server die Bewegung nicht mit. Kollision ist währenddessen aus.
    local function startFlight(root, humanoid)
        local flight = { goal = root.CFrame }
        local solid = {}
        humanoid.Sit = false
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
                local stepSize = Options.KidsSpeed.Value * dt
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
            for _, connection in ipairs(connections) do connection:Disconnect() end
            for part in pairs(solid) do
                if part.Parent then part.CanCollide = true end
            end
        end
        return flight
    end

    -- kürzester Weg start -> höchstens count Kinder -> Base
    local function bestRoute(start, home, kids, count)
        local best, bestLength
        local route, used = {}, {}
        local function try(from, length)
            if bestLength and length >= bestLength then return end
            if #route == count then
                length += flatDistance(from, home)
                if not bestLength or length < bestLength then best, bestLength = table.clone(route), length end
                return
            end
            for i, kid in ipairs(kids) do
                if not used[i] then
                    used[i] = true
                    route[#route + 1] = kid
                    try(kid.position, length + flatDistance(from, kid.position))
                    route[#route] = nil
                    used[i] = nil
                end
            end
        end
        try(start, 0)
        return best
    end

    -- Rückgabe: eingesteckt, Text
    local function pickUp(flight, target)
        local id, position = target.id, target.position
        set(id, "fliege hin")
        local function look()
            local kid = findKid(id, position)
            return kid and U.CFrameOf(kid) and kid or nil
        end
        local kid = flight.to(CFrame.new(position.X, position.Y, position.Z), look)
        if kid == true then
            set(id, "vor Ort, warte auf das Kind")
            kid = waitFor(LOAD_WAIT, function() return not flight.alive() and "tot" or look() end)
        end
        if not flight.alive() then return false, "unterwegs gestorben" end
        if not kid then return false, "vor Ort nicht zu sehen" end

        for try = 1, STORE_TRIES do
            local cf = U.CFrameOf(kid)
            if not cf or not flight.to(CFrame.new(cf.Position + Vector3.new(0, 3, 0))) then break end
            task.wait(0.3) -- der Server muss die Position erst mitbekommen
            local sack = getSack()
            if not sack then return false, "kein Sack im Inventar" end
            if freeSlots(sack) < 1 then return false, "Sack ist voll" end
            set(id, "stecke ein")
            if try > 1 then call("EquipItemHandle", "FireAllClients", sack) end -- vielleicht muss er in der Hand sein
            call("RequestBagStoreItem", sack, kid)
            if waitFor(STORE_WAIT, function() return not kid:IsDescendantOf(workspace) end) then
                bagged[id] = kid
                return true, "im Sack"
            end
        end
        if not flight.alive() then return false, "unterwegs gestorben" end
        return false, "Einstecken abgelehnt"
    end

    -- Rückgabe: gerettet, Text
    local function dropKid(id, kid)
        local sack = getSack()
        if not sack then return false, "kein Sack im Inventar" end
        set(id, "wird gedroppt")
        local form
        for i, args in ipairs({ { sack, kid }, { sack, kid, true } }) do
            call("RequestBagDropItem", table.unpack(args))
            if waitFor(DROP_WAIT, function() return kid:IsDescendantOf(workspace) end) then
                form = i
                break
            end
        end
        if not form then return false, "noch im Sack, Drop ging nicht (bitte von Hand droppen)" end
        bagged[id] = nil
        if waitFor(FOUND_WAIT, function() return isFound(id) end) then return true, "gerettet (Drop " .. form .. ")" end
        -- steht in der Base, zählt aber noch nicht: direkt zum Rettungspunkt setzen
        local target = getRescueCFrame()
        if target then U.TeleportItem(kid, target) end
        if waitFor(FOUND_WAIT, function() return isFound(id) end) then
            return true, "gerettet (Drop " .. form .. " + Rettungspunkt)"
        end
        return false, "steht in der Base, zählt aber nicht als gerettet (Drop " .. form .. ")"
    end

    local function active() return Toggles.AutoKids.Value and not Library.Unloaded end

    local function openKids()
        local list, inSack = {}, getBagged()
        for _, id in ipairs(ORDER) do
            if not isFound(id) and not inSack[id] and (tries[id] or 0) < MAX_TRIES then
                local position = getPosition(id)
                if position then
                    list[#list + 1] = { id = id, position = position }
                else
                    results[id] = "keine Position im Spiel gefunden"
                end
            end
        end
        return list
    end

    local function trip(kids)
        local char = Player.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local humanoid = char and char:FindFirstChildOfClass("Humanoid")
        local rescue = getRescueCFrame()
        if not (root and humanoid and humanoid.Health > 0 and rescue) then return end
        local origin = root.CFrame
        local sack = getSack()
        local count = math.min(#kids, sack and freeSlots(sack) or 0)
        if count < 1 and next(getBagged()) == nil then
            for _, kid in ipairs(kids) do set(kid.id, sack and "Sack ist voll" or "kein Sack im Inventar") end
            return
        end

        local flight = startFlight(root, humanoid)
        local ok, err = pcall(function()
            for _, kid in ipairs(count > 0 and bestRoute(root.Position, rescue.Position, kids, count) or {}) do
                if not active() then break end
                tries[kid.id] = (tries[kid.id] or 0) + 1
                local stored, note = pickUp(flight, kid)
                set(kid.id, stored and note or string.format("%s, Flug %d/%d", note, tries[kid.id], MAX_TRIES))
                if not flight.alive() then return end
            end
            if next(getBagged()) then
                local spot = rescue.Position + DROP_OFFSET - Vector3.new(0, rescue.Position.Y, 0)
                local fire = U.GetCampfireCFrame()
                spot += Vector3.new(0, fire and fire.Position.Y or rescue.Position.Y - 4, 0)
                if not flight.to(CFrame.lookAt(spot, Vector3.new(rescue.Position.X, spot.Y, rescue.Position.Z))) then
                    return
                end
                -- Lager muss nach dem Flug wieder geladen sein, sonst sieht man Found nicht
                waitFor(LOAD_WAIT, getTracker)
                task.wait(0.5)
                for _, id in ipairs(ORDER) do
                    local kid = bagged[id]
                    if kid then
                        local _, note = dropKid(id, kid)
                        set(id, note)
                    end
                end
            end
            flight.to(origin)
        end)
        flight.stop()
        if not ok then
            U.Log("Kids", "Fehler:", err)
            Library:Notify("Auto Kinder: Fehler, " .. tostring(err), 8)
        end
    end

    local function run()
        if busy then return end
        busy = true
        pcall(function()
            local kids = openKids()
            if #kids > 0 or (next(getBagged()) and not bagDropFailed) then
                trip(kids)
                -- Drop ging nicht: nicht ständig wieder zum Feuer fliegen
                bagDropFailed = next(getBagged()) ~= nil
            end
        end)
        busy = false
        nextTry = os.clock() + RETRY_AFTER
    end

    local function step()
        local progress = workspace:GetAttribute("Progress")
        if progress ~= lastProgress then -- Lagerfeuer ist gestiegen: neue Zone, neue Versuche
            lastProgress = progress
            table.clear(tries)
            nextTry = 0
            bagDropFailed = false
        end
        if not getTracker() then
            U.SetLabel(Status, "Pause: Lager nicht geladen\n" .. text())
            return
        end
        if os.clock() >= nextTry then run() end
        U.SetLabel(Status, text())
    end

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local start = U.Loop("AutoKids", function() return 1 end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddLeftGroupbox("Auto Kinder")
    Box:AddToggle("AutoKids", {
        Text = "Kinder in die Base holen",
        Default = false,
        Tooltip = "Du fliegst auf dem kürzesten Weg hin und zurück. Sack muss Platz haben",
        Callback = function(v)
            if v then
                table.clear(tries)
                nextTry = 0
                bagDropFailed = false
                start()
            end
        end,
    })
    Box:AddSlider("KidsSpeed", { Text = "Flug-Tempo", Default = 250, Min = 50, Max = 1000, Rounding = 0, Suffix = " studs/s" })
    Box:AddButton({ Text = "Bericht kopieren", Func = function()
        local report = "Auto Kinder v2 | Progress " .. tostring(workspace:GetAttribute("Progress"))
            .. " | MapRange " .. tostring(workspace:GetAttribute("MapRange")) .. "\n" .. text()
        local ok = type(setclipboard) == "function" and pcall(setclipboard, report)
        Library:Notify("Auto Kinder: " .. (ok and "Bericht kopiert" or "Kopieren geht hier nicht"), 5)
    end })
    Status = Box:AddLabel("Kinder: -", true)
    U.SetLabel(Status, text())
end
