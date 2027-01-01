-- 99 Nights Hub | Modul: Long Run v2 (Luau, Obsidian UI)
-- Braucht das Core-Modul (v5 für die Loop-Statistik, läuft aber auch mit älterem Core).
-- Ziel: einen Server so lange wie möglich am Laufen halten.
--
--   Anti-AFK      Roblox wirft nach 20 Minuten ohne Eingabe raus (Fehler 267). Bei Player.Idled wird ein
--                 virtueller Klick geschickt, zusätzlich werden die Idled-Verbindungen abgeschaltet,
--                 wenn der Executor getconnections kann.
--   Lauf-Log      Schreibt jede Minute eine Zeile nach 99NightsHub/longrun/<Start>.txt:
--                 Laufzeit, Tag, Tag/Nacht, Leben, Hunger, Speicher, FPS, Ping, Items, Loop-Fehler.
--                 Fehler aus U.Log, Skriptfehler aus dem LogService und die Fehlermeldung beim
--                 Rauswurf landen sofort in der Datei. So sieht man nach dem Test, woran ein Lauf endete.
--   Server-Schutz Regler für die Drossel im Core v6: Remote-Aufrufe, Item-Teleports und Kill-Aura-Treffer
--                 pro Sekunde (alle Module zusammen). Das Log zeigt, wie viele Aufrufe warten mussten oder verworfen wurden.
--   Auto Rejoin   Kommt ein Fehler-Fenster (Kick, Verbindung verloren), wird versucht, demselben Server
--                 wieder beizutreten. Klappt nicht bei jedem Server (reservierte Server lassen das oft nicht zu).
--                 Damit danach alles wieder läuft: Main in den autoexec-Ordner legen und eine Autoload-Config speichern.

