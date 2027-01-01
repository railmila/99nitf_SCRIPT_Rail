-- 99 Nights Hub | Modul: Live Recorder v2 (Luau, Obsidian UI)
-- Nimmt die ganze Zeit mit auf, was im Spiel passiert, und schreibt es nach
--   workspace/99NightsHub/dumps/live/<Start>_<Nr>.txt   (neue Datei alle 10 Minuten)
-- Ändert nichts am Spiel und sendet nichts ins Internet.
--
--   RAUS    Remote-Aufrufe an den Server mit Argumenten. [SCRIPT] = Executor, [SPIEL] = Spiel-Script
--   REIN    Nachrichten vom Server (OnClientEvent)
--   ITEM+ / ITEM-    Items in Workspace.Items erscheinen / verschwinden (mit Position)
--   CAMP    Attribute des Campgrounds (TotalGems, TotalGreenGems, TotalScrap, TotalWood ...)
--   WELT    Attribute von workspace (State, Tage ...), SecondsLeft wird ausgelassen
--   INV+ / INV- / INV   Inventar: Items rein / raus / Attribut geändert (z.B. NumberItems im Sack)
--   SPIELER+ / SPIELER-  Models unter dem Spieler (z.B. etwas steckt jetzt im Sack)
--   SKRIPT  Aufrufe der Hub-Module über U.Call (Core v7) mit Antwort des Servers. Diese laufen nicht über
--           __namecall und fehlten in v1 unter RAUS.
--   MARKE   per Button gesetzt, damit man Stellen wiederfindet
--   SUMME   jede Minute: wie oft jedes Remote lief (auch das, was gedrosselt wurde)
--
-- Drossel, damit der Recorder einen Langzeitlauf nicht bremst: pro Remote / Item-Name höchstens
-- 20 Detailzeilen pro Minute, Wichtiges (Gem, Bag, Sack, Scrap, Drag, Store, Drop, Plant, Recycle,
-- Craft ...) bis 300. Dateien werden gepuffert und alle 2 s angehängt. Es bleiben die neuesten 72 Dateien (~12 h).
-- Der eigene Name und die UserId werden durch ICH ersetzt.

