-- 99 Nights Hub | Modul: Auto Kinder v1 (Luau, Obsidian UI)
-- Braucht das Core-Modul.
-- Holt die 4 vermissten Kinder in die Base, ohne die Map zu erkunden.
--
-- Bekannt aus den Dumps (30.12.2026):
--   workspace.Map.MissingKids hat pro Kind ein Attribut mit der Position (DinoKid, KrakenKid, SquidKid, KoalaKid),
--     schon ab Rundenstart. Y ist dort immer 0, die Kinder sitzen in einem Keller darunter.
--   NoticeBoard.MissingKidTracker.<Kind> hat das Attribut Found
--   Die Kinder stehen in workspace.Characters und tragen KidId = <Kind>
--   Gerettete Kinder tragen dieselben Spuren wie gezogene Items (LastOwner, LastDropTime)
-- NICHT gemessen: ob ein Kind aus der Ferne lädt, ob der Server das Ziehen auf die Entfernung annimmt und ob das
--   Lagerfeuer dafür eine bestimmte Stufe braucht. Das Label zeigt deshalb pro Kind, woran es hängt.
-- Ablauf pro Kind:
--   1) Ist es schon geladen? Dann wird nichts nachgeladen.
--   2) Sonst einmal nur den Bereich um das Kind anfordern (RequestStreamAroundAsync, abschaltbar).
--   3) Per Drag-Remotes zur RescueZone am Lagerfeuer setzen und auf Found warten.
--   4) Nur mit eingeschaltetem Teleport: klappt es aus der Ferne nicht, kurz hin und zurück.
-- Höchstens MAX_TRIES Versuche pro Kind, danach erst wieder, wenn das Lagerfeuer eine Stufe steigt. So wird in
--   langen Runden nicht ständig nachgeladen. Sind alle gefunden, macht das Modul nichts mehr.

