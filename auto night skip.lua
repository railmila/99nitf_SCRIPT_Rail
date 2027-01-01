-- 99 Nights Hub | Modul: Auto Night Skip v5 (Luau, Obsidian UI)
-- Braucht das Core-Modul und einen gebauten Temporal Accelerometer.
-- Überspringt jede Nacht. Kein Teleport, kein E-Prompt, kein Anlernen nötig.
--
-- Mit dem Recorder im Spiel gemessen (30.12.2026):
--   RequestActivateNightSkipMachine:FireServer(<Maschine>)  reicht allein, auch aus rund 44 studs Entfernung
--   Kosten: 1 Cultist Gem (Map.Campground, Attribut TotalGems)
--   Die Maschine bekommt Charged = true und Active = true, beides verschwindet nach ein paar Sekunden am neuen Tag
--   In der Nacht ausgelöst endet sie sofort. Danach ist State = "Day", SecondsLeft steht aber noch rund 6 s auf 0
-- Nicht gemessen: Auslösen am Tag. Darum zwei Stufen:
--   1) X Sekunden vor der Nacht (0 = aus)
--   2) Beginnt trotzdem eine Nacht, wird sofort noch einmal ausgelöst
-- Solange die Maschine geladen ist (Charged / Active), wird nichts gesendet, damit kein Gem doppelt weg ist.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local U = ctx.Util
    if not (U and U.Loop and U.DistanceTo) then
        Library:Notify("Auto Night Skip: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    local REMOTE_NAME = "RequestActivateNightSkipMachine"
    local REACTION_TIME = 3     -- s, so lange wird auf Charged / neuen Tag gewartet
    local NEW_DAY_GRACE = 12    -- s nach einem Tageswechsel wird nichts ausgelöst (SecondsLeft ist dann noch 0)
    local NIGHT_RETRY = 5       -- s zwischen zwei Versuchen in der Nacht
    local NIGHT_TRIES = 3       -- höchstens so viele Versuche pro Nacht

    local currentDay, dayChangedAt = nil, -math.huge
    local dayTried = false      -- heute schon vor der Nacht versucht
    local nightTries, nextNightTry = 0, 0
    local sentToday = false     -- für die Statistik
    local skipped, failed = 0, 0
    local lastResult = "-"
    local busy = false
    local Status

    local function dayKey()
        return tostring(workspace:GetAttribute("RealDayCounter")) .. "/" .. tostring(workspace:GetAttribute("StoryDayCounter"))
    end

    local function getGems()
        local camp = U.Path(workspace, "Map", "Campground")
        return camp and tonumber(camp:GetAttribute("TotalGems"))
    end

    local function findMachine()
        local structures = workspace:FindFirstChild("Structures")
        if not structures then return nil end
        for _, child in ipairs(structures:GetChildren()) do
            if child:GetAttribute("Interaction") == "NightSkipMachine" then return child end
        end
        return nil
    end

    local function isCharged(machine)
        return machine:GetAttribute("Charged") == true or machine:GetAttribute("Active") == true
    end

    -- gibt true zurück, wenn gesendet wurde
    local function activate()
        if busy then return false end
        local machine = findMachine()
        if not machine then
            lastResult = "keine Maschine gefunden (nicht gebaut oder nicht geladen)"
            return false
        end
        if isCharged(machine) then
            lastResult = "Maschine ist schon geladen"
            return false
        end
        local gems = getGems()
        if gems and gems < 1 then
            lastResult = "keine Cultist Gems (1 pro Nacht nötig)"
            return false
        end
        local remote = ReplicatedStorage:FindFirstChild(REMOTE_NAME, true)
        if not remote then
            lastResult = "Remote nicht gefunden"
            return false
        end

        busy = true
        local when = workspace:GetAttribute("State") == "Night" and "in der Nacht" or "am Tag"
        local distance = math.floor(U.DistanceTo(machine) or -1)
        local day = dayKey()
        local reacted = false
        local ok, err = pcall(function()
            if U.Call then
                local okCall, callErr = U.Call(remote, machine)
                if not okCall then error(callErr, 0) end
            else
                remote:FireServer(machine)
            end
            local t0 = os.clock()
            while os.clock() - t0 < REACTION_TIME do
                task.wait(0.05)
                if dayKey() ~= day or (machine.Parent and isCharged(machine)) then reacted = true break end
            end
        end)
        busy = false
        if not ok then
            lastResult = "Fehler: " .. tostring(err)
            return false
        end
        lastResult = string.format("%s ausgelöst (%d studs): %s", when, distance,
            reacted and "Maschine hat reagiert" or "keine Reaktion")
        U.Log("NightSkip", lastResult)
        return true
    end

    local function step()
        local state = workspace:GetAttribute("State")
        local left = tonumber(workspace:GetAttribute("SecondsLeft"))
        local day = dayKey()

        if day ~= currentDay then
            if currentDay ~= nil then
                dayChangedAt = os.clock()
                if sentToday then
                    -- lange Nacht erlebt = nicht übersprungen
                    if nightTries >= NIGHT_TRIES then failed += 1 else skipped += 1 end
                end
            end
            currentDay = day
            dayTried, sentToday, nightTries, nextNightTry = false, false, 0, 0
        end

        if state == "Night" then
            if nightTries < NIGHT_TRIES and os.clock() >= nextNightTry then
                if activate() then
                    sentToday = true
                    -- der erfolgreiche Versuch wechselt den Tag; nur Fehlversuche zählen weiter
                    if dayKey() == day then nightTries += 1 end
                    if nightTries == NIGHT_TRIES then
                        Library:Notify("Auto Night Skip: Nacht ließ sich nicht überspringen. " .. lastResult, 8)
                    end
                end
                nextNightTry = os.clock() + NIGHT_RETRY
            end
        elseif state == "Day" and not dayTried and left and left > 0 and left <= Options.NightSkipLead.Value
            and os.clock() - dayChangedAt > NEW_DAY_GRACE then
            if activate() then
                dayTried, sentToday = true, true
            end
        end

        U.SetLabel(Status, string.format(
            "%s, noch %ss | Cultist Gems: %s\nübersprungen: %d | nicht geklappt: %d\n%s",
            tostring(state), left and tostring(math.floor(left)) or "?", tostring(getGems() or "?"),
            skipped, failed, lastResult))
    end

    local start = U.Loop("AutoNightSkip", function() return 0.5 end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Auto Night Skip")
    Box:AddToggle("AutoNightSkip", {
        Text = "Nacht automatisch überspringen",
        Default = false,
        Tooltip = "Braucht den Temporal Accelerometer und 1 Cultist Gem pro Nacht",
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("NightSkipLead", {
        Text = "Auslösen vor der Nacht", Default = 30, Min = 0, Max = 150, Rounding = 0, Suffix = "s",
        Tooltip = "0 = erst in dem Moment, in dem die Nacht beginnt. Klappt es vorher nicht, passiert das automatisch",
    })
    Box:AddButton({ Text = "Jetzt auslösen (kostet 1 Gem)", Func = function()
        task.spawn(function()
            if activate() then dayTried, sentToday = true, true end
            Library:Notify("Auto Night Skip: " .. lastResult, 6)
        end)
    end })
    Status = Box:AddLabel("Night Skip: -", true)
end
