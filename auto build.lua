-- 99 Nights Hub | Modul: Auto Build v1 (Luau, Obsidian UI)
-- Braucht das Core-Modul.
-- Kauft die Base in fester Reihenfolge und stellt alles an deine gespeicherten Plätze.
--
-- Bekannt aus dem Spiel (Dumps und Recorder, 30.12.2026):
--   Kaufen: CraftItem:InvokeServer(<Rezeptname>)
--   Preise, Stufe und SoldOut stehen in ReplicatedStorage["Crafting Table"], Material in Map.Campground
--   Gebaute Teile liegen in workspace.Structures und tragen CraftedFrom = <Rezeptname>
--   Die Crafting Benches sind reine Käufe, alles andere muss hingestellt werden
-- Nicht bekannt: die Argumente von RequestPlaceStructure. Darum nimmt "Layout aufnehmen" beim Bauen von Hand
--   für jedes Teil den Aufruf mit Position auf (99NightsHub/build-layout.json). Danach baut das Modul damit
--   in jeder Runde. Ohne gespeicherten Platz wird ein Teil nicht gekauft, damit kein Material verloren geht.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local HttpService = game:GetService("HttpService")
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local Player = Players.LocalPlayer
    local U = ctx.Util
    if not (U and U.Loop and U.CFrameOf and U.RegisterCleanup and U.GetCampfireCFrame) then
        Library:Notify("Auto Build: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    -- Reihenfolge von oben nach unten. bench = nur kaufen, stack = darf mehrfach auf demselben Platz stehen
    local PLAN = {
        { name = "Old Bed",                need = 1 },
        { name = "Map",                    need = 1 },
        { name = "Crafting Bench 2",       need = 1, bench = 2 },
        { name = "Compass",                need = 1 },
        { name = "Sun Dial",               need = 1 },
        { name = "Regular Bed",            need = 1 },
        { name = "Farm Plot",              need = 3, stack = true },
        { name = "Wood Rain Storage",      need = 2 },
        { name = "Crafting Bench 3",       need = 1, bench = 3 },
        { name = "Lightning Rod",          need = 1 },
        { name = "Crock Pot",              need = 1 },
        { name = "Good Bed",               need = 1 },
        { name = "Biofuel Processor",      need = 1 },
        { name = "Crafting Bench 4",       need = 1, bench = 4 },
        { name = "Oil Drill",              need = 1 },
        { name = "Giant Bed",              need = 1 },
        { name = "Crafting Bench 5",       need = 1, bench = 5 },
        { name = "Temporal Accelerometer", need = 1 },
        { name = "Recycler",               need = 1 }, -- zuletzt, sonst frisst Auto Recycler die Gems für die Teile davor
    }
    local PRICES = {
        { recipe = "WoodPrice",     camp = "TotalWood",      label = "Wood" },
        { recipe = "ScrapPrice",    camp = "TotalScrap",     label = "Scrap" },
        { recipe = "GemPrice",      camp = "TotalGems",      label = "Cultist Gem" },
        { recipe = "GreenGemPrice", camp = "TotalGreenGems", label = "Gem of the Forest" },
    }
    local FILE = "99NightsHub/build-layout.json"
    local CALL_TIMEOUT = 5     -- s, so lange wird auf eine Antwort vom Server gewartet
    local BUY_WAIT = 3         -- s, bis ein Kauf am Material sichtbar sein muss
    local PLACE_WAIT = 4       -- s, bis das Teil in workspace.Structures stehen muss
    local MAX_FAILS = 3        -- danach überspringen; ist das Teil schon bezahlt, stoppt alles
    local SAME_SPOT = 2        -- studs, gleicher Platz
    local MAX_FIRE_DIST = 200  -- studs, weiter weg könnten Gebäude ungeladen sein und doppelt gekauft werden
    local RECORD_WINDOW = 5    -- s zwischen Aufruf und neuem Gebäude beim Aufnehmen

    local planByName = {}
    for _, item in ipairs(PLAN) do planByName[item.name] = item end

    -- Zustand überlebt das Neuladen des Moduls, gilt aber nur für diesen Server
    local env = (getgenv and getgenv()) or _G
    local state = env.__99Nights_Build
    if not state then
        state = { installed = false }
        env.__99Nights_Build = state
    end
    if state.jobId ~= game.JobId then
        state.jobId = game.JobId
        state.bought = {}   -- [name] = in dieser Runde gekaufte Menge
        state.pending = {}  -- [name] = true: bezahlt, steht aber noch nicht
    end

    local layout = {}       -- [name] = { { pos = {x,y,z}, args = {...}, n = Anzahl }, ... }
    local fails = {}
    local halted = false    -- gekauftes Teil ließ sich nicht hinstellen: nichts Weiteres kaufen
    local lastResult = "-"
    local Status

    ------------------------------------------------------------------
    -- Datei
    ------------------------------------------------------------------
    local function saveLayout()
        if type(writefile) ~= "function" then return false end
        return (pcall(function()
            if type(makefolder) == "function" and type(isfolder) == "function" and not isfolder("99NightsHub") then
                makefolder("99NightsHub")
            end
            writefile(FILE, HttpService:JSONEncode(layout))
        end))
    end

    pcall(function()
        if type(readfile) ~= "function" or not isfile(FILE) then return end
        local data = HttpService:JSONDecode(readfile(FILE))
        for name, spots in pairs(data) do
            if planByName[name] and type(spots) == "table" then layout[name] = spots end
        end
    end)

    ------------------------------------------------------------------
    -- Argumente speicherbar machen und wieder auflösen
    -- encode läuft im Hook: nur Eigenschaften lesen und Funktionen mit Punkt aufrufen, keine Methoden mit ":",
    -- sonst geht dem Spiel der Name des laufenden Aufrufs verloren
    ------------------------------------------------------------------
    local function encode(value, depth)
        local kind = typeof(value)
        if kind == "nil" then return { t = "nil" } end
        if kind == "string" or kind == "number" or kind == "boolean" then return { t = "value", v = value } end
        if kind == "Vector3" then return { t = "v3", v = { value.X, value.Y, value.Z } } end
        if kind == "Vector2" then return { t = "v2", v = { value.X, value.Y } } end
        if kind == "CFrame" then return { t = "cf", v = { value.GetComponents(value) } } end
        if kind == "EnumItem" then return { t = "enum", v = { tostring(value.EnumType), value.Name } } end
        if kind == "Instance" then
            local path, object, character = {}, value, Player.Character
            while object and object ~= game do
                if object == Player then return { t = "path", root = "player", v = path } end
                if character and object == character then return { t = "path", root = "character", v = path } end
                table.insert(path, 1, object.Name)
                object = object.Parent
            end
            -- ohne Parent existiert das Objekt nur lokal, beim Server kommt nil an
            if not object then return { t = "nil" } end
            return { t = "path", root = "game", v = path }
        end
        if kind == "table" and depth < 5 then
            local list = {}
            for key, entry in pairs(value) do
                local k, v = encode(key, depth + 1), encode(entry, depth + 1)
                if k.t == "unknown" then return k end
                if v.t == "unknown" then return v end
                list[#list + 1] = { k, v }
            end
            return { t = "table", v = list }
        end
        return { t = "unknown", v = kind }
    end

    -- Rückgabe: ok, Wert (oder bei Fehler der Name des fehlenden Objekts)
    local function decode(entry)
        local t, v = entry.t, entry.v
        if t == "nil" then return true, nil end
        if t == "value" then return true, v end
        if t == "v3" then return true, Vector3.new(v[1], v[2], v[3]) end
        if t == "v2" then return true, Vector2.new(v[1], v[2]) end
        if t == "cf" then return true, CFrame.new(table.unpack(v)) end
        if t == "enum" then return true, Enum[(string.gsub(v[1], "^Enum%.", ""))][v[2]] end
        if t == "path" then
            local object = game
            if entry.root == "player" then object = Player end
            if entry.root == "character" then object = Player.Character end
            for _, name in ipairs(v) do
                object = object and object:FindFirstChild(name)
            end
            if object then return true, object end
            return false, v[#v] or entry.root
        end
        if t == "table" then
            local result = {}
            for _, pair in ipairs(v) do
                local okKey, key = decode(pair[1])
                if not okKey then return false, key end
                local okValue, value = decode(pair[2])
                if not okValue then return false, value end
                result[key] = value
            end
            return true, result
        end
        return false, "?"
    end

    ------------------------------------------------------------------
    -- Spielzustand
    ------------------------------------------------------------------
    local function total(name)
        local camp = U.Path(workspace, "Map", "Campground")
        return camp and tonumber(camp:GetAttribute(name)) or 0
    end

    local function getTable() return ReplicatedStorage:FindFirstChild("Crafting Table") end
    local function getRecipe(name)
        local root = getTable()
        return root and root:FindFirstChild(name)
    end
    local function benchLevel()
        local root = getTable()
        return root and tonumber(root:GetAttribute("CraftingTableTier")) or 1
    end

    local function getBuilt(name)
        local list = {}
        local structures = workspace:FindFirstChild("Structures")
        if structures then
            for _, child in ipairs(structures:GetChildren()) do
                if child:GetAttribute("CraftedFrom") == name then list[#list + 1] = child end
            end
        end
        return list
    end

    local function isDone(item)
        if item.bench then return benchLevel() >= item.bench end
        if state.pending[item.name] then return false end
        if math.max(#getBuilt(item.name), state.bought[item.name] or 0) >= item.need then return true end
        local recipe = getRecipe(item.name)
        return recipe ~= nil and recipe:GetAttribute("SoldOut") == true
    end

    -- Text mit dem fehlenden Material, nil = reicht
    local function missing(recipe)
        local parts = {}
        for _, price in ipairs(PRICES) do
            local need = tonumber(recipe:GetAttribute(price.recipe)) or 0
            local have = total(price.camp)
            if have < need then parts[#parts + 1] = string.format("%s %d/%d", price.label, have, need) end
        end
        return #parts > 0 and table.concat(parts, ", ") or nil
    end

    local function wallet()
        local sum = {}
        for i, price in ipairs(PRICES) do sum[i] = total(price.camp) end
        return sum
    end

    -- wahr, wenn alle Preise des Rezepts abgebucht wurden
    local function wasCharged(recipe, before)
        for i, price in ipairs(PRICES) do
            local cost = tonumber(recipe:GetAttribute(price.recipe)) or 0
            if cost > 0 and total(price.camp) >= before[i] then return false end
        end
        return true
    end

    -- nächster freier gespeicherter Platz
    local function freeSpot(item)
        local spots = layout[item.name]
        if not spots or #spots == 0 then return nil end
        local taken = {}
        for _, model in ipairs(getBuilt(item.name)) do
            local cf = U.CFrameOf(model)
            for i, spot in ipairs(spots) do
                local at = spot.pos
                if cf and not taken[i] and (cf.Position - Vector3.new(at[1], at[2], at[3])).Magnitude <= SAME_SPOT then
                    taken[i] = true
                    break
                end
            end
        end
        for i, spot in ipairs(spots) do
            if not taken[i] then return spot end
        end
        return item.stack and spots[#spots] or nil
    end

    ------------------------------------------------------------------
    -- Kaufen und hinstellen
    ------------------------------------------------------------------
    local function waitFor(seconds, check)
        local t0 = os.clock()
        while not check() do
            if os.clock() - t0 >= seconds then return false end
            task.wait(0.1)
        end
        return true
    end

    -- sendet mit Zeitlimit, Rückgabe: Antwort als Text
    local function call(remote, args)
        local done, reply = false, "keine Antwort"
        task.spawn(function()
            local ok, result = pcall(function()
                if remote:IsA("RemoteFunction") then
                    return remote:InvokeServer(table.unpack(args, 1, args.n))
                end
                remote:FireServer(table.unpack(args, 1, args.n))
                return "gesendet"
            end)
            reply = (ok and "" or "Fehler ") .. tostring(result)
            done = true
        end)
        waitFor(CALL_TIMEOUT, function() return done end)
        return reply
    end

    local function fail(item, text)
        fails[item.name] = (fails[item.name] or 0) + 1
        lastResult = item.name .. ": " .. text
        U.Log("Build", lastResult)
        if fails[item.name] >= MAX_FAILS then
            halted = state.pending[item.name] == true
            Library:Notify("Auto Build: " .. (halted and "gestoppt, " or "überspringe ") .. lastResult, 10)
        end
    end

    local function buy(item, recipe)
        local remote = ReplicatedStorage:FindFirstChild("CraftItem", true)
        if not remote then return false, "CraftItem nicht gefunden" end
        local before = wallet()
        local soldBefore = recipe:GetAttribute("SoldOut") == true
        local reply = call(remote, { n = 1, item.name })
        local charged = waitFor(BUY_WAIT, function()
            return wasCharged(recipe, before)
                or (not soldBefore and recipe:GetAttribute("SoldOut") == true)
                or (item.bench ~= nil and benchLevel() >= item.bench)
        end)
        return charged, reply
    end

    local function place(item, spot)
        local remote = ReplicatedStorage:FindFirstChild("RequestPlaceStructure", true)
        if not remote then return false, "RequestPlaceStructure nicht gefunden" end
        local args, lost = { n = spot.n }, nil
        -- das gekaufte Teil kann etwas später im Inventar ankommen
        local ready = waitFor(BUY_WAIT, function()
            for i = 1, spot.n do
                local ok, value = decode(spot.args[i])
                if not ok then lost = value return false end
                args[i] = value
            end
            return true
        end)
        if not ready then return false, "Objekt \"" .. tostring(lost) .. "\" fehlt" end
        local before = #getBuilt(item.name)
        local reply = call(remote, args)
        local built = waitFor(PLACE_WAIT, function() return #getBuilt(item.name) > before end)
        return built, reply
    end

    local function build(item, recipe)
        local name = item.name
        lastResult = "baue " .. name
        if item.bench then
            local ok, reply = buy(item, recipe)
            if ok then
                lastResult = name .. " gekauft"
                waitFor(BUY_WAIT, function() return benchLevel() >= item.bench end)
            else
                fail(item, "Kauf ging nicht (Antwort: " .. reply .. ")")
            end
            return
        end

        local spot = freeSpot(item)
        if not spot then return end
        local buyReply = "-"
        if not state.pending[name] then
            local charged
            charged, buyReply = buy(item, recipe)
            if charged then state.pending[name] = true end
        end
        -- auch ohne sichtbare Abbuchung hinstellen: das Spiel könnte erst dabei kassieren
        local built, placeReply = place(item, spot)
        if built then
            state.pending[name] = nil
            state.bought[name] = math.max((state.bought[name] or 0) + 1, #getBuilt(name))
            fails[name] = nil
            lastResult = name .. " steht"
            U.Log("Build", lastResult)
        elseif state.pending[name] then
            fail(item, "gekauft, aber nicht hingestellt (Antwort: " .. placeReply .. ")")
        else
            fail(item, "nicht gebaut (Kauf: " .. buyReply .. ", Platz: " .. placeReply .. ")")
        end
    end

    ------------------------------------------------------------------
    -- Durchlauf
    ------------------------------------------------------------------
    local function summary()
        local done, noSpot, skipped = 0, {}, {}
        for _, item in ipairs(PLAN) do
            if isDone(item) then
                done += 1
            elseif (fails[item.name] or 0) >= MAX_FAILS then
                skipped[#skipped + 1] = item.name
            elseif not item.bench and not freeSpot(item) then
                noSpot[#noSpot + 1] = item.name
            end
        end
        local text = string.format("fertig: %d/%d", done, #PLAN)
        if #noSpot > 0 then text ..= "\nPlatz fehlt: " .. table.concat(noSpot, ", ") end
        if #skipped > 0 then text ..= "\nübersprungen: " .. table.concat(skipped, ", ") end
        return text
    end

    local function show(text) U.SetLabel(Status, text .. "\n" .. summary()) end

    local function nearFire()
        local fire = U.GetCampfireCFrame()
        local char = Player.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        return fire and root and (root.Position - fire.Position).Magnitude <= MAX_FIRE_DIST
    end

    local function step()
        if Toggles.AutoBuildRecord.Value then show("Pause: Layout wird aufgenommen") return end
        if halted then show("GESTOPPT, zum Weitermachen aus- und einschalten\n" .. lastResult) return end
        if not getTable() then show("Rezepte nicht gefunden") return end
        if not nearFire() then show("Pause: zu weit vom Lagerfeuer weg") return end
        for _, item in ipairs(PLAN) do
            local blocked = (fails[item.name] or 0) >= MAX_FAILS or not (item.bench or freeSpot(item))
            if not blocked and not isDone(item) then
                local recipe = getRecipe(item.name)
                if recipe then
                    -- das erste offene Teil bestimmt, worauf gespart wird
                    if benchLevel() < (tonumber(recipe:GetAttribute("Tier")) or 1) then
                        show(item.name .. " braucht eine höhere Crafting Bench")
                        return
                    end
                    local lack = not state.pending[item.name] and missing(recipe)
                    if lack then
                        show("als Nächstes: " .. item.name .. " (" .. lack .. ")")
                        return
                    end
                    show("baue " .. item.name)
                    build(item, recipe)
                    show(lastResult)
                    return
                end
            end
        end
        show("nichts mehr zu bauen")
    end

    ------------------------------------------------------------------
    -- Layout aufnehmen (ein Hook pro Sitzung; er merkt sich nur den Aufruf und ändert nichts)
    ------------------------------------------------------------------
    state.remote = ReplicatedStorage:FindFirstChild("RequestPlaceStructure", true)
    state.encode = encode
    state.call = nil
    state.recording = false
    if not state.installed and type(hookmetamethod) == "function" and type(newcclosure) == "function"
        and type(getnamecallmethod) == "function" then
        state.installed = pcall(function()
            local old
            old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
                if state.recording and state.remote and self == state.remote
                    and not (checkcaller and checkcaller()) then
                    local method = getnamecallmethod()
                    if method == "InvokeServer" or method == "FireServer" then
                        local packed = table.pack(...)
                        pcall(function()
                            local args = {}
                            for i = 1, packed.n do args[i] = state.encode(packed[i], 0) end
                            state.call = { args = args, n = packed.n, at = os.clock() }
                        end)
                        if setnamecallmethod then setnamecallmethod(method) end
                    end
                end
                return old(self, ...)
            end))
        end)
    end

    local function hasUnknown(entry)
        if entry.t == "unknown" then return entry.v end
        if entry.t == "table" then
            for _, pair in ipairs(entry.v) do
                local kind = hasUnknown(pair[1]) or hasUnknown(pair[2])
                if kind then return kind end
            end
        end
        return nil
    end

    local function record(model)
        local call = state.call
        waitFor(2, function() return model:GetAttribute("CraftedFrom") ~= nil or model.Parent == nil end)
        local item = planByName[model:GetAttribute("CraftedFrom")]
        if not item or model.Parent == nil then return end
        local builder = model:GetAttribute("BuiltBy")
        if builder ~= nil and tostring(builder) ~= tostring(Player.UserId) then return end
        if not call or os.clock() - call.at > RECORD_WINDOW then
            Library:Notify("Auto Build: Aufruf für " .. item.name .. " nicht gesehen, Platz nicht gespeichert", 8)
            return
        end
        for i = 1, call.n do
            local kind = hasUnknown(call.args[i])
            if kind then
                Library:Notify("Auto Build: Argument vom Typ " .. kind .. " kann nicht gespeichert werden", 8)
                return
            end
        end
        if state.call == call then state.call = nil end
        task.wait(0.3)
        local cf = U.CFrameOf(model)
        if not cf then return end
        local spots = layout[item.name] or {}
        layout[item.name] = spots
        table.insert(spots, { pos = { cf.Position.X, cf.Position.Y, cf.Position.Z }, args = call.args, n = call.n })
        while #spots > item.need do table.remove(spots, 1) end
        local saved = saveLayout()
        lastResult = string.format("Platz für %s gespeichert (%d/%d)", item.name, #spots, item.need)
        Library:Notify("Auto Build: " .. lastResult .. (saved and "" or ", aber nur bis zum Neustart"), 5)
        show(lastResult)
    end

    local connection
    local function stopRecording()
        state.recording = false
        if connection then connection:Disconnect() connection = nil end
    end
    U.RegisterCleanup(stopRecording)

    local function startRecording()
        stopRecording()
        if not state.installed then
            Library:Notify("Auto Build: Executor kann den Aufruf nicht mitlesen (hookmetamethod fehlt)", 8)
            return
        end
        local structures = workspace:FindFirstChild("Structures")
        if not structures or not state.remote then
            Library:Notify("Auto Build: Structures oder RequestPlaceStructure nicht gefunden", 8)
            return
        end
        state.call = nil
        state.recording = true
        connection = structures.ChildAdded:Connect(function(model) task.spawn(record, model) end)
        show("Aufnahme läuft: jetzt alles von Hand bauen")
    end

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local start = U.Loop("AutoBuild", function() return 1 end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Auto Build")
    Box:AddToggle("AutoBuildRecord", {
        Text = "Layout aufnehmen",
        Default = false,
        Tooltip = "Einschalten und die Base einmal von Hand bauen. Jedes Teil wird mit seinem Platz gespeichert",
        Callback = function(v) if v then startRecording() else stopRecording() end end,
    })
    Box:AddToggle("AutoBuild", {
        Text = "Auto Buy + Auto Place",
        Default = false,
        Tooltip = "Kauft der Reihe nach vom Old Bed bis zum Recycler. Teile ohne gespeicherten Platz werden ausgelassen",
        Callback = function(v)
            if v then
                table.clear(fails)
                halted = false
                start()
            end
        end,
    })
    Status = Box:AddLabel("Auto Build: -", true)
    show("bereit")
end
