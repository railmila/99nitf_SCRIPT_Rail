-- 99 Nights Hub | Modul: Auto Recycler v2 (Luau, Obsidian UI)
-- Braucht das Core-Modul und einen gebauten Recycler.
-- Wandelt Gems of the Forest automatisch in Cultist Gems um (Nachschub für Auto Night Skip).
--
-- Aus den Dumps bekannt:
--   Recycler: Kind von workspace.Structures mit Attribut Interaction = "Recycler"
--   Remote:   RequestRecycleMaterial (RemoteEvent)
--   Bestand:  workspace.Map.Campground, TotalGems = Cultist Gems, TotalGreenGems = Gems of the Forest
-- NICHT bekannt: die Argumente des Remotes. Darum wird nichts geraten, das Modul lernt sie:
--   Einmal von Hand im Recycler-Menü einen Gem of the Forest recyceln. Der Aufruf wird mitgelesen und nur
--   übernommen, wenn danach wirklich ein Gem of the Forest verbraucht wurde. So kann nie aus Versehen
--   Cultist Gem -> Scrap wiederholt werden. Gespeichert in 99NightsHub/recycler.json, gilt auch in neuen Runden.
-- v2: vor dem Recyceln stellt sich der Spieler an den Recycler und öffnet ihn per E-Prompt (U.PressPrompt aus Core).
--     Pro Besuch wird so lange recycelt, bis die Grenzwerte erreicht sind, danach geht es zurück.
-- Fallen die Cultist Gems beim Recycler heraus, werden sie zum Scrapper gebracht.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local HttpService = game:GetService("HttpService")
    local U = ctx.Util
    if not (U and U.Loop and U.Collect and U.PressPrompt) then
        Library:Notify("Auto Recycler: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    local FILE = "99NightsHub/recycler.json"
    local REMOTE_NAME = "RequestRecycleMaterial"
    local GREEN_GEM = "Gem of the Forest"
    local CULTIST_GEM = "Cultist Gem"
    local VERIFY_TIME = 8    -- s, bis der Verbrauch sichtbar sein muss
    local OUTPUT_RADIUS = 25 -- studs um den Recycler, in denen Cultist Gems abgeholt werden
    local MAX_FAILS = 3

    local learned = nil      -- { n = Anzahl Argumente, args = { { t = ..., v = ... } }, item = Name | nil }
    local fails, blocked, done = 0, false, 0
    local lastResult = "-"
    local Status

    ------------------------------------------------------------------
    -- Bestand / Recycler
    ------------------------------------------------------------------
    local function total(name)
        local camp = U.Path(workspace, "Map", "Campground")
        return camp and tonumber(camp:GetAttribute(name)) or 0
    end

    local machine
    local function getMachine()
        if machine and machine.Parent then return machine end
        machine = nil
        local structures = workspace:FindFirstChild("Structures")
        if structures then
            for _, child in ipairs(structures:GetChildren()) do
                if child:GetAttribute("Interaction") == "Recycler" then machine = child break end
            end
        end
        return machine
    end

    local function getRemote()
        return ReplicatedStorage:FindFirstChild(REMOTE_NAME, true)
    end

    ------------------------------------------------------------------
    -- Argumente speicherbar machen und wieder auflösen
    ------------------------------------------------------------------
    local function encode(value)
        local kind = typeof(value)
        if kind == "string" or kind == "number" or kind == "boolean" then return { t = "value", v = value } end
        if kind == "nil" then return { t = "nil" } end
        if kind == "Instance" then
            if value == getMachine() then return { t = "machine" } end
            -- verbrauchte Items haben keinen Parent mehr, darum zählt hier der Name
            if value.Name == GREEN_GEM then return { t = "item", v = value.Name } end
        end
        return nil
    end

    local function decode(entry)
        if entry.t == "value" then return true, entry.v end
        if entry.t == "nil" then return true, nil end
        local object
        if entry.t == "machine" then object = getMachine() end
        if entry.t == "item" then object = U.FirstItem({ entry.v }) end
        return object ~= nil, object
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

    ------------------------------------------------------------------
    -- Mitlesen (ein Hook pro Sitzung; er merkt sich nur den Aufruf und ändert nichts)
    ------------------------------------------------------------------
    local env = (getgenv and getgenv()) or _G
    local state = env.__99Nights_Recycle
    if not state then
        state = { installed = false }
        env.__99Nights_Recycle = state
    end
    state.remote = getRemote()
    state.call = nil

    if not state.installed and type(hookmetamethod) == "function" and type(newcclosure) == "function"
        and type(getnamecallmethod) == "function" then
        state.installed = pcall(function()
            local old
            old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
                if state.remote and self == state.remote and getnamecallmethod() == "FireServer"
                    and not (checkcaller and checkcaller()) then
                    state.call = { args = table.pack(...), before = state.sample, at = os.clock() }
                end
                return old(self, ...)
            end))
        end)
    end

    local function countItem(name)
        local _, n = U.Collect({ [name] = true })
        return n
    end

    local function snapshot()
        return { green = total("TotalGreenGems"), items = countItem(GREEN_GEM) }
    end

    local function learnStep()
        local call = state.call
        if not call then
            state.sample = snapshot()
            return
        end
        local now = snapshot()
        local before = call.before or now
        if now.green < before.green or now.items < before.items then
            state.call = nil
            local data = { n = call.args.n, args = {} }
            for i = 1, call.args.n do
                local entry = encode(call.args[i])
                if not entry then
                    lastResult = "Argument " .. i .. " (" .. typeof(call.args[i]) .. ") kann nicht gelernt werden"
                    Library:Notify("Auto Recycler: " .. lastResult, 8)
                    return
                end
                if entry.t == "item" then data.item = entry.v end
                data.args[i] = entry
            end
            learned = data
            saveLearned()
            fails, blocked, lastResult = 0, false, "gelernt, ab jetzt automatisch"
            Library:Notify("Auto Recycler: " .. lastResult, 6)
        elseif os.clock() - call.at > VERIFY_TIME then
            state.call = nil
            lastResult = "Aufruf gesehen, aber kein Gem of the Forest verbraucht: nicht übernommen"
            Library:Notify("Auto Recycler: " .. lastResult, 6)
        end
    end

    task.spawn(function()
        while not Library.Unloaded and env.__99Nights_Recycle == state do
            if not learned and state.installed then pcall(learnStep) end
            task.wait(0.25)
        end
    end)

    ------------------------------------------------------------------
    -- Recyceln
    ------------------------------------------------------------------
    local function available()
        if learned and learned.item then return countItem(learned.item) end
        return total("TotalGreenGems")
    end

    local function registerFail(text)
        fails += 1
        lastResult = text .. " (" .. fails .. "/" .. MAX_FAILS .. ")"
        if fails >= MAX_FAILS then
            blocked = true
            lastResult = "gestoppt: " .. text .. ". Neu anlernen oder Toggle aus/an"
            Library:Notify("Auto Recycler: " .. lastResult, 8)
        end
    end

    local function wanted()
        return learned ~= nil and not blocked and Toggles.AutoRecycler.Value and not Library.Unloaded
            and total("TotalGems") < Options.RecycleBelow.Value and available() > Options.RecycleKeep.Value
    end

    -- true = ein Gem wurde verbraucht
    local function recycleOnce()
        local remote = getRemote()
        if not remote then lastResult = "Remote nicht gefunden" return false end
        local args = {}
        for i = 1, learned.n do
            local ok, value = decode(learned.args[i])
            if not ok then lastResult = "Recycler oder Gem nicht geladen" return false end
            args[i] = value
        end
        local before, gemsBefore = available(), total("TotalGems")
        pcall(remote.FireServer, remote, table.unpack(args, 1, learned.n))
        local t0 = os.clock()
        while os.clock() - t0 < VERIFY_TIME do
            task.wait(0.1)
            if available() < before then
                fails = 0
                done += 1
                lastResult = "recycelt (Cultist Gems vorher: " .. gemsBefore .. ")"
                return true
            end
        end
        registerFail("kein Gem verbraucht")
        return false
    end

    local function collectOutput()
        local cf = U.CFrameOf(getMachine())
        local scrapper = U.GetScrapperCFrame()
        if not (cf and scrapper) then return end
        local gems, n = U.Collect({ [CULTIST_GEM] = true })
        for i = 1, n do
            local gem = U.CFrameOf(gems[i])
            -- Gems, die schon näher am Scrapper liegen, in Ruhe lassen
            if gem and (gem.Position - cf.Position).Magnitude <= OUTPUT_RADIUS
                and (gem.Position - cf.Position).Magnitude < (gem.Position - scrapper.Position).Magnitude then
                U.TeleportItemToScrapper(gems[i], scrapper)
                task.wait(0.1)
            end
        end
    end

    local function step()
        if not getMachine() then
            lastResult = "kein Recycler gefunden (nicht gebaut oder nicht geladen)"
        elseif learned then
            if wanted() then
                local pressed, note = U.PressPrompt(getMachine(), {
                    teleport = Toggles.RecycleTeleport.Value,
                    after = function()
                        task.wait(0.5) -- Menü öffnen lassen
                        while wanted() and recycleOnce() do
                            task.wait(1)
                            collectOutput() -- zählt erst zu den Cultist Gems, wenn sie im Scrapper sind
                            task.wait(1)
                        end
                    end,
                })
                if not pressed then
                    if string.find(note, "zu weit weg", 1, true) or string.find(note, "läuft gerade", 1, true) then
                        lastResult = note
                    else
                        registerFail(note)
                    end
                end
            end
            collectOutput()
        elseif not state.installed then
            lastResult = "Executor kann den Aufruf nicht mitlesen (hookmetamethod fehlt)"
        end
        U.SetLabel(Status, string.format("Forest Gems: %d | Cultist Gems: %d | recycelt: %d\n%s",
            available(), total("TotalGems"), done,
            (learned or lastResult ~= "-") and lastResult
                or "Einmal von Hand einen Gem of the Forest recyceln, danach läuft es allein"))
    end

    local run = U.Loop("AutoRecycler", function() return 2 end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Auto Recycler")
    Box:AddToggle("AutoRecycler", {
        Text = "Gem of the Forest -> Cultist Gems",
        Default = false,
        Tooltip = "Beim ersten Mal einmal von Hand recyceln, damit das Modul den Aufruf lernt",
        Callback = function(v)
            if v then
                fails, blocked = 0, false
                run()
            end
        end,
    })
    Box:AddToggle("RecycleTeleport", {
        Text = "Kurz zum Recycler teleportieren",
        Default = true,
        Tooltip = "Nötig, damit E gedrückt werden kann, wenn du weiter weg bist. Danach geht es zurück an die alte Stelle",
    })
    Box:AddSlider("RecycleBelow", { Text = "Nur bei weniger Cultist Gems als", Default = 10, Min = 1, Max = 100, Rounding = 0 })
    Box:AddSlider("RecycleKeep", { Text = "Gems of the Forest behalten", Default = 0, Min = 0, Max = 20, Rounding = 0 })
    Box:AddButton({ Text = "Neu anlernen", Func = function()
        learned, state.call = nil, nil
        fails, blocked, lastResult = 0, false, "-"
        saveLearned()
        Library:Notify("Auto Recycler: jetzt einmal von Hand einen Gem of the Forest recyceln", 6)
    end })
    Status = Box:AddLabel(learned and "Recycler: gelernt" or "Einmal von Hand einen Gem of the Forest recyceln, danach läuft es allein", true)
end
