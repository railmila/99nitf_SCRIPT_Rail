-- 99 Nights Hub | Modul: Auto Recycler v6 (Luau, Obsidian UI)
-- Braucht das Core-Modul und einen gebauten Recycler.
-- Wandelt Gems of the Forest in Cultist Gems um (Nachschub für Auto Night Skip).
-- Recycelt, solange mehr Gems of the Forest da sind, als behalten werden sollen (Slider), egal wie viele Cultist Gems es gibt.
-- Läuft Auto Build, bleiben die Gems liegen, die es noch für die Base braucht (U.BuildReserve).
-- Kein Teleport, kein E-Prompt, kein Anlernen nötig.
--
-- Mit dem Recorder im Spiel gemessen (30.12.2026):
--   RequestRecycleMaterial:FireServer(<Recycler>, "TotalGreenGems")
--   1 Gem of the Forest (Map.Campground, TotalGreenGems) -> 8 Cultist Gems
--   Die Cultist Gems fallen beim Recycler heraus und zählen erst, wenn sie im Scrapper waren.
--   Aus rund 26 studs passierte nichts, direkt am Recycler klappte derselbe Aufruf. Der Server prüft also
--   wahrscheinlich die Entfernung. Darum: nach einem Fehlversuch erst wieder senden, wenn du näher dran bist
--   (oder nach RETRY_AFTER Sekunden).

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local U = ctx.Util
    if not (U and U.Loop and U.Collect and U.TeleportItemToScrapper and U.DistanceTo) then
        Library:Notify("Auto Recycler: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    local REMOTE_NAME = "RequestRecycleMaterial"
    local MATERIAL = "TotalGreenGems"
    local GEMS_PER_RECYCLE = 8
    local VERIFY_TIME = 3    -- s, bis der Verbrauch sichtbar sein muss
    local PAUSE = 6          -- s nach einem Erfolg, damit die neuen Gems erst eingesammelt werden
    local RETRY_AFTER = 30   -- s bis zum nächsten Versuch aus gleicher Entfernung
    local CLOSER = 2         -- studs, so viel näher muss man für einen sofortigen neuen Versuch sein
    local OUTPUT_RADIUS = 25 -- studs um den Recycler, in denen Cultist Gems abgeholt werden

    local nextTry, failedAt = 0, nil
    local done = 0
    local lastResult = "-"
    local Status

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

    -- true = ein Gem of the Forest wurde verbraucht
    local function recycle()
        local target = getMachine()
        local remote = ReplicatedStorage:FindFirstChild(REMOTE_NAME, true)
        if not target then lastResult = "kein Recycler gefunden (nicht gebaut oder nicht geladen)" return false end
        if not remote then lastResult = "Remote nicht gefunden" return false end
        if total(MATERIAL) < 1 then lastResult = "keine Gems of the Forest" return false end

        local distance = U.DistanceTo(target) or math.huge
        local before = total(MATERIAL)
        if U.Call then U.Call(remote, target, MATERIAL) else remote:FireServer(target, MATERIAL) end
        local t0 = os.clock()
        while os.clock() - t0 < VERIFY_TIME do
            task.wait(0.1)
            if total(MATERIAL) < before then
                done += 1
                failedAt, nextTry = nil, os.clock() + PAUSE
                lastResult = string.format("recycelt aus %.0f studs, +%d Cultist Gems", distance, GEMS_PER_RECYCLE)
                return true
            end
        end
        failedAt, nextTry = distance, os.clock() + RETRY_AFTER
        lastResult = string.format("keine Reaktion aus %.0f studs, geh näher an den Recycler", distance)
        return false
    end

    local function collectOutput()
        local cf = U.CFrameOf(getMachine())
        local scrapper = U.GetScrapperCFrame()
        if not (cf and scrapper) then return end
        local gems, n = U.Collect({ ["Cultist Gem"] = true })
        for i = 1, n do
            local gem = U.CFrameOf(gems[i])
            if gem and (gem.Position - cf.Position).Magnitude <= OUTPUT_RADIUS then
                U.TeleportItemToScrapper(gems[i], scrapper)
                task.wait(0.1)
            end
        end
    end

    local function step()
        local target = getMachine()
        local reserved = U.BuildReserve and U.BuildReserve() or 0
        if not target then
            lastResult = "kein Recycler gefunden (nicht gebaut oder nicht geladen)"
        elseif total(MATERIAL) > math.max(Options.RecycleKeep.Value, reserved) then
            local closer = failedAt ~= nil and (U.DistanceTo(target) or math.huge) < failedAt - CLOSER
            if closer or os.clock() >= nextTry then recycle() end
        end
        collectOutput()
        U.SetLabel(Status, string.format("Forest Gems: %d | Cultist Gems: %d | recycelt: %d%s\n%s",
            total(MATERIAL), total("TotalGems"), done,
            reserved > 0 and "\nfür Auto Build reserviert: " .. reserved or "", lastResult))
    end

    local start = U.Loop("AutoRecycler", function() return 1 end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Auto Recycler")
    Box:AddToggle("AutoRecycler", {
        Text = "Gem of the Forest -> 8 Cultist Gems",
        Default = false,
        Tooltip = "Klappt wahrscheinlich nur, wenn du nah am Recycler stehst",
        Callback = function(v)
            if v then
                failedAt, nextTry = nil, 0
                start()
            end
        end,
    })
    Box:AddSlider("RecycleKeep", { Text = "Gems of the Forest behalten", Default = 0, Min = 0, Max = 20, Rounding = 0 })
    Box:AddButton({ Text = "Jetzt 1 recyceln (Test)", Func = function()
        task.spawn(function()
            recycle()
            Library:Notify("Auto Recycler: " .. lastResult, 6)
            task.wait(1)
            pcall(collectOutput)
        end)
    end })
    Status = Box:AddLabel("Recycler: -", true)
end
