-- 99 Nights Hub | Auto Stronghold
-- Luau / Obsidian UI
--
-- Ablauf:
--   1) Liest OpenTime von Stronghold.Functional und zeigt den Countdown an
--   Sobald der Stronghold offen ist:
--   2) Spieler-Position merken
--   3) Teleport zum Ziel (Mitte per Bounding Box ODER gespeicherter Recorder-Punkt,
--      beides rotationsunabhängig), 5s warten  <- einziges festes Zeitlimit
--   4) Entry Door sofort öffnen
--   5) Locked Door 1: wenn Cultists im Stronghold-Bereich -> warten bis weg + 1s, dann öffnen
--   6) Locked Door 2: dasselbe
--   7) Teleport zur Diamond Chest (mit Y-Offset)
--   8) Diamonds per RequestStartDraggingItem -> RequestTakeDiamonds -> StopDraggingItem
--   9) Zurück zur gemerkten Position
--
-- Recorder (rechte Box): Startpunkt speichern / Teleport, Bewegungen aufnehmen, Export als JSON.
-- Der Startpunkt ist der Einstieg der Aufnahme. Der Endpunkt ist das tatsächliche Ziel.
-- Auto Stronghold verwendet immer die ausgewählte Aufnahme: Startpunkt als Einstieg, Endpunkt als Ziel.
-- Alle Punkte werden relativ zum Stronghold gespeichert -> unabhängig von dessen Rotation.
--
-- Gist-Dateiname: "auto stronghold"
-- Tab: Stronghold

