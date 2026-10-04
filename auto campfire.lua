-- 99 Nights Hub | Modul: Campfire v3 (Luau, Obsidian UI)
-- Aus InstantCampfireItems / AutoCampfireCheck des Original-Scripts. Braucht das Core-Modul.
-- Instant Campfire = Button. Auto Campfire = Schleife: unter dem Limit -> Brennstoff bringen,
-- bis 100 % oder kein Brennstoff mehr da ist.
-- Optimiert: Items aus dem Core-Index, Fuel-Anzeige gecacht, Statuslabel nur bei Änderung (1x pro Sekunde).

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local U = ctx.Util
    if not (U and U.Collect) then
        Library:Notify("Campfire: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local FuelNames = {
        ["Fuel Canister"] = true, ["Coal"] = true, ["Oil Barrel"] = true, ["Biofuel"] = true,
    }

    local fillObj
    local function GetFuelPercent()
        if not (fillObj and fillObj.Parent) then
            fillObj = U.Path(workspace, "Map", "Campground", "MainFire", "Center",
                "BillboardGui", "Frame", "Background", "Fill")
        end
        return fillObj and math.clamp(fillObj.Size.X.Scale * 100, 0, 100) or nil
    end

    -- bringt allen Brennstoff zum Feuer, gibt die Anzahl zurück (nil = Feuer nicht gefunden)
    local function InstantCampfireItems()
        local items, n = U.Collect(FuelNames)
        if n == 0 then return 0 end
        local campfireCFrame = U.GetCampfireCFrame()
        if not campfireCFrame then return nil end
        local target = campfireCFrame + Vector3.new(0, U.Y_OFFSET, 0)
        for i = 1, n do
            U.TeleportItem(items[i], target)
            task.wait(0.05)
        end
        return n
    end

    local function AutoCampfireCheck()
        local fuel = GetFuelPercent()
        if not fuel then U.Log("Campfire", "Fuel-Wert nicht gefunden") return end
        if fuel >= Options.CampfireLimit.Value then return end

        repeat
            local brought = InstantCampfireItems()
            if not brought then U.Log("Campfire", "Feuer nicht gefunden") return end
            if brought == 0 then U.Log("Campfire", "kein Brennstoff vorhanden") return end
            U.Log("Campfire", brought, "Items gebracht")
            task.wait(0.5)
            fuel = GetFuelPercent() or 100
        until fuel >= 100 or not Toggles.AutoCampfire.Value
    end

    local start = U.Loop("AutoCampfire", function() return Options.CampfireInterval.Value end, AutoCampfireCheck)

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Campfire")
    local Status = Box:AddLabel("Campfire: Lade...", true)

    Box:AddToggle("AutoCampfire", {
        Text = "Auto Campfire",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("CampfireLimit", { Text = "Auffüllen unter", Default = 25, Min = 1, Max = 100, Rounding = 0, Suffix = "%" })
    Box:AddSlider("CampfireInterval", { Text = "Prüf-Intervall", Default = 5, Min = 1, Max = 30, Rounding = 0, Suffix = "s" })
    Box:AddButton({ Text = "Instant Campfire", Func = function()
        task.spawn(function()
            local ok, res = pcall(InstantCampfireItems)
            if not ok then U.Log("Campfire", "Fehler:", res)
            elseif res == nil then U.Log("Campfire", "Feuer nicht gefunden") end
        end)
    end })

    -- Statusanzeige (1x pro Sekunde, nur bei Änderung, nur wenn das Menü offen ist)
    task.spawn(function()
        while not Library.Unloaded do
            local fuel = GetFuelPercent()
            local text = fuel
                and string.format("Campfire: %.0f%% (Limit %d%%)", fuel, Options.CampfireLimit.Value)
                or "Campfire: Fuel-Wert nicht gefunden"
            U.SetLabel(Status, text)
            task.wait(1)
        end
    end)
end
