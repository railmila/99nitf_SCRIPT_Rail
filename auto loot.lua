-- 99 Nights Hub | Modul: Auto Loot v1 (Luau, Obsidian UI)
-- Braucht das Core-Modul. Öffnet alle Chests und sammelt alle Coins ein.
--
-- Bekannt aus Dumps und Aufnahmen (30.12.2026):
--   Chests liegen in workspace.Items, Attribut Interaction = "ItemChest". Geöffnet: LocalOpened oder <Spieler>Opened
--     ist true. Locked = true heißt gesperrt (Mossy Chest).
--   Öffnen: RequestOpenItemChest:FireServer(<Chest>)
--   Coins:  RequestCollectCoints:InvokeServer(<Coin Stack>), ein eingesammelter Stapel verschwindet aus Items
-- NICHT gemessen: aus welcher Entfernung der Server das annimmt. Deshalb werden zuerst bis zu PROBES Ziele aus der
--   Ferne probiert. Klappt es ab FAR studs, bewegt sich der Spieler nicht. Klappt es nicht, fliegt er hin (abschaltbar).
-- Es zählen nur geladene Chests und Coins. Beim Hinfliegen lädt das Spiel neue Gegend nach, dort liegende Chests
--   kommen dann dazu. Der Umkreis-Regler begrenzt, wie weit vom Lagerfeuer weg gesucht wird.
-- Jedes Ziel wird höchstens MAX_TRIES mal probiert, danach erst wieder nach Aus- und Einschalten.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local Player = Players.LocalPlayer
    local U = ctx.Util
    if not (U and U.Loop and U.Collect and U.Index and U.StartFlight) then
        Library:Notify("Auto Loot: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    local COIN = "Coin Stack"
    local NEAR = 8            -- studs, so nah klappt es sicher ohne Bewegung
    local GROUP = 12          -- studs, Coins in diesem Umkreis werden an einer Stelle zusammen eingesammelt
    local HOVER = Vector3.new(0, 3, 0)
    local FAR = 60            -- studs, erst ab hier beweist ein Erfolg, dass es aus der Ferne geht
    local PROBES = 3          -- so viele Fehlversuche aus der Ferne pro Art, dann wird geflogen
    local CONFIRM = 1.5       -- s, bis der Erfolg sichtbar sein muss
    local SETTLE = 0.2        -- s nach der Ankunft, der Server muss die Position erst mitbekommen
    local LOOT_WAIT = 0.6     -- s nach dem Öffnen, damit herausfallende Coins mitkommen
    local MAX_TRIES = 2

    local tries = setmetatable({}, { __mode = "k" })
    local far = {}            -- [Art] = { works = bool, fails = Anzahl Fehlversuche in Folge }
    local opened, coins = 0, 0
    local busy, nextFlight = false, 0
    local state = "-"
    local Status

    local function resetTries()
        table.clear(tries)
        far = { chest = { works = false, fails = 0 }, coin = { works = false, fails = 0 } }
        nextFlight = 0
    end
    resetTries()

    ------------------------------------------------------------------
    -- Ziele
    ------------------------------------------------------------------
    local function active()
        return not Library.Unloaded and (Toggles.AutoChests.Value or Toggles.AutoCoins.Value)
    end

    local function getRoot()
        local char = Player.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local humanoid = char and char:FindFirstChildOfClass("Humanoid")
        if root and humanoid and humanoid.Health > 0 then return root, humanoid end
        return nil
    end

    local function isOpened(chest)
        return chest:GetAttribute("LocalOpened") == true
            or chest:GetAttribute(Player.UserId .. "Opened") == true
            or chest:GetAttribute(Player.Name .. "Opened") == true
    end

    local function isDone(target)
        if target.inst.Parent ~= U.Items then return true end
        return target.kind == "chest" and isOpened(target.inst)
    end

    local lastFire
    local function getTargets()
        local list = {}
        local fire = U.GetCampfireCFrame()
        lastFire = fire and fire.Position or lastFire
        local radius = Options.LootRadius.Value
        local function add(inst, kind)
            if (tries[inst] or 0) >= MAX_TRIES then return end
            local cf = inst:FindFirstChildWhichIsA("BasePart", true) and U.CFrameOf(inst)
            if not cf then return end
            if lastFire and Vector3.new(cf.X - lastFire.X, 0, cf.Z - lastFire.Z).Magnitude > radius then return end
            local target = { inst = inst, kind = kind, pos = cf.Position }
            if not isDone(target) then list[#list + 1] = target end
        end
        if Toggles.AutoChests.Value then
            for name, set in pairs(U.Index) do
                if string.find(string.lower(name), "chest", 1, true) then
                    for chest in pairs(set) do
                        if chest:GetAttribute("Interaction") == "ItemChest" and chest:GetAttribute("Locked") ~= true then
                            add(chest, "chest")
                        end
                    end
                end
            end
        end
        if Toggles.AutoCoins.Value then
            local stacks, n = U.Collect({ [COIN] = true })
            for i = 1, n do
                local owner = stacks[i]:GetAttribute("LocalToPlayer")
                if owner == nil or tostring(owner) == tostring(Player.UserId) then add(stacks[i], "coin") end
            end
        end
        return list
    end

    local function nearest(list, from)
        local best, bestDist
        for _, target in ipairs(list) do
            local dist = (target.pos - from).Magnitude
            if (not bestDist or dist < bestDist) then best, bestDist = target, dist end
        end
        return best, bestDist
    end

    ------------------------------------------------------------------
    -- Öffnen / einsammeln
    ------------------------------------------------------------------
    local function show(text)
        if text then state = text end
        U.SetLabel(Status, string.format("Chests geöffnet: %d | Coin-Stapel: %d\n%s", opened, coins, state))
    end

    local function send(target)
        local name = target.kind == "chest" and "RequestOpenItemChest" or "RequestCollectCoints"
        local remote = ReplicatedStorage:FindFirstChild(name, true)
        if not remote then return false end
        task.spawn(function()
            pcall(function()
                if remote:IsA("RemoteFunction") then
                    remote:InvokeServer(target.inst)
                else
                    remote:FireServer(target.inst)
                end
            end)
        end)
        return true
    end

    -- schickt alle Ziele ab und wartet gemeinsam auf den Erfolg. Rückgabe: Anzahl Erfolge
    local function take(targets, countTry)
        for _, target in ipairs(targets) do
            if countTry then tries[target.inst] = (tries[target.inst] or 0) + 1 end
            if not send(target) then
                show("Remote für " .. (target.kind == "chest" and "Chests" or "Coins") .. " nicht gefunden")
                return 0
            end
            task.wait(0.05)
        end
        local t0, open = os.clock(), nil
        repeat
            open = 0
            for _, target in ipairs(targets) do
                if not isDone(target) then open += 1 end
            end
            if open == 0 then break end
            task.wait(0.05)
        until os.clock() - t0 >= CONFIRM
        local done = 0
        for _, target in ipairs(targets) do
            if isDone(target) then
                done += 1
                if target.kind == "chest" then opened += 1 else coins += 1 end
            end
        end
        show()
        return done
    end

    -- das Ziel und bei Coins auch alle Stapel daneben
    local function groupOf(target, list)
        if target.kind == "chest" then return { target } end
        local group = {}
        for _, other in ipairs(list) do
            if other.kind == "coin" and (other.pos - target.pos).Magnitude <= GROUP then group[#group + 1] = other end
        end
        return group
    end

    -- alles, was ohne Bewegung geht: Ziele in der Nähe, einzelne Versuche aus der Ferne
    local function takeWithoutMoving()
        local root = getRoot()
        if not root then return end
        local list = getTargets()
        local close, remote = {}, {}
        for _, target in ipairs(list) do
            if (target.pos - root.Position).Magnitude <= NEAR then
                close[#close + 1] = target
            else
                remote[#remote + 1] = target
            end
        end
        if #close > 0 then take(close, true) end
        for _, target in ipairs(remote) do
            if not active() then return end
            local info = far[target.kind]
            if info.fails < PROBES and (tries[target.inst] or 0) == 0 and not isDone(target) then
                show(info.works and "läuft aus der Ferne" or "probiere es aus der Ferne")
                if take({ target }, info.works) > 0 then
                    info.fails = 0
                    if (target.pos - root.Position).Magnitude >= FAR then info.works = true end
                else
                    info.fails += 1
                    if info.fails >= PROBES then info.works = false end
                end
            end
        end
    end

    -- Ziele, für die geflogen werden muss: alles, was aus der Ferne nicht geht oder dort schon einmal nicht ging
    local function getFlightTargets()
        local list = {}
        for _, target in ipairs(getTargets()) do
            if not far[target.kind].works or (tries[target.inst] or 0) > 0 then list[#list + 1] = target end
        end
        return list
    end

    -- wahr, wenn für jede Art, die gerade daliegt, klar ist, ob es aus der Ferne geht
    local function probed()
        for _, target in ipairs(getTargets()) do
            local info = far[target.kind]
            if not info.works and info.fails < PROBES and (tries[target.inst] or 0) == 0 then return false end
        end
        return true
    end

    local function fly()
        local root, humanoid = getRoot()
        if not root or U.Flying then return end
        local origin = root.CFrame
        local flight = U.StartFlight(root, humanoid, function() return Options.LootSpeed.Value end)
        local ok, err = pcall(function()
            while active() and Toggles.LootFly.Value and flight.alive() do
                local list = getFlightTargets()
                local target, dist = nearest(list, root.Position)
                if not target then break end
                show(string.format("fliege zu %s (%d studs, noch %d)", target.inst.Name, dist, #list))
                local arrived = flight.to(CFrame.new(target.pos + HOVER), function()
                    return not (active() and Toggles.LootFly.Value) and "stop" or nil
                end)
                if not arrived or arrived == "stop" then break end
                task.wait(SETTLE)
                local got = take(groupOf(target, list), true)
                if got > 0 and target.kind == "chest" and Toggles.AutoCoins.Value then task.wait(LOOT_WAIT) end
            end
            if flight.alive() then flight.to(origin) end
        end)
        flight.stop()
        if not ok then
            U.Log("Loot", "Fehler:", err)
            Library:Notify("Auto Loot: Fehler, " .. tostring(err), 8)
        end
    end

    local function step()
        if busy then return end
        busy = true
        local ok, err = pcall(function()
            if U.Flying then show("wartet, ein anderes Modul fliegt gerade") return end
            takeWithoutMoving()
            local left = #getTargets()
            if Toggles.LootFly.Value and os.clock() >= nextFlight and probed() and #getFlightTargets() > 0 then
                fly()
                nextFlight = os.clock() + Options.LootPause.Value
                left = #getTargets()
            end
            if left == 0 then
                show("nichts mehr offen (von dem, was geladen ist)")
            elseif Toggles.LootFly.Value then
                show(string.format("noch %d offen, nächster Flug in %d s", left, math.max(0, math.ceil(nextFlight - os.clock()))))
            else
                show(string.format("noch %d offen, zu weit weg (Hinfliegen ist aus)", left))
            end
        end)
        busy = false
        if not ok then U.Log("Loot", "Fehler:", err) end
    end

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local startChests = U.Loop("AutoChests", function() return 1 end, step)
    local startCoins = U.Loop("AutoCoins", function() return 1 end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Auto Loot")
    Box:AddToggle("AutoChests", {
        Text = "Alle Chests öffnen",
        Default = false,
        Tooltip = "Gesperrte Chests werden ausgelassen",
        Callback = function(v) if v then resetTries() startChests() end end,
    })
    Box:AddToggle("AutoCoins", {
        Text = "Coins einsammeln",
        Default = false,
        Callback = function(v) if v then resetTries() startCoins() end end,
    })
    Box:AddToggle("LootFly", {
        Text = "Hinfliegen, wenn es aus der Ferne nicht geht",
        Default = true,
        Tooltip = "Lädt die Gegend auf dem Weg. Aus = nur, was in deiner Nähe liegt",
    })
    Box:AddSlider("LootRadius", { Text = "Umkreis um das Lagerfeuer", Default = 1500, Min = 50, Max = 1500, Rounding = 0, Suffix = " studs" })
    Box:AddSlider("LootSpeed", { Text = "Flug-Tempo", Default = 250, Min = 50, Max = 1000, Rounding = 0, Suffix = " studs/s" })
    Box:AddSlider("LootPause", { Text = "Pause zwischen zwei Flügen", Default = 60, Min = 5, Max = 600, Rounding = 0, Suffix = "s" })
    Status = Box:AddLabel("Auto Loot: -", true)
end