return function(ctx)
    local Library, Toggles = ctx.Library, ctx.Toggles
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local Player = Players.LocalPlayer
    local U = ctx.Util or {}

    if type(writefile) ~= "function" then
        Library:Notify("Live Recorder: Executor kann keine Dateien schreiben", 6)
        return
    end

    local FOLDER = "99NightsHub/dumps/live"
    local ROTATE_SECONDS = 600
    local KEEP_FILES = 72
    local FLUSH_SECONDS = 2
    local LIMIT_NORMAL, LIMIT_IMPORTANT = 20, 300
    local IMPORTANT = { "gem", "bag", "sack", "scrap", "drag", "store", "drop", "plant", "recycl", "craft", "acorn",
        "cultist", "chest", "coin", "eat", "cook", "fuel", "burn", "skip" }

    local function signal(connection)
        pcall(function() Library:GiveSignal(connection) end)
        return connection
    end

    local function isImportant(name)
        name = string.lower(tostring(name))
        for _, word in ipairs(IMPORTANT) do
            if string.find(name, word, 1, true) then return true end
        end
        return false
    end

    ------------------------------------------------------------------
    -- Text
    ------------------------------------------------------------------
    local function fmt(n)
        if n ~= n or n == math.huge or n == -math.huge then return tostring(n) end
        if n == math.floor(n) then return string.format("%d", n) end
        return (string.format("%.2f", n))
    end
    local function vec(v) return fmt(v.X) .. "," .. fmt(v.Y) .. "," .. fmt(v.Z) end

    local function positionOf(object)
        local ok, position = pcall(function()
            if object:IsA("BasePart") then return object.Position end
            if object:IsA("Model") then return object:GetPivot().Position end
            return nil
        end)
        return ok and position or nil
    end

    local function pathOf(object)
        local names, current, depth = {}, object, 0
        while current and current ~= game and depth < 8 do
            table.insert(names, 1, current.Name)
            current = current.Parent
            depth += 1
        end
        local text = table.concat(names, "/")
        if current == nil then text = "(weg) " .. text end
        return text
    end

    local function describe(object)
        local ok, text = pcall(function()
            local position = positionOf(object)
            return pathOf(object) .. " [" .. object.ClassName .. "]" .. (position and (" @" .. vec(position)) or "")
        end)
        return ok and text or "<?>"
    end

    local function show(value, depth)
        depth = depth or 0
        local kind = typeof(value)
        if kind == "string" then
            if #value > 200 then return string.format("%q", string.sub(value, 1, 200)) .. "...(" .. #value .. ")" end
            return string.format("%q", value)
        elseif kind == "number" then
            return fmt(value)
        elseif kind == "Instance" then
            return "<" .. describe(value) .. ">"
        elseif kind == "Vector3" then
            return "V3(" .. vec(value) .. ")"
        elseif kind == "CFrame" then
            return "CF(" .. vec(value.Position) .. ")"
        elseif kind == "table" then
            if depth >= 3 then return "{...}" end
            local parts, count = {}, 0
            for key, entry in pairs(value) do
                count += 1
                if count > 20 then parts[#parts + 1] = "..." break end
                parts[#parts + 1] = "[" .. show(key, depth + 1) .. "]=" .. show(entry, depth + 1)
            end
            return "{" .. table.concat(parts, "; ") .. "}"
        end
        return kind == "nil" and "nil" or kind == "boolean" and tostring(value) or kind .. "(" .. tostring(value) .. ")"
    end

    local function showArgs(args)
        local parts = {}
        for i = 1, args.n do parts[i] = show(args[i]) end
        return #parts == 0 and "()" or table.concat(parts, " | ")
    end

    local function attributesText(object)
        local parts = {}
        local ok = pcall(function()
            for name, value in pairs(object:GetAttributes()) do parts[#parts + 1] = name .. "=" .. show(value) end
        end)
        if not ok then return "" end
        table.sort(parts)
        return "{" .. table.concat(parts, "; ") .. "}"
    end

    -- eigenen Namen / UserId ersetzen
    local anonymize
    do
        local list = {}
        local function add(text, label)
            text = tostring(text or "")
            if #text >= 3 then list[#list + 1] = { (string.gsub(text, "%p", "%%%0")), label } end
        end
        add(Player.UserId, "ICH_ID")
        add(Player.Name, "ICH")
        if Player.DisplayName ~= Player.Name then add(Player.DisplayName, "ICH") end
        table.sort(list, function(a, b) return #a[1] > #b[1] end)
        anonymize = function(text)
            for _, entry in ipairs(list) do text = string.gsub(text, entry[1], entry[2]) end
            return text
        end
    end

    ------------------------------------------------------------------
    -- Datei
    ------------------------------------------------------------------
    local startStamp = os.date("%Y-%m-%d_%H-%M-%S")
    local startedAt = os.clock()
    local fileNo, fileStartedAt = 1, os.clock()
    local buffer, lines = {}, 0
    local enabled = true

    pcall(function()
        for _, folder in ipairs({ "99NightsHub", "99NightsHub/dumps", FOLDER }) do
            if type(isfolder) == "function" and not isfolder(folder) and type(makefolder) == "function" then
                makefolder(folder)
            end
        end
    end)

    local function currentPath()
        return string.format("%s/%s_%03d.txt", FOLDER, startStamp, fileNo)
    end

    local function cleanupOld()
        if type(listfiles) ~= "function" or type(delfile) ~= "function" then return end
        pcall(function()
            local files = {}
            for _, path in ipairs(listfiles(FOLDER)) do
                if string.sub(path, -4) == ".txt" then files[#files + 1] = path end
            end
            table.sort(files) -- Namen beginnen mit Datum/Zeit -> älteste zuerst
            for i = 1, #files - KEEP_FILES do delfile(files[i]) end
        end)
    end

    local function flush()
        if #buffer == 0 then return end
        local chunk = table.concat(buffer, "\n") .. "\n"
        buffer = {}
        pcall(function()
            local path = currentPath()
            if type(appendfile) == "function" and type(isfile) == "function" and isfile(path) then
                appendfile(path, chunk)
            else
                local old = ""
                if type(isfile) == "function" and isfile(path) and type(readfile) == "function" then old = readfile(path) end
                writefile(path, old .. chunk)
            end
        end)
    end

    local function clock()
        local t = os.clock() - startedAt
        return string.format("%02d:%02d:%06.3f", t // 3600, (t % 3600) // 60, t % 60)
    end

    local function put(kind, text)
        if not enabled then return end
        lines += 1
        buffer[#buffer + 1] = anonymize(string.format("%s %-8s %s", clock(), kind, text))
    end

    ------------------------------------------------------------------
    -- Drossel pro Schlüssel und Minute
    ------------------------------------------------------------------
    local counts, detailed = {}, {}
    local function allow(key, important)
        counts[key] = (counts[key] or 0) + 1
        local n = (detailed[key] or 0) + 1
        detailed[key] = n
        return n <= (important and LIMIT_IMPORTANT or LIMIT_NORMAL)
    end

    local function summary()
        local parts = {}
        for key, count in pairs(counts) do
            local shown = math.min(detailed[key] or 0, count)
            parts[#parts + 1] = { key, count, shown }
        end
        table.sort(parts, function(a, b) return a[2] > b[2] end)
        local out = {}
        for i = 1, math.min(#parts, 40) do
            local p = parts[i]
            out[#out + 1] = p[1] .. " " .. p[2] .. (p[2] > p[3] and (" (" .. (p[2] - p[3]) .. " gedrosselt)") or "")
        end
        if #out > 0 then put("SUMME", table.concat(out, ", ")) end
        counts, detailed = {}, {}
    end

    ------------------------------------------------------------------
    -- Remote-Hook (einmal pro Sitzung, danach nur noch Senke tauschen)
    ------------------------------------------------------------------
    local genv = (getgenv and getgenv()) or _G
    local hook = genv.__99N_LiveHook
    if not hook then
        hook = { sink = nil, kinds = {} }
        genv.__99N_LiveHook = hook
        local wrap = type(newcclosure) == "function" and newcclosure or function(f) return f end
        local SEND = { FireServer = true, fireServer = true, InvokeServer = true, invokeServer = true }

        local function remember(self, method, ...)
            local sink = hook.sink
            if not sink then return end
            local own = type(checkcaller) == "function" and checkcaller() or false
            local source
            if not own and type(getcallingscript) == "function" then
                local ok, result = pcall(getcallingscript)
                if ok then source = result end
            end
            task.defer(sink, self, method, table.pack(...), own, source)
        end

        if type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" then
            local ok = pcall(function()
                local old
                old = hookmetamethod(game, "__namecall", wrap(function(self, ...)
                    if hook.sink then
                        local method = getnamecallmethod()
                        if SEND[method] and typeof(self) == "Instance" then remember(self, method, ...) end
                    end
                    return old(self, ...)
                end))
            end)
            if ok then table.insert(hook.kinds, "namecall") end
        end
    end

    hook.sink = function(remote, method, args, own, source)
        local name = remote.Name
        local important = isImportant(name) or isImportant(showArgs(args))
        if not allow("RAUS " .. name, important) then return end
        local who = own and "[SCRIPT]" or ("[SPIEL" .. (source and (" " .. tostring(source)) or "") .. "]")
        put("RAUS", string.format("%s %s:%s %s", who, name, method, showArgs(args)))
    end

    ------------------------------------------------------------------
    -- Server -> Client
    ------------------------------------------------------------------
    local hookedEvents = setmetatable({}, { __mode = "k" })
    local function watchRemote(object)
        if hookedEvents[object] then return end
        if not (object:IsA("RemoteEvent") or object:IsA("UnreliableRemoteEvent")) then return end
        hookedEvents[object] = true
        local name = object.Name
        local important = isImportant(name)
        signal(object.OnClientEvent:Connect(function(...)
            local args = table.pack(...)
            if not allow("REIN " .. name, important) then return end
            put("REIN", name .. " " .. showArgs(args))
        end))
    end
    for _, object in ipairs(ReplicatedStorage:GetDescendants()) do watchRemote(object) end
    signal(ReplicatedStorage.DescendantAdded:Connect(watchRemote))

    ------------------------------------------------------------------
    -- Items
    ------------------------------------------------------------------
    local items = workspace:FindFirstChild("Items") or workspace:WaitForChild("Items", 10)
    if items then
        signal(items.ChildAdded:Connect(function(item)
            local important = isImportant(item.Name)
            if not allow("ITEM+ " .. item.Name, important) then return end
            task.defer(function() -- Position ist erst nach dem Einfügen sicher da
                put("ITEM+", describe(item) .. (important and (" " .. attributesText(item)) or ""))
            end)
        end))
        signal(items.ChildRemoved:Connect(function(item)
            if not allow("ITEM- " .. item.Name, isImportant(item.Name)) then return end
            put("ITEM-", item.Name .. " -> " .. (item.Parent and pathOf(item.Parent) or "gelöscht"))
        end))
    end

    ------------------------------------------------------------------
    -- Attribute: Campground, workspace
    ------------------------------------------------------------------
    local function watchAttributes(object, kind, skip)
        signal(object.AttributeChanged:Connect(function(attribute)
            if skip and skip[attribute] then return end
            if not allow(kind .. " " .. attribute, true) then return end
            put(kind, attribute .. " = " .. show(object:GetAttribute(attribute)))
        end))
    end
    watchAttributes(workspace, "WELT", { SecondsLeft = true })

    task.spawn(function()
        local camp
        for _ = 1, 60 do
            camp = U.Path and U.Path(workspace, "Map", "Campground")
                or (workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Campground"))
            if camp then break end
            task.wait(1)
        end
        if camp then
            put("CAMP", "Start " .. attributesText(camp))
            watchAttributes(camp, "CAMP")
        end
    end)

    ------------------------------------------------------------------
    -- Inventar und Spieler
    ------------------------------------------------------------------
    local watchedInv = setmetatable({}, { __mode = "k" })
    local function watchInvItem(item)
        if watchedInv[item] then return end
        watchedInv[item] = true
        signal(item.AttributeChanged:Connect(function(attribute)
            if not allow("INV " .. item.Name .. "." .. attribute, true) then return end
            put("INV", item.Name .. "." .. attribute .. " = " .. show(item:GetAttribute(attribute)))
        end))
    end

    task.spawn(function()
        local inventory = Player:FindFirstChild("Inventory") or Player:WaitForChild("Inventory", 30)
        if not inventory then return end
        local names = {}
        for _, item in ipairs(inventory:GetChildren()) do
            names[#names + 1] = item.Name .. " " .. attributesText(item)
            watchInvItem(item)
        end
        put("INV", "Start: " .. table.concat(names, ", "))
        signal(inventory.ChildAdded:Connect(function(item)
            watchInvItem(item)
            put("INV+", item.Name .. " " .. attributesText(item))
        end))
        signal(inventory.ChildRemoved:Connect(function(item)
            put("INV-", item.Name)
        end))
    end)

    local SKIP_PLAYER = { PlayerGui = true, PlayerScripts = true, Backpack = false }
    local function underPlayerData(object)
        local top = object
        while top and top.Parent ~= Player do top = top.Parent end
        return top and not SKIP_PLAYER[top.Name]
    end
    signal(Player.DescendantAdded:Connect(function(object)
        if object:IsA("Model") and underPlayerData(object) then
            if allow("SPIELER+ " .. object.Name, isImportant(object.Name)) then
                put("SPIELER+", pathOf(object) .. " " .. attributesText(object))
            end
        end
    end))
    signal(Player.DescendantRemoving:Connect(function(object)
        if object:IsA("Model") and underPlayerData(object) then
            if allow("SPIELER- " .. object.Name, isImportant(object.Name)) then
                put("SPIELER-", pathOf(object))
            end
        end
    end))
    watchAttributes(Player, "ICH")

    ------------------------------------------------------------------
    -- Fremde Aufnahmen: andere Module können U.Record(kind, text) benutzen
    ------------------------------------------------------------------
    U.Record = function(kind, text) put(tostring(kind), tostring(text)) end

    U.OnCall = function(remote, args, result)
        local name = remote.Name
        if not allow("SKRIPT " .. name, isImportant(name) or isImportant(showArgs(args))) then return end
        local reply = {}
        for i = 2, result.n do reply[#reply + 1] = show(result[i]) end
        put("SKRIPT", string.format("%s %s -> %s %s", name, showArgs(args), result[1] and "ok" or "FEHLER",
            #reply > 0 and table.concat(reply, " | ") or "(keine Antwort)"))
    end

    ------------------------------------------------------------------
    -- Taktgeber: puffern, rotieren, zusammenfassen
    ------------------------------------------------------------------
    local marks = 0
    local alive = true
    put("START", string.format("Server %s, Place %d, Hooks: %s, checkcaller: %s", game.JobId, game.PlaceId,
        table.concat(hook.kinds, "+"), tostring(type(checkcaller) == "function")))

    task.spawn(function()
        local nextSummary = os.clock() + 60
        cleanupOld()
        while alive and not Library.Unloaded do
            task.wait(FLUSH_SECONDS)
            local toggle = Toggles.LiveRecorder
            enabled = not toggle or toggle.Value
            if os.clock() >= nextSummary then
                nextSummary = os.clock() + 60
                summary()
            end
            flush()
            if os.clock() - fileStartedAt >= ROTATE_SECONDS then
                fileNo += 1
                fileStartedAt = os.clock()
                cleanupOld()
            end
        end
    end)

    Library:OnUnload(function()
        alive = false
        put("ENDE", "Hub entladen")
        summary()
        flush()
        if hook.sink then hook.sink = nil end
        if U.Record then U.Record = nil end
        if U.OnCall then U.OnCall = nil end
    end)

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Box = (ctx.Tabs.Performance or ctx.Tabs.Main):AddRightGroupbox("Live Recorder")
    Box:AddToggle("LiveRecorder", {
        Text = "Dauernd aufnehmen",
        Default = true,
        Tooltip = "Schreibt nach workspace/99NightsHub/dumps/live/ (neue Datei alle 10 min, die neuesten 72 bleiben)",
    })
    Box:AddButton({ Text = "Markierung setzen", Func = function()
        marks += 1
        put("MARKE", "=== Markierung " .. marks .. " ===")
        flush()
        Library:Notify("Live Recorder: Markierung " .. marks, 3)
    end })
    local Status = Box:AddLabel("Live Recorder: -", true)
    task.spawn(function()
        while alive and not Library.Unloaded do
            if U.SetLabel then
                U.SetLabel(Status, string.format("Datei %s\n%d Zeilen, Hooks: %s", currentPath():match("[^/]+$"),
                    lines, #hook.kinds > 0 and table.concat(hook.kinds, "+") or "keine (nur REIN/Items)"))
            end
            task.wait(2)
        end
    end)
end
