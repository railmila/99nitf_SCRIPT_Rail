-- 99 Nights Hub | Modul: Auto Biofuel v2 (Luau, Obsidian UI)
-- Verarbeitet Items im Biofuel Processor. Braucht das Core-Modul.
-- Items: Pumpkin, Shark, Swordfish, Clownfish, Mackerel, Cooked Mackerel, Cooked Shark, Cooked Swordfish.
-- (Cultist-Items laufen über Auto Campfire.)
--
-- Verarbeiten per Remote (aus Cobalt):
--   RequestProcessToBiofuel (RemoteFunction)  InvokeServer(workspace.Structures["Biofuel Processor"], <Item>)
-- Toggle "Teleport + Remote": an = Item erst zur TouchZone des Processors teleportieren, dann Remote senden;
-- aus = nur Remote (Item bleibt, wo es ist). Fehlt der Remote, wird automatisch teleportiert.
-- Weitere Items für den Processor: einfach unten in BiofuelItems eintragen.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local U = ctx.Util
    if not (U and U.Collect) then
        Library:Notify("Auto Biofuel: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local BiofuelItems = {
        ["Pumpkin"] = true,
        ["Shark"] = true, ["Swordfish"] = true, ["Clownfish"] = true, ["Mackerel"] = true,
        ["Cooked Mackerel"] = true, ["Cooked Shark"] = true, ["Cooked Swordfish"] = true,
    }

    ------------------------------------------------------------------
    -- Remote / Processor
    ------------------------------------------------------------------
    local processRemote
    local function getRemote()
        if processRemote and processRemote.Parent then return processRemote end
        local r = ReplicatedStorage:FindFirstChild("RequestProcessToBiofuel", true)
        if r and (r:IsA("RemoteEvent") or r:IsA("RemoteFunction")) then
            processRemote = r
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

    local processor
    local function getProcessor()
        if not (processor and processor.Parent) then
            processor = U.Path(workspace, "Structures", "Biofuel Processor")
        end
        return processor
    end

    local zone
    local function getTouchZone()
        if not (zone and zone.Parent) then
            zone = U.Path(workspace, "Structures", "Biofuel Processor", "TouchZone")
        end
        return zone
    end

    local function useTeleport()
        local t = Toggles.BiofuelUseTeleport
        return t and t.Value or false
    end

    ------------------------------------------------------------------
    -- Ein Durchlauf
    ------------------------------------------------------------------
    local warnedNoRemote = false

    local function step()
        local items, n = U.Collect(BiofuelItems, true)
        if n == 0 then return end

        local remote = getRemote()
        local tp = useTeleport()
        if not remote then
            tp = true
            if not warnedNoRemote then
                warnedNoRemote = true
                U.Log("Biofuel", "RequestProcessToBiofuel nicht gefunden, nutze Teleport")
            end
        end

        local proc = getProcessor()
        if remote and not proc then
            U.Log("Biofuel", "Biofuel Processor nicht gefunden")
            return
        end

        local target
        if tp then
            local cf = U.CFrameOf(getTouchZone())
            if not cf then U.Log("Biofuel", "Biofuel Processor / TouchZone nicht gefunden") return end
            target = cf + Vector3.new(0, Options.BiofuelHeight.Value, 0)
        end

        U.Log("Biofuel", n, "Items", tp and (remote and "(Teleport + Remote)" or "(Teleport)") or "(Remote)")
        for i = 1, n do
            local item = items[i]
            if item and item.Parent then
                if tp then
                    U.TeleportItem(item, target)
                    if remote then task.wait(0.1) end -- Item soll beim Remote schon am Processor liegen
                end
                if remote and item.Parent then
                    task.spawn(callRemote, remote, proc, item) -- eigener Thread: RemoteFunction wartet auf den Server
                end
                task.wait(0.05)
            end
        end
    end

    local start = U.Loop("AutoBiofuel", function() return Options.BiofuelInterval.Value end, step)

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddLeftGroupbox("Auto Biofuel")
    Box:AddToggle("AutoBiofuel", {
        Text = "Auto Biofuel (Pumpkin, Fische)",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddToggle("BiofuelUseTeleport", {
        Text = "Teleport + Remote (aus = nur Remote)",
        Default = false,
        Tooltip = "An: Item zuerst zum Processor teleportieren, dann RequestProcessToBiofuel senden. Aus: nur der Remote",
    })
    Box:AddSlider("BiofuelInterval", { Text = "Pause", Default = 0.5, Min = 0.2, Max = 5, Rounding = 1, Suffix = "s" })
    Box:AddSlider("BiofuelHeight", { Text = "Abwurf-Höhe (nur Teleport)", Default = 1.5, Min = 0, Max = 10, Rounding = 1, Suffix = " studs" })
    Box:AddButton({ Text = "Einmal ausführen", Func = function() task.spawn(function() pcall(step) end) end })
end
