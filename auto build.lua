-- 99 Nights Hub | Modul: Auto Build v6 (Luau, Obsidian UI)
-- Braucht das Core-Modul.
-- Kauft die Base in fester Reihenfolge, stellt alles hin und zeigt, wie viel Material bis zum Ende noch fehlt.
--
-- Gemessen im Spiel (Recorder und Spielcode, 30.12.2026):
--   Kaufen: CraftItem:InvokeServer(<Rezeptname>), danach liegt ein Blueprint mit CraftedFrom = <Rezeptname> im Inventar
--   Bauen:  RequestPlaceStructure:InvokeServer(<Blueprint>, { Valid = true, CFrame, Position }, <Drehung>, <PlaceAnywhere>)
--           Position = Punkt auf dem Boden, CFrame = Position + Bauhöhe + Drehung. Antwort: { Success, Error }
--           Der Blueprint muss dafür nicht in der Hand sein.
--   Preise, Stufe und SoldOut stehen in ReplicatedStorage["Crafting Table"], Material in Map.Campground
--   Gebaute Teile liegen in workspace.Structures und tragen ebenfalls CraftedFrom
--   Alles ohne PlaceAnywhere geht nur im Umkreis des Lagerfeuers, der mit dem Feuer wächst
-- NICHT bekannt: aus welcher Entfernung der Server Kaufen und Bauen erlaubt (gemessen bis 20 studs). Klappt es von
--   weiter weg nicht, wartet das Modul, bis du näher dran bist.
-- Reihenfolge (v6), wird bei jedem Durchlauf neu gewählt:
--   reicht das Scrap im Lager für alles, was noch fehlt: Betten, Crock Pot, Farm Plots, dann der Rest
--     (Bench-Stufen, Recycler, Temporal Accelerometer, ...)
--   reicht es nicht: alle Bench-Stufen, Recycler, Farm Plots, Crock Pot, Betten, Temporal Accelerometer, Rest
--   Braucht ein Teil eine höhere Crafting Bench, geht es mit dem nächsten Teil weiter (meist die nächste Bench-Stufe),
--   danach kommt das Teil wieder zuerst dran.
-- Steht der Recycler früh, Auto Recycler darf aber die Gems of the Forest nicht aufbrauchen, die hier noch nötig sind
--   (U.BuildReserve).
-- Blueprints, die schon im Inventar liegen, werden zuerst benutzt und nicht neu gekauft.
-- Dazu ein Teleport zu jedem Wood Rain Storage (Liste + Knopf + Offsets, nur auf Knopfdruck).
-- Plätze: DEFAULT_SPOTS (aufgenommene Base). Eigene Aufnahmen aus dem Platz-Recorder haben Vorrang.
-- Jeder Platz wird an die aktuelle Welt angepasst: Lage und Drehung des Lagers (Lagerfeuer + Richtung zur
--   Crafting Bench) und Bodenhöhe.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local HttpService = game:GetService("HttpService")
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local Player = Players.LocalPlayer
    local U = ctx.Util
    if not (U and U.Loop and U.CFrameOf and U.GetCampfireCFrame) then
        Library:Notify("Auto Build: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    -- Reihenfolge von oben nach unten, wenn das Scrap nicht reicht. bench = nur kaufen
    local PLAN = {
        -- 1) alle Bench-Stufen, dann der Recycler
        { name = "Crafting Bench 2",       need = 1, bench = 2 },
        { name = "Crafting Bench 3",       need = 1, bench = 3 },
        { name = "Crafting Bench 4",       need = 1, bench = 4 },
        { name = "Crafting Bench 5",       need = 1, bench = 5 },
        { name = "Recycler",               need = 1 },
        -- 2) Essen
        { name = "Farm Plot",              need = 3 },
        { name = "Crock Pot",              need = 1 },
        -- 3) Betten
        { name = "Old Bed",                need = 1 },
        { name = "Regular Bed",            need = 1 },
        { name = "Good Bed",               need = 1 },
        { name = "Giant Bed",              need = 1 },
        -- 4) Temporal Accelerometer
        { name = "Temporal Accelerometer", need = 1 },
        -- 5) Rest
        { name = "Map",                    need = 1 },
        { name = "Compass",                need = 1 },
        { name = "Sun Dial",               need = 1 },
        { name = "Wood Rain Storage",      need = 6 },
        { name = "Lightning Rod",          need = 1 },
        { name = "Biofuel Processor",      need = 1 },
        { name = "Oil Drill",              need = 1 },
    }
    -- Reihenfolge, wenn das Scrap für alles reicht: Essen und Betten zuerst, dann der Rest in der Reihenfolge von PLAN
    local FIRST_IF_ENOUGH_SCRAP = { "Old Bed", "Regular Bed", "Good Bed", "Giant Bed", "Crock Pot", "Farm Plot" }
    local PLAN_ENOUGH_SCRAP = {}
    do
        local early = {}
        for _, name in ipairs(FIRST_IF_ENOUGH_SCRAP) do early[name] = true end
        for _, name in ipairs(FIRST_IF_ENOUGH_SCRAP) do
            for _, item in ipairs(PLAN) do
                if item.name == name then PLAN_ENOUGH_SCRAP[#PLAN_ENOUGH_SCRAP + 1] = item end
            end
        end
        for _, item in ipairs(PLAN) do
            if not early[item.name] then PLAN_ENOUGH_SCRAP[#PLAN_ENOUGH_SCRAP + 1] = item end
        end
    end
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
    local SURE_DIST = 20       -- studs, so weit weg hat Bauen nachweislich geklappt
    local CLOSER = 5           -- studs, so viel näher muss man für den nächsten Versuch sein
    local RETRY_AFTER = 30     -- s, sonst wird nach dieser Zeit neu versucht
    local SAME_SPOT = 2        -- studs waagerecht, gleicher Platz
    local MAX_LIFT = 15        -- studs, größere Höhenunterschiede sind ein Messfehler
    local MAX_FIRE_DIST = 200  -- studs, weiter weg könnten Gebäude ungeladen sein und doppelt gekauft werden

    -- Aufgenommene Base: { Boden X, Y, Z, Bauhöhe, Drehung in Grad, fertiges Teil X, Z, PlaceAnywhere }
    local DEFAULT_REF = CFrame.lookAt(Vector3.new(0, 3.30494, 0), Vector3.new(19.91451, 3.30494, -3.242))
    local DEFAULT_SPOTS = {
        ["Sun Dial"] = {
            { 25.5, 1.00263, 7.5, 2.4121, -45, 25.5, 7.50043, false },
        },
        ["Map"] = {
            { 16.5, 0.99143, 40.5, 6.3, 0, 16.5, 40.5, false },
        },
        ["Farm Plot"] = {
            { -3, 1, -10.5, 1, -90, -3, -10.5, true },
            { -2.95797, 1, -17.86786, 1, -88.775, -2.95797, -17.86786, true },
            { -3.12465, 0.99021, -25.66206, 1, -88.775, -3.12465, -25.66206, true },
        },
        ["Crock Pot"] = {
            { 3.19326, 1, -17.98559, 2.1, -91.421, 3.19326, -17.98559, false },
        },
        ["Oil Drill"] = {
            { 36.6484, 1.00263, -15.09691, 13, 115.699, 36.6484, -15.09691, true },
        },
        ["Giant Bed"] = {
            { -18, 1, -12, 2.4, 0, -17.99805, -12.00003, false },
        },
        ["Regular Bed"] = {
            { -18, 1, -16.5, 2.2, 0, -18, -16.5, false },
        },
        ["Good Bed"] = {
            { -18, 0.99021, -21, 2.4, 0, -17.99805, -21, false },
        },
        ["Old Bed"] = {
            { -18, 0.99021, -25.5, 2.2, 0, -18, -25.5, false },
        },
        ["Compass"] = {
            { 25.5, 1.00263, 4.5, 2, 0, 25.5, 4.5, true },
        },
        ["Recycler"] = {
            { 19.5, 1.00263, -10.5, 5.5, -90, 19.5, -10.5, false },
        },
        ["Wood Rain Storage"] = {
            { 12, 1, -12, 5.35, 0, 12, -12, false },
            { 12, 1, -6, 5.35, -180, 12, -6, false },
            { 12, 1, 18, 5.35, -90, 12, 18, false },
            { 6, 1, 18, 5.35, 90, 6, 18, false },
            { 6, 0.99143, 30, 5.35, 90, 6, 30, false },
            { 12, 0.99143, 30, 5.35, -90, 12, 30, false },
        },
        ["Lightning Rod"] = {
            { 39, 1.00263, 3, 13.5, -180, 39, 3, false },
        },
        ["Biofuel Processor"] = {
            { -3, 1, 7.5, 3.075, 90, -3, 7.5, false },
        },
        ["Temporal Accelerometer"] = {
            { 12, 1, 1.5, 7.1, 0, 12, 4.14999, false },
        },
    }

    local planByName = {}
    for _, item in ipairs(PLAN) do planByName[item.name] = item end

    -- Zustand überlebt das Neuladen des Moduls, gilt aber nur für diesen Server
    local env = (getgenv and getgenv()) or _G
    local state = env.__99Nights_Build
    if not state then
        state = {}
        env.__99Nights_Build = state
    end
    if state.jobId ~= game.JobId then
        state.jobId = game.JobId
        state.placed = {}   -- [name] = in dieser Runde hingestellte Menge
    end

    local layout = {}       -- [name] = { { position, height, rot, pivot, any, ref }, ... }
    local used = setmetatable({}, { __mode = "k" }) -- schon verbaute Blueprints
    local fails = {}
    local retry = {}        -- [name] = { dist, at }: aus dist studs hat es nicht geklappt
    local halted = false    -- gekauftes Teil ließ sich nicht hinstellen: nichts Weiteres kaufen
    local lastResult = "-"
    local Status, Material

    ------------------------------------------------------------------
    -- Plätze laden
    ------------------------------------------------------------------
    -- Eintrag aus dem Platz-Recorder umrechnen, nil = nicht brauchbar
    local function fromRecorder(spot)
        local info = spot.args and spot.args[2]
        if not (info and info.t == "table" and spot.ref and spot.pos) then return nil end
        local fields = {}
        for _, pair in ipairs(info.v) do fields[tostring(pair[1].v)] = pair[2].v end
        if not (fields.CFrame and fields.Position) then return nil end
        local cf = CFrame.new(table.unpack(fields.CFrame))
        local position = Vector3.new(table.unpack(fields.Position))
        return {
            position = position,
            height = cf.Position.Y - position.Y,
            rot = cf.Rotation,
            pivot = Vector3.new(spot.pos[1], position.Y, spot.pos[3]),
            any = spot.args[4] ~= nil and spot.args[4].v == true,
            ref = CFrame.new(table.unpack(spot.ref)),
        }
    end

    local function fromDefault(v)
        return {
            position = Vector3.new(v[1], v[2], v[3]),
            height = v[4],
            rot = CFrame.Angles(0, math.rad(v[5]), 0),
            pivot = Vector3.new(v[6], v[2], v[7]),
            any = v[8],
            ref = DEFAULT_REF,
        }
    end

    local function flatDistance(a, b)
        return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
    end

    local function loadLayout()
        table.clear(layout)
        for name in pairs(planByName) do layout[name] = {} end
        pcall(function()
            if type(readfile) ~= "function" or not isfile(FILE) then return end
            for name, spots in pairs(HttpService:JSONDecode(readfile(FILE))) do
                for _, raw in ipairs(layout[name] and spots or {}) do
                    local ok, spot = pcall(fromRecorder, raw)
                    if ok and spot then table.insert(layout[name], spot) end
                end
            end
        end)
        -- fehlende Plätze aus der mitgelieferten Base auffüllen
        for name, spots in pairs(layout) do
            for _, raw in ipairs(DEFAULT_SPOTS[name] or {}) do
                if #spots >= planByName[name].need then break end
                local spot, free = fromDefault(raw), true
                for _, other in ipairs(spots) do
                    if flatDistance(other.pivot, spot.pivot) <= SAME_SPOT then free = false end
                end
                if free then table.insert(spots, spot) end
            end
        end
    end
    loadLayout()

    ------------------------------------------------------------------
    -- Ausrichten
    ------------------------------------------------------------------
    -- Bezugspunkt der Welt: Mitte = Lagerfeuer, Blickrichtung = Crafting Bench. Beide stehen fest im Lager.
    local function getReference()
        local map = workspace:FindFirstChild("Map")
        local camp = map and map:FindFirstChild("Campground")
        local fire = camp and camp:FindFirstChild("MainFire")
        local bench = camp and camp:FindFirstChild("CraftingBench")
        fire = fire and fire:FindFirstChild("InnerTouchZone")
        bench = bench and bench:FindFirstChild("TouchZone")
        if not (fire and bench) then return nil end
        local a, b = fire.Position, bench.Position
        local origin = Vector3.new(a.X, b.Y, a.Z)
        if (b - origin).Magnitude < 1 then return nil end
        return CFrame.lookAt(origin, b)
    end

    -- Höhe des Bodens an dieser Stelle (nur Map.Ground, also ohne Bäume, Gebäude und Spieler)
    local function groundHeight(position)
        local map = workspace:FindFirstChild("Map")
        local ground = map and map:FindFirstChild("Ground")
        if not ground then return nil end
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Include
        params.FilterDescendantsInstances = { ground }
        local hit = workspace:Raycast(position + Vector3.new(0, 40, 0), Vector3.new(0, -120, 0), params)
        return hit and hit.Position.Y or nil
    end

    -- Verschiebung + Drehung von der Welt der Aufnahme in diese Welt (ohne Bodenhöhe)
    local function worldShift(spot)
        local now = getReference()
        return now and now * spot.ref:Inverse() or CFrame.new()
    end

    -- Punkt auf dem Boden und Lage des Teils in dieser Welt
    local function resolve(spot)
        local shift = worldShift(spot)
        local position = shift * spot.position
        local ground = groundHeight(position)
        if ground and math.abs(ground - position.Y) <= MAX_LIFT then
            position = Vector3.new(position.X, ground, position.Z)
        end
        local rot = shift.Rotation * spot.rot
        return position, rot + position + Vector3.new(0, spot.height, 0), rot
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

    -- noch nicht verbaute Blueprints dieses Teils im Inventar
    local function getBlueprints(name)
        local list = {}
        local inventory = Player:FindFirstChild("Inventory")
        for _, child in ipairs(inventory and inventory:GetChildren() or {}) do
            if child:GetAttribute("CraftedFrom") == name and not used[child] then list[#list + 1] = child end
        end
        return list
    end

    -- so viele müssen noch hingestellt werden / davon noch gekauft werden
    local function toPlace(item)
        if item.bench then return 0 end
        return math.max(0, item.need - math.max(#getBuilt(item.name), state.placed[item.name] or 0))
    end
    local function toBuy(item)
        if item.bench then return benchLevel() >= item.bench and 0 or 1 end
        local recipe = getRecipe(item.name)
        if recipe and recipe:GetAttribute("SoldOut") == true then return 0 end
        return math.max(0, toPlace(item) - #getBlueprints(item.name))
    end

    local function isDone(item)
        if toBuy(item) > 0 then return false end
        return toPlace(item) == 0 or #getBlueprints(item.name) == 0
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

    -- Text: wie viel Material bis zum letzten Teil noch fehlt
    local function materialText()
        local sum, unknown = {}, 0
        for _, item in ipairs(PLAN) do
            local count = toBuy(item)
            local recipe = count > 0 and getRecipe(item.name)
            if count > 0 and not recipe then unknown += 1 end
            for i, price in ipairs(PRICES) do
                local cost = recipe and tonumber(recipe:GetAttribute(price.recipe)) or 0
                sum[i] = (sum[i] or 0) + cost * count
            end
        end
        local lines = { "Material, das noch fehlt:" }
        for i, price in ipairs(PRICES) do
            local have = total(price.camp)
            lines[#lines + 1] = string.format("%s: %d (Lager %d von %d)",
                price.label, math.max(0, sum[i] - have), have, sum[i])
        end
        if unknown > 0 then lines[#lines + 1] = unknown .. " Teile ohne bekannten Preis" end
        return table.concat(lines, "\n")
    end

    -- Scrap, das für alle noch offenen Teile zusammen gebraucht wird
    local function scrapNeeded()
        local sum = 0
        for _, item in ipairs(PLAN) do
            local count = (fails[item.name] or 0) < MAX_FAILS and toBuy(item) or 0
            local recipe = count > 0 and getRecipe(item.name)
            if recipe then sum += count * (tonumber(recipe:GetAttribute("ScrapPrice")) or 0) end
        end
        return sum
    end

    -- Reicht das Scrap im Lager für alles: Essen und Betten zuerst. Sonst der Recycler früh.
    local planMode = "-"
    local function currentPlan()
        local need, have = scrapNeeded(), total("TotalScrap")
        if have >= need then
            planMode = string.format("Reihenfolge: Betten/Essen zuerst (Scrap %d/%d reicht)", have, need)
            return PLAN_ENOUGH_SCRAP
        end
        planMode = string.format("Reihenfolge: Recycler zuerst (Scrap %d/%d reicht nicht)", have, need)
        return PLAN
    end

    -- Gems of the Forest, die Auto Recycler liegen lassen muss. Fehlen dem nächsten Teil Cultist Gems, ist
    -- Recyceln genau richtig, dann wird nichts reserviert.
    function U.BuildReserve()
        if not Toggles.AutoBuild.Value or halted then return 0 end
        local sum, first = 0, true
        for _, item in ipairs(currentPlan()) do
            local count = (fails[item.name] or 0) < MAX_FAILS and toBuy(item) or 0
            local recipe = count > 0 and getRecipe(item.name)
            if recipe then
                if first and total("TotalGems") < (tonumber(recipe:GetAttribute("GemPrice")) or 0) then return 0 end
                first = false
                sum += count * (tonumber(recipe:GetAttribute("GreenGemPrice")) or 0)
            end
        end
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

    -- nächster freier Platz
    local function freeSpot(item)
        local spots = layout[item.name]
        if not spots or #spots == 0 then return nil end
        local taken, places = {}, {}
        for i, spot in ipairs(spots) do places[i] = worldShift(spot) * spot.pivot end
        for _, model in ipairs(getBuilt(item.name)) do
            local cf = U.CFrameOf(model)
            for i, at in ipairs(places) do
                if cf and not taken[i] and flatDistance(cf.Position, at) <= SAME_SPOT then
                    taken[i] = true
                    break
                end
            end
        end
        for i, spot in ipairs(spots) do
            if not taken[i] then return spot end
        end
        return nil
    end

    -- Das Feuer muss groß genug sein (gleiche Rechnung wie im Spielcode), PlaceAnywhere geht immer
    local function fireBigEnough(spot)
        local zone = U.Path(workspace, "Map", "Campground", "MainFire", "OuterTouchZone")
        local fire = U.GetCampfireCFrame()
        if spot.any or not (zone and fire) then return true end
        return flatDistance(resolve(spot), fire.Position) < (zone.Size.X + 14) / 2
    end

    local function distanceTo(position)
        local char = Player.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        return root and (root.Position - position).Magnitude or 0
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
    local function call(remote, ...)
        local args = table.pack(...)
        local done, reply = false, "keine Antwort"
        task.spawn(function()
            local ok, result
            if U.Call then
                ok, result = U.Call(remote, table.unpack(args, 1, args.n))
            else
                ok, result = pcall(function()
                    return remote:InvokeServer(table.unpack(args, 1, args.n))
                end)
            end
            if ok and type(result) == "table" then
                reply = result.Success and "ok" or tostring(result.Error)
            else
                reply = (ok and "" or "Fehler ") .. tostring(result)
            end
            done = true
        end)
        waitFor(CALL_TIMEOUT, function() return done end)
        return reply
    end

    -- dist = Entfernung beim Versuch. Von weit weg zählt es nicht als Fehlschlag, dann wird später neu versucht.
    local function fail(item, text, dist)
        lastResult = item.name .. ": " .. text
        U.Log("Build", lastResult, "Abstand", math.floor(dist))
        if dist > SURE_DIST then
            retry[item.name] = { dist = dist, at = os.clock() }
            return
        end
        fails[item.name] = (fails[item.name] or 0) + 1
        if fails[item.name] >= MAX_FAILS then
            halted = #getBlueprints(item.name) > 0
            Library:Notify("Auto Build: " .. (halted and "gestoppt, " or "überspringe ") .. lastResult, 10)
        end
    end

    local function buy(item, recipe)
        local remote = ReplicatedStorage:FindFirstChild("CraftItem", true)
        if not remote then return false, "CraftItem nicht gefunden" end
        local before, owned = wallet(), #getBlueprints(item.name)
        local reply = call(remote, item.name)
        local arrived = waitFor(BUY_WAIT, function()
            if item.bench then return benchLevel() >= item.bench end
            return #getBlueprints(item.name) > owned
        end)
        if not arrived and wasCharged(recipe, before) then
            halted = true -- bezahlt, aber nichts bekommen: auf keinen Fall noch einmal kaufen
            reply = "Material weg, aber nichts angekommen"
            Library:Notify("Auto Build: gestoppt, " .. item.name .. ": " .. reply, 10)
        end
        return arrived, reply
    end

    local function place(item, spot)
        local remote = ReplicatedStorage:FindFirstChild("RequestPlaceStructure", true)
        if not remote then return false, "RequestPlaceStructure nicht gefunden" end
        local blueprint = getBlueprints(item.name)[1]
        if not blueprint then return false, "kein Blueprint im Inventar" end
        local position, cf, rot = resolve(spot)
        local before = #getBuilt(item.name)
        used[blueprint] = true
        local reply = call(remote, blueprint, { Valid = true, CFrame = cf, Position = position }, rot, spot.any or nil)
        local built = waitFor(PLACE_WAIT, function() return #getBuilt(item.name) > before end)
        if not built then used[blueprint] = nil end
        return built, reply
    end

    local function benchDistance()
        local bench = U.Path(workspace, "Map", "Campground", "CraftingBench", "TouchZone")
        return bench and distanceTo(bench.Position) or 0
    end

    local function build(item, recipe)
        local name = item.name
        lastResult = "baue " .. name
        if toBuy(item) > 0 and #getBlueprints(name) == 0 then
            local dist = benchDistance()
            local ok, reply = buy(item, recipe)
            if not ok then
                lastResult = name .. ": " .. reply
                if not halted then fail(item, "Kauf ging nicht (Antwort: " .. reply .. ")", dist) end
                return
            end
            retry[name] = nil
            lastResult = name .. " gekauft"
        end
        if item.bench then return end

        local spot = freeSpot(item)
        local dist = distanceTo((resolve(spot)))
        local built, reply = place(item, spot)
        if built then
            state.placed[name] = math.max((state.placed[name] or 0) + 1, #getBuilt(name))
            fails[name], retry[name] = nil, nil
            lastResult = name .. " steht"
            U.Log("Build", lastResult)
        else
            fail(item, "nicht hingestellt, liegt im Inventar (Antwort: " .. reply .. ")", dist)
        end
    end

    -- nil = darf versuchen, sonst Text
    local function mustWait(item, spot)
        local last = retry[item.name]
        if not last then return nil end
        local position
        if #getBlueprints(item.name) > 0 then
            position = resolve(spot)
        else
            local bench = U.Path(workspace, "Map", "Campground", "CraftingBench", "TouchZone")
            position = bench and bench.Position
        end
        local dist = position and distanceTo(position) or 0
        if dist <= last.dist - CLOSER or os.clock() - last.at >= RETRY_AFTER then return nil end
        return string.format("geh näher ran: %s (%d studs weg)", item.name, dist)
    end

    ------------------------------------------------------------------
    -- Durchlauf
    ------------------------------------------------------------------
    local function summary()
        local done, noSpot, small, skipped = 0, {}, {}, {}
        for _, item in ipairs(PLAN) do
            if isDone(item) then
                done += 1
            elseif (fails[item.name] or 0) >= MAX_FAILS then
                skipped[#skipped + 1] = item.name
            elseif not item.bench then
                local spot = freeSpot(item)
                if not spot then
                    noSpot[#noSpot + 1] = item.name
                elseif not fireBigEnough(spot) then
                    small[#small + 1] = item.name
                end
            end
        end
        local text = string.format("fertig: %d/%d", done, #PLAN)
        if #noSpot > 0 then text ..= "\nPlatz fehlt: " .. table.concat(noSpot, ", ") end
        if #small > 0 then text ..= "\nwartet auf größeres Lagerfeuer: " .. table.concat(small, ", ") end
        if #skipped > 0 then text ..= "\nübersprungen: " .. table.concat(skipped, ", ") end
        return text
    end

    local function show(text) U.SetLabel(Status, text .. "\n" .. planMode .. "\n" .. summary()) end

    local function nearFire()
        local fire = U.GetCampfireCFrame()
        local char = Player.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        return fire and root and (root.Position - fire.Position).Magnitude <= MAX_FIRE_DIST
    end

    local function step()
        if halted then show("GESTOPPT, zum Weitermachen aus- und einschalten\n" .. lastResult) return end
        if not getTable() then show("Rezepte nicht gefunden") return end
        if not nearFire() then show("Pause: zu weit vom Lagerfeuer weg") return end
        -- 1) hinstellen, was schon im Inventar liegt  2) der Reihe nach kaufen, das erste offene Teil bestimmt,
        -- worauf gespart wird. Teile, die eine höhere Bench brauchen, werden übersprungen.
        local plan = currentPlan()
        local needsBench = nil
        for _, buying in ipairs({ false, true }) do
            for _, item in ipairs(plan) do
                local spot = not item.bench and freeSpot(item) or nil
                local blocked = (fails[item.name] or 0) >= MAX_FAILS
                    or not (item.bench or (spot and fireBigEnough(spot)))
                local recipe = getRecipe(item.name)
                local owned = #getBlueprints(item.name) > 0
                local tooLow = not owned and recipe and benchLevel() < (tonumber(recipe:GetAttribute("Tier")) or 1)
                if tooLow and not blocked and not isDone(item) then
                    needsBench = needsBench or item.name
                elseif not blocked and not isDone(item) and (owned or (buying and recipe)) then
                    if not owned then
                        local lack = missing(recipe)
                        if lack then
                            show("als Nächstes: " .. item.name .. " (" .. lack .. ")")
                            return
                        end
                    end
                    local waiting = mustWait(item, spot)
                    if waiting then show(waiting .. "\n" .. lastResult) return end
                    show("baue " .. item.name)
                    build(item, recipe)
                    show(lastResult)
                    return
                end
            end
        end
        if needsBench then show(needsBench .. " braucht eine höhere Crafting Bench") return end
        for _, item in ipairs(PLAN) do
            if not isDone(item) then show("gerade nichts möglich") return end
        end
        show("nichts mehr zu bauen")
    end

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local start = U.Loop("AutoBuild", function() return 1 end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Auto Build")
    Box:AddToggle("AutoBuild", {
        Text = "Auto Buy + Auto Place",
        Default = false,
        Tooltip = "Reicht das Scrap: erst Betten, Crock Pot und Farm Plots, dann der Rest. Sonst erst Bench-Stufen und Recycler. Blueprints im Inventar werden zuerst benutzt",
        Callback = function(v)
            if v then
                table.clear(fails)
                table.clear(retry)
                halted = false
                loadLayout()
                start()
            end
        end,
    })
    Status = Box:AddLabel("Auto Build: -", true)
    Material = Box:AddLabel("Material: -", true)
    show("bereit")

    ------------------------------------------------------------------
    -- Teleport zu den Wood Rain Storages
    ------------------------------------------------------------------
    local STORAGE = "Wood Rain Storage"
    local STORAGE_HEIGHT = 5.35  -- studs, Mittelpunkt des Storage über dem Boden
    local PAIR_DIST = 9          -- studs, so nah stehen zwei Storages höchstens, die ein Paar bilden (gemessen 6)
    local TP_LOAD_WAIT = 5       -- s, so lange bleibt man stehen, bis das Lager geladen ist

    local storages, storageNames = {}, {} -- [Name in der Liste] = CFrame
    local StorageStatus

    -- Zwei nahe Storages sind ein Paar, sortiert nach Abstand zum Lagerfeuer. Ist das Lager nicht geladen, bleibt
    -- die letzte Liste stehen, damit der Teleport auch von weit weg geht.
    local function refreshStorages()
        if not nearFire() then return end
        local fire = U.GetCampfireCFrame().Position
        local list, links, groups, inPair = {}, {}, {}, {}
        for _, model in ipairs(getBuilt(STORAGE)) do
            local cf = U.CFrameOf(model)
            if cf then list[#list + 1] = cf end
        end
        for i = 1, #list do
            for j = i + 1, #list do
                local dist = flatDistance(list[i].Position, list[j].Position)
                if dist <= PAIR_DIST then links[#links + 1] = { i, j, dist } end
            end
        end
        table.sort(links, function(a, b) return a[3] < b[3] end)
        local function addGroup(...)
            local group = { ... }
            table.sort(group, function(a, b)
                if math.abs(a.X - b.X) > 0.5 then return a.X < b.X end
                return a.Z < b.Z
            end)
            local middle = (group[1].Position + group[#group].Position) / 2
            groups[#groups + 1] = { list = group, dist = flatDistance(middle, fire) }
        end
        for _, link in ipairs(links) do
            local a, b = link[1], link[2]
            if not inPair[a] and not inPair[b] then
                inPair[a], inPair[b] = true, true
                addGroup(list[a], list[b])
            end
        end
        for i, cf in ipairs(list) do
            if not inPair[i] then addGroup(cf) end
        end
        table.sort(groups, function(a, b) return a.dist < b.dist end)

        table.clear(storages)
        local names, pairNo, singleNo = {}, 0, 0
        local function add(name, cf)
            names[#names + 1] = name
            storages[name] = cf
        end
        for _, group in ipairs(groups) do
            if #group.list == 2 then
                pairNo += 1
                add("Paar " .. pairNo .. " A", group.list[1])
                add("Paar " .. pairNo .. " B", group.list[2])
            else
                singleNo += 1
                add("Einzeln " .. singleNo, group.list[1])
            end
        end
        if table.concat(names, ",") ~= table.concat(storageNames, ",") then
            storageNames = names
            Options.StorageTarget:SetValues(names)
            U.SetLabel(StorageStatus, "Storages gefunden: " .. #names)
        end
    end

    -- Ziel mit Offsets, aus Sicht des Storage: vorne ist die Seite, an der man Holz einlegt / entnimmt
    local function storageGoal(cf)
        local front = cf.Rotation * Vector3.new(0, 0, 1)
        local side = cf.Rotation * Vector3.new(1, 0, 0)
        local forward = Options.StorageForward.Value
        local base = Vector3.new(cf.Position.X, cf.Position.Y - STORAGE_HEIGHT, cf.Position.Z)
        local goal = base + front * forward + side * Options.StorageSide.Value
            + Vector3.new(0, Options.StorageHeight.Value, 0)
        return CFrame.lookAt(goal, goal + front * (forward < 0 and 1 or -1)) -- Blick zum Storage
    end

    local function teleportToStorage()
        pcall(refreshStorages)
        local name = Options.StorageTarget.Value
        local cf = name and storages[name]
        local char = Player.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local humanoid = char and char:FindFirstChildOfClass("Humanoid")
        if not cf then
            Library:Notify(#storageNames == 0 and "Kein Wood Rain Storage gefunden" or "Erst ein Storage in der Liste auswählen", 4)
            return
        end
        if not (root and humanoid and humanoid.Health > 0) then
            Library:Notify("Storage-Teleport: dein Charakter fehlt", 4)
            return
        end
        humanoid.Sit = false
        root.CFrame = storageGoal(cf)
        root.AssemblyLinearVelocity = Vector3.zero
        U.SetLabel(StorageStatus, "zuletzt: " .. name)
        if #getBuilt(STORAGE) == 0 then -- Lager noch nicht geladen: nicht durch den Boden fallen
            root.Anchored = true
            waitFor(TP_LOAD_WAIT, function() return #getBuilt(STORAGE) > 0 end)
            root.Anchored = false
        end
    end

    local StorageBox = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Wood Rain Storage Teleport")
    StorageBox:AddDropdown("StorageTarget", {
        Text = "Storage",
        Values = {},
        AllowNull = true,
        Tooltip = "Paar 1 steht am nächsten am Lagerfeuer. A und B sind die zwei Storages eines Paars",
    })
    StorageBox:AddButton({ Text = "Hin teleportieren", Func = function() task.spawn(teleportToStorage) end })
    StorageBox:AddSlider("StorageForward", { Text = "Offset vor / zurück", Default = 3, Min = -15, Max = 15, Rounding = 1,
        Suffix = " studs", Tooltip = "3 = genau zwischen den beiden Storages eines Paars" })
    StorageBox:AddSlider("StorageSide", { Text = "Offset links / rechts", Default = 0, Min = -15, Max = 15, Rounding = 1, Suffix = " studs" })
    StorageBox:AddSlider("StorageHeight", { Text = "Offset Höhe über dem Boden", Default = 3, Min = 0, Max = 30, Rounding = 1, Suffix = " studs" })
    StorageStatus = StorageBox:AddLabel("Storages gefunden: 0", true)

    -- Zähler läuft immer mit, auch wenn Auto Build aus ist
    task.spawn(function()
        while not Library.Unloaded do
            pcall(function() U.SetLabel(Material, getTable() and materialText() or "Material: Rezepte nicht gefunden") end)
            pcall(refreshStorages)
            task.wait(1)
        end
    end)
end
