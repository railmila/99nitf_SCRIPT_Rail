-- 99 Nights Hub | Modul: Zones v2.3 (Luau, Obsidian UI)
-- Braucht das Core-Modul. Bereiche der Map festlegen, die geladen bleiben bzw. sichtbar sind.
--   * Zonen = Name + Position + Radius. "Campground (auto)" kommt aus dem Core-Lagerfeuer,
--     eigene Zonen (z.B. der See fürs Auto-Fishing) speicherst du an deiner aktuellen Position.
--   * Geladen halten: Player:RequestStreamAroundAsync() für jede aktive Zone, alle N Sekunden
--     (nur bei StreamingEnabled). Wasser-Parts bleiben dadurch für Auto-Fishing vorhanden.
--   * Außerhalb ausblenden (optional): BaseParts unter Workspace.Map außerhalb aller aktiven Zonen
--     und außerhalb des Spieler-Radius werden lokal unsichtbar (kein Rendering/Schatten).
--     Umkehrbar, "Water"-getaggte Parts und riesige Bodenplatten bleiben immer sichtbar.
--   * NEU v2.0 "Geladene Teile behalten": Wird ein Teil von Workspace.Map innerhalb einer aktiven
--     Zone vom Streaming entfernt (Parent = nil), hängt das Modul es lokal wieder an den alten Parent.
--     Wirkt nur auf bereits geladene Teile, deshalb zusammen mit "geladen halten" nutzen (laedt erst, behaelt dann).
--     NICHT verifiziert: ob die Engine entfernte Instanzen zerstoert (dann schlaegt der Parent-Set fehl,
--     der Fehlertext steht im Status-Label). Lokal wieder auftauchen koennen auch serverseitig entfernte Teile.
--   * v2.2: Der alte Parent ist beim Event schon nil (deferred Signals), deshalb werden behaltene Teile
--     in einen Holder-Ordner Workspace.Zones_Hold gehaengt. Der Parent-Set auf zerstoerte Instanzen schlaegt
--     fehl, der Fehlertext steht im Behalten-Label.
-- Grenze: Der Streaming-Radius selbst (StreamingTargetRadius) wird vom Server bestimmt, ein
-- Client kann ihn nicht verkleinern und nichts aktiv entladen. Das hier hält Bereiche geladen
-- und spart Rendering, nicht Netzwerk/RAM der gestreamten Teile.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Players = game:GetService("Players")
    local Workspace = game:GetService("Workspace")
    local HttpService = game:GetService("HttpService")
    local CollectionService = game:GetService("CollectionService")
    local U = ctx.Util
    if not (U and U.Loop) then
        Library:Notify("Zones: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local LP = Players.LocalPlayer
    local FILE = "99nights_zones.json"
    local CAMP = "Campground (auto)"

    ------------------------------------------------------------------
    -- Zonen-Daten (+ Speichern/Laden, falls der Executor writefile hat)
    ------------------------------------------------------------------
    local zones = { [CAMP] = { auto = true, r = 150 } }
    local order = { CAMP }

    local function saveZones()
        if type(writefile) ~= "function" then return end
        local out = {}
        for _, name in ipairs(order) do
            local z = zones[name]
            if not z.auto then
                out[#out + 1] = { name = name, x = z.pos.X, y = z.pos.Y, z = z.pos.Z, r = z.r }
            end
        end
        pcall(function() writefile(FILE, HttpService:JSONEncode(out)) end)
    end

    local function loadZones()
        if type(isfile) ~= "function" or type(readfile) ~= "function" then return end
        pcall(function()
            if not isfile(FILE) then return end
            for _, e in ipairs(HttpService:JSONDecode(readfile(FILE))) do
                if type(e.name) == "string" and not zones[e.name] then
                    zones[e.name] = { pos = Vector3.new(e.x, e.y, e.z), r = e.r or 100 }
                    order[#order + 1] = e.name
                end
            end
        end)
    end
    loadZones()

    local lastCamp -- Core liefert nil, sobald Map.Campground ausgestreamt ist -> letzte Position merken
    local function campPos()
        local cf = U.GetCampfireCFrame and U.GetCampfireCFrame()
        if cf then lastCamp = cf.Position end
        return lastCamp
    end

    -- aktive Zonen als Liste { pos, r }
    local function activeZones()
        local list = {}
        local sel = Options.ZoneActive and Options.ZoneActive.Value
        if type(sel) ~= "table" then return list end
        for _, name in ipairs(order) do
            local z = zones[name]
            if sel[name] == true and z then
                local pos = z.auto and campPos() or z.pos
                local r = z.auto and Options.CampRadius.Value or z.r
                if pos then list[#list + 1] = { pos = pos, r = r } end
            end
        end
        return list
    end

    ------------------------------------------------------------------
    -- Geladen halten
    ------------------------------------------------------------------
    local DiagLabel
    local StatusLabel
    local function setStatus(text)
        U.Log("Zones", text)
        if StatusLabel then pcall(function() StatusLabel:SetText("Status: " .. text) end) end
    end

    local function keepLoaded()
        if not Workspace.StreamingEnabled then
            setStatus("StreamingEnabled ist im Spiel AUS, Zonen laden so nicht (Diagnose drücken)")
            return
        end
        local list = activeZones()
        if #list == 0 then setStatus("keine aktive Zone") return end
        local okCount, lastErr = 0, nil
        for _, z in ipairs(list) do
            if not Toggles.ZoneKeep.Value or Library.Unloaded then return end
            local ok, err = pcall(function() LP:RequestStreamAroundAsync(z.pos, 2) end)
            if ok then okCount += 1 else lastErr = tostring(err) end
        end
        setStatus(string.format("%d/%d Zonen angefragt%s", okCount, #list, lastErr and (" | Fehler: " .. lastErr) or ""))
    end

    ------------------------------------------------------------------
    -- Diagnose: warum lädt eine Zone nicht?
    ------------------------------------------------------------------
    local function diagnose()
        local lines = {}
        local function add(text) lines[#lines + 1] = text; print("[99N][Zones] " .. text) end

        add("StreamingEnabled: " .. tostring(Workspace.StreamingEnabled))
        for _, prop in ipairs({ "StreamingMinRadius", "StreamingTargetRadius", "StreamingIntegrityMode" }) do
            local ok, v = pcall(function() return Workspace[prop] end)
            add(prop .. ": " .. (ok and tostring(v) or "n/a"))
        end

        local function countNear(pos, r)
            local n, k = 0, 0
            for _, d in ipairs(Workspace:GetDescendants()) do
                if d:IsA("BasePart") then
                    local dx, dz = d.Position.X - pos.X, d.Position.Z - pos.Z
                    if math.sqrt(dx * dx + dz * dz) <= r then n += 1 end
                end
                k += 1
                if k % 500 == 0 then task.wait() end
            end
            return n
        end

        local list = activeZones()
        if #list == 0 then add("keine aktive Zone (Campground braucht Core + Map.Campground.MainFire)") end
        for i, z in ipairs(list) do
            local before = countNear(z.pos, z.r)
            local t0 = os.clock()
            local ok, err = pcall(function() LP:RequestStreamAroundAsync(z.pos, 5) end)
            local dt = os.clock() - t0
            local after = countNear(z.pos, z.r)
            add(string.format("Zone %d (%.0f, %.0f, %.0f r=%.0f): Parts %d -> %d | Request %s (%.1fs)",
                i, z.pos.X, z.pos.Y, z.pos.Z, z.r, before, after, ok and "ok" or ("Fehler: " .. tostring(err)), dt))
        end

        local hits = {}
        pcall(function()
            for _, d in ipairs(game:GetService("ReplicatedStorage"):GetDescendants()) do
                if d:IsA("RemoteEvent") or d:IsA("RemoteFunction") then
                    local n = d.Name:lower()
                    if n:find("chunk") or n:find("stream") or n:find("load") or n:find("region") or n:find("biome") or n:find("mapgen") then
                        hits[#hits + 1] = d.Name
                    end
                end
            end
        end)
        add("Remotes (chunk/stream/load/region/biome): " .. (#hits > 0 and table.concat(hits, ", ", 1, math.min(#hits, 15)) or "keine"))

        if DiagLabel then pcall(function() DiagLabel:SetText(table.concat(lines, "\n")) end) end
    end

    ------------------------------------------------------------------
    -- Außerhalb ausblenden (lokal, umkehrbar)
    ------------------------------------------------------------------
    local hidden = setmetatable({}, { __mode = "k" }) -- part -> { LocalTransparencyModifier, CastShadow }

    local function restoreAll()
        for part, orig in pairs(hidden) do
            if part.Parent then
                pcall(function()
                    part.LocalTransparencyModifier = orig[1]
                    part.CastShadow = orig[2]
                end)
            end
            hidden[part] = nil
        end
    end

    local function playerZone()
        local char = LP.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        return root and { pos = root.Position, r = Options.PlayerRadius.Value } or nil
    end

    local function sweep()
        local map = Workspace:FindFirstChild("Map")
        if not map then return end
        local zl = activeZones()
        if #zl == 0 then restoreAll() return end -- Sicherung: ohne Zone nie die ganze Map ausblenden
        local pz = playerZone()
        if pz then zl[#zl + 1] = pz end

        local n = 0
        for _, p in ipairs(map:GetDescendants()) do
            if not Toggles.ZoneCull.Value or Library.Unloaded then return end
            if p:IsA("BasePart") then
                local size = p.Size.Magnitude
                local keep = size > 250 or CollectionService:HasTag(p, "Water")
                if not keep then
                    local pos, half = p.Position, size / 2
                    for _, z in ipairs(zl) do
                        local dx, dz = pos.X - z.pos.X, pos.Z - z.pos.Z
                        if math.sqrt(dx * dx + dz * dz) <= z.r + half then keep = true break end
                    end
                end
                if keep then
                    local orig = hidden[p]
                    if orig then
                        p.LocalTransparencyModifier = orig[1]
                        p.CastShadow = orig[2]
                        hidden[p] = nil
                    end
                elseif not hidden[p] then
                    hidden[p] = { p.LocalTransparencyModifier, p.CastShadow }
                    p.LocalTransparencyModifier = 1
                    p.CastShadow = false
                end
            end
            n += 1
            if n % 400 == 0 then task.wait() end -- in Häppchen, damit es nicht ruckelt
        end
    end

    ------------------------------------------------------------------
    -- Geladene Teile behalten (Streaming-Entfernung lokal rueckgaengig machen)
    ------------------------------------------------------------------
    local PinLabel
    local pinConn
    local queue, scheduled = {}, false
    local keptCount, failCount, destroyedCount, lastPinErr = 0, 0, 0, nil
    local itemMark = setmetatable({}, { __mode = "k" }) -- Wurzeln, die aus Workspace.Items kamen -> nie behalten
    local itemsConn

    -- Chunk-Modelle sind gross: Bounding-Box statt Mittelpunkt gegen den Zonenradius pruefen
    local function inZone(inst, zl)
        local cf, size
        if inst:IsA("BasePart") then
            cf, size = inst.CFrame, inst.Size
        elseif inst:IsA("Model") then
            cf, size = inst:GetBoundingBox()
        else
            local part = inst:FindFirstChildWhichIsA("BasePart", true)
            if not part then return false end
            cf, size = part.CFrame, part.Size
        end
        local pos, half = cf.Position, math.max(size.X, size.Z) / 2
        for _, z in ipairs(zl) do
            local dx, dz = pos.X - z.pos.X, pos.Z - z.pos.Z
            if math.sqrt(dx * dx + dz * dz) <= z.r + half + 50 then return true end
        end
        return false
    end

    local SKIP = { Camera = true, Terrain = true, Items = true }
    local holder
    local function getHolder()
        if not (holder and holder.Parent) then
            holder = Instance.new("Folder")
            holder.Name = "Zones_Hold"
            holder.Parent = Workspace
        end
        return holder
    end

    local function flushPins()
        scheduled = false
        local zl = activeZones()
        for inst in pairs(queue) do
            queue[inst] = nil
            -- nur die Wurzel der Entfernung hat jetzt Parent == nil, ihre Kinder hängen noch an ihr
            if inst.Parent == nil and #zl > 0 and not itemMark[inst] then
                local okZ, inside = pcall(inZone, inst, zl)
                if okZ and inside and not SKIP[inst.Name] and not (inst:IsA("Model") and inst:FindFirstChildWhichIsA("Humanoid")) then
                    local ok, err = pcall(function() inst.Parent = getHolder() end)
                    if ok and inst.Parent ~= nil then
                        keptCount += 1
                    elseif not ok and tostring(err):find("locked") then
                        destroyedCount += 1 -- vom Spiel zerstoert (Destroy), nicht gestreamt: nicht behaltbar
                    else
                        failCount += 1
                        lastPinErr = ok and "Parent blieb nil" or tostring(err)
                    end
                end
            end
        end
        U.SetLabel(PinLabel, string.format("Behalten: %d ok, %d zerstoert (nicht behaltbar), %d Fehler%s",
            keptCount, destroyedCount, failCount, lastPinErr and (" | " .. lastPinErr) or ""))
    end

    local ignore = setmetatable({}, { __mode = "k" })

    local function stopPin()
        if pinConn then pinConn:Disconnect() pinConn = nil end
        if itemsConn then itemsConn:Disconnect() itemsConn = nil end
        table.clear(queue)
    end

    local function startPin()
        stopPin()
        local root = Workspace
        if not (Toggles.ZonePinAll and Toggles.ZonePinAll.Value) then
            root = Workspace:FindFirstChild("Map")
            if not root then setStatus("Behalten: Workspace.Map nicht gefunden") return end
        end
        local items = Workspace:FindFirstChild("Items")
        if items then
            itemsConn = items.ChildRemoved:Connect(function(inst) itemMark[inst] = true end)
        end
        pinConn = root.DescendantRemoving:Connect(function(inst)
            if Library.Unloaded then return end
            queue[inst] = true -- alter Parent ist hier schon nil
            if not scheduled then
                scheduled = true
                task.defer(flushPins) -- erst nach der Entfernung, nicht mitten im Parent-Wechsel
            end
        end)
    end

    ------------------------------------------------------------------
    -- Streaming-Probe: wo und wie werden Teile entfernt? (aendert nichts, ausser einem Test-Reparent)
    ------------------------------------------------------------------
    local probing = false
    local function probe(seconds)
        if probing then return end
        probing = true
        local groups, total = {}, 0
        local zl = activeZones()
        local conn = Workspace.DescendantRemoving:Connect(function(inst)
            if ignore[inst] then ignore[inst] = nil return end
            task.defer(function()
                if inst.Parent ~= nil then return end -- nur Wurzeln der Entfernung
                total += 1
                local key = inst.ClassName .. " " .. inst.Name
                local g = groups[key]
                if not g then g = { n = 0, zone = 0, name = inst.Name } groups[key] = g end
                g.n += 1
                local okZ, inside = pcall(inZone, inst, zl)
                if okZ and inside then g.zone += 1 end
                if not g.res then
                    local ok, err = pcall(function() inst.Parent = getHolder() end)
                    g.res = ok and (inst.Parent ~= nil and "reparent OK" or "Parent blieb nil") or ("FEHLER: " .. tostring(err))
                    if ok and inst.Parent ~= nil then
                        ignore[inst] = true
                        pcall(function() inst.Parent = nil end)
                    end
                end
            end)
        end)

        local t0 = os.clock()
        while os.clock() - t0 < seconds and not Library.Unloaded do
            if DiagLabel then pcall(function()
                DiagLabel:SetText(string.format("Probe laeuft %ds/%ds, Entfernungen: %d. Jetzt von der Zone wegbewegen!",
                    os.clock() - t0, seconds, total))
            end) end
            task.wait(1)
        end
        conn:Disconnect()
        probing = false

        local arr = {}
        for k, g in pairs(groups) do arr[#arr + 1] = { k = k, g = g } end
        table.sort(arr, function(x, y) return x.g.n > y.g.n end)
        local lines = { string.format("Probe: %d Wurzel-Entfernungen, %d Gruppen, StreamingEnabled=%s",
            total, #arr, tostring(Workspace.StreamingEnabled)) }
        for i = 1, math.min(#arr, 10) do
            local e = arr[i]
            lines[#lines + 1] = string.format("%dx (%d in Zone) %s -> %s", e.g.n, e.g.zone, e.k, e.g.res or "-")
        end
        for _, l in ipairs(lines) do print("[99N][Zones] " .. l) end
        local text = table.concat(lines, "\n")
        if DiagLabel then pcall(function() DiagLabel:SetText(text) end) end
        if type(setclipboard) == "function" then pcall(setclipboard, text) end
    end

    local startKeep = U.Loop("ZoneKeep", function() return Options.ZoneInterval.Value end, keepLoaded)
    local startCull = U.Loop("ZoneCull", function() return Options.CullInterval.Value end, sweep)

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Tab = ctx.Tabs.Performance or ctx.Tabs.Main
    local Box = Tab:AddRightGroupbox("Zones")

    Box:AddToggle("ZoneKeep", {
        Text = "Aktive Zonen geladen halten",
        Default = false,
        Tooltip = "RequestStreamAroundAsync pro Zone (nur wirksam bei StreamingEnabled)",
        Callback = function(v) if v then startKeep() end end,
    })
    StatusLabel = Box:AddLabel("Status: -", true)
    Box:AddSlider("ZoneInterval", { Text = "Auffrischen alle", Default = 6, Min = 2, Max = 60, Rounding = 0, Suffix = "s" })

    Box:AddToggle("ZonePin", {
        Text = "Geladene Teile behalten",
        Default = false,
        Tooltip = "Teile in aktiven Zonen werden nach dem Ausstreamen lokal wieder angehängt (zusammen mit 'geladen halten' nutzen)",
        Callback = function(v) if v then startPin() else stopPin() end end,
    })
    Box:AddToggle("ZonePinAll", {
        Text = "Behalten: ganzer Workspace",
        Default = false,
        Tooltip = "Aus = nur Workspace.Map. Ausgenommen: Items, Humanoid-Modelle, Camera, Terrain",
        Callback = function() if Toggles.ZonePin and Toggles.ZonePin.Value then startPin() end end,
    })
    PinLabel = Box:AddLabel("Behalten: -", true)

    Box:AddToggle("ZoneCull", {
        Text = "Außerhalb der Zonen ausblenden",
        Default = false,
        Tooltip = "Lokal, umkehrbar. Spart Rendering. Spieler-Umgebung bleibt immer sichtbar.",
        Callback = function(v)
            if v then startCull() else task.spawn(restoreAll) end
        end,
    })
    Box:AddSlider("CullInterval", { Text = "Ausblenden prüfen alle", Default = 8, Min = 2, Max = 30, Rounding = 0, Suffix = "s" })
    Box:AddSlider("PlayerRadius", { Text = "Radius um Spieler", Default = 150, Min = 50, Max = 600, Rounding = 0, Suffix = " studs" })
    Box:AddSlider("CampRadius", { Text = "Radius Campground", Default = 150, Min = 50, Max = 600, Rounding = 0, Suffix = " studs" })

    Box:AddDropdown("ZoneActive", {
        Text = "Aktive Zonen",
        Values = order,
        Multi = true,
        Default = {},
    })

    Box:AddInput("ZoneName", { Text = "Name neue Zone", Default = "", Placeholder = "z.B. See" })
    Box:AddInput("ZoneCoords", {
        Text = "Koordinaten (optional)",
        Default = "",
        Placeholder = "x, y, z (leer = deine Position)",
        Tooltip = "Damit lassen sich Bereiche festlegen, an denen du gerade nicht stehst",
    })
    Box:AddSlider("ZoneRadius", { Text = "Radius neue Zone", Default = 120, Min = 30, Max = 600, Rounding = 0, Suffix = " studs" })

    local function selectAll()
        local all = {}
        for _, name in ipairs(order) do all[name] = true end
        return all
    end

    local function refreshDropdown(extraSelected)
        local sel = {}
        local cur = Options.ZoneActive.Value
        if type(cur) == "table" then
            for k, v in pairs(cur) do if v == true and zones[k] then sel[k] = true end end
        end
        if extraSelected then sel[extraSelected] = true end
        pcall(function() Options.ZoneActive:SetValues(order) end)
        pcall(function() Options.ZoneActive:SetValue(sel) end)
    end

    Box:AddButton({
        Text = "Zone speichern (Position oder Koordinaten)",
        Func = function()
            local pos
            local raw = tostring(Options.ZoneCoords.Value or "")
            if raw:match("%S") then
                local nums = {}
                for n in raw:gmatch("-?%d+%.?%d*") do nums[#nums + 1] = tonumber(n) end
                if #nums ~= 3 then Library:Notify("Zones: Koordinaten als x, y, z angeben", 4) return end
                pos = Vector3.new(nums[1], nums[2], nums[3])
            else
                local char = LP.Character
                local root = char and char:FindFirstChild("HumanoidRootPart")
                if not root then Library:Notify("Zones: kein Character", 3) return end
                pos = root.Position
            end
            local name = tostring(Options.ZoneName.Value or ""):gsub("^%s+", ""):gsub("%s+$", "")
            if name == "" then name = "Zone " .. #order end
            if zones[name] and zones[name].auto then name = name .. " 2" end
            if not zones[name] then order[#order + 1] = name end
            zones[name] = { pos = pos, r = Options.ZoneRadius.Value }
            saveZones()
            refreshDropdown(name)
            Library:Notify("Zone gespeichert: " .. name, 3)
        end,
    })

    Box:AddButton({
        Text = "Ausgewählte Zonen löschen",
        Func = function()
            local sel = Options.ZoneActive.Value
            if type(sel) ~= "table" then return end
            for i = #order, 1, -1 do
                local name = order[i]
                if sel[name] == true and not zones[name].auto then
                    zones[name] = nil
                    table.remove(order, i)
                end
            end
            saveZones()
            refreshDropdown()
        end,
    })

    Box:AddButton({
        Text = "Streaming-Probe (40s, danach wegbewegen)",
        Func = function() task.spawn(function() pcall(probe, 40) end) end,
    })
    Box:AddButton({ Text = "Diagnose (Konsole + unten)", Func = function() task.spawn(function() pcall(diagnose) end) end })
    DiagLabel = Box:AddLabel("Diagnose: noch nicht ausgeführt", true)

    -- Standard: alle Zonen aktiv (wird bei Reload / Config durch gespeicherte Werte überschrieben)
    pcall(function() Options.ZoneActive:SetValue(selectAll()) end)

    if Library.OnUnload then Library:OnUnload(function() stopPin() restoreAll() if holder then pcall(function() holder:Destroy() end) end end) end
end