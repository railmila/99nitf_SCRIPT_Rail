-- 99 Nights Hub | Modul: Auto Jungle Temple (Luau, Obsidian UI)
-- Portiert aus RunJungleTemple des Original-Scripts. Braucht das Core-Modul.
-- Ablauf pro Runde: MiniTemple 1-4 (je 10 s) -> Jungle Temple (15 s) -> 4 Crystal Skull Keys auf die
-- Podeste (4,3,2,1) -> zurück zum Campfire (12 s) -> Gems zum Scrapper -> 2 s Pause -> nächste Runde.
-- Bei einem Fehler (Ziel nicht gefunden) startet die Runde nach 2 s neu, wie im Original.

return function(ctx)
    local Library, Toggles = ctx.Library, ctx.Toggles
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

    local function TeleportCharacterTo(cframe)
        local Character = Player.Character
        if not Character or not Character:FindFirstChild("HumanoidRootPart") then return false end
        return (pcall(function() Character:PivotTo(cframe + TELEPORT_OFFSET) end))
    end

    -- Wartezeit mit Countdown, bricht ab, sobald der Toggle ausgeschaltet wird
    local function WaitJungle(seconds, label)
        for remaining = seconds, 1, -1 do
            if not isOn() then return false end
            status(label .. " | " .. remaining .. "s")
            task.wait(1)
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
            if U.Start then
                U.Start:FireServer(item)
                task.wait(0.15)
            end
            setPos()
            task.wait(0.08)
            setPos()
            task.wait(0.08)
            if U.Stop then U.Stop:FireServer(item) end
        end))
    end

    local function PlaceCrystalSkullKeys()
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

    -- eine komplette Runde: "done" | "retry" | "stop"
    local function doRound()
        status("Starte Jungle-Ablauf...")

        for i = 1, 4 do
            local name = "Jungle MiniTemple" .. i
            local cf = GetLandmark(name)
            if not cf then status("Fehler: " .. name .. " nicht gefunden") return "retry" end
            status("Teleport zu " .. name .. "...")
            TeleportCharacterTo(cf)
            if not WaitJungle(10, "Bei " .. name) then return "stop" end
        end

        local templeCF = GetTemplePosition()
        if not templeCF then status("Fehler: Jungle Temple Ziel nicht gefunden") return "retry" end
        status("Teleport zum Jungle Temple...")
        TeleportCharacterTo(templeCF)
        if not WaitJungle(15, "Beim Jungle Temple") then return "stop" end

        if not PlaceCrystalSkullKeys() then return "retry" end
        task.wait(0.5)

        local returnCF = GetCampfireReturn()
        if not returnCF then status("Fehler: Campfire-Rückkehrziel nicht gefunden") return "retry" end
        status("Teleport zurück zum Campfire...")
        TeleportCharacterTo(returnCF)
        if not WaitJungle(12, "Beim Campfire") then return "stop" end

        status("Cultist Gem und Forest Fragment werden zum Scrapper gebracht...")
        if U.BringGems() == nil then
            status("Fehler: Scrapper nicht gefunden")
        else
            status("Gems zum Scrapper gebracht")
        end

        status("Jungle-Runde abgeschlossen. Starte nächsten Durchlauf...")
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

    local start = U.Loop("AutoJungle", function() return 2 end, round)

    local Box = (ctx.Tabs.Jungle or ctx.Tabs.Main):AddLeftGroupbox("Auto Jungle Temple")
    StatusLabel = Box:AddLabel("Jungle Temple: Bereit", true)
    Box:AddToggle("AutoJungle", {
        Text = "Auto Jungle Temple",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
end
