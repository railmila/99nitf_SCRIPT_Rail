-- 99 Nights Hub | Modul: Auto Cook v9 (Luau, Obsidian UI)
-- v9: Berry, Strawberry und Chilli sind anfangs nicht ausgewählt, Abhol-Wartezeit und Pause stehen auf dem Minimum.
-- v8: Positionen aller Stationen speichern und sperren. Ist die Sperre an, geht das Essen immer an die gespeicherten
--     Stellen, egal ob eine Station inzwischen woanders steht oder nicht geladen ist. Gilt für den aktuellen Server
--     und übersteht dort Modul-Reload und Neustart des Hubs (Datei 99NightsHub/cook-positions.json).
-- v7.1: alle Wartezeiten pro Stationsart (Chefs Station / Crock Pot) einstellbar: Kochzeit, Abhol-Wartezeit,
--       Pause nach 3 nicht angenommenen Füllungen (das war das "kocht 30s"). Status-Text unterscheidet die Fälle.
-- Braucht das Core-Modul. Zusammenspiel mit "Silent Auto-Collect" (Stew / Suppe / Steak).
-- v7: robuster.
--   * Pro Station ein eigener Zustand: bereit / kocht / Mahlzeit wartet auf Abholung.
--   * Fertig-Erkennung: taucht eine Mahlzeit (Stew, Pumpkin Soup, Steak Dinner) an einer Station auf,
--     gilt sie als fertig. Gefüllt wird danach erst, wenn die Mahlzeit weg ist (Auto-Collect oder von Hand).
--     Schutz gegen Dauer-Blockade: nach der eingestellten Abhol-Wartezeit wird trotzdem gefüllt.
--   * Fallback: wird nie eine Mahlzeit erkannt, laufen die Timer allein (Chefs Station 6 s, Crock Pot 12 s).
--   * Füllung wird geprüft: bleiben alle 3 Zutaten liegen, wird nach 5 s erneut versucht (nach 3 Fehlschlägen: eingestellte Pause).
--     Das greift erst, nachdem einmal eine Annahme erkannt wurde (selbstkalibrierend).
--   * Stationen werden neu gesucht, sobald in Workspace.Structures etwas dazukommt oder wegfällt.
--   * Teleport über den Core-Helfer U.TeleportItem, die 3 Zutaten landen leicht versetzt über der Station.
-- v6: Timer pro Station, 3 Zutaten pro Füllung. v5: Multi-Dropdown. v4: Core-Index, Pumpkin -> Biofuel.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Workspace = game:GetService("Workspace")
    local U = ctx.Util
    if not (U and U.Collect and U.TeleportItem and U.Index and U.Meals) then
        Library:Notify("Auto Cook: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local INGREDIENTS = 3       -- Zutaten pro Füllung
    local RESEND_AFTER = 30     -- s, bis ein bereits geschicktes Item wieder verwendet werden darf
    local POLL = 0.25           -- s, Prüftakt der Schleife
    local MEAL_RADIUS = 12      -- studs, so nah an einer Station gilt eine Mahlzeit als "von dieser Station"
    local VERIFY_AFTER = 1.5    -- s nach der Füllung: wurden die Zutaten angenommen?
    local RETRY_AFTER_FAIL = 5  -- s bis zum nächsten Versuch nach einer nicht angenommenen Füllung

    local function give(conn)
        if conn and Library.GiveSignal then Library:GiveSignal(conn) end
    end

    -- Dropdown-Label -> Item-Namen im Workspace.Items (Chilli: beide Schreibweisen, Name nicht verifiziert)
    local FOODS = {
        { "Morsel", { "Morsel" } },
        { "Steak", { "Steak" } },
        { "Cooked Morsel", { "Cooked Morsel" } },
        { "Cooked Steak", { "Cooked Steak" } },
        { "Carrot", { "Carrot" } },
        { "Corn", { "Corn" } },
        { "Apple", { "Apple" } },
        { "Berry", { "Berry" } },
        { "Strawberry", { "Strawberry" } },
        { "Chilli", { "Chilli", "Chili" } },
    }
    local OFF_BY_DEFAULT = { ["Berry"] = true, ["Strawberry"] = true, ["Chilli"] = true }
    local FoodLabels = {}
    for i, f in ipairs(FOODS) do FoodLabels[i] = f[1] end

    local function selectedFoodNames()
        local opt = Options.CookFoods
        local value = opt and opt.Value
        local set = {}
        if type(value) ~= "table" then return set end
        for _, f in ipairs(FOODS) do
            if value[f[1]] == true then
                for _, itemName in ipairs(f[2]) do set[itemName] = true end
            end
        end
        return set
    end

    ------------------------------------------------------------------
    -- Stationen: { inst, kind = "chef" | "pot", pos }
    ------------------------------------------------------------------
    local stations, stationsAt = {}, -math.huge
    local watching = false

    local function watchStructures(structures)
        if watching then return end
        watching = true
        local function invalidate() stationsAt = -math.huge end
        give(structures.ChildAdded:Connect(invalidate))
        give(structures.ChildRemoved:Connect(invalidate))
    end

    local function scanStations()
        local found = {}
        local structures = Workspace:FindFirstChild("Structures")
        if not structures then return found end
        watchStructures(structures)

        for _, child in ipairs(structures:GetChildren()) do
            local name = child.Name
            local kind, targetPos = nil, nil

            if name == "Crock Pot" or name == "CrockPot" then
                kind = "pot"
                local lid = child:FindFirstChild("Lid")
                local mesh = lid and lid:FindFirstChild("Meshes/crockpot_Cylinder.002")
                if mesh and mesh:IsA("BasePart") then targetPos = mesh.Position end
            elseif name == "Chefs Station" or name == "Chef Station" or name == "ChefStation" then
                kind = "chef"
                local lid = child:FindFirstChild("Lid")
                local mesh = lid and lid:FindFirstChild("Meshes/chef station_Cylinder.004")
                if mesh and mesh:IsA("BasePart") then targetPos = mesh.Position end
            elseif name:find("Crock") then
                kind = "pot"
            elseif name:find("Chef") then
                kind = "chef"
            end

            if kind and not targetPos then
                if child:IsA("Model") then
                    targetPos = child:GetPivot().Position
                elseif child:IsA("BasePart") then
                    targetPos = child.Position
                end
            end

            if kind and targetPos then
                table.insert(found, { inst = child, kind = kind, pos = targetPos })
            end
        end
        return found
    end

    -- gespeicherte Stationen: gleiche Form wie oben, inst ist aber nur ein Platzhalter für die Timer
    local LOCK_FILE = "99NightsHub/cook-positions.json"
    local HttpService = game:GetService("HttpService")
    local saved = {}

    local function savedEntry(kind, pos)
        return { inst = { Parent = true }, kind = kind, pos = pos }
    end

    local function lockOn()
        local t = Toggles.CookLockPositions
        return t ~= nil and t.Value == true
    end

    local function writeSaved()
        if type(writefile) ~= "function" then return end
        local list = {}
        for i, st in ipairs(saved) do
            list[i] = { kind = st.kind, x = st.pos.X, y = st.pos.Y, z = st.pos.Z }
        end
        local ok, err = pcall(function()
            writefile(LOCK_FILE, HttpService:JSONEncode({ job = game.JobId, stations = list }))
        end)
        if not ok then U.Log("Cook", "Positionen nicht in Datei gespeichert:", err) end
    end

    -- nur Positionen aus genau diesem Server übernehmen
    pcall(function()
        if type(readfile) ~= "function" or not isfile(LOCK_FILE) then return end
        local data = HttpService:JSONDecode(readfile(LOCK_FILE))
        if data.job ~= game.JobId then return end
        local list = {}
        for _, e in ipairs(data.stations) do
            list[#list + 1] = savedEntry(e.kind, Vector3.new(e.x, e.y, e.z))
        end
        saved = list
    end)

    local function getStations()
        if lockOn() and #saved > 0 then
            stations = saved
            stationsAt = -math.huge -- nach dem Entsperren sofort neu suchen
            return stations
        end
        if os.clock() - stationsAt > 5 then
            stations = scanStations()
            stationsAt = os.clock()
        end
        return stations
    end

    ------------------------------------------------------------------
    -- Zustand pro Station (an die Instanz gebunden, übersteht das Neu-Scannen)
    ------------------------------------------------------------------
    local weak = { __mode = "k" }
    local nextAt = setmetatable({}, weak)      -- Station -> os.clock() der frühesten nächsten Füllung
    local producedAt = setmetatable({}, weak)  -- Station -> os.clock(), seit wann eine fertige Mahlzeit gesehen wurde
    local sentAt = setmetatable({}, weak)      -- Item -> os.clock() der letzten Sendung
    local failStreak = setmetatable({}, weak)  -- Station -> Anzahl nicht angenommener Füllungen in Folge
    local verified = false                     -- wurde schon einmal erkannt, dass Zutaten angenommen werden?

    local function savePositions()
        local found = scanStations()
        if #found == 0 then
            Library:Notify("Auto Cook: keine Kochstation gefunden, nichts gespeichert", 5)
            return
        end
        local list, chef, pot = {}, 0, 0
        for i, st in ipairs(found) do
            local entry = savedEntry(st.kind, st.pos)
            nextAt[entry.inst] = nextAt[st.inst] -- laufende Kochzeit übernehmen
            producedAt[entry.inst] = producedAt[st.inst]
            list[i] = entry
            if st.kind == "chef" then chef += 1 else pot += 1 end
        end
        saved = list
        writeSaved()
        Library:Notify(string.format("Auto Cook: gespeichert: %d Chefs Station(s), %d Crock Pot(s)", chef, pot), 5)
    end

    local function intervalFor(kind) -- Kochzeit
        if kind == "chef" then return Options.CookChefInterval.Value end
        return Options.CookPotInterval.Value
    end

    local function blockFor(kind) -- maximale Wartezeit auf die Abholung einer fertigen Mahlzeit
        if kind == "chef" then return Options.CookChefBlock.Value end
        return Options.CookPotBlock.Value
    end

    local function retryFor(kind) -- Pause nach 3 nicht angenommenen Füllungen in Folge
        if kind == "chef" then return Options.CookChefRetry.Value end
        return Options.CookPotRetry.Value
    end

    -- liegt eine fertige Mahlzeit bei dieser Position?
    local function mealNear(pos)
        for name in pairs(U.Meals) do
            local set = U.Index[name]
            if set then
                for item in pairs(set) do
                    if item.Parent then
                        local cf = U.CFrameOf(item)
                        if cf and (cf.Position - pos).Magnitude <= MEAL_RADIUS then return true end
                    end
                end
            end
        end
        return false
    end

    -- neue Mahlzeit in Workspace.Items -> der nächsten Station als "fertig" zuordnen
    local function onItemAdded(item)
        if not U.Meals[item.Name] then return end
        local function try()
            local cf = U.CFrameOf(item)
            if not cf then return false end
            local best, bestD
            for _, st in ipairs(stations) do
                local d = (st.pos - cf.Position).Magnitude
                if d <= MEAL_RADIUS and (not bestD or d < bestD) then best, bestD = st, d end
            end
            if best then
                producedAt[best.inst] = os.clock()
                U.Log("Cook", best.kind, "fertig:", item.Name)
                return true
            end
            return false
        end
        if not try() and item.Parent then
            task.delay(0.3, function() if item.Parent then try() end end)
        end
    end
    if U.Items then give(U.Items.ChildAdded:Connect(onItemAdded)) end

    local function stationReady(st, now)
        local due = now >= (nextAt[st.inst] or 0)
        local produced = producedAt[st.inst]
        if not (due or produced) then return false end
        local wait = Toggles.CookWaitCollect and Toggles.CookWaitCollect.Value
        if wait and mealNear(st.pos) then
            -- Mahlzeit liegt noch an der Station: auf Abholung warten, aber nicht ewig
            local since = produced or nextAt[st.inst] or now
            return now - since > blockFor(st.kind)
        end
        return true
    end

    ------------------------------------------------------------------
    -- Füllung prüfen
    ------------------------------------------------------------------
    local function verifyFill(st, batch)
        local stuck = 0
        for _, item in ipairs(batch) do
            if item.Parent == U.Items then stuck += 1 end
        end
        if stuck < #batch then
            verified = true
            failStreak[st.inst] = nil
        elseif verified then
            local n = (failStreak[st.inst] or 0) + 1
            failStreak[st.inst] = n
            nextAt[st.inst] = os.clock() + (n >= 3 and retryFor(st.kind) or RETRY_AFTER_FAIL)
            for _, item in ipairs(batch) do sentAt[item] = nil end
            U.Log("Cook", st.kind, "Zutaten nicht angenommen, Versuch", n)
        else
            U.Log("Cook", st.kind, "Annahme nicht erkannt (noch nicht kalibriert)")
        end
    end

    ------------------------------------------------------------------
    -- Status
    ------------------------------------------------------------------
    local Status
    local function setStatus(text)
        if Status then U.SetLabel(Status, text) end
    end

    local function describe(list, now)
        if #list == 0 then return "keine Kochstation gefunden" end
        local parts, chef, pot = {}, 0, 0
        for _, st in ipairs(list) do
            local label
            if st.kind == "chef" then chef += 1 label = "Chef " .. chef else pot += 1 label = "Pot " .. pot end
            local state
            local fails = failStreak[st.inst] or 0
            local left = math.max(0, math.ceil((nextAt[st.inst] or 0) - now))
            if stationReady(st, now) then
                state = "bereit"
            elseif fails >= 3 and left > 0 then
                state = "pausiert " .. left .. "s (Zutaten nicht angenommen)"
            elseif fails > 0 and left > 0 then
                state = "neuer Versuch in " .. left .. "s"
            elseif mealNear(st.pos) then
                local since = producedAt[st.inst] or nextAt[st.inst] or now
                state = "wartet auf Abholung (noch " .. math.max(0, math.ceil(blockFor(st.kind) - (now - since))) .. "s)"
            else
                state = "kocht " .. left .. "s"
            end
            parts[#parts + 1] = label .. ": " .. state
        end
        return table.concat(parts, " | ")
    end

    ------------------------------------------------------------------
    -- Hauptschritt
    ------------------------------------------------------------------
    -- force = true: Timer und Abholung ignorieren (Button "Jetzt alle füllen")
    local function cookTick(force)
        local now = os.clock()

        local list = getStations()
        if #list == 0 then
            setStatus("keine Kochstation gefunden")
            return
        end

        -- fällige Stationen, am längsten wartende zuerst
        local due = {}
        for _, st in ipairs(list) do
            if st.inst.Parent and (force or stationReady(st, now)) then due[#due + 1] = st end
        end
        table.sort(due, function(a, b) return (nextAt[a.inst] or 0) < (nextAt[b.inst] or 0) end)

        local free = {}
        if #due > 0 then
            local items, n = U.Collect(selectedFoodNames(), true)
            for i = 1, n do
                local item = items[i]
                local t = sentAt[item]
                if item.Parent == U.Items and (not t or now - t > RESEND_AFTER) then free[#free + 1] = item end
            end
        end

        local used = 0
        for _, st in ipairs(due) do
            if #free - used < INGREDIENTS then break end -- nicht genug für eine volle Füllung: abwarten
            local batch = {}
            for k = 1, INGREDIENTS do
                used += 1
                local item = free[used]
                batch[k] = item
                sentAt[item] = os.clock()
                local angle = (k / INGREDIENTS) * math.pi * 2
                local offset = Vector3.new(math.cos(angle) * 0.8, 1.5 + k * 0.4, math.sin(angle) * 0.8)
                U.TeleportItem(item, CFrame.new(st.pos + offset))
                task.wait(0.05)
            end
            nextAt[st.inst] = os.clock() + intervalFor(st.kind)
            producedAt[st.inst] = nil
            U.Log("Cook", st.kind, "gefüllt, nächste Füllung frühestens in", intervalFor(st.kind), "s")
            task.delay(VERIFY_AFTER, function() verifyFill(st, batch) end)
        end

        local text = describe(list, os.clock())
        if lockOn() then
            text = (#saved > 0 and "[Positionen gesperrt] " or "[Sperre an, aber nichts gespeichert] ") .. text
        end
        if #due > 0 and used == 0 then
            text = text .. string.format("\nzu wenig Items: %d/%d", #free, INGREDIENTS)
        end
        setStatus(text)
    end

    local start = U.Loop("AutoCook", function() return POLL end, function() cookTick(false) end)

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddLeftGroupbox("Auto Cook")
    Box:AddToggle("AutoCook", {
        Text = "Auto-Cook (3 Zutaten pro Station)",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddToggle("CookWaitCollect", {
        Text = "Erst füllen, wenn Mahlzeit abgeholt",
        Default = true,
        Tooltip = "Wartet, bis die fertige Mahlzeit (Stew/Suppe/Steak) an der Station weg ist, z. B. durch Silent Auto-Collect. Nach der eingestellten Wartezeit wird trotzdem gefüllt.",
    })
    Box:AddButton({ Text = "Positionen der Stationen speichern", Func = savePositions })
    Box:AddToggle("CookLockPositions", {
        Text = "Gespeicherte Positionen benutzen (Lock)",
        Default = false,
        Tooltip = "An: Essen geht immer an die gespeicherten Stellen, auch wenn eine Station umgestellt wurde. Ist nichts gespeichert, werden die aktuellen Positionen benutzt",
    })
    Box:AddDropdown("CookFoods", {
        Text = "Verfügbare Items",
        Values = FoodLabels,
        Multi = true,
        Default = {},
    })
    Box:AddSlider("CookChefInterval", { Text = "Chefs Station: Kochzeit", Default = 6, Min = 3, Max = 30, Rounding = 0, Suffix = "s" })
    Box:AddSlider("CookChefBlock", { Text = "Chefs Station: max. Warten auf Abholung", Default = 3, Min = 3, Max = 120, Rounding = 0, Suffix = "s" })
    Box:AddSlider("CookChefRetry", { Text = "Chefs Station: Pause nach 3 Fehlversuchen", Default = 3, Min = 3, Max = 120, Rounding = 0, Suffix = "s" })
    Box:AddSlider("CookPotInterval", { Text = "Crock Pot: Kochzeit", Default = 12, Min = 3, Max = 60, Rounding = 0, Suffix = "s" })
    Box:AddSlider("CookPotBlock", { Text = "Crock Pot: max. Warten auf Abholung", Default = 3, Min = 3, Max = 120, Rounding = 0, Suffix = "s" })
    Box:AddSlider("CookPotRetry", { Text = "Crock Pot: Pause nach 3 Fehlversuchen", Default = 3, Min = 3, Max = 120, Rounding = 0, Suffix = "s" })
    Box:AddButton({
        Text = "Jetzt alle Stationen füllen",
        Func = function() task.spawn(function() pcall(cookTick, true) end) end,
    })
    Status = Box:AddLabel("Cook: -", true)

    -- Standardmäßig alle Sorten außer OFF_BY_DEFAULT auswählen (wird bei Reload / Config durch gespeicherte Werte überschrieben)
    pcall(function()
        local all = {}
        for _, label in ipairs(FoodLabels) do
            if not OFF_BY_DEFAULT[label] then all[label] = true end
        end
        Options.CookFoods:SetValue(all)
    end)
end
