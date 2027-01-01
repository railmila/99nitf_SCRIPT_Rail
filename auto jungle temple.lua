-- 99 Nights Hub | Modul: Auto Jungle Temple (Luau, Obsidian UI)
-- Portiert aus RunJungleTemple des Original-Scripts, v2. Braucht das Core-Modul.
-- Ablauf pro Runde: MiniTemple 1-4 (max. 10 s, früher weiter sobald ein neuer Crystal Skull Key
-- erscheint) -> Jungle Temple: die 4 Keys werden per Remote RequestAddJungleTempleGem(Key, Podest)
-- eingesetzt (jedes der 4 Podeste bekommt genau einen Key, Erfolgsprüfung + Retry) -> zurück zum Campfire
-- (max. 12 s, früher weiter sobald die Gems da sind) -> Gems zum Scrapper -> Pause -> nächste Runde.
-- Liegen schon 4 Keys vor, werden die MiniTemples übersprungen. Fehlt der Remote, greift die alte Drag-Methode.
-- Bei einem Fehler (Ziel nicht gefunden) startet die Runde nach 2 s neu, wie im Original.
-- Option "Teleport komplett auslassen": der Spieler bewegt sich gar nicht (keine MiniTemples, kein Temple,
-- kein Campfire-Rückweg, kein Teleport zu Chests). Es werden nur die Remotes gesendet und nur Keys/Chests
-- genutzt, die bereits geladen sind (Keys in workspace.Items). Gems gehen weiter per Item-Teleport zum Scrapper.
-- Optional: Nach jeder erfolgreichen Runde werden alle ungeöffneten Chests INNERHALB der Jungle Temples
-- (Jungle MiniTemple1-4 + Jungle Temple) geöffnet: Teleport zur Chest -> Remote RequestOpenItemChest
-- mit der Chest als Argument (gleiche Methode wie bei der Diamond Chest in Auto Stronghold).
-- Währenddessen ist der restliche Jungle-Ablauf pausiert und läuft erst weiter, wenn alle
-- ungeöffneten Chests in den Temples besucht wurden.