return function(ctx)
    local Library, Toggles = ctx.Library, ctx.Toggles
    local Players = game:GetService("Players")
    local Player = Players.LocalPlayer
    local U = ctx.Util
    if not (U and U.Start and U.Stop and U.CFrameOf and U.Path and U.Loop) then
        Library:Notify("Auto Kinder: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    local ORDER = { "DinoKid", "KrakenKid", "SquidKid", "KoalaKid" }
    local CELLAR_Y = -15       -- ungefähre Höhe der Keller
    local SEARCH_RADIUS = 60   -- studs waagerecht um die gespeicherte Position
    local HOME_RADIUS = 60     -- studs um das Lagerfeuer
    local LOAD_WAIT = 8        -- s, bis das Kind nach dem Anfordern da sein muss
    local FOUND_WAIT = 5       -- s, bis das Spiel die Rettung zählen muss
    local HOLD = 0.6           -- s am Ziel festhalten, bevor losgelassen wird
    local MAX_TRIES = 3
    local RETRY_AFTER = 20     -- s zwischen zwei Durchgängen

    local results, tries = {}, {}
    local lastProgress, nextTry = nil, 0
    local partsBefore, partsNow
    local busy = false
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

    -- Wie viele Teile der Map gerade geladen sind (zeigt, ob wirklich nur wenig nachlädt)
    local function countParts()
        local map, n = workspace:FindFirstChild("Map"), 0
        for _, object in ipairs(map and map:GetDescendants() or {}) do
            if object:IsA("BasePart") then n += 1 end
        end
        return n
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
        if partsBefore then
            lines[#lines + 1] = string.format("Map-Teile: vorher %d, jetzt %d", partsBefore, partsNow or partsBefore)
        end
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
            task.wait(0.1)
        end
    end

    -- Rückgabe: gerettet, Text
    local function drag(id, kid)
        local target = getRescueCFrame()
        if not target then return false, "RescueZone am Lagerfeuer nicht gefunden" end
        local owned
        U.Start:FireServer(kid)
        task.wait(0.2)
        local t0 = os.clock()
        while kid.Parent and os.clock() - t0 < HOLD do
            kid:PivotTo(target)
            for _, part in ipairs(kid:GetChildren()) do
                if part:IsA("BasePart") then
                    part.AssemblyLinearVelocity = Vector3.zero
                    if owned == nil and type(isnetworkowner) == "function" then
                        local ok, value = pcall(isnetworkowner, part)
                        if ok and value then owned = true end
                    end
                end
            end
            task.wait()
        end
        U.Stop:FireServer(kid)
        if waitFor(FOUND_WAIT, function() return isFound(id) end) then return true, "gerettet" end

        local cf = kid.Parent and U.CFrameOf(kid)
        local note = type(isnetworkowner) == "function" and (owned and " [Kontrolle: ja]" or " [Kontrolle: nein]") or ""
        if not cf then return false, "nach dem Ziehen verschwunden" .. note end
        if flatDistance(cf.Position, target.Position) <= HOME_RADIUS then
            return false, "steht in der Base, zählt aber nicht als gerettet" .. note
        end
        return false, "wieder zurückgesetzt, Ziehen abgelehnt" .. note
    end

    local function fetchRemote(id, position)
        local kid = findKid(id, position)
        local how = "war schon geladen"
        if not kid then
            if not Toggles.KidsStream.Value then return false, "nicht geladen (Nachladen ist aus)" end
            set(id, "Bereich wird angefordert")
            how = "Bereich nachgeladen"
            local ok, err = pcall(function()
                Player:RequestStreamAroundAsync(Vector3.new(position.X, CELLAR_Y, position.Z), 5)
            end)
            if not ok then return false, "Anfordern ging nicht: " .. tostring(err) end
            kid = waitFor(LOAD_WAIT, function() return findKid(id, position) end)
        end
        if not kid then return false, "aus der Ferne nicht zu sehen" end
        set(id, "gefunden, wird geholt")
        local ok, note = drag(id, kid)
        return ok, note .. " (" .. how .. ")"
    end

    local function fetchTeleport(id, position)
        local char = Player.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if not root then return false, "Teleport: dein Charakter fehlt" end
        local home, anchored = root.CFrame, root.Anchored
        set(id, "Teleport zum Kind")
        local ok, rescued, note = pcall(function()
            root.Anchored = true
            root.CFrame = CFrame.new(position.X, 40, position.Z)
            local kid = waitFor(LOAD_WAIT, function() return findKid(id, position) end)
            if not kid then return false, "auch vor Ort nicht zu sehen" end
            root.CFrame = U.CFrameOf(kid) + Vector3.new(0, 4, 0)
            task.wait(0.5)
            return drag(id, kid)
        end)
        root.CFrame = home
        root.Anchored = anchored
        if not ok then return false, "Teleport-Fehler: " .. tostring(rescued) end
        return rescued, note .. " (mit Teleport)"
    end

    local function run()
        if busy then return end
        busy = true
        local ok, err = pcall(function()
            partsBefore = partsBefore or countParts()
            for _, id in ipairs(ORDER) do
                if Library.Unloaded or not Toggles.AutoKids.Value then break end
                if not isFound(id) and (tries[id] or 0) < MAX_TRIES then
                    local position = getPosition(id)
                    if not position then
                        set(id, "keine Position im Spiel gefunden")
                    else
                        tries[id] = (tries[id] or 0) + 1
                        local rescued, note = fetchRemote(id, position)
                        if not rescued and Toggles.KidsTeleport.Value then
                            rescued, note = fetchTeleport(id, position)
                        end
                        set(id, rescued and note or string.format("%s, Versuch %d/%d", note, tries[id], MAX_TRIES))
                    end
                end
            end
            partsNow = countParts()
        end)
        busy = false
        if not ok then U.Log("Kids", "Fehler:", err) end
        nextTry = os.clock() + RETRY_AFTER
    end

    local function step()
        local progress = workspace:GetAttribute("Progress")
        if progress ~= lastProgress then -- Lagerfeuer ist gestiegen: neue Zone, neue Versuche
            lastProgress = progress
            table.clear(tries)
            nextTry = 0
        end
        if not getTracker() then
            U.SetLabel(Status, "Pause: Lager nicht geladen\n" .. text())
            return
        end
        if os.clock() >= nextTry then
            for _, id in ipairs(ORDER) do
                if not isFound(id) and (tries[id] or 0) < MAX_TRIES then
                    run()
                    break
                end
            end
        end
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
        Tooltip = "Ohne Map-Erkundung. Höchstens 3 Versuche pro Kind und Lagerfeuer-Stufe",
        Callback = function(v)
            if v then
                table.clear(tries)
                nextTry = 0
                partsBefore, partsNow = nil, nil
                start()
            end
        end,
    })
    Box:AddToggle("KidsStream", {
        Text = "Bereich um das Kind nachladen",
        Default = true,
        Tooltip = "Nur wenn das Kind nicht schon geladen ist. Aus = es wird gar nichts geladen",
    })
    Box:AddToggle("KidsTeleport", {
        Text = "Notfalls kurz hin und zurück teleportieren",
        Default = false,
        Tooltip = "Nur wenn es aus der Ferne nicht klappt. Lädt die Umgebung der Höhle",
    })
    Box:AddButton({ Text = "Bericht kopieren", Func = function()
        local report = "Auto Kinder v1 | Progress " .. tostring(workspace:GetAttribute("Progress"))
            .. " | MapRange " .. tostring(workspace:GetAttribute("MapRange")) .. "\n" .. text()
        local ok = type(setclipboard) == "function" and pcall(setclipboard, report)
        Library:Notify("Auto Kinder: " .. (ok and "Bericht kopiert" or "Kopieren geht hier nicht"), 5)
    end })
    Status = Box:AddLabel("Kinder: -", true)
    U.SetLabel(Status, text())
end