return function(ctx)
    local Library = ctx.Library
    local Players = ctx.Services.Players
    local CollectionService = ctx.Services.CollectionService
    local ReplicatedStorage = ctx.Services.ReplicatedStorage
    local Log = ctx.Util.Log or function() end
    local StartDrag = ctx.Util.Start
    local StopDrag = ctx.Util.Stop

    local player = Players.LocalPlayer

    --------------------------------------------------------------------------
    -- Config
    --------------------------------------------------------------------------

    local WAIT_AFTER_TELEPORT = 5
    local CULTIST_PATTERN = "cultist"  -- Teil des Namens (Groß-/Kleinschreibung egal)
    local CULTIST_AREA_MARGIN = 15     -- Studs um die Stronghold-Box herum
    local CULTIST_BUFFER = 1           -- Sekunden Wartezeit, nachdem die Cultists weg sind
    local STREAM_WAIT = 2 -- Streaming-Wartezeit vor dem Recorder-Ziel

    -- Pfade relativ zum Stronghold-Model, in dieser Reihenfolge.
    -- Gate = vor dem Öffnen auf Cultists im Stronghold-Bereich warten.
    local DOORS = {
        {
            Name = "Entry Door",
            Path = "Functional.EntryDoors",
            Gate = false, -- wird direkt nach dem Teleport geöffnet
        },
        {
            Name = "Locked Door 1",
            Path = "Functional.Doors.LockedDoorsFloor1",
            Gate = true, -- erst öffnen, wenn keine Cultists mehr im Bereich sind
        },
        {
            Name = "Locked Door 2",
            Path = "Functional.Doors.LockedDoorsFloor2",
            Gate = true,
        },
    }

    local CHEST_NAME = "Stronghold Diamond Chest"
    local DIAMOND_NAME = "diamond"
    local DIAMOND_RADIUS = 80

    --------------------------------------------------------------------------
    -- UI
    --------------------------------------------------------------------------

    local Box = ctx.Tabs.Main:AddLeftGroupbox("Auto Stronghold")

    local timeLabel = Box:AddLabel("Öffnet in: --")
    local statusLabel = Box:AddLabel("Status: Wartet")
    local actionLabel = Box:AddLabel("Aktion: --")
    local detailLabel = Box:AddLabel("Details: --")

    Box:AddToggle("AutoStronghold", {
        Text = "Auto Stronghold",
        Default = false,
        Tooltip = "Führt die Stronghold-Sequenz aus, sobald er öffnet",
    })

    Box:AddToggle("StrongholdOpenChest", {
        Text = "Chest zusätzlich öffnen",
        Default = false,
        Tooltip = "Sendet RequestOpenItemChest nach dem Teleport zur Chest",
    })

    Box:AddSlider("StrongholdDiamonds", {
        Text = "Diamond Collect",
        Default = 10,
        Min = 1,
        Max = 30,
        Rounding = 0,
        Suffix = "x",
    })

    Box:AddSlider("StrongholdHeight", {
        Text = "Teleport-Höhe Stronghold",
        Default = 8,
        Min = 0,
        Max = 40,
        Rounding = 0,
        Suffix = " studs",
    })

    Box:AddSlider("StrongholdChestOffset", {
        Text = "Y-Offset Chest",
        Default = 3,
        Min = 0,
        Max = 15,
        Rounding = 0,
        Suffix = " studs",
    })

    Box:AddDropdown("StrongholdRecording", {
        Text = "Stronghold-Aufnahme",
        Values = { "Basisaufnahme" },
        Default = 1,
        Multi = false,
        Tooltip = "Basisaufnahme = deine pre-made Route. Neue Aufnahmen werden separat angezeigt.",
    })

    local lastTexts = {}

    local function setLabel(label, key, text)
        if lastTexts[key] ~= text then
            lastTexts[key] = text

            pcall(function()
                label:SetText(text)
            end)
        end
    end

    local function setStatus(text, detail)
        setLabel(statusLabel, "status", "Status: " .. text)
        setLabel(actionLabel, "action", "Aktion: " .. text)
        if detail ~= nil then
            setLabel(detailLabel, "detail", "Details: " .. tostring(detail))
        end
    end

    local function setDetail(text)
        setLabel(detailLabel, "detail", "Details: " .. tostring(text))
    end

    local function notify(text)
        pcall(function()
            Library:Notify(text, 5)
        end)
    end

    --------------------------------------------------------------------------
    -- Helpers
    --------------------------------------------------------------------------

    local function formatTime(seconds)
        seconds = math.max(0, math.floor(seconds))
        return string.format("%02d:%02d", math.floor(seconds / 60), seconds % 60)
    end

    local function getCFrame(inst)
        if inst:IsA("Model") then
            return inst:GetPivot()
        end

        if inst:IsA("BasePart") then
            return inst.CFrame
        end

        for _, d in ipairs(inst:GetDescendants()) do
            if d:IsA("BasePart") then
                return d.CFrame
            end
        end

        return nil
    end

    local function getPosition(inst)
        local cf = getCFrame(inst)
        return cf and cf.Position or nil
    end

    -- Mittelpunkt des Strongholds, unabhängig von der Rotation:
    -- Model:GetBoundingBox() liefert eine Box, die an der Rotation des Models
    -- ausgerichtet ist. Für Folder (kein Model) wird die AABB aller Parts genutzt.
    local function getCenter(inst)
        if inst:IsA("Model") then
            local ok, cf, size = pcall(inst.GetBoundingBox, inst)

            if ok and cf then
                return cf.Position, size
            end
        end

        local minV, maxV

        for _, d in ipairs(inst:GetDescendants()) do
            if d:IsA("BasePart") then
                local cf, s = d.CFrame, d.Size
                local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector

                local half = Vector3.new(
                    (math.abs(r.X) * s.X + math.abs(u.X) * s.Y + math.abs(l.X) * s.Z) / 2,
                    (math.abs(r.Y) * s.X + math.abs(u.Y) * s.Y + math.abs(l.Y) * s.Z) / 2,
                    (math.abs(r.Z) * s.X + math.abs(u.Z) * s.Y + math.abs(l.Z) * s.Z) / 2
                )

                local lo, hi = cf.Position - half, cf.Position + half

                minV = minV and Vector3.new(math.min(minV.X, lo.X), math.min(minV.Y, lo.Y), math.min(minV.Z, lo.Z)) or lo
                maxV = maxV and Vector3.new(math.max(maxV.X, hi.X), math.max(maxV.Y, hi.Y), math.max(maxV.Z, hi.Z)) or hi
            end
        end

        if minV and maxV then
            return (minV + maxV) / 2, maxV - minV
        end

        return nil, nil
    end

    local function getStronghold()
        local map = workspace:FindFirstChild("Map")
        local landmarks = map and map:FindFirstChild("Landmarks")
        local stronghold = landmarks and landmarks:FindFirstChild("Stronghold")

        if stronghold then
            return stronghold
        end

        for _, obj in ipairs(CollectionService:GetTagged("Stronghold")) do
            if obj:IsA("Model") or obj:IsA("Folder") then
                return obj
            end
        end

        return nil
    end

    local function getOpenTime()
        local stronghold = getStronghold()
        local functional = stronghold and stronghold:FindFirstChild("Functional")
        local openTime = functional and functional:GetAttribute("OpenTime")

        if typeof(openTime) == "number" then
            return openTime
        end

        return nil
    end

    local function resolvePath(root, path)
        local current = root

        for part in string.gmatch(path, "[^%.]+") do
            current = current and current:FindFirstChild(part)
        end

        return current
    end

    --------------------------------------------------------------------------
    -- Remotes
    --------------------------------------------------------------------------

    local remoteCache = {}

    local function getRemote(name)
        local cached = remoteCache[name]

        if cached and cached.Parent then
            return cached
        end

        local remote = ReplicatedStorage:FindFirstChild(name, true)

        if not (remote and remote:IsA("RemoteEvent")) then
            remote = workspace:FindFirstChild(name, true)
        end

        if remote and remote:IsA("RemoteEvent") then
            remoteCache[name] = remote
            return remote
        end

        return nil
    end

    local function fire(name, ...)
        local remote = getRemote(name)

        if not remote then
            error("Remote nicht gefunden: " .. name, 0)
        end

        local ok, err
        if U and U.Call then ok, err = U.Call(remote, ...) else ok, err = pcall(remote.FireServer, remote, ...) end

        if not ok then
            error("Remote fehlgeschlagen (" .. name .. "): " .. tostring(err), 0)
        end
    end

    --------------------------------------------------------------------------
    -- Teleport
    --------------------------------------------------------------------------

    local function getRoot()
        local char = player.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        return char, hrp
    end

    local function moveTo(cf)
        local char, hrp = getRoot()

        if not (char and hrp) then
            return false
        end

        char:PivotTo(cf)
        hrp.AssemblyLinearVelocity = Vector3.zero

        return true
    end

    --------------------------------------------------------------------------
    -- Diamonds
    --------------------------------------------------------------------------

    local function findDiamonds(chest, chestPos)
        local found = {}
        local seen = {}

        local function consider(inst)
            if not seen[inst] and string.lower(inst.Name) == DIAMOND_NAME then
                seen[inst] = true
                table.insert(found, inst)
            end
        end

        for _, inst in ipairs(chest:GetDescendants()) do
            consider(inst)
        end

        local items = workspace:FindFirstChild("Items")

        if items and chestPos then
            for _, inst in ipairs(items:GetChildren()) do
                if inst ~= chest and string.lower(inst.Name) == DIAMOND_NAME then
                    local pos = getPosition(inst)

                    if pos and (pos - chestPos).Magnitude <= DIAMOND_RADIUS then
                        consider(inst)
                    end
                end
            end
        end

        return found
    end

    --------------------------------------------------------------------------
    -- Cultists im Stronghold-Bereich
    --------------------------------------------------------------------------

    -- Orientierte Box des Strongholds (cf, size). Nutzt dieselbe Ausrichtung wie das Model.
    local function getStrongholdBox(inst)
        if inst:IsA("Model") then
            local ok, cf, size = pcall(inst.GetBoundingBox, inst)

            if ok and cf then
                return cf, size
            end
        end

        local center, size = getCenter(inst)

        if center then
            return CFrame.new(center), size
        end

        return nil, nil
    end

    local function insideBox(cf, size, pos, margin)
        local l = cf:PointToObjectSpace(pos)
        local h = size / 2

        return math.abs(l.X) <= h.X + margin
            and math.abs(l.Y) <= h.Y + margin
            and math.abs(l.Z) <= h.Z + margin
    end

    -- Alle lebenden Mobs mit "cultist" im Namen, die innerhalb der Stronghold-Box (+Margin) sind.
    local function getCultistsInArea(stronghold)
        local cf, size = getStrongholdBox(stronghold)
        local found = {}

        if not cf then
            return found
        end

        local seen = {}

        local function consider(model, fromCharacters)
            if seen[model] or not model:IsA("Model") then
                return
            end

            seen[model] = true

            if not string.find(string.lower(model.Name), CULTIST_PATTERN, 1, true) then
                return
            end

            if Players:GetPlayerFromCharacter(model) then
                return
            end

            local hum = model:FindFirstChildOfClass("Humanoid")

            if hum then
                if hum.Health <= 0 then
                    return
                end
            elseif not fromCharacters then
                return -- ohne Humanoid nur in workspace.Characters akzeptieren (sonst z. B. Items)
            end

            local pos = getPosition(model)

            if pos and insideBox(cf, size, pos, CULTIST_AREA_MARGIN) then
                table.insert(found, model)
            end
        end

        local characters = workspace:FindFirstChild("Characters")

        if characters then
            for _, child in ipairs(characters:GetChildren()) do
                consider(child, true)
            end
        end

        for _, child in ipairs(workspace:GetChildren()) do
            consider(child, false)
        end

        return found
    end

    --------------------------------------------------------------------------
    -- Recorder (Punkte relativ zum Stronghold -> rotationsunabhängig)
    --------------------------------------------------------------------------

    local HttpService = game:GetService("HttpService")
    local RunService = game:GetService("RunService")
    local UserInputService = game:GetService("UserInputService")
    local ProximityPromptService = game:GetService("ProximityPromptService")

    local POINTS_FILE = "99nights_stronghold_points.json"
    local REC_FILE = "99nights_stronghold_recording.json"
    local REC_FOLDER = "99nights_stronghold_recordings"

    -- Eingebaute Basisaufnahme aus dem vom Nutzer gelieferten Export.
    -- Start = Einstieg auf Ebene 1, Finish = Ziel auf der letzten Ebene.
    -- Die vollständigen Samples können zusätzlich über JSON-Dateien geladen werden.
    local BUILTIN_RECORDING = {
        name = "Basisaufnahme",
        v = 2,
        placeId = 126509999114328,
        ref = "pivot",
        dur = 67.67,
        start = {
            pivot = {24.792, 8.5, 14.17, -0.017, 0, -1, 0, 1, 0, 1, 0, -0.017},
            door = {-5.83, 2.5, 2.392, 1, 0, -0.017, 0, -1, 0, -0.017, 0, -1},
        },
        finish = {
            pivot = {46.329, 50.5, 86.659, -1, 0, 0.017, 0, 1, 0, -0.017, 0, -1},
            door = {66.659, -39.5, 23.929, -0.017, 0, -1, 0, -1, 0, -1, 0, 0.017},
        },
        replay = {
            startIsEntryPoint = true,
            endIsTargetPoint = true,
            toolsAreNotReplayed = true,
        },
    }

    local recordings = {
        -- Fallback. Sobald die mitgelieferte/pre-made JSON-Datei vorhanden ist,
        -- wird sie hier bewusst als BASISaufnahme eingesetzt.
        ["Basisaufnahme"] = BUILTIN_RECORDING,
    }
    local recordingOrder = {"Basisaufnahme"}
    local selectedRecording = "Basisaufnahme"

    -- Zwei Bezugspunkte, damit ich beim Auswerten sehe, welcher stabiler ist.
    local REF_KEYS = {
        ["Stronghold Pivot"] = "pivot",
        ["Entry Door"] = "door",
    }

    local function r2(n)
        return math.floor(n * 100 + 0.5) / 100
    end

    local function r3(n)
        return math.floor(n * 1000 + 0.5) / 1000
    end

    local function canFiles()
        return typeof(writefile) == "function" and typeof(readfile) == "function" and typeof(isfile) == "function"
    end

    local function canListFiles()
        return typeof(listfiles) == "function"
    end

    local function hasReplaySamples(data)
        return type(data) == "table" and type(data.finish) == "table"
            and type(data.samples) == "table" and #data.samples >= 2
    end

    local function registerRecording(label, data)
        if not (type(data) == "table" and type(data.finish) == "table") then
            return false
        end

        local finalLabel = tostring(label)
        if recordings[finalLabel] then
            return false
        end

        recordings[finalLabel] = data
        table.insert(recordingOrder, finalLabel)
        return true
    end

    local function replaceBaseRecording(data)
        if not hasReplaySamples(data) then
            return false
        end

        data.name = "Basisaufnahme"
        recordings["Basisaufnahme"] = data
        return true
    end

    local function loadRecordingFiles()
        if not canFiles() then
            return
        end

        -- Die vorhandene pre-made Aufnahme hat Vorrang und ist IMMER die Basisaufnahme.
        -- Damit sind "Basisaufnahme" und "Neue Aufnahme" nicht mehr vertauscht.
        pcall(function()
            if isfile(REC_FILE) then
                local data = HttpService:JSONDecode(readfile(REC_FILE))

                if hasReplaySamples(data) then
                    replaceBaseRecording(data)
                elseif type(data) == "table" then
                    registerRecording("Neue Aufnahme", data)
                end
            end
        end)

        -- Weitere Recorder-Dateien bleiben separat auswählbar.
        if canListFiles() then
            pcall(function()
                for _, path in ipairs(listfiles(REC_FOLDER)) do
                    if type(path) == "string" and string.lower(path):sub(-5) == ".json" then
                        local ok, data = pcall(function()
                            return HttpService:JSONDecode(readfile(path))
                        end)

                        if ok and hasReplaySamples(data) then
                            local filename = path:match("([^/\\]+)$") or path
                            local label = filename:gsub("%.json$", "")
                            local finalLabel = "Neue Aufnahme: " .. label

                            if label ~= "99nights_stronghold_recording" then
                                registerRecording(finalLabel, data)
                            end
                        end
                    end
                end
            end)
        end
    end

    loadRecordingFiles()

    local function refreshRecordingDropdown()
        local values = {}

        for _, name in ipairs(recordingOrder) do
            table.insert(values, name)
        end

        pcall(function()
            ctx.Options.StrongholdRecording:SetValues(values)
            ctx.Options.StrongholdRecording:SetValue(selectedRecording)
        end)
    end

    local points = {} -- points.start / points.finish = { pivot = {12 Zahlen}, door = {12 Zahlen} }

    local function savePoints()
        if not canFiles() then
            return
        end

        pcall(function()
            writefile(POINTS_FILE, HttpService:JSONEncode(points))
        end)
    end

    pcall(function()
        if canFiles() and isfile(POINTS_FILE) then
            local data = HttpService:JSONDecode(readfile(POINTS_FILE))

            if type(data) == "table" then
                points = data
            end
        end
    end)

    local function getRefCFrame(stronghold, key)
        if key == "door" then
            local door = resolvePath(stronghold, DOORS[1].Path)
            return door and getCFrame(door) or nil
        end

        return getCFrame(stronghold)
    end

    -- Weltposition -> { pivot = {...}, door = {...} } (lokal zum jeweiligen Bezugspunkt)
    local function localComps(stronghold, worldCF)
        local entry = {}

        for _, key in pairs(REF_KEYS) do
            local ref = getRefCFrame(stronghold, key)

            if ref then
                entry[key] = { ref:ToObjectSpace(worldCF):GetComponents() }
            end
        end

        return entry
    end

    -- Gespeicherter Punkt -> Weltposition.
    -- kind kann aus den normalen Recorder-Punkten oder aus einer ausgewählten
    -- Aufnahme kommen. Dadurch bleiben Start und Finish strikt getrennt.
    local function worldFromPoint(stronghold, kind, recording)
        local key = REF_KEYS[ctx.Options.StrongholdRef.Value] or "pivot"
        local source = recording or points
        local point = source and source[kind]
        local list = point and point[key]

        if not list or #list < 12 then
            return nil
        end

        local ref = getRefCFrame(stronghold, key)

        if not ref then
            return nil
        end

        return ref * CFrame.new(table.unpack(list))
    end

    local function teleportToPoint(kind, label)
        local stronghold = getStronghold()

        if not stronghold then
            notify("Stronghold nicht gefunden")
            return
        end

        local cf = worldFromPoint(stronghold, kind)

        if not cf then
            notify(label .. " nicht gespeichert (oder Bezugspunkt fehlt)")
            return
        end

        if not moveTo(cf) then
            notify("Kein Character")
        end
    end

    local rec = {
        on = false,
        samples = {},
        events = {},
        conns = {},
        t0 = 0,
        last = 0,
        interval = 0.1,
        lastRow = nil,
        stronghold = nil,
        refKey = "pivot",
        remotes = false,
        startLocal = nil,
        finishLocal = nil,
    }

    local function addEvent(kind, data)
        if not rec.on or #rec.events >= 400 then
            return
        end

        local entry = { t = r2(os.clock() - rec.t0), k = kind }

        for key, value in pairs(data or {}) do
            entry[key] = value
        end

        local _, hrp = getRoot()

        if hrp and rec.stronghold then
            local ref = getRefCFrame(rec.stronghold, rec.refKey)

            if ref then
                local p = ref:PointToObjectSpace(hrp.Position)
                entry.p = { r2(p.X), r2(p.Y), r2(p.Z) }
            end
        end

        table.insert(rec.events, entry)
    end

    local function serialize(v)
        local t = typeof(v)

        if t == "Instance" then
            return v:GetFullName()
        elseif t == "number" or t == "boolean" then
            return v
        elseif t == "string" then
            return string.sub(v, 1, 80)
        end

        return string.sub(tostring(v), 1, 80)
    end

    local function logRemote(remote, method, args)
        if not rec.on or not rec.remotes then
            return
        end

        local list = {}

        for i = 1, math.min(args.n, 6) do
            list[i] = serialize(args[i])
        end

        addEvent("remote", { n = remote.Name, m = method, a = list })
    end

    local hookInstalled = false

    local function installRemoteHook()
        if hookInstalled then
            return true
        end

        if not (hookmetamethod and getnamecallmethod and newcclosure) then
            return false
        end

        local ok = pcall(function()
            local old
            old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
                local method = getnamecallmethod()

                if rec.on and rec.remotes and (method == "FireServer" or method == "InvokeServer") then
                    if typeof(self) == "Instance" and not (checkcaller and checkcaller()) then
                        -- erst später loggen: weitere Methodenaufrufe hier würden den Namecall-Zustand stören
                        task.defer(logRemote, self, method, table.pack(...))
                    end
                end

                return old(self, ...)
            end))
        end)

        hookInstalled = ok
        return ok
    end

    local recLabel

    local function sample(now, force)
        local char, hrp = getRoot()

        if not (char and hrp and rec.stronghold) then
            return
        end

        local ref = getRefCFrame(rec.stronghold, rec.refKey)

        if not ref then
            return
        end

        local l = ref:ToObjectSpace(hrp.CFrame)
        local p = l.Position
        local _, ry = l:ToEulerAnglesYXZ()
        local yaw = math.floor(math.deg(ry) + 0.5)

        local hum = char:FindFirstChildOfClass("Humanoid")
        local state = hum and hum:GetState().Name or "?"
        local t = r2(now - rec.t0)
        local last = rec.lastRow

        if last and not force then
            local dx, dy, dz = p.X - last[2], p.Y - last[3], p.Z - last[4]
            local moved = math.sqrt(dx * dx + dy * dy + dz * dz) > 0.4
            local turned = math.abs(yaw - last[5]) > 5

            if not moved and not turned and state == last[6] and t - last[1] < 0.5 then
                return
            end
        end

        if #rec.samples >= 6000 then
            return
        end

        local row = { t, r2(p.X), r2(p.Y), r2(p.Z), yaw, state }
        table.insert(rec.samples, row)
        rec.lastRow = row
    end

    local function disconnectAll()
        for _, c in ipairs(rec.conns) do
            pcall(function()
                c:Disconnect()
            end)
        end

        rec.conns = {}
    end

    local function stopRecording()
        if not rec.on then
            notify("Keine Aufnahme aktiv")
            return
        end

        local _, hrp = getRoot()

        if hrp then
            pcall(sample, os.clock(), true)
            rec.finishLocal = localComps(rec.stronghold, hrp.CFrame)
            points.finish = rec.finishLocal
            savePoints()
        end

        addEvent("stop")
        rec.on = false
        disconnectAll()

        local dur = rec.lastRow and rec.lastRow[1] or 0
        setLabel(recLabel, "rec", "Aufnahme: fertig | " .. #rec.samples .. " Samples | " .. dur .. "s")
        notify("Aufnahme gestoppt (" .. #rec.samples .. " Samples, Endpunkt gespeichert)")
    end

    local function startRecording()
        if rec.on then
            notify("Aufnahme läuft bereits")
            return
        end

        local stronghold = getStronghold()

        if not stronghold then
            notify("Stronghold nicht gefunden")
            return
        end

        local _, hrp = getRoot()

        if not hrp then
            notify("Kein Character")
            return
        end

        -- Startpunkt: gespeicherte Position anfahren (oder aktuelle als Startpunkt speichern)
        if points.start and ctx.Toggles.StrongholdRecTeleportStart.Value then
            local cf = worldFromPoint(stronghold, "start")

            if cf then
                moveTo(cf)
                task.wait(0.6)
            end
        elseif not points.start then
            points.start = localComps(stronghold, hrp.CFrame)
            savePoints()
        end

        local _, hrp2 = getRoot()

        if not hrp2 then
            notify("Kein Character")
            return
        end

        rec.samples = {}
        rec.events = {}
        rec.stronghold = stronghold
        rec.refKey = REF_KEYS[ctx.Options.StrongholdRef.Value] or "pivot"
        rec.interval = ctx.Options.StrongholdRecInterval.Value
        rec.remotes = ctx.Toggles.StrongholdRecRemotes.Value
        rec.lastRow = nil
        rec.last = 0
        rec.finishLocal = nil
        rec.startLocal = localComps(stronghold, hrp2.CFrame)
        rec.t0 = os.clock()

        if rec.remotes and not installRemoteHook() then
            rec.remotes = false
            notify("Remote-Mitschnitt nicht möglich (Executor), Aufnahme läuft ohne")
        end

        rec.on = true

        local char = player.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")

        if hum then
            table.insert(rec.conns, hum.StateChanged:Connect(function(_, new)
                if new == Enum.HumanoidStateType.Jumping then
                    addEvent("jump")
                end
            end))
        end

        table.insert(rec.conns, ProximityPromptService.PromptTriggered:Connect(function(prompt)
            addEvent("prompt", { n = prompt.Parent and prompt.Parent.Name or "?", a = prompt.ActionText, path = prompt:GetFullName() })
        end))

        table.insert(rec.conns, UserInputService.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.Keyboard then
                addEvent("key", { n = input.KeyCode.Name, d = 1 })
            end
        end))

        table.insert(rec.conns, UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.Keyboard then
                addEvent("key", { n = input.KeyCode.Name, d = 0 })
            end
        end))

        table.insert(rec.conns, RunService.Heartbeat:Connect(function()
            if Library.Unloaded then
                stopRecording()
                return
            end

            local now = os.clock()

            if now - rec.last >= rec.interval then
                rec.last = now
                pcall(sample, now, false)

                setLabel(recLabel, "rec", "Aufnahme: läuft " .. math.floor(now - rec.t0) .. "s | " .. #rec.samples .. " Samples")
            end
        end))

        addEvent("start")
        pcall(sample, os.clock(), true)
        notify("Aufnahme gestartet")
    end

    local function buildExport()
        if #rec.samples == 0 or not rec.stronghold then
            return nil
        end

        local stronghold = rec.stronghold

        local function roundEntry(entry)
            local out = {}

            for key, list in pairs(entry or {}) do
                local r = {}

                for i, v in ipairs(list) do
                    r[i] = r3(v)
                end

                out[key] = r
            end

            return out
        end

        local info = { name = stronghold:GetFullName() }
        local pivot = getCFrame(stronghold)

        if pivot then
            local _, ry = pivot:ToEulerAnglesYXZ()
            info.pivotYawDeg = math.floor(math.deg(ry) + 0.5)
            info.pivotPos = { r2(pivot.X), r2(pivot.Y), r2(pivot.Z) }

            local bcf, bsize = getStrongholdBox(stronghold)

            if bcf then
                local lc = pivot:ToObjectSpace(bcf).Position
                info.boxCenterLocal = { r2(lc.X), r2(lc.Y), r2(lc.Z) }
                info.boxSize = { r2(bsize.X), r2(bsize.Y), r2(bsize.Z) }
            end
        end

        return {
            v = 4,
            placeId = game.PlaceId,
            ref = rec.refKey,
            dur = rec.lastRow and rec.lastRow[1] or 0,
            stronghold = info,
            start = roundEntry(rec.startLocal),
            finish = roundEntry(rec.finishLocal),
            events = rec.events,
            samplesFormat = "t,x,y,z,yawDeg,state (lokal zum Bezugspunkt ref)",
            samples = rec.samples,
            recorder = "StrongholdMovementRecorder",
            replay = {
                startIsEntryPoint = true,
                endIsTargetPoint = true,
                toolsAreNotReplayed = true,
            },
        }
    end

    local function exportRecording()
        local data = buildExport()

        if not data then
            notify("Keine Aufnahme vorhanden")
            return
        end

        local ok, json = pcall(function()
            return HttpService:JSONEncode(data)
        end)

        if not ok then
            notify("Export fehlgeschlagen: " .. tostring(json))
            return
        end

        local copied = false
        local setclip = setclipboard or toclipboard

        if setclip then
            copied = pcall(setclip, json)
        end

        local saved = false

        if canFiles() then
            saved = pcall(writefile, REC_FILE, json)
        end

        if not copied then
            print("[99N][Stronghold Recorder] JSON (" .. #json .. " Zeichen):")
            print(json)
        end

        notify("Export: " .. #json .. " Zeichen" .. (copied and " | kopiert" or " | in Konsole") .. (saved and " | Datei gespeichert" or ""))
    end

    --------------------------------------------------------------------------
    -- Recorder UI
    --------------------------------------------------------------------------

    local RBox = ctx.Tabs.Main:AddRightGroupbox("Stronghold Recorder")

    recLabel = RBox:AddLabel("Aufnahme: --")

    RBox:AddDropdown("StrongholdRef", {
        Text = "Bezugspunkt",
        Values = { "Stronghold Pivot", "Entry Door" },
        Default = 1,
        Multi = false,
        Tooltip = "Relativ zu diesem Punkt werden Positionen gespeichert und wieder angefahren",
    })

    RBox:AddButton({
        Text = "Aufnahmen neu laden",
        Func = function()
            loadRecordingFiles()
            refreshRecordingDropdown()
            notify("Aufnahmen neu geladen: " .. #recordingOrder)
        end,
    })

    RBox:AddToggle("StrongholdRecTeleportStart", {
        Text = "Aufnahme beginnt am Startpunkt",
        Default = true,
        Tooltip = "Teleportiert vor der Aufnahme zum gespeicherten Startpunkt",
    })

    RBox:AddToggle("StrongholdRecRemotes", {
        Text = "Remotes mitschneiden",
        Default = false,
        Tooltip = "Loggt FireServer/InvokeServer während der Aufnahme (braucht hookmetamethod)",
    })

    RBox:AddSlider("StrongholdRecInterval", {
        Text = "Aufnahme-Intervall",
        Default = 0.1,
        Min = 0.05,
        Max = 0.5,
        Rounding = 2,
        Suffix = " s",
    })

    RBox:AddButton({
        Text = "Teleport zur Mitte (Test)",
        Func = function()
            local stronghold = getStronghold()
            local center = stronghold and getCenter(stronghold)

            if not center then
                notify("Stronghold nicht gefunden")
                return
            end

            moveTo(CFrame.new(center + Vector3.new(0, ctx.Options.StrongholdHeight.Value, 0)))
        end,
    })

    RBox:AddButton({
        Text = "Startpunkt speichern (jetzt)",
        Func = function()
            local stronghold = getStronghold()
            local _, hrp = getRoot()

            if not (stronghold and hrp) then
                notify("Stronghold oder Character fehlt")
                return
            end

            points.start = localComps(stronghold, hrp.CFrame)
            savePoints()
            notify("Startpunkt gespeichert")
        end,
    })

    RBox:AddButton({
        Text = "Teleport Now: gespeicherter Startpunkt",
        Func = function()
            teleportToPoint("start", "Startpunkt")
        end,
    })

    RBox:AddButton({
        Text = "Teleport zum Endpunkt",
        Func = function()
            teleportToPoint("finish", "Endpunkt")
        end,
    })

    RBox:AddButton({ Text = "Aufnahme starten", Func = startRecording })

    RBox:AddButton({
        Text = "Marker setzen",
        Func = function()
            if rec.on then
                addEvent("marker", { i = #rec.events })
                notify("Marker gesetzt")
            else
                notify("Keine Aufnahme aktiv")
            end
        end,
    })

    RBox:AddButton({ Text = "Aufnahme stoppen", Func = stopRecording })
    RBox:AddButton({ Text = "Export (Zwischenablage)", Func = exportRecording })

    -- Basisaufnahme steht immer an erster Stelle.
    refreshRecordingDropdown()

    --------------------------------------------------------------------------
    -- Sequenz
    --------------------------------------------------------------------------

    local busy = false
    local lastHandled = nil
    local diamondsCollected = false -- true, sobald in dieser Session wirklich Diamonds genommen wurden

    local function waitForCultists(stronghold, label, alive)
        while true do
            if not alive() then
                error("Abgebrochen", 0)
            end

            local cultists = getCultistsInArea(stronghold)

            if #cultists == 0 then
                setStatus(label .. ": bereit", "Keine Cultists mehr im Stronghold-Bereich")
                break
            end

            setStatus(label .. ": warte auf Cultists", #cultists .. " Cultist(s) erkannt")
            task.wait(0.25)
        end

        local untilTime = os.clock() + CULTIST_BUFFER
        while os.clock() < untilTime do
            if not alive() then
                error("Abgebrochen", 0)
            end
            setStatus(label .. ": " .. CULTIST_BUFFER .. "s Sicherheitswartezeit", math.ceil(untilTime - os.clock()) .. "s")
            task.wait(0.25)
        end
    end

    -- Spielt die Samples der ausgewählten Aufnahme zeitgesteuert ab.
    -- Startpunkt und Endpunkt bleiben getrennt: Die Aufnahme beginnt am gespeicherten
    -- Startpunkt und endet am gespeicherten Zielpunkt. Tools/Equip-Events werden NICHT abgespielt.
    local function replayRecording(stronghold, recording, doors, alive, waitForCultists)
        local samples = recording and recording.samples

        if type(samples) ~= "table" or #samples < 2 then
            error("Aufnahme enthält keine ausreichenden Bewegungs-Samples", 0)
        end

        local refKey = recording.ref or "pivot"
        local ref = getRefCFrame(stronghold, refKey)

        if not ref then
            error("Bezugspunkt der Aufnahme fehlt: " .. tostring(refKey), 0)
        end

        local opened = {}
        local doorTriggerDistance = 12
        local previousT = tonumber(samples[1][1]) or 0

        local function sampleCFrame(row)
            local x = tonumber(row[2]) or 0
            local y = tonumber(row[3]) or 0
            local z = tonumber(row[4]) or 0
            local yaw = tonumber(row[5]) or 0

            return ref * CFrame.new(x, y, z) * CFrame.Angles(0, math.rad(yaw), 0)
        end

        local function checkDoorsAtPosition(cf)
            for index, info in ipairs(DOORS) do
                if info.Gate and not opened[index] and doors[index] then
                    local doorCF = getCFrame(doors[index])

                    if doorCF and (cf.Position - doorCF.Position).Magnitude <= doorTriggerDistance then
                        if not alive() then
                            error("Abgebrochen", 0)
                        end

                        setStatus(info.Name .. " erreicht", "Cultists im Stronghold-Bereich werden geprüft")
                        waitForCultists(stronghold, info.Name)

                        setStatus(info.Name .. " öffnen", "Cultist-Bedingung erfüllt")
                        fire("ToggleDoor", "FireAllClients", doors[index], true)
                        opened[index] = true

                        Log("Auto Stronghold: während Aufnahme geöffnet =", doors[index]:GetFullName())
                        task.wait(0.15)
                    end
                end
            end
        end

        setStatus("Aufnahme wird abgespielt", "0% | " .. #samples .. " Samples")

        for i, row in ipairs(samples) do
            if not alive() then
                error("Abgebrochen", 0)
            end

            local t = tonumber(row[1]) or previousT
            local delay = math.max(0, t - previousT)

            if delay > 0 then
                local untilTime = os.clock() + delay

                while os.clock() < untilTime do
                    if not alive() then
                        error("Abgebrochen", 0)
                    end

                    task.wait(math.min(0.03, untilTime - os.clock()))
                end
            end

            local cf = sampleCFrame(row)

            if not moveTo(cf) then
                error("Kein Character während der Aufnahme", 0)
            end

            checkDoorsAtPosition(cf)

            previousT = t

            if i % 5 == 0 or i == #samples then
                local progress = math.floor((i / #samples) * 100)
                local state = tostring(row[6] or "Running")
                setStatus("Aufnahme wird abgespielt", progress .. "% | " .. formatTime(t) .. " | " .. state)
                setDetail("Sample " .. i .. "/" .. #samples)
            end
        end

        -- Falls ein Sample die Türtrigger-Distanz knapp verfehlt hat, prüfen wir am Ende
        -- nicht erneut: Die Route soll exakt bis zum aufgezeichneten Endpunkt laufen.
        setStatus("Aufnahme beendet", "Endpunkt erreicht")
    end

    local function runSequence(openTime, force)
        if busy then
            return
        end

        busy = true
        lastHandled = openTime

        local savedCFrame = nil
        local moved = false

        local function alive()
            if Library.Unloaded then
                return false
            end

            if force then
                return true
            end

            local toggle = ctx.Toggles.AutoStronghold
            return toggle ~= nil and toggle.Value
        end

        local function pause(seconds, label)
            local untilTime = os.clock() + seconds

            while os.clock() < untilTime do
                if not alive() then
                    error("Abgebrochen", 0)
                end

                setStatus(label .. " " .. math.ceil(untilTime - os.clock()) .. "s")
                task.wait(0.25)
            end
        end

        local ok, err = pcall(function()
            local stronghold = getStronghold()

            if not stronghold then
                error("Stronghold nicht gefunden", 0)
            end

            local strongholdPos = getPosition(stronghold)

            if not strongholdPos then
                error("Stronghold hat keine Position", 0)
            end

            local doors = {}
            local anyDoor = false

            for index, info in ipairs(DOORS) do
                local door = resolvePath(stronghold, info.Path)
                doors[index] = door

                if door then
                    anyDoor = true
                else
                    warn("[99 Nights Hub] Auto Stronghold: Tür nicht gefunden: " .. info.Path)
                end
            end

            if not anyDoor then
                error("Keine Tür gefunden", 0)
            end

            local _, hrp = getRoot()

            if not hrp then
                error("Kein Character", 0)
            end

            savedCFrame = hrp.CFrame
            Log("Auto Stronghold: Position gespeichert", savedCFrame.Position)

            -- 1) Stronghold TP
            setStatus("1/11 | Teleport zum Stronghold", "Streaming-/Ladeposition")
            local height = ctx.Options.StrongholdHeight.Value

            if not moveTo(CFrame.new(strongholdPos + Vector3.new(0, height, 0))) then
                error("Kein Character", 0)
            end

            moved = true
            pause(STREAM_WAIT, "Stronghold laden")

            local recordingName = ctx.Options.StrongholdRecording.Value or "Basisaufnahme"
            local recording = recordings[recordingName] or BUILTIN_RECORDING
            selectedRecording = recordingName

            if not recording then
                error("Keine Stronghold-Aufnahme verfügbar", 0)
            end

            setStatus("Aufnahme gewählt", recordingName)

            local startCF = worldFromPoint(stronghold, "start", recording)

            if not startCF then
                error("Aufnahme '" .. tostring(recordingName) .. "' hat keinen gültigen Startpunkt", 0)
            end

            -- 2) Entry Door
            local entryDoor = doors[1]

            if entryDoor then
                setStatus("2/11 | Entry Door öffnen", "Direkt nach dem Stronghold-TP")
                fire("ToggleDoor", "FireAllClients", entryDoor, true)
                Log("Auto Stronghold: Entry Door geöffnet")
            else
                error("Entry Door nicht gefunden", 0)
            end

            -- 3) Aufnahme abspielen.
            -- Die Aufnahme startet am Startpunkt der Route. Die Locked Doors werden
            -- während der Wiedergabe automatisch an ihrer aufgezeichneten Position
            -- behandelt. Damit liegen die Schritte 5-8 innerhalb des Replay-Ablaufs.
            setStatus("3/11 | Zum Aufnahme-Startpunkt", "Ebene 1 | " .. recordingName)

            if not moveTo(startCF) then
                error("Kein Character", 0)
            end

            setStatus("4/11 | Aufnahme vorbereiten", "Startpunkt erreicht")
            task.wait(0.15)

            setStatus("5-8/11 | Aufnahme abspielen", "Locked Doors werden während der Route behandelt")
            replayRecording(stronghold, recording, doors, alive, function(sh, label) return waitForCultists(sh, label, alive) end)

            -- 9) Teleport zur Chest
            setStatus("9/11 | Chest suchen", "Keine feste Such-Zeitbegrenzung")

            local chest

            repeat
                local items = workspace:FindFirstChild("Items")
                chest = items and items:FindFirstChild(CHEST_NAME)

                if not chest then
                    setDetail("Warte auf " .. CHEST_NAME)
                    task.wait(0.25)
                end
            until chest or not alive()

            if not alive() then
                error("Abgebrochen", 0)
            end

            if not chest then
                error("Chest nicht gefunden", 0)
            end

            local chestPos = getPosition(chest)

            if not chestPos then
                error("Chest hat keine Position", 0)
            end

            local offset = ctx.Options.StrongholdChestOffset.Value

            setStatus("9/11 | Teleport zur Diamond Chest")

            if not moveTo(CFrame.new(chestPos + Vector3.new(0, offset, 0))) then
                error("Kein Character", 0)
            end

            local openChest = ctx.Toggles.StrongholdOpenChest

            if openChest and openChest.Value then
                fire("RequestOpenItemChest", chest)
            end

            -- 10) Diamonds
            setStatus("10/11 | Diamonds einsammeln", "Warte auf Diamonds in der Chest")

            local count = ctx.Options.StrongholdDiamonds.Value
            local DIAMOND_IDLE = 4 -- Sekunden ohne neues Diamond, dann gilt "mehr kommen nicht"

            -- Wartet, bis `count` Diamonds da sind ODER sich die Anzahl DIAMOND_IDLE Sekunden
            -- nicht mehr erhöht hat. (Eine feste Endlos-Suche hing, sobald weniger Diamonds
            -- da waren als der Slider verlangt, z. B. in der Chest oder ab dem 2. Durchlauf.)
            local function waitForDiamonds()
                local list = {}
                local best = 0
                local lastChange = os.clock()

                while true do
                    if not alive() then
                        error("Abgebrochen", 0)
                    end

                    list = findDiamonds(chest, chestPos)
                    setDetail(#list .. " / " .. count .. " Diamonds verfügbar")

                    if #list >= count then
                        break
                    end

                    if #list > best then
                        best = #list
                        lastChange = os.clock()
                    end

                    if os.clock() - lastChange >= DIAMOND_IDLE then
                        break
                    end

                    task.wait(0.25)
                end

                return list
            end

            local diamonds = waitForDiamonds()

            if #diamonds == 0 and not (openChest and openChest.Value) then
                Log("Auto Stronghold: keine Diamonds gefunden -> öffne Chest als Fallback")
                setStatus("10/11 | Chest öffnen (Fallback)")
                fire("RequestOpenItemChest", chest)
                diamonds = waitForDiamonds()
            end

            if #diamonds == 0 then
                if diamondsCollected then
                    Log("Auto Stronghold: keine Diamonds mehr (bereits eingesammelt)")
                    return "NO_DIAMONDS"
                end

                error("Keine Diamonds gefunden (Chest/Items nicht geladen?)", 0)
            end

            Log("Auto Stronghold: Diamonds gefunden =", #diamonds)

            -- Erfolg = Diamond-Zähler des Spielers (Attribut "Diamonds", wie im DiamondsClient)
            -- ist gestiegen ODER das Diamond-Instance ist weg (Parent = nil).
            local function isGone(diamond, before)
                local now = player:GetAttribute("Diamonds")

                if typeof(before) == "number" and typeof(now) == "number" and now > before then
                    return true
                end

                return diamond.Parent == nil
            end

            local function waitGone(diamond, before, seconds)
                local untilTime = os.clock() + seconds

                repeat
                    if isGone(diamond, before) then
                        return true
                    end

                    task.wait(0.05)
                until os.clock() >= untilTime

                return isGone(diamond, before)
            end

            local function startDrag(diamond)
                if StartDrag then
                    if U and U.Call then U.Call(StartDrag, diamond) else pcall(StartDrag.FireServer, StartDrag, diamond) end
                else
                    pcall(fire, "RequestStartDraggingItem", diamond)
                end
            end

            local function stopDrag(diamond)
                if StopDrag then
                    if U and U.Call then U.Call(StopDrag, diamond) else pcall(StopDrag.FireServer, StopDrag, diamond) end
                else
                    pcall(fire, "StopDraggingItem", diamond)
                end
            end

            -- Remote fehlt komplett -> echter Fehler (nicht "Diamond nicht annehmbar")
            local function takeRemote(diamond)
                local ok, err = pcall(fire, "RequestTakeDiamonds", diamond)

                if not ok then
                    error(err, 0)
                end
            end

            local function takeDiamond(diamond)
                local before = player:GetAttribute("Diamonds")

                -- zu weit weg? dann direkt neben das Diamond
                local pos = getPosition(diamond)
                local _, hrp = getRoot()

                if pos and hrp and (hrp.Position - pos).Magnitude > 12 then
                    moveTo(CFrame.new(pos + Vector3.new(0, offset, 0)))
                    task.wait(0.15)
                end

                -- Versuch 1: Drag + Take (wie im Spiel)
                startDrag(diamond)
                task.wait(0.05)
                takeRemote(diamond)

                local gone = waitGone(diamond, before, 0.8)
                stopDrag(diamond)

                if gone then
                    return true
                end

                -- Versuch 2: Take ohne Drag
                takeRemote(diamond)

                if waitGone(diamond, before, 0.8) then
                    return true
                end

                -- Versuch 3: Drag etwas länger halten
                startDrag(diamond)
                task.wait(0.3)
                takeRemote(diamond)

                gone = waitGone(diamond, before, 1.0)
                stopDrag(diamond)

                return gone
            end

            local function nextDiamond(skipped)
                for _, d in ipairs(findDiamonds(chest, chestPos)) do
                    if d.Parent and not skipped[d] then
                        return d
                    end
                end

                return nil
            end

            local taken = 0
            local skipped = {}
            local idleSince = nil

            while taken < count do
                if not alive() then
                    error("Abgebrochen", 0)
                end

                local diamond = nextDiamond(skipped)

                if not diamond then
                    -- evtl. droppen noch weitere: kurz warten, dann ist Schluss
                    idleSince = idleSince or os.clock()

                    if os.clock() - idleSince >= 2 then
                        break
                    end

                    setDetail("Warte auf weitere Diamonds ... (" .. taken .. "/" .. count .. ")")
                    task.wait(0.15)
                else
                    idleSince = nil
                    setDetail("Diamond " .. (taken + 1) .. "/" .. count .. " | Drag + Take")

                    if takeDiamond(diamond) then
                        taken = taken + 1
                        diamondsCollected = true
                        Log("Auto Stronghold: Diamond eingesammelt", taken, "/", count)
                    else
                        skipped[diamond] = true
                        Log("Auto Stronghold: Diamond nicht annehmbar, überspringe", diamond:GetFullName())
                    end

                    task.wait(0.1)
                end
            end

            Log("Auto Stronghold: Diamonds eingesammelt =", taken)

            if taken == 0 then
                error("Diamonds gefunden, aber RequestTakeDiamonds wurde nicht akzeptiert", 0)
            end

            -- 11) Zurück zur gemerkten Position
            setStatus("11/11 | Zurück teleportieren", "Ursprüngliche Spielerposition")
        end)

        if moved and savedCFrame then
            setStatus("11/11 | Zurück teleportieren", "Zur vorher gespeicherten Spielerposition")
            pcall(moveTo, savedCFrame)
        end

        busy = false

        if ok then
            if err == "NO_DIAMONDS" then
                setStatus("Fertig (Diamonds schon eingesammelt)")
                Log("Auto Stronghold: fertig, keine Diamonds mehr")
                notify("Stronghold: Diamonds waren bereits eingesammelt")
            else
                setStatus("Fertig")
                Log("Auto Stronghold: fertig")
                notify("Stronghold abgeschlossen")
            end
        else
            setStatus("Fehler: " .. tostring(err))
            warn("[99 Nights Hub] Auto Stronghold: " .. tostring(err))
            notify("Stronghold: " .. tostring(err))
        end
    end

    Box:AddButton("Auto Stronghold erzwingen", function()
        if busy then
            notify("Auto Stronghold läuft bereits")
            return
        end

        setStatus("Erzwungener Start", "OpenTime wird ignoriert; komplette Sequenz wird abgespielt")
        task.spawn(runSequence, getOpenTime() or 0, true)
    end)

    --------------------------------------------------------------------------
    -- Timer / Trigger
    --------------------------------------------------------------------------

    task.spawn(function()
        while not Library.Unloaded do
            pcall(function()
                local openTime = getOpenTime()

                if not openTime then
                    setLabel(timeLabel, "time", "Öffnet in: --")
                    return
                end

                local remaining = openTime - workspace:GetServerTimeNow()

                if remaining > 0 then
                    setLabel(timeLabel, "time", "Öffnet in: " .. formatTime(remaining))
                else
                    setLabel(timeLabel, "time", "Öffnet in: OPEN")
                end

                local toggle = ctx.Toggles.AutoStronghold

                if toggle
                    and toggle.Value
                    and not busy
                    and remaining <= 0
                    and openTime ~= lastHandled
                then
                    task.spawn(runSequence, openTime, false)
                end
            end)

            task.wait(0.25)
        end
    end)
end