return function(ctx)
    local Library, Toggles, Options = ctx.Library, ctx.Toggles, ctx.Options
    local Players = game:GetService("Players")
    local Player = Players.LocalPlayer
    local U = ctx.Util

    local TELEPORT_OFFSET = Vector3.new(0, 40, 0) -- STRUCTURE_TELEPORT_Y_OFFSET
    local running = false
    local StatusLabel

    local function status(text)
        U.Log("Jungle", text)
        if StatusLabel then
            pcall(function() StatusLabel:SetText("Jungle Temple: " .. text) end)
        end
    end

    local function isOn()
        local t = Toggles.AutoJungle
        return t and t.Value and not Library.Unloaded
    end

    -- Positionen
    local function GetLandmark(name)
        return U.CFrameOf(U.Path(workspace, "Map", "Landmarks", name))
    end

    local function GetTemplePosition()
        return U.CFrameOf(U.Path(workspace, "Map", "Landmarks", "Jungle Temple",
            "Functional", "Stairwell", "Moving", "0"))
    end

    local function GetCampfireReturn()
        local fire = U.Path(workspace, "Map", "Campground", "MainFire")
        local target = fire and fire:GetChildren()[5]
        return U.CFrameOf(target)
    end

    local function GetPodiumCFrame(index)
        local podiums = U.Path(workspace, "Map", "Landmarks", "Jungle Temple", "Functional", "Podiums")
        local podium = podiums and podiums:GetChildren()[index]
        if not podium then return nil end
        local decor = podium:FindFirstChild("PodiumDecor")
        local base = (decor and U.CFrameOf(decor)) or U.CFrameOf(podium)
        return base and (base + Vector3.new(0, -1, 0)) or nil
    end

    local function noTeleport()
        local t = Toggles.JungleNoTeleport
        return t and t.Value or false
    end

    local function TeleportCharacterTo(cframe)
        if noTeleport() then return true end -- Option: Spieler bleibt, wo er ist
        local Character = Player.Character
        if not Character or not Character:FindFirstChild("HumanoidRootPart") then return false end
        return (pcall(function() Character:PivotTo(cframe + TELEPORT_OFFSET) end))
    end

    -- Wartezeit mit Countdown, bricht ab, sobald der Toggle ausgeschaltet wird.
    -- Optional: untilFn() == true beendet das Warten früher (nach kurzer Gnadenfrist).
    local EARLY_GRACE = 1.0
    local function WaitJungle(seconds, label, untilFn)
        local t0 = os.clock()
        local lastShown = -1
        while true do
            if not isOn() then return false end
            local elapsed = os.clock() - t0
            if elapsed >= seconds then break end
            if untilFn and untilFn() then
                status(label .. " | erkannt, weiter")
                task.wait(EARLY_GRACE)
                return isOn()
            end
            local remaining = math.ceil(seconds - elapsed)
            if remaining ~= lastShown then
                lastShown = remaining
                status(label .. " | " .. remaining .. "s")
            end
            task.wait(0.2)
        end
        return isOn()
    end

    -- Crystal Skull Keys
    local KeyNames = { ["Crystal Skull Key"] = true }
    local function GetCrystalSkullKeys()
        return (U.Collect(KeyNames)) -- aus dem Core-Index, kein GetChildren
    end

    local function MoveItemToCFrame(item, targetCFrame)
        if not item or not item.Parent or not targetCFrame then return false end
        local function setPos()
            if item:IsA("Model") then
                item:PivotTo(targetCFrame)
            elseif item:IsA("BasePart") then
                item.CFrame = targetCFrame
            else
                local part = item:FindFirstChildWhichIsA("BasePart", true)
                if not part then error("Kein BasePart im Item gefunden") end
                part.CFrame = targetCFrame
            end
        end
        return (pcall(function()
            if U.Take then U.Take("item") end
            if U.Start then
                if U.Call then U.Call(U.Start, item) else U.Start:FireServer(item) end
                task.wait(0.15)
            end
            setPos()
            task.wait(0.08)
            setPos()
            task.wait(0.08)
            if U.Stop then
                if U.Call then U.Call(U.Stop, item) else U.Stop:FireServer(item) end
            end
        end))
    end

    local function PlaceCrystalSkullKeysDrag()
        local keys = GetCrystalSkullKeys()
        if #keys < 4 then
            status("Fehler: Nur " .. #keys .. "/4 Crystal Skull Keys gefunden")
            return false
        end

        status("4 Crystal Skull Keys werden auf die Podeste verteilt...")
        local podiumIndex = 4
        for i = 1, 4 do
            local pos = GetPodiumCFrame(podiumIndex)
            if not pos then
                status("Fehler: Podium " .. podiumIndex .. " nicht gefunden")
                return false
            end
            status("Crystal Skull Key " .. i .. "/4 -> Podium[" .. podiumIndex .. "]")
            if not MoveItemToCFrame(keys[i], pos) then
                status("Fehler beim Teleportieren von Crystal Skull Key " .. i)
                return false
            end
            podiumIndex -= 1
            task.wait(0.35)
        end

        task.wait(0.5)
        status("Alle 4 Crystal Skull Keys teleportiert")
        return true
    end

    -- Crystal Skull Keys per Remote einsetzen
    --   ReplicatedStorage.RemoteEvents.RequestAddJungleTempleGem (wird per InvokeServer aufgerufen)
    --   Argumente: 1 = Crystal Skull Key (Instanz), 2 = Podest (Kind von ...Functional.Podiums)
    -- Jedes der 4 Podeste bekommt genau einen Key; die Keys sind identisch, die Zuordnung ist egal.
    -- Erfolg = Server hat den Key verbraucht (Parent nicht mehr Items) und nicht explizit false geliefert.
    local remoteCache = {}
    local function GetRemote(name)
        local r = remoteCache[name]
        if r and r.Parent then return r end
        r = game:GetService("ReplicatedStorage"):FindFirstChild(name, true)
        if r and (r:IsA("RemoteEvent") or r:IsA("RemoteFunction")) then
            remoteCache[name] = r
            return r
        end
        return nil
    end

    local function CallRemote(remote, ...)
        if U and U.Call then return U.Call(remote, ...) end
        if remote:IsA("RemoteFunction") then
            return pcall(remote.InvokeServer, remote, ...)
        end
        return pcall(remote.FireServer, remote, ...)
    end

    local function GetPodiums()
        local folder = U.Path(workspace, "Map", "Landmarks", "Jungle Temple", "Functional", "Podiums")
        return folder and folder:GetChildren() or {}
    end

    local function PlaceKeysByRemote(maxSeconds)
        local remote = GetRemote("RequestAddJungleTempleGem")
        if not remote then return false end

        local t0 = os.clock()
        local filled, filledCount = {}, 0
        local need = 4

        while isOn() do
            local podiums = GetPodiums() -- jedes Mal neu: Streaming kann sie erst später laden
            if #podiums > 0 then need = #podiums end

            local keys = GetCrystalSkullKeys()
            local ki = 1
            for _, podium in ipairs(podiums) do
                if not isOn() then return false end
                if not filled[podium] then
                    local key = keys[ki]
                    if not key then break end
                    ki += 1
                    status("Crystal Skull Key " .. (filledCount + 1) .. "/" .. need .. " -> Podest")
                    local ok, res = CallRemote(remote, key, podium)
                    task.wait(0.1)
                    local consumed = (key.Parent ~= U.Items) -- zerstört bzw. nicht mehr in Items
                    if ok and res ~= false and consumed then
                        filled[podium] = true
                        filledCount += 1
                    end
                end
            end

            if filledCount >= need and need > 0 then
                status("Alle " .. need .. " Crystal Skull Keys eingesetzt")
                return true
            end
            if os.clock() - t0 >= maxSeconds then break end
            task.wait(0.5)
        end

        status("Fehler: nur " .. filledCount .. "/" .. need .. " Keys eingesetzt")
        return false
    end

    -- Keys einsetzen: Remote-Methode, sonst alte Drag-Methode nach fester Wartezeit
    local function PlaceKeys()
        local maxSeconds = Options.JungleTempleWait and Options.JungleTempleWait.Value or 15
        if GetRemote("RequestAddJungleTempleGem") then
            return PlaceKeysByRemote(maxSeconds)
        end
        status("RequestAddJungleTempleGem nicht gefunden, nutze Drag-Methode")
        if not WaitJungle(maxSeconds, "Beim Jungle Temple") then return false end
        return PlaceCrystalSkullKeysDrag()
    end

    -- Nach der Rückkehr zum Campfire auf die Gems warten (früher weiter, sobald die Anzahl 1,5 s stabil ist)
    local function WaitForGems(seconds, early)
        if not early then
            return WaitJungle(seconds, "Beim Campfire")
        end
        local t0 = os.clock()
        local lastCount, stableSince, lastShown = -1, os.clock(), -1
        while os.clock() - t0 < seconds do
            if not isOn() then return false end
            local _, n = U.Collect(U.GemItems, true)
            n = n or 0
            if n ~= lastCount then
                lastCount, stableSince = n, os.clock()
            elseif n > 0 and os.clock() - stableSince >= 1.5 then
                status("Beim Campfire | " .. n .. " Gem(s) da, weiter")
                return true
            end
            local remaining = math.ceil(seconds - (os.clock() - t0))
            if remaining ~= lastShown then
                lastShown = remaining
                status("Beim Campfire | warte auf Gems | " .. remaining .. "s")
            end
            task.wait(0.25)
        end
        return isOn()
    end

    -- Chests in den Jungle Temples (RequestOpenItemChest)
    local TEMPLE_NAMES = {
        "Jungle MiniTemple1", "Jungle MiniTemple2", "Jungle MiniTemple3", "Jungle MiniTemple4",
        "Jungle Temple",
    }
    local CHEST_PATTERN = "chest" -- Teil des Namens (Groß-/Kleinschreibung egal)
    local TEMPLE_MARGIN = 15      -- Studs um die Temple-Box herum, in denen Chests zählen
    local STREAM_WAIT = 2         -- Sekunden nach dem Teleport, damit Chests nachladen
    local openedChests = setmetatable({}, { __mode = "k" }) -- schon geöffnete Instanzen nicht erneut anfassen
    local openRemote

    local function GetOpenChestRemote()
        if openRemote and openRemote.Parent then return openRemote end
        local remote = game:GetService("ReplicatedStorage"):FindFirstChild("RequestOpenItemChest", true)
        if not (remote and remote:IsA("RemoteEvent")) then
            remote = workspace:FindFirstChild("RequestOpenItemChest", true)
        end
        if remote and remote:IsA("RemoteEvent") then
            openRemote = remote
            return remote
        end
        return nil
    end

    local function GetTempleInstance(name)
        return U.Path(workspace, "Map", "Landmarks", name)
    end

    -- Box des Temples: (CFrame, Size). Model -> Bounding Box, sonst AABB aller Parts.
    local function GetBounds(inst)
        if inst:IsA("Model") then
            local ok, cf, size = pcall(inst.GetBoundingBox, inst)
            if ok and cf then return cf, size end
        end
        local minV, maxV
        for _, d in ipairs(inst:GetDescendants()) do
            if d:IsA("BasePart") then
                local cf, sz = d.CFrame, d.Size
                local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
                local half = Vector3.new(
                    (math.abs(r.X) * sz.X + math.abs(u.X) * sz.Y + math.abs(l.X) * sz.Z) / 2,
                    (math.abs(r.Y) * sz.X + math.abs(u.Y) * sz.Y + math.abs(l.Y) * sz.Z) / 2,
                    (math.abs(r.Z) * sz.X + math.abs(u.Z) * sz.Y + math.abs(l.Z) * sz.Z) / 2
                )
                local lo, hi = cf.Position - half, cf.Position + half
                minV = minV and Vector3.new(math.min(minV.X, lo.X), math.min(minV.Y, lo.Y), math.min(minV.Z, lo.Z)) or lo
                maxV = maxV and Vector3.new(math.max(maxV.X, hi.X), math.max(maxV.Y, hi.Y), math.max(maxV.Z, hi.Z)) or hi
            end
        end
        if not minV then return nil end
        return CFrame.new((minV + maxV) / 2), maxV - minV
    end

    local function IsChestName(name)
        return string.find(string.lower(name), CHEST_PATTERN, 1, true) ~= nil
    end

    -- Ungeöffnete Chests, die zu diesem Temple gehören:
    --  1) Chests (Models/Parts) unterhalb des Temple-Models
    --  2) Chests in workspace.Items, deren Position innerhalb der Temple-Box (+ Margin) liegt
    local function FindTempleChests(temple)
        local found, seen = {}, {}
        local function add(inst)
            if seen[inst] or openedChests[inst] or not inst.Parent then return end
            local cf = U.CFrameOf(inst)
            if not cf then return end
            seen[inst] = true
            table.insert(found, { inst = inst, pos = cf.Position })
        end

        for _, d in ipairs(temple:GetDescendants()) do
            if (d:IsA("Model") or d:IsA("BasePart")) and IsChestName(d.Name) and not seen[d.Parent] then
                add(d)
            end
        end

        local boxCF, boxSize = GetBounds(temple)
        if boxCF and U.Items then
            local half = boxSize / 2 + Vector3.new(TEMPLE_MARGIN, TEMPLE_MARGIN, TEMPLE_MARGIN)
            for _, inst in ipairs(U.Items:GetChildren()) do
                if IsChestName(inst.Name) then
                    local cf = U.CFrameOf(inst)
                    if cf then
                        local rel = boxCF:PointToObjectSpace(cf.Position)
                        if math.abs(rel.X) <= half.X and math.abs(rel.Y) <= half.Y and math.abs(rel.Z) <= half.Z then
                            add(inst)
                        end
                    end
                end
            end
        end

        return found
    end

    -- Öffnet alle ungeöffneten Chests eines Temples (nächste zuerst). Gibt die Anzahl zurück.
    local function OpenChestsOfTemple(templeName, temple, remote, offset)
        local opened = 0
        local from = Vector3.zero
        do
            local char = Player.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            if hrp then from = hrp.Position end
        end

        local chests = FindTempleChests(temple)
        while #chests > 0 and isOn() do
            local bestI, bestD = 1, math.huge
            for i, c in ipairs(chests) do
                local d = (c.pos - from).Magnitude
                if d < bestD then bestI, bestD = i, d end
            end
            local c = table.remove(chests, bestI)

            if c.inst.Parent then
                status("Jungle pausiert | " .. templeName .. " | Chest " .. (opened + 1) .. " (" .. #chests .. " weitere)")
                local char = Player.Character
                local hrp = char and char:FindFirstChild("HumanoidRootPart")
                if not hrp then break end
                if not noTeleport() then
                    pcall(function()
                        char:PivotTo(CFrame.new(c.pos + Vector3.new(0, offset, 0)))
                        hrp.AssemblyLinearVelocity = Vector3.zero
                    end)
                    from = c.pos
                    task.wait(0.15)
                end
                if (U.Call and U.Call(remote, c.inst)) or (not U.Call and pcall(remote.FireServer, remote, c.inst)) then
                    openedChests[c.inst] = true
                    opened += 1
                end
                task.wait(0.4)
            end

            if #chests == 0 then
                chests = FindTempleChests(temple) -- nachgeladene Chests mitnehmen
            end
        end
        return opened
    end

    -- Geht alle Jungle Temples durch und öffnet jede ungeöffnete Chest darin.
    -- Der Aufrufer (doRound) wartet synchron -> der restliche Jungle-Ablauf ist währenddessen pausiert.
    local function OpenJungleChests()
        local remote = GetOpenChestRemote()
        if not remote then
            status("Fehler: RequestOpenItemChest nicht gefunden")
            return 0
        end

        local offsetOpt = ctx.Options.JungleChestOffset
        local offset = offsetOpt and offsetOpt.Value or 3
        local total = 0

        for _, name in ipairs(TEMPLE_NAMES) do
            if not isOn() then break end
            local temple = GetTempleInstance(name)
            if temple then
                -- erst ohne Teleport schauen (Chests evtl. schon geladen), sonst hinfliegen und nachladen lassen
                if not noTeleport() and #FindTempleChests(temple) == 0 then
                    local cf = U.CFrameOf(temple)
                    if cf then
                        status("Jungle pausiert | Suche Chests bei " .. name .. "...")
                        TeleportCharacterTo(cf)
                        task.wait(STREAM_WAIT)
                    end
                end
                total += OpenChestsOfTemple(name, temple, remote, offset)
            end
        end

        return total
    end

    -- eine komplette Runde: "done" | "retry" | "stop"
    local function doRound()
        local roundStart = os.clock()
        status("Starte Jungle-Ablauf...")
        local early = Toggles.JungleEarlyLeave and Toggles.JungleEarlyLeave.Value

        -- Wiedereinstieg: liegen schon 4 Keys vor, MiniTemples überspringen
        local skip = Toggles.JungleSkipIfKeys and Toggles.JungleSkipIfKeys.Value and #GetCrystalSkullKeys() >= 4
        if noTeleport() then
            status("Teleport aus: MiniTemples übersprungen (" .. #GetCrystalSkullKeys() .. " Keys vorhanden)")
        elseif skip then
            status("4 Crystal Skull Keys vorhanden, MiniTemples übersprungen")
        else
            for i = 1, 4 do
                local name = "Jungle MiniTemple" .. i
                local cf = GetLandmark(name)
                if not cf then status("Fehler: " .. name .. " nicht gefunden") return "retry" end
                status("Teleport zu " .. name .. "...")
                local before = #GetCrystalSkullKeys()
                TeleportCharacterTo(cf)
                local untilFn = early and function() return #GetCrystalSkullKeys() > before end or nil
                if not WaitJungle(10, "Bei " .. name, untilFn) then return "stop" end
            end
        end

        if not noTeleport() then
            local templeCF = GetTemplePosition()
            if not templeCF then status("Fehler: Jungle Temple Ziel nicht gefunden") return "retry" end
            status("Teleport zum Jungle Temple...")
            TeleportCharacterTo(templeCF)
        end

        if not PlaceKeys() then
            return isOn() and "retry" or "stop"
        end
        task.wait(0.3)

        if not noTeleport() then
            local returnCF = GetCampfireReturn()
            if not returnCF then status("Fehler: Campfire-Rückkehrziel nicht gefunden") return "retry" end
            status("Teleport zurück zum Campfire...")
            TeleportCharacterTo(returnCF)
        end
        local gemWait = Options.JungleGemWait and Options.JungleGemWait.Value or 12
        if not WaitForGems(gemWait, early) then return "stop" end

        status("Cultist Gem und Forest Fragment werden zum Scrapper gebracht...")
        if U.BringGems() == nil then
            status("Fehler: Scrapper nicht gefunden")
        else
            status("Gems zum Scrapper gebracht")
        end

        local chestToggle = Toggles.JungleOpenChests
        if chestToggle and chestToggle.Value then
            status("Jungle pausiert | Chests in den Jungle Temples werden geöffnet...")
            local n = OpenJungleChests()
            status(n .. " Chest(s) geöffnet | Jungle läuft weiter")
            local back = GetCampfireReturn()
            if back and isOn() then TeleportCharacterTo(back) end
        end

        status(string.format("Runde abgeschlossen in %.0f s. Starte nächsten Durchlauf...", os.clock() - roundStart))
        return "done"
    end

    local function round()
        if running then return end
        running = true
        local ok, res = pcall(doRound)
        running = false
        if not ok then status("Fehler: " .. tostring(res)) end
        if not isOn() then status("Bereit") end
    end

    local start = U.Loop("AutoJungle", function() return Options.JunglePause and Options.JunglePause.Value or 2 end, round)

    local Box = (ctx.Tabs.Jungle or ctx.Tabs.Main):AddLeftGroupbox("Auto Jungle Temple")
    StatusLabel = Box:AddLabel("Jungle Temple: Bereit", true)
    Box:AddToggle("AutoJungle", {
        Text = "Auto Jungle Temple",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddToggle("JungleNoTeleport", {
        Text = "Teleport komplett auslassen",
        Default = false,
        Tooltip = "Der Spieler bewegt sich nie. Nur Remotes (Keys einsetzen, Chests öffnen) und Gems-Transport. Nutzt nur bereits vorhandene Keys",
    })
    Box:AddToggle("JungleEarlyLeave", {
        Text = "Früher weiter (Key/Gems erkannt)",
        Default = true,
        Tooltip = "Verlässt ein MiniTemple, sobald ein neuer Crystal Skull Key erscheint, und geht am Campfire weiter, sobald die Gems da sind. Aus = feste Zeiten wie im Original",
    })
    Box:AddToggle("JungleSkipIfKeys", {
        Text = "MiniTemples überspringen bei 4 Keys",
        Default = true,
        Tooltip = "Liegen schon 4 Crystal Skull Keys vor, geht es direkt zum Jungle Temple",
    })
    Box:AddSlider("JungleTempleWait", {
        Text = "Max. Zeit am Temple (Keys einsetzen)",
        Default = 15,
        Min = 5,
        Max = 30,
        Rounding = 0,
        Suffix = "s",
    })
    Box:AddSlider("JungleGemWait", {
        Text = "Max. Wartezeit auf Gems",
        Default = 12,
        Min = 5,
        Max = 30,
        Rounding = 0,
        Suffix = "s",
    })
    Box:AddSlider("JunglePause", {
        Text = "Pause zwischen Runden",
        Default = 2,
        Min = 0.5,
        Max = 10,
        Rounding = 1,
        Suffix = "s",
    })
    Box:AddToggle("JungleOpenChests", {
        Text = "Chests in Jungle Temples öffnen",
        Default = true,
        Tooltip = "Öffnet nach jeder erfolgreichen Runde alle ungeöffneten Chests in den Jungle Temples (RequestOpenItemChest). Der Jungle-Ablauf pausiert währenddessen",
    })
    Box:AddSlider("JungleChestOffset", {
        Text = "Y-Offset Chest",
        Default = 3,
        Min = 0,
        Max = 15,
        Rounding = 0,
        Suffix = " studs",
    })
end
