-- 99 Nights Hub | Modul: Auto Candy v1 (Luau, Obsidian UI)
-- Halloween-Häuser: anklopfen -> Cutscene melden -> Candy einsammeln.
-- Braucht das Core-Modul (U.Loop, U.Path, U.CFrameOf, U.SetLabel).
--
-- Remotes (aus dem Cobalt-Log):
--   RequestKnockOnDoor              (Arg: Haus.Functional.Door)
--   TrickOrTreatCutsceneStarted     (Arg: Haus)
--   RequestCollectCandy             (Args: 1, "TrickOrTreating" -> laut Cobalt-Log)
-- Häuser: workspace.Map.Landmarks["Halloween House <Name>"]
-- Kostüme: Nur ein GANZES Set (4 Teile, nie gemischt) gibt das meiste Candy. Nach jedem Trick-or-Treat
-- kann das Kostüm gelöscht werden -> vor jedem Haus wird geprüft und ggf. auf ein anderes
-- komplettes Set gewechselt.
--   RequestWearCostumePieces  (InvokeServer, Arg: Tabelle mit den 4 Teil-Instanzen)
--   EquipCostumeModel         (FireServer, "FireAllClients", Teilname, Setname) -> nur Optik
-- Teile: LocalPlayer.CostumeCloset (Menge = Anzahl gleicher Models), getragen: LocalPlayer.Costume.
-- Set = Attribut CostumeId, Slot = Attribut CostumeSlot (Head / Torso / Foot / Accessory).
--
-- Neue Kostümteile legt das Spiel selbst per RequestEquipCostume(Teil) an. Das kann das getragene
-- Set mischen -> Set wird vor jedem Haus neu angezogen (Toggle "Set vor jedem Haus neu anziehen").
--
-- Kostümteile in Workspace.Items werden mit RequestEquipCostume(Item) eingesammelt.
--
-- Das Haus wird bei RequestCollectCandy nicht übergeben, der Server kennt es offenbar aus
-- Anklopfen / Cutscene. Der erste Wert (1) ist per Slider einstellbar.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local Players = game:GetService("Players")
    local U = ctx.Util

    if not (U and U.Loop and U.Path) then
        Library:Notify("Auto Candy: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local LocalPlayer = Players.LocalPlayer
    local PREFIX = "Halloween House "

    -- Kurznamen wie im Explorer (Reihenfolge = Abarbeitung)
    local HOUSES = {
        "Alien",
        "Beekeeper",
        "Cracky",
        "Cultists",
        "Foryxe",
        "Furniture Trader",
        "Pelt Trader",
        "Viridian",
    }

    ------------------------------------------------------------------
    -- Remotes
    ------------------------------------------------------------------
    local function getRemote(name)
        return ReplicatedStorage:FindFirstChild(name, true)
    end

    -- Feuert Event bzw. ruft Function auf (Function in eigenem Thread, damit nichts hängen bleibt)
    local function send(remote, ...)
        if not remote then return end
        local args = table.pack(...)
        task.spawn(function()
            if U.Call then U.Call(remote, table.unpack(args, 1, args.n)) return end
            pcall(function()
                if remote:IsA("RemoteFunction") then
                    remote:InvokeServer(table.unpack(args, 1, args.n))
                elseif remote:IsA("RemoteEvent") then
                    remote:FireServer(table.unpack(args, 1, args.n))
                end
            end)
        end)
    end

    local SETS = { "Pirate", "Werewolf", "Dinosaur", "Lobster", "Mummy", "Astronaut" }
    local lastWear, lastSet = 0, nil

    ------------------------------------------------------------------
    -- Helfer
    ------------------------------------------------------------------
    local function getHouse(shortName)
        return U.Path(workspace, "Map", "Landmarks", PREFIX .. shortName)
    end

    local function getDoor(house)
        return U.Path(house, "Functional", "Door")
    end

    local function selected(shortName)
        local opt = Options.CandyHouses
        if not opt then return true end
        local value = opt.Value
        return type(value) == "table" and value[shortName] == true
    end

    local function getRoot()
        local char = LocalPlayer and LocalPlayer.Character
        return char and char:FindFirstChild("HumanoidRootPart")
    end

    ------------------------------------------------------------------
    -- Ablauf
    ------------------------------------------------------------------
    local StatusLabel
    local ensureCostume -- Vorwärtsdeklaration (weiter unten definiert)

    local function visitHouse(shortName)
        local house = getHouse(shortName)
        if not house then
            U.Log("Candy", "Haus nicht gefunden:", shortName)
            return false
        end

        -- Kostüm kann nach jedem Trick-or-Treat gelöscht oder durch ein vom Spiel angelegtes
        -- neues Teil gemischt worden sein -> getragenes Set prüfen und ggf. neu anziehen
        if not ensureCostume() then
            return false, "stop"
        end

        local root = getRoot()
        local origin = root and root.CFrame

        if Toggles.CandyTeleport and Toggles.CandyTeleport.Value and root then
            local cf = U.CFrameOf(getDoor(house) or house)
            if cf then
                root.CFrame = cf + Vector3.new(0, 4, 0)
                task.wait(0.15)
            end
        end

        local step = math.max(Options.CandyStepDelay and Options.CandyStepDelay.Value or 0.3, 0.05)

        if Toggles.CandyKnock and Toggles.CandyKnock.Value then
            local door = getDoor(house)
            if door then
                send(getRemote("RequestKnockOnDoor"), door)
                task.wait(step)
            end
        end

        if Toggles.CandyCutscene and Toggles.CandyCutscene.Value then
            send(getRemote("TrickOrTreatCutsceneStarted"), house)
            task.wait(step)
        end

        local amount = Options.CandyAmount and Options.CandyAmount.Value or 1
        local repeats = Options.CandyRepeat and Options.CandyRepeat.Value or 1

        for _ = 1, repeats do
            send(getRemote("RequestCollectCandy"), amount, "TrickOrTreating")
            task.wait(step)
        end

        U.Log("Candy", "eingesammelt:", house.Name, "x" .. repeats)

        if origin and Toggles.CandyTeleport and Toggles.CandyTeleport.Value then
            local r = getRoot()
            if r then r.CFrame = origin end
        end

        return true
    end

    ------------------------------------------------------------------
    -- Kostüme
    ------------------------------------------------------------------
    -- Datenstruktur laut Scan:
    --   LocalPlayer.CostumeCloset : Ordner mit Models (gleiche Teile mehrfach = Menge)
    --   LocalPlayer.Costume       : Ordner mit den aktuell GETRAGENEN Teilen
    --   Attribute je Teil: CostumeId (= Set, z. B. "Pirate"), CostumeSlot (Head/Torso/Foot/Accessory)
    -- Instanzen ohne Parent (nil) sind Reste (TrickOrTreatLocked) und werden ignoriert.
    local SLOT_ORDER = { "Head", "Torso", "Foot", "Accessory" }

    local function costumeFolder()
        return LocalPlayer and LocalPlayer:FindFirstChild("Costume")
    end

    local function closetFolder()
        return LocalPlayer and LocalPlayer:FindFirstChild("CostumeCloset")
    end

    -- Je Slot ein Teil des Sets: bereits getragene zuerst, dann aus dem Closet.
    -- Gesperrte Teile (TrickOrTreatLocked) werden übersprungen.
    -- sources (optional): [Instanz] = "worn" | "closet"
    local function collectPieces(setName, sources)
        local bySlot = {}
        local folders = {}
        local worn, closet = costumeFolder(), closetFolder()
        if worn then table.insert(folders, { worn, "worn" }) end
        if closet then table.insert(folders, { closet, "closet" }) end

        for _, entry in ipairs(folders) do
            for _, piece in ipairs(entry[1]:GetChildren()) do
                local id = piece:GetAttribute("CostumeId")
                local slot = piece:GetAttribute("CostumeSlot")
                if id == setName and slot and not bySlot[slot] and not piece:GetAttribute("TrickOrTreatLocked") then
                    bySlot[slot] = piece
                    if sources then sources[piece] = entry[2] end
                end
            end
        end

        local order = {}
        for _, slot in ipairs(SLOT_ORDER) do
            if bySlot[slot] then table.insert(order, bySlot[slot]) end
        end
        return order
    end

    -- Welches KOMPLETTE Set wird gerade getragen? (4 Teile, gleiche CostumeId, 4 verschiedene Slots)
    local function wornSet()
        local folder = costumeFolder()
        if not folder then return nil end

        local kids = folder:GetChildren()
        if #kids < 4 then return nil end

        local id, slots, n = nil, {}, 0
        for _, piece in ipairs(kids) do
            local cid = piece:GetAttribute("CostumeId")
            local slot = piece:GetAttribute("CostumeSlot")
            if not cid or not slot then return nil end
            if id and cid ~= id then return nil end
            id = cid
            if not slots[slot] then
                slots[slot] = true
                n += 1
            end
        end

        if n >= 4 then return id end
        return nil
    end

    local function wearSet(setName)
        local pieces = collectPieces(setName)

        if #pieces < 4 then
            U.Log("Candy", "Kostüm unvollständig:", setName, #pieces .. "/4")
            pcall(function() Library:Notify("Kostüm " .. setName .. ": nur " .. #pieces .. "/4 Teile", 4) end)
            return false
        end

        local wear = getRemote("RequestWearCostumePieces")
        if wear then
            task.spawn(function()
                local ok, res = pcall(function()
                    if U.Call then
                        local okCall, reply = U.Call(wear, pieces)
                        if not okCall then error(reply, 0) end
                        return reply
                    elseif wear:IsA("RemoteFunction") then
                        return wear:InvokeServer(pieces)
                    else
                        wear:FireServer(pieces)
                    end
                end)
                U.Log("Candy", "Wear-Antwort:", setName, tostring(ok), tostring(res))
            end)
        end

        task.wait(0.5)

        local model = getRemote("EquipCostumeModel")
        if model then
            for _, piece in ipairs(pieces) do
                send(model, "FireAllClients", piece.Name, setName)
            end
        end

        lastWear, lastSet = os.clock(), setName
        task.wait(0.4)
        U.Log("Candy", "Kostüm angezogen:", setName, "| getragen:", tostring(wornSet()))
        return true
    end

    local function isComplete(setName)
        return #collectPieces(setName) >= 4
    end

    -- bevorzugtes Set zuerst, danach (optional) die übrigen in Listenreihenfolge
    local function pickSet()
        local preferred = Options.CandySet and Options.CandySet.Value
        local order = {}
        if preferred then table.insert(order, preferred) end
        if Toggles.CandyFallback and Toggles.CandyFallback.Value then
            for _, name in ipairs(SETS) do
                if name ~= preferred then table.insert(order, name) end
            end
        end
        for _, name in ipairs(order) do
            if isComplete(name) then return name end
        end
        return nil
    end

    -- Stellt sicher, dass ein KOMPLETTES Set getragen wird (geprüft über LocalPlayer.Costume).
    -- Gibt false zurück, wenn kein Set mehr komplett ist und "Stoppen" aktiv ist.
    function ensureCostume()
        if not (Toggles.CandyWear and Toggles.CandyWear.Value) then return true end

        local preferred = Options.CandySet and Options.CandySet.Value
        local worn = wornSet()
        local fallbackOn = Toggles.CandyFallback and Toggles.CandyFallback.Value

        -- Ein ganzes Set ist schon an: bevorzugtes Set -> fertig; sonst nur behalten, wenn das
        -- bevorzugte nicht komplett ist (kein unnötiges Hin- und Herwechseln)
        if worn then
            if worn == preferred then return true end
            if fallbackOn and not isComplete(preferred) then return true end
        end

        local target = pickSet()

        if not target then
            U.Log("Candy", "kein komplettes Kostüm-Set mehr vorhanden")
            pcall(function() Library:Notify("Auto Candy: kein komplettes Kostüm-Set mehr", 5) end)
            U.SetLabel(StatusLabel, "Kein komplettes Set mehr (" .. os.date("%H:%M:%S") .. ")")
            if Toggles.CandyStopNoSet and Toggles.CandyStopNoSet.Value then
                return false
            end
            return true
        end

        if wornSet() ~= target then
            wearSet(target)
            if wornSet() ~= target then
                task.wait(0.6)
                wearSet(target) -- ein zweiter Versuch, falls das Spiel dazwischen etwas angelegt hat
            end
        end

        U.SetLabel(StatusLabel, "Kostüm: " .. target .. (wornSet() == target and " (aktiv)" or " (nicht bestätigt)"))
        return true
    end

    ------------------------------------------------------------------
    -- Kostümteile aus Workspace.Items einsammeln
    ------------------------------------------------------------------
    local function closetCount()
        local closet = LocalPlayer and LocalPlayer:FindFirstChild("CostumeCloset")
        return closet and #closet:GetChildren() or 0
    end

    -- Alle Kostüm-Items in Workspace.Items (Attribut CostumeId), die zu dir gehören
    local function findCostumeItems()
        local out = {}
        local folder = U.Items or workspace:FindFirstChild("Items")
        if not folder then return out end
        for _, item in ipairs(folder:GetChildren()) do
            if item:GetAttribute("CostumeId") then
                local owner = item:GetAttribute("LocalToPlayer")
                if owner == nil or owner == LocalPlayer.UserId then
                    table.insert(out, item)
                end
            end
        end
        return out
    end

    -- Einsammeln läuft nur über RequestEquipCostume(Item)
    local function pickupItem(item)
        if not (item and item.Parent) then return nil end
        local remote = getRemote("RequestEquipCostume")
        if not remote then return nil end
        send(remote, item)
        return "RequestEquipCostume"
    end

    local function collectCostumeItems(silent)
        local items = findCostumeItems()
        if #items == 0 then
            if not silent then
                pcall(function() Library:Notify("Keine Kostümteile in Workspace.Items gefunden", 4) end)
            end
            U.Log("Candy", "keine Kostümteile in Workspace.Items")
            return
        end

        local before = closetCount()
        local method

        for _, item in ipairs(items) do
            if Library.Unloaded then break end
            U.Log("Candy", "hebe auf:", item.Name)
            method = pickupItem(item) or method
            task.wait(0.4)
        end

        task.wait(0.8)
        local gained = closetCount() - before
        if not silent then
            pcall(function()
                Library:Notify(#items .. " Teile versucht (" .. tostring(method) .. "), Closet +" .. gained, 5)
            end)
        end
        U.Log("Candy", "Kostümteile:", #items, "Methode:", method, "Closet +", gained)

        -- Das Spiel legt neue Teile selbst an -> Set danach wieder richtig anziehen
        pcall(ensureCostume, true)
    end

    local function listCostumes()
        local worn = costumeFolder()
        local wornNames = {}
        if worn then
            for _, piece in ipairs(worn:GetChildren()) do
                table.insert(wornNames, piece.Name .. " (" .. tostring(piece:GetAttribute("CostumeId")) .. "/" .. tostring(piece:GetAttribute("CostumeSlot")) .. ")")
            end
        end
        print("[Auto Candy] Getragen: " .. (#wornNames > 0 and table.concat(wornNames, ", ") or "nichts")
            .. " | komplettes Set: " .. tostring(wornSet()))

        local closet = closetFolder()
        for _, setName in ipairs(SETS) do
            local counts = {}
            for _, slot in ipairs(SLOT_ORDER) do counts[slot] = 0 end
            if closet then
                for _, piece in ipairs(closet:GetChildren()) do
                    if piece:GetAttribute("CostumeId") == setName then
                        local slot = piece:GetAttribute("CostumeSlot")
                        if slot and counts[slot] ~= nil and not piece:GetAttribute("TrickOrTreatLocked") then
                            counts[slot] += 1
                        end
                    end
                end
            end
            local parts = {}
            for _, slot in ipairs(SLOT_ORDER) do
                table.insert(parts, slot .. " " .. counts[slot])
            end
            print("[Auto Candy] " .. setName .. " (Closet): " .. table.concat(parts, " | ")
                .. " -> " .. (isComplete(setName) and "KOMPLETT" or "unvollständig"))
        end

        print("[Auto Candy] Kostümteile in Workspace.Items: " .. #findCostumeItems())
        pcall(function() Library:Notify("Kostümliste in der Konsole (F9)", 4) end)
    end

    local function run()
        local count = 0
        local stopped = false

        if not ensureCostume(true) then
            stopped = true
        end

        if not stopped then
            for _, shortName in ipairs(HOUSES) do
                if Library.Unloaded then break end
                if selected(shortName) then
                    local ok, reason = visitHouse(shortName)
                    if ok then count += 1 end
                    if reason == "stop" then
                        stopped = true
                        break
                    end
                    task.wait(math.max(Options.CandyHouseDelay and Options.CandyHouseDelay.Value or 1, 0.1))
                end
            end
        end

        if stopped then
            pcall(function()
                if Toggles.AutoCandy and Toggles.AutoCandy.Value then
                    Toggles.AutoCandy:SetValue(false)
                end
            end)
        end

        U.SetLabel(StatusLabel, "Letzter Lauf: " .. count .. " Häuser (" .. os.date("%H:%M:%S") .. ")")
    end

    local start = U.Loop("AutoCandy", function()
        return Options.CandyDelay.Value
    end, run)

    local startCostumeLoop = U.Loop("AutoCandyCostumes", function()
        return Options.CandyCostumeDelay.Value
    end, function()
        collectCostumeItems(true)
    end)

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Auto Candy")

    Box:AddToggle("AutoCandy", {
        Text = "Auto Candy (Halloween-Häuser)",
        Default = false,
        Callback = function(v) if v then start() end end,
    })

    Box:AddSlider("CandyDelay", {
        Text = "Pause zwischen Durchläufen",
        Default = 30, Min = 5, Max = 300, Rounding = 0, Suffix = "s",
    })

    Box:AddSlider("CandyHouseDelay", {
        Text = "Pause zwischen Häusern",
        Default = 1, Min = 0.1, Max = 10, Rounding = 1, Suffix = "s",
    })

    Box:AddSlider("CandyStepDelay", {
        Text = "Pause zwischen Remotes",
        Default = 0.3, Min = 0.05, Max = 2, Rounding = 2, Suffix = "s",
    })

    Box:AddDropdown("CandyHouses", {
        Text = "Häuser",
        Values = HOUSES,
        Multi = true,
        Default = {},
    })

    Box:AddSlider("CandyAmount", {
        Text = "Candy-Wert (1. Argument)",
        Default = 1, Min = 1, Max = 10, Rounding = 0,
        Tooltip = "Im Log war es immer 1",
    })

    Box:AddSlider("CandyRepeat", {
        Text = "Collect pro Haus",
        Default = 1, Min = 1, Max = 10, Rounding = 0,
        Tooltip = "Wie oft RequestCollectCandy pro Haus gesendet wird",
    })

    Box:AddToggle("CandyKnock", { Text = "Vorher anklopfen (RequestKnockOnDoor)", Default = true })
    Box:AddToggle("CandyCutscene", { Text = "Cutscene melden (TrickOrTreatCutsceneStarted)", Default = true })
    Box:AddToggle("CandyTeleport", {
        Text = "Zum Haus teleportieren (danach zurück)",
        Default = false,
        Tooltip = "Nur aktivieren, falls der Server eine Entfernung prüft",
    })

    Box:AddToggle("CandyWear", {
        Text = "Kostüm-Set tragen (Extra-Candy)",
        Default = false,
        Tooltip = "Zieht das Set vor dem Durchlauf an (alle 2 Min. erneut geprüft)",
    })

    Box:AddDropdown("CandySet", {
        Text = "Kostüm-Set (bevorzugt)",
        Values = SETS,
        Default = 1,
        Tooltip = "Nur ein ganzes Set bringt am meisten Candy, gemischte Sets nicht",
    })

    Box:AddToggle("CandyFallback", {
        Text = "Anderes komplettes Set nutzen, wenn eins gelöscht wurde",
        Default = true,
        Tooltip = "Nach jedem Trick-or-Treat kann das Kostüm gelöscht werden",
    })

    Box:AddToggle("CandyStopNoSet", {
        Text = "Stoppen, wenn kein komplettes Set mehr da ist",
        Default = false,
        Tooltip = "Aus = ohne Kostüm weitersammeln",
    })

    Box:AddButton({
        Text = "Kostüm jetzt anziehen",
        Func = function()
            task.spawn(function()
                local setName = Options.CandySet and Options.CandySet.Value
                if setName then pcall(wearSet, setName) end
            end)
        end,
    })

    Box:AddButton({
        Text = "Kostüme auflisten (Konsole)",
        Func = function() task.spawn(function() pcall(listCostumes) end) end,
    })

    Box:AddToggle("AutoCandyCostumes", {
        Text = "Kostümteile automatisch einsammeln",
        Default = false,
        Callback = function(v) if v then startCostumeLoop() end end,
    })

    Box:AddSlider("CandyCostumeDelay", {
        Text = "Intervall Kostümteile",
        Default = 30, Min = 5, Max = 300, Rounding = 0, Suffix = "s",
    })

    Box:AddButton({
        Text = "Alle Kostümteile einsammeln",
        Tooltip = "Sendet RequestEquipCostume für alle Items in Workspace.Items, deren Name mit einem Set-Namen beginnt",
        Func = function() task.spawn(function() pcall(collectCostumeItems, false) end) end,
    })

    Box:AddButton({
        Text = "Einmal ausführen",
        Func = function() task.spawn(function() pcall(run) end) end,
    })

    StatusLabel = Box:AddLabel("Letzter Lauf: -", true)

    -- Standardmäßig alle Häuser auswählen (wird bei Reload / Config durch gespeicherte Werte überschrieben)
    pcall(function()
        local all = {}
        for _, name in ipairs(HOUSES) do all[name] = true end
        Options.CandyHouses:SetValue(all)
    end)

    U.Log("Candy", "Remotes:", getRemote("RequestCollectCandy"), getRemote("RequestKnockOnDoor"), getRemote("TrickOrTreatCutsceneStarted"))
end