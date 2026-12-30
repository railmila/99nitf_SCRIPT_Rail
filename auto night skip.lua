-- 99 Nights Hub | Modul: Auto Night Skip v4 (Luau, Obsidian UI)
-- Braucht das Core-Modul und einen gebauten Temporal Accelerometer.
-- Löst die Maschine pro Tag einmal aus, X Sekunden bevor die Nacht startet.
--
-- Aus den Dumps bekannt:
--   workspace-Attribute: State ("Day"/"Night"), SecondsLeft, RealDayCounter, StoryDayCounter
--   Maschine: Kind von workspace.Structures mit Attribut Interaction = "NightSkipMachine"
--   Remote:   RequestActivateNightSkipMachine (RemoteEvent)
--   Gems:     workspace.Map.Campground, Attribut TotalGems
-- v4: lernt den Remote-Aufruf wie der Auto Recycler: einmal selbst E an der Maschine drücken. Der Aufruf des Spiels
--     wird mitgelesen und übernommen, wenn die Maschine reagiert (Gem weg, Attribut geändert) oder die Nacht ausfällt.
--     Danach wird genau dieser Aufruf wiederholt, ohne Prompt. Gespeichert in 99NightsHub/nightskip.json.
--     Fällt eine Nacht damit nicht aus, wird wieder der E-Prompt benutzt, bis neu gelernt wurde.
-- v3: löst den E-Prompt der Maschine aus, ohne den Spieler zu teleportieren (U.PressPrompt aus Core).
--     Der Remote allein wird nur noch geschickt, wenn sich der Prompt nicht drücken lässt.
-- Pro Tag gibt es einen automatischen Versuch, damit keine Gems doppelt verbraucht werden. Nur wenn der aus der
-- Ferne kam und das Spiel nicht reagiert hat, folgt ein zweiter, sobald du selbst an der Maschine stehst.
-- Ob es geklappt hat, zeigt der Tageswechsel: neuer Tag ohne Nacht = übersprungen.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local HttpService = game:GetService("HttpService")
    local U = ctx.Util
    if not (U and U.Loop and U.DistanceTo) then
        Library:Notify("Auto Night Skip: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    local REMOTE_NAME = "RequestActivateNightSkipMachine"
    local FILE = "99NightsHub/nightskip.json"
    local REACTION_TIME = 3     -- s, so lange wird auf eine Reaktion des Spiels gewartet
    local NIGHT_CONFIRM = 8     -- s Nacht am Stück = Nacht wurde nicht übersprungen

    local NEAR = 12             -- studs, bis hier gilt man als "an der Maschine"
    local triedDay = nil        -- Tag, an dem zuletzt ausgelöst wurde
    local retryNear = false     -- letzter Versuch kam aus der Ferne und blieb ohne Reaktion
    local pending = nil         -- { day, method } bis zum Tageswechsel
    local nightSince = nil
    local skipped, failed = 0, 0
    local lastResult = "-"
    local learned = nil         -- { n = Anzahl Argumente, args = { { t = ..., v = ... } } }
    local learnedBad = false    -- gelernter Aufruf hat eine Nacht nicht verhindert
    local busy = false
    local Status

    local function dayKey()
        return tostring(workspace:GetAttribute("RealDayCounter")) .. "/" .. tostring(workspace:GetAttribute("StoryDayCounter"))
    end

    local function getGems()
        local camp = U.Path(workspace, "Map", "Campground")
        return camp and camp:GetAttribute("TotalGems")
    end

    local function findMachine()
        local structures = workspace:FindFirstChild("Structures")
        if not structures then return nil end
        for _, child in ipairs(structures:GetChildren()) do
            if child:GetAttribute("Interaction") == "NightSkipMachine" then return child end
        end
        return nil
    end

    local function attributesOf(machine)
        local attrs = {}
        for name, value in pairs(machine:GetAttributes()) do
            attrs[#attrs + 1] = tostring(name) .. "=" .. tostring(value)
        end
        table.sort(attrs)
        return table.concat(attrs, ";")
    end

    -- Zustand der Maschine als Text, um eine Reaktion des Spiels zu erkennen
    local function signature(machine)
        return "gems=" .. tostring(getGems()) .. ";" .. attributesOf(machine)
    end

    local function waitForReaction(machine, before, startDay)
        local t0 = os.clock()
        while os.clock() - t0 < REACTION_TIME do
            task.wait(0.1)
            if dayKey() ~= startDay then return true end
            if not machine.Parent then return false end
            local now = signature(machine)
            if now ~= before then
                U.Log("NightSkip", "Reaktion:", before, "->", now)
                return true
            end
        end
        return false
    end

    ------------------------------------------------------------------
    -- Lernen: liest nur mit, ändert nichts
    ------------------------------------------------------------------
    local function encode(value)
        local kind = typeof(value)
        if kind == "string" or kind == "number" or kind == "boolean" then return { t = "value", v = value } end
        if kind == "nil" then return { t = "nil" } end
        if kind == "Instance" and value == findMachine() then return { t = "machine" } end
        return nil
    end

    local function saveLearned()
        if type(writefile) ~= "function" then return end
        pcall(function() writefile(FILE, HttpService:JSONEncode(learned or {})) end)
    end

    pcall(function()
        if type(readfile) ~= "function" or not isfile(FILE) then return end
        local data = HttpService:JSONDecode(readfile(FILE))
        if type(data.n) == "number" and type(data.args) == "table" then learned = data end
    end)

    local env = (getgenv and getgenv()) or _G
    local state = env.__99Nights_NightSkip
    if not state then
        state = { installed = false }
        env.__99Nights_NightSkip = state
    end
    state.remote = ReplicatedStorage:FindFirstChild(REMOTE_NAME, true)
    state.call = nil

    if not state.installed and type(hookmetamethod) == "function" and type(newcclosure) == "function"
        and type(getnamecallmethod) == "function" then
        state.installed = pcall(function()
            local old
            old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
                if state.remote and self == state.remote and getnamecallmethod() == "FireServer"
                    and not (checkcaller and checkcaller()) then
                    state.call = { args = table.pack(...), before = state.sample }
                end
                return old(self, ...)
            end))
        end)
    end

    local function takeSample()
        local machine = findMachine()
        return { day = dayKey(), gems = getGems(), attributes = machine and attributesOf(machine) }
    end

    local function acceptCall(call)
        local data = { n = call.args.n, args = {} }
        for i = 1, call.args.n do
            local entry = encode(call.args[i])
            if not entry then
                Library:Notify("Auto Night Skip: Argument " .. i .. " (" .. typeof(call.args[i])
                    .. ") kann nicht gelernt werden, der E-Prompt bleibt aktiv", 8)
                return
            end
            data.args[i] = entry
        end
        learned, learnedBad = data, false
        saveLearned()
        Library:Notify("Auto Night Skip: Aufruf gelernt", 6)
    end

    local learnNight = nil
    local function learnStep()
        local call = state.call
        local now = takeSample()
        if not call then
            state.sample, learnNight = now, nil
            return
        end
        local before = call.before or now
        call.before = before
        if workspace:GetAttribute("State") == "Night" then
            learnNight = learnNight or os.clock()
        end
        local reacted = now.day ~= before.day
            or (now.gems and before.gems and now.gems < before.gems)
            or (now.attributes and before.attributes and now.attributes ~= before.attributes)
        if reacted then
            state.call = nil
            acceptCall(call)
        elseif learnNight and os.clock() - learnNight > NIGHT_CONFIRM then
            state.call = nil
            Library:Notify("Auto Night Skip: Aufruf gesehen, aber die Maschine hat nicht reagiert: nicht übernommen", 8)
        end
    end

    task.spawn(function()
        while not Library.Unloaded and env.__99Nights_NightSkip == state do
            if state.installed and (not learned or learnedBad) then pcall(learnStep) end
            task.wait(0.25)
        end
    end)

    local function fireLearned(machine)
        local remote = ReplicatedStorage:FindFirstChild(REMOTE_NAME, true)
        if not remote then return false end
        local args = {}
        for i = 1, learned.n do
            local entry = learned.args[i]
            if entry.t == "machine" then args[i] = machine else args[i] = entry.v end
        end
        return (pcall(remote.FireServer, remote, table.unpack(args, 1, learned.n)))
    end

    local function fireRemote(machine)
        local remote = ReplicatedStorage:FindFirstChild(REMOTE_NAME, true)
        if not remote then return false end
        if remote:IsA("RemoteFunction") then
            task.spawn(function() pcall(remote.InvokeServer, remote, machine) end)
            return true
        end
        return (pcall(remote.FireServer, remote, machine))
    end

    -- gibt true zurück, wenn etwas gesendet wurde
    local function activate()
        if busy then return false end
        local machine = findMachine()
        if not machine then
            lastResult = "keine Maschine gefunden (nicht gebaut oder nicht geladen)"
            return false
        end
        busy = true
        local ok, sent = pcall(function()
            local day = dayKey()
            local before = signature(machine)
            local distance = U.DistanceTo(machine) or math.huge
            local any, method, reacted = false, nil, false

            local useLearned = learned ~= nil and not learnedBad
            local pressed, note = false, nil
            if not useLearned then
                pressed, note = U.PressPrompt(machine, {
                    reacted = function() return dayKey() ~= day or signature(machine) ~= before end,
                })
            end
            if useLearned then
                if fireLearned(machine) then
                    any, method = true, "Gelernter Aufruf"
                    reacted = waitForReaction(machine, before, day)
                end
            elseif pressed then
                any, method = true, "E-Prompt (" .. note .. ")"
                reacted = waitForReaction(machine, before, day)
            elseif machine.Parent and dayKey() == day and fireRemote(machine) then
                any, method = true, "Remote, weil: " .. tostring(note)
                reacted = waitForReaction(machine, before, day)
            end
            if any then
                pending = { day = day, method = method, learned = useLearned }
                retryNear = not reacted and distance > NEAR
                lastResult = string.format("%s, %d studs entfernt: %s", method, math.floor(distance),
                    reacted and "Spiel hat reagiert" or "gesendet, keine Reaktion erkannt")
            else
                lastResult = "weder E-Prompt noch Remote nutzbar"
            end
            return any
        end)
        busy = false
        if not ok then
            lastResult = "Fehler: " .. tostring(sent)
            return false
        end
        U.Log("NightSkip", lastResult)
        return sent
    end

    -- Ergebnis am Tageswechsel bestimmen
    local function track()
        if workspace:GetAttribute("State") == "Night" then
            nightSince = nightSince or os.clock()
            if pending and os.clock() - nightSince > NIGHT_CONFIRM then
                failed += 1
                if pending.learned then learnedBad = true end
                lastResult = "Nacht wurde NICHT übersprungen (" .. pending.method .. ")"
                Library:Notify("Auto Night Skip: " .. lastResult, 6)
                pending = nil
            end
        else
            nightSince = nil
            if pending and dayKey() ~= pending.day then
                skipped += 1
                lastResult = "Nacht übersprungen (" .. pending.method .. ")"
                pending = nil
            end
        end
    end

    local function step()
        track()
        local state = workspace:GetAttribute("State")
        local left = tonumber(workspace:GetAttribute("SecondsLeft"))
        local day = dayKey()
        if state == "Day" and left and left <= Options.NightSkipLead.Value then
            local due = triedDay ~= day
            if not due and retryNear then due = (U.DistanceTo(findMachine()) or math.huge) <= NEAR end
            if due and activate() then triedDay = day end
        end
        U.SetLabel(Status, string.format(
            "%s, noch %ss | Cultist Gems: %s | Aufruf: %s\nübersprungen: %d | nicht geklappt: %d\n%s",
            tostring(state), left and tostring(math.floor(left)) or "?", tostring(getGems() or "?"),
            learned and (learnedBad and "gelernt, klappt aber nicht" or "gelernt") or "nicht gelernt",
            skipped, failed, lastResult))
    end

    local start = U.Loop("AutoNightSkip", function() return 1 end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Auto Night Skip")
    Box:AddToggle("AutoNightSkip", {
        Text = "Nacht automatisch überspringen",
        Default = false,
        Tooltip = "Braucht den Temporal Accelerometer. Ein Versuch pro Tag",
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("NightSkipLead", { Text = "Auslösen vor der Nacht", Default = 30, Min = 10, Max = 150, Rounding = 0, Suffix = "s" })
    Box:AddButton({ Text = "Jetzt auslösen (Test, kann 1 Gem kosten)", Func = function()
        task.spawn(function()
            local day = dayKey()
            if activate() then triedDay = day end
            Library:Notify("Auto Night Skip: " .. lastResult, 6)
        end)
    end })
    Box:AddButton({ Text = "Neu anlernen", Func = function()
        learned, learnedBad, state.call = nil, false, nil
        saveLearned()
        Library:Notify(state.installed and "Auto Night Skip: jetzt einmal selbst E an der Maschine drücken"
            or "Auto Night Skip: dein Executor kann nicht mitlesen (hookmetamethod fehlt)", 6)
    end })
    Status = Box:AddLabel("Night Skip: -", true)
end
