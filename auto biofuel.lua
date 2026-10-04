-- 99 Nights Hub | Modul: Auto Biofuel (Luau, Obsidian UI)
-- Bringt Pumpkins zu workspace.Structures["Biofuel Processor"].TouchZone.
-- Ablauf pro Item: greifen -> zur TouchZone teleportieren -> loslassen. Braucht das Core-Modul.
-- Weitere Items für den Processor: einfach unten in BiofuelItems eintragen.

return function(ctx)
    local Library, Options = ctx.Library, ctx.Options
    local U = ctx.Util
    if not (U and U.Collect) then
        Library:Notify("Auto Biofuel: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local BiofuelItems = { ["Pumpkin"] = true }

    local zone
    local function GetTouchZone()
        if not (zone and zone.Parent) then
            zone = U.Path(workspace, "Structures", "Biofuel Processor", "TouchZone")
        end
        return zone
    end

    local function step()
        local items, n = U.Collect(BiofuelItems)
        if n == 0 then return end

        local cf = U.CFrameOf(GetTouchZone())
        if not cf then U.Log("Biofuel", "Biofuel Processor / TouchZone nicht gefunden") return end

        local target = cf + Vector3.new(0, Options.BiofuelHeight.Value, 0)
        U.Log("Biofuel", n, "Items ->", tostring(target.Position))
        for i = 1, n do
            U.TeleportItem(items[i], target)
            task.wait(0.05)
        end
    end

    local start = U.Loop("AutoBiofuel", function() return Options.BiofuelInterval.Value end, step)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddLeftGroupbox("Auto Biofuel")
    Box:AddToggle("AutoBiofuel", {
        Text = "Auto Biofuel (Pumpkin -> Processor)",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("BiofuelInterval", { Text = "Pause", Default = 0.5, Min = 0.2, Max = 5, Rounding = 1, Suffix = "s" })
    Box:AddSlider("BiofuelHeight", { Text = "Abwurf-Höhe", Default = 1.5, Min = 0, Max = 10, Rounding = 1, Suffix = " studs" })
    Box:AddButton({ Text = "Einmal ausführen", Func = function() task.spawn(function() pcall(step) end) end })
end
