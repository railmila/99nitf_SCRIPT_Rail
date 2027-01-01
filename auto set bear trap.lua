-- 99 Nights Hub | Modul: Auto Set Bear Trap (Luau, Obsidian UI)
-- Braucht das Core-Modul.
--
-- Sendet für jede Falle in workspace.Structures mit dem Namen "Bear Trap" den Remote
--   RequestSetTrap(<Bear Trap Instance>)
-- Läuft in einer Schleife (Intervall-Slider 0.01 - 3 s, eigene Schleife statt U.Loop, das bei 0.03 s deckelt),
-- damit ausgelöste Fallen automatisch neu gestellt werden.
-- Der Remote wird je nach Typ per FireServer (RemoteEvent) oder InvokeServer (RemoteFunction) gesendet.
--
-- Gist-Dateiname: "auto set bear trap"
-- Tab: Survival

return function(ctx)
    local Library, Options = ctx.Library, ctx.Options
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local Workspace = game:GetService("Workspace")
    local Player = Players.LocalPlayer
    local U = ctx.Util
    if not (U and U.Loop and U.Log and U.SetLabel) then
        Library:Notify("Auto Set Bear Trap: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local TRAP_NAME = "bear trap" -- Vergleich ohne Groß-/Kleinschreibung
    local UNLIMITED_DIST = 500    -- Sliderwert, ab dem die Entfernung ignoriert wird

    ------------------------------------------------------------------
    -- Remote (gecacht)
    ------------------------------------------------------------------
    local remote
    local function getRemote()
        if remote and remote.Parent then return remote end
        local r = ReplicatedStorage:FindFirstChild("RequestSetTrap", true)
        if r and (r:IsA("RemoteEvent") or r:IsA("RemoteFunction")) then
            remote = r
            return r
        end
        return nil
    end

    local function callRemote(r, ...)
        if U and U.Call then return U.Call(r, ...) end
        if r:IsA("RemoteFunction") then
            return pcall(r.InvokeServer, r, ...)
        end
        return pcall(r.FireServer, r, ...)
    end

    ------------------------------------------------------------------
    -- Fallen finden
    ------------------------------------------------------------------
    local function getTraps()
        local list = {}
        local structures = Workspace:FindFirstChild("Structures")
        if not structures then return list end

        local char = Player.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local maxDist = Options.TrapMaxDist and Options.TrapMaxDist.Value or UNLIMITED_DIST
        local limited = maxDist < UNLIMITED_DIST

        for _, child in ipairs(structures:GetChildren()) do
            if string.lower(child.Name) == TRAP_NAME then
                if limited then
                    local cf = U.CFrameOf(child)
                    if root and cf and (cf.Position - root.Position).Magnitude <= maxDist then
                        list[#list + 1] = child
                    end
                else
                    list[#list + 1] = child
                end
            end
        end
        return list
    end

    ------------------------------------------------------------------
    -- Ein Durchlauf
    ------------------------------------------------------------------
    local rounds = 0
    local lastStatus = 0
    local StatusLabel

    -- Status nur ca. 1x pro Sekunde aktualisieren (bei sehr kleinem Intervall sonst UI-Spam)
    local function setStatus(text, force)
        if force or os.clock() - lastStatus >= 1 then
            lastStatus = os.clock()
            U.SetLabel(StatusLabel, text)
        end
    end

    local function isOn()
        local t = ctx.Toggles.AutoSetBearTrap
        return t and t.Value and not Library.Unloaded
    end

    local function step()
        local r = getRemote()
        if not r then
            setStatus("Auto Set Bear Trap: RequestSetTrap nicht gefunden")
            return
        end

        local traps = getTraps()
        if #traps == 0 then
            setStatus("Auto Set Bear Trap: keine Bear Trap in Reichweite")
            return
        end

        for _, trap in ipairs(traps) do
            if not isOn() then return end
            if trap.Parent then
                task.spawn(callRemote, r, trap) -- eigener Thread, falls der Remote eine Funktion ist
            end
        end

        rounds += 1
        if os.clock() - lastStatus >= 1 then
            U.Log("BearTrap", #traps, "Fallen, Runde", rounds)
        end
        setStatus("Auto Set Bear Trap: " .. #traps .. " Falle(n) | Runde " .. rounds)
    end

    -- eigene Schleife: erlaubt Intervalle bis 0.01 s (U.Loop deckelt bei 0.03 s)
    local gen = 0
    local function start()
        gen += 1
        local my = gen
        task.spawn(function()
            while isOn() and my == gen do
                local ok, err = pcall(step)
                if not ok then U.Log("BearTrap", "Fehler:", err) end
                task.wait(math.max(Options.TrapInterval.Value, 0.01))
            end
        end)
    end

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Auto Set Bear Trap")
    Box:AddToggle("AutoSetBearTrap", {
        Text = "Auto Set Bear Trap",
        Default = false,
        Tooltip = "Sendet RequestSetTrap für alle Bear Traps in workspace.Structures",
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("TrapInterval", {
        Text = "Wiederholung (Intervall)",
        Default = 1,
        Min = 0.01,
        Max = 3,
        Rounding = 2,
        Suffix = "s",
    })
    Box:AddSlider("TrapMaxDist", {
        Text = "Max. Entfernung (500 = unbegrenzt)",
        Default = 500,
        Min = 5,
        Max = UNLIMITED_DIST,
        Rounding = 0,
        Suffix = " studs",
    })
    Box:AddButton({ Text = "Einmal setzen", Func = function() task.spawn(function() pcall(step) end) end })
    StatusLabel = Box:AddLabel("Auto Set Bear Trap: Bereit", true)
end