return function(ctx)
    local Library, Toggles = ctx.Library, ctx.Toggles
    local Players = game:GetService("Players")
    local Stats = game:GetService("Stats")
    local LogService = game:GetService("LogService")
    local GuiService = game:GetService("GuiService")
    local TeleportService = game:GetService("TeleportService")
    local RunService = game:GetService("RunService")
    local Player = Players.LocalPlayer
    local U = ctx.Util
    if not (U and U.Path and U.SetLabel) then
        Library:Notify("Long Run: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    -- Signale über den eigenen ctx anmelden, damit "Module neu laden" sie sauber trennt
    local function signal(connection)
        pcall(function() Library:GiveSignal(connection) end)
        return connection
    end

    local LOG_FOLDER = "99NightsHub/longrun"
    local LOG_INTERVAL = 60       -- s zwischen zwei Statuszeilen
    local MAX_FILE_LINES = 20000  -- danach wird eine neue Datei angefangen
    local REJOIN_DELAY = 5        -- s nach dem Fehler-Fenster
    local REJOIN_TRIES = 5

    local startedAt = os.clock()
    local startStamp = os.date("%Y-%m-%d_%H-%M-%S")
    local fileIndex, fileLines = 1, 0
    local afkPrevented = 0
    local alive = true
    local Status

    ------------------------------------------------------------------
    -- Datei
    ------------------------------------------------------------------
    local canWrite = type(writefile) == "function"
    local function filePath()
        local suffix = fileIndex > 1 and ("_" .. fileIndex) or ""
        return string.format("%s/%s_%s%s.txt", LOG_FOLDER, startStamp, tostring(game.JobId):sub(1, 8), suffix)
    end

    if canWrite then
        pcall(function()
            if type(isfolder) == "function" and type(makefolder) == "function" then
                if not isfolder("99NightsHub") then makefolder("99NightsHub") end
                if not isfolder(LOG_FOLDER) then makefolder(LOG_FOLDER) end
            end
        end)
    end

    local function clock()
        local t = math.floor(os.clock() - startedAt)
        return string.format("%02d:%02d:%02d", t // 3600, (t % 3600) // 60, t % 60)
    end

    local function write(kind, text)
        if not canWrite then return end
        local toggle = Toggles.LongRunLog
        if toggle and not toggle.Value and kind ~= "ENDE" then return end
        local line = string.format("%s +%s %-6s %s\n", os.date("%H:%M:%S"), clock(), kind, text)
        pcall(function()
            local path = filePath()
            if type(appendfile) == "function" and (type(isfile) ~= "function" or isfile(path)) then
                appendfile(path, line)
            else
                local old = ""
                if type(isfile) == "function" and isfile(path) and type(readfile) == "function" then
                    old = readfile(path)
                end
                writefile(path, old .. line)
            end
        end)
        fileLines += 1
        if fileLines >= MAX_FILE_LINES then
            fileIndex += 1
            fileLines = 0
        end
    end

    ------------------------------------------------------------------
    -- Messwerte
    ------------------------------------------------------------------
    local function hunger()
        local bar = U.Path(Player:FindFirstChild("PlayerGui"), "Interface", "StatBars", "HungerBar", "Bar")
        return bar and math.floor(math.clamp(bar.Size.X.Scale, 0, 1) * 100 + 0.5)
    end

    local frames, fps = 0, 0
    local fpsSince = os.clock()
    signal(RunService.Heartbeat:Connect(function()
        frames += 1
        local now = os.clock()
        if now - fpsSince >= 5 then
            fps = math.floor(frames / (now - fpsSince) + 0.5)
            frames, fpsSince = 0, now
        end
    end))

    local function ping()
        local ok, value = pcall(function() return Player:GetNetworkPing() * 1000 end)
        return ok and math.floor(value) or nil
    end

    local function itemCount()
        local items = U.Items or workspace:FindFirstChild("Items")
        return items and #items:GetChildren() or nil
    end

    local function activeToggles()
        local on = {}
        for id, toggle in pairs(Toggles) do
            if type(id) == "string" and id:sub(1, 4) == "Auto" and type(toggle) == "table" and toggle.Value == true then
                table.insert(on, id)
            end
        end
        table.sort(on)
        return on
    end

    local lastLoopSnapshot = {}
    local function loopChanges()
        local parts = {}
        for id, s in pairs(U.LoopStats or {}) do
            local prev = lastLoopSnapshot[id] or { errors = 0, hangs = 0 }
            local newErrors, newHangs = s.errors - prev.errors, s.hangs - prev.hangs
            if newErrors > 0 or newHangs > 0 then
                table.insert(parts, string.format("%s: %d Fehler, %d hängend (%s)", id, newErrors, newHangs,
                    tostring(s.lastError):sub(1, 120)))
            end
            lastLoopSnapshot[id] = { errors = s.errors, hangs = s.hangs }
        end
        return parts
    end

    local lastCalls, lastItems, lastStatAt = 0, 0, os.clock()
    local function remoteLine()
        local st = U.RemoteStats
        if not st then return "Drossel: Core zu alt" end
        local now = os.clock()
        local dt = math.max(now - lastStatAt, 1)
        local text = string.format("Remotes %.1f/s, Items %.1f/s | gewartet %d, verworfen %d, offen %d, Timeouts %d",
            (st.calls - lastCalls) / dt, (st.items - lastItems) / dt, st.waited, st.dropped,
            U.OpenInvokes and U.OpenInvokes() or 0, st.timeouts)
        lastCalls, lastItems, lastStatAt = st.calls, st.items, now
        return text
    end

    local function statusLine()
        local char = Player.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        local mem = math.floor(Stats:GetTotalMemoryUsageMb())
        local lua = math.floor(gcinfo() / 1024)
        return string.format(
            "Tag %s (%s, noch %ss) | Leben %s | Hunger %s%% | Speicher %d MB, Lua %d MB | FPS %d | Ping %s ms | Items %s | Spieler %d | Flug %s | AFK verhindert %d",
            tostring(workspace:GetAttribute("RealDayCounter") or "?"),
            tostring(workspace:GetAttribute("State") or "?"),
            tostring(workspace:GetAttribute("SecondsLeft") and math.floor(workspace:GetAttribute("SecondsLeft")) or "?"),
            hum and tostring(math.floor(hum.Health)) or "kein Charakter",
            tostring(hunger() or "?"),
            mem, lua, fps, tostring(ping() or "?"), tostring(itemCount() or "?"),
            #Players:GetPlayers(), U.Flying and "ja" or "nein", afkPrevented)
    end

    ------------------------------------------------------------------
    -- Anti-AFK
    ------------------------------------------------------------------
    local VirtualUser = game:GetService("VirtualUser")
    local idledDisabled = false
    local idledConnection

    local function onIdled(seconds)
        local toggle = Toggles.AntiAfk
        if not (alive and toggle and toggle.Value) then return end
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
        afkPrevented += 1
        write("AFK", string.format("Idled nach %d s, virtueller Klick gesendet", math.floor(seconds or 0)))
    end

    local function connectIdled()
        if idledConnection then pcall(function() idledConnection:Disconnect() end) end
        idledConnection = signal(Player.Idled:Connect(onIdled))
    end
    connectIdled()

    -- Fremde Idled-Verbindungen (der AFK-Kick des Spiels/CoreScripts) abschalten.
    -- Dabei würde auch unsere eigene erwischt, darum danach neu verbinden.
    local function disableIdled()
        if idledDisabled or type(getconnections) ~= "function" then return end
        local count = 0
        pcall(function()
            for _, connection in ipairs(getconnections(Player.Idled)) do
                if connection.Function ~= onIdled then
                    if connection.Disable then
                        connection:Disable()
                    elseif connection.Disconnect then
                        connection:Disconnect()
                    end
                    count += 1
                end
            end
        end)
        idledDisabled = true
        connectIdled()
        write("AFK", count .. " Idled-Verbindungen abgeschaltet")
    end

    ------------------------------------------------------------------
    -- Fehler mitschreiben
    ------------------------------------------------------------------
    -- U.Log umleiten: alles mit "Fehler"/"Watchdog" geht zusätzlich in die Datei
    local originalLog = U.Log
    U.Log = function(tag, ...)
        if originalLog then originalLog(tag, ...) end
        local parts = table.pack(...)
        for i = 1, parts.n do parts[i] = tostring(parts[i]) end
        local text = table.concat(parts, " ", 1, parts.n)
        if text:find("Fehler") or text:find("Watchdog") or text:find("nicht erreicht") then
            write("FEHLER", "[" .. tostring(tag) .. "] " .. text:sub(1, 400))
        end
    end

    local seenErrors = {}
    signal(LogService.MessageOut:Connect(function(message, messageType)
        if messageType ~= Enum.MessageType.MessageError then return end
        local key = message:sub(1, 200)
        local count = (seenErrors[key] or 0) + 1
        seenErrors[key] = count
        -- gleiche Meldung nur 1., 10., 100. ... Mal schreiben
        if count == 1 or count == 10 or count == 100 or count % 1000 == 0 then
            write("SKRIPT", string.format("(%dx) %s", count, message:sub(1, 400)))
        end
    end))
    U.RegisterCleanup(function()
        local n = 0
        for _ in pairs(seenErrors) do n += 1 end
        if n > 500 then seenErrors = {} end
    end)

    ------------------------------------------------------------------
    -- Rauswurf erkennen + Auto Rejoin
    ------------------------------------------------------------------
    local rejoining = false

    local function rejoin(reason)
        if rejoining then return end
        local toggle = Toggles.AutoRejoin
        if not (toggle and toggle.Value) then return end
        rejoining = true
        task.spawn(function()
            for attempt = 1, REJOIN_TRIES do
                task.wait(REJOIN_DELAY * attempt)
                write("REJOIN", string.format("Versuch %d/%d, Server %s", attempt, REJOIN_TRIES, game.JobId))
                local ok, err = pcall(function()
                    TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, Player)
                end)
                if not ok then write("REJOIN", "Fehler: " .. tostring(err)) end
            end
            write("REJOIN", "aufgegeben")
            rejoining = false
        end)
    end

    local kicked = false
    local function onError(message)
        if kicked or not message or message == "" then return end
        kicked = true
        write("ENDE", "Fehler-Fenster: " .. tostring(message))
        write("ENDE", statusLine())
        rejoin(message)
    end

    pcall(function()
        signal(GuiService.ErrorMessageChanged:Connect(function()
            onError(GuiService:GetErrorMessage())
        end))
    end)
    pcall(function()
        local overlay = game:GetService("CoreGui"):FindFirstChild("RobloxPromptGui")
        overlay = overlay and overlay:FindFirstChild("promptOverlay")
        if overlay then
            signal(overlay.ChildAdded:Connect(function(child)
                if child.Name ~= "ErrorPrompt" then return end
                task.wait(0.5)
                local text
                pcall(function()
                    for _, d in ipairs(child:GetDescendants()) do
                        if d:IsA("TextLabel") and #d.Text > 20 then text = d.Text break end
                    end
                end)
                onError(text or GuiService:GetErrorMessage() or "ErrorPrompt")
            end))
        end
    end)

    signal(TeleportService.TeleportInitFailed:Connect(function(_, result, message)
        write("REJOIN", string.format("Teleport fehlgeschlagen: %s %s", tostring(result), tostring(message)))
    end))

    ------------------------------------------------------------------
    -- Status-Schleife
    ------------------------------------------------------------------
    local lastDay = workspace:GetAttribute("RealDayCounter")
    local lastToggles = ""

    task.spawn(function()
        write("START", string.format("Server %s, Place %d, Spieler %s, Executor %s",
            game.JobId, game.PlaceId, Player.Name,
            (type(identifyexecutor) == "function" and tostring((identifyexecutor()))) or "?"))
        local nextLine = 0
        while alive and not Library.Unloaded do
            if Toggles.AntiAfk and Toggles.AntiAfk.Value then disableIdled() end

            local day = workspace:GetAttribute("RealDayCounter")
            if day ~= lastDay then
                write("TAG", string.format("Tag %s -> %s", tostring(lastDay), tostring(day)))
                lastDay = day
            end

            if os.clock() >= nextLine then
                nextLine = os.clock() + LOG_INTERVAL
                write("STATUS", statusLine())
                write("LAST", remoteLine())
                local on = table.concat(activeToggles(), ", ")
                if on ~= lastToggles then
                    write("AN", on == "" and "(keine Auto-Module an)" or on)
                    lastToggles = on
                end
                for _, text in ipairs(loopChanges()) do write("LOOP", text) end
            end

            U.SetLabel(Status, string.format(
                "Laufzeit %s | Tag %s\nAFK verhindert: %d | Speicher %d MB\nLog: %s",
                clock(), tostring(day or "?"), afkPrevented, math.floor(Stats:GetTotalMemoryUsageMb()),
                canWrite and (Toggles.LongRunLog and Toggles.LongRunLog.Value and filePath() or "aus") or "writefile fehlt"))
            task.wait(1)
        end
    end)

    Library:OnUnload(function()
        alive = false
        U.Log = originalLog
        write("ENDE", "Hub entladen nach " .. clock())
    end)

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Box = (ctx.Tabs.Performance or ctx.Tabs.Main):AddLeftGroupbox("Long Run")
    Box:AddToggle("AntiAfk", {
        Text = "Anti-AFK",
        Default = true,
        Tooltip = "Verhindert den Rauswurf nach 20 Minuten ohne Eingabe",
        Callback = function(v) if v then disableIdled() end end,
    })
    Box:AddToggle("LongRunLog", {
        Text = "Lauf-Log schreiben",
        Default = true,
        Tooltip = "Jede Minute eine Statuszeile nach workspace/99NightsHub/longrun/",
    })
    Box:AddToggle("AutoRejoin", {
        Text = "Auto Rejoin (gleicher Server)",
        Default = false,
        Tooltip = "Nach Kick oder Verbindungsabbruch demselben Server wieder beitreten. Klappt nicht bei jedem Server",
    })
    Box:AddButton({ Text = "Statuszeile jetzt schreiben", Func = function()
        write("STATUS", statusLine())
        Library:Notify("Long Run: " .. (canWrite and filePath() or "writefile fehlt"), 5)
    end })
    Status = Box:AddLabel("Long Run: -", true)

    -- Server-Schutz: Regler für die Drossel im Core
    local Guard = (ctx.Tabs.Performance or ctx.Tabs.Main):AddLeftGroupbox("Server-Schutz")
    local function rateSlider(id, pot, text, default, min, max, tip)
        Guard:AddSlider(id, {
            Text = text, Default = default, Min = min, Max = max, Rounding = 0, Suffix = "/s", Tooltip = tip,
            Callback = function(v) if U.Rates then U.Rates[pot] = v end end,
        })
        if U.Rates then U.Rates[pot] = default end
    end
    rateSlider("GuardRemoteRate", "remote", "Remote-Aufrufe", 50, 10, 120,
        "Alle Module zusammen. Weniger = weniger Last auf dem Server, Module werden etwas langsamer")
    rateSlider("GuardItemRate", "item", "Item-Teleports", 10, 2, 30,
        "So viele Items werden pro Sekunde bewegt (Holz, Scrap, Fuel, Bring Item ...). Jedes Item ist Physik auf dem Server")
    rateSlider("GuardAuraRate", "aura", "Kill-Aura-Treffer", 15, 5, 60,
        "Alle Treffer der Kill Aura zusammen. Was darüber liegt, wird verworfen statt gestaut")
    Guard:AddSlider("GuardMaxOpen", {
        Text = "Offene InvokeServer", Default = 6, Min = 2, Max = 20, Rounding = 0,
        Tooltip = "So viele Server-Anfragen dürfen gleichzeitig auf Antwort warten",
        Callback = function(v) U.MaxInFlight = v end,
    })
    U.MaxInFlight = 6
end
