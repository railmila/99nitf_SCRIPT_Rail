-- 99 Nights Hub | Modul: Campfire v5 (Luau, Obsidian UI)
-- Aus InstantCampfireItems / AutoCampfireCheck des Original-Scripts. Braucht das Core-Modul.
-- v5: Auto Campfire bringt immer nur EIN Item. Danach wird geprüft, ob das Feuer noch unter dem
--     eingestellten Limit liegt; wenn ja, kommt das nächste Item. Der Button "Instant Campfire"
--     behandelt wie bisher ALLE Brennstoff-Items auf einmal.
--     Je Item wird bestätigt, dass es verbrannt wurde (Item weg oder Füllstand gestiegen, max. 2,5 s).
--     Items, die nicht verbrannt werden, werden 30 s übersprungen; nach 3 Fehlschlägen in Folge Abbruch.
--
-- Verbrennen per Remote (aus Cobalt):
--   RequestBurnItem (RemoteEvent)  FireServer(workspace.Map.Campground.MainFire, <Item>)
-- Toggle "Teleport + Remote": an = Item erst über das Feuer teleportieren, dann Remote senden;
-- aus = nur Remote (Item bleibt, wo es ist). Fehlt der Remote, wird automatisch teleportiert.
--
-- Items: Fuel Canister, Coal, Oil Barrel, Biofuel + alle Items mit "cultist" im Namen
-- (außer "Cultist Experiment", "Cultist Gem" und "Cultist Prototype").
-- Y-Offset über dem Feuer (nur im Teleport-Modus): eigener Slider (Standard 20).

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local U = ctx.Util
    if not (U and U.Collect) then
        Library:Notify("Campfire: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    local CONFIRM_TIMEOUT = 2.5  -- s, so lange wird auf "Item verbrannt" gewartet
    local BAD_SKIP = 30          -- s, so lange wird ein nicht verbranntes Item übersprungen

    local FuelNames = {
        ["Fuel Canister"] = true, ["Coal"] = true, ["Oil Barrel"] = true, ["Biofuel"] = true,
    }

    -- bei der "cultist"-Namenssuche ausgenommen (Kleinschreibung):
    -- Experiment, Gem (geht zum Scrapper/Auto Gems), Prototype (geht zum Scrapper/Auto Scrap)
    local CULTIST_EXCLUDE = {
        ["cultist experiment"] = true,
        ["cultist gem"] = true,
        ["cultist prototype"] = true,
    }

    -- Brennstoff + alle aktuell vorhandenen Items mit "cultist" im Namen (außer Ausnahmen)
    local function buildItemSet()
        local set = {}
        for name in pairs(FuelNames) do set[name] = true end
        for name in pairs(U.Index) do
            local lower = string.lower(name)
            if string.find(lower, "cultist", 1, true) and not CULTIST_EXCLUDE[lower] then
                set[name] = true
            end
        end
        return set
    end

    ------------------------------------------------------------------
    -- Remote / Feuer
    ------------------------------------------------------------------
    local burnRemote
    local function getRemote()
        if burnRemote and burnRemote.Parent then return burnRemote end
        local r = ReplicatedStorage:FindFirstChild("RequestBurnItem", true)
        if r and (r:IsA("RemoteEvent") or r:IsA("RemoteFunction")) then
            burnRemote = r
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

    local mainFire
    local function getMainFire()
        if not (mainFire and mainFire.Parent) then
            mainFire = U.Path(workspace, "Map", "Campground", "MainFire")
        end
        return mainFire
    end

    local function useTeleport()
        local t = Toggles.CampfireUseTeleport
        return t and t.Value or false
    end

    local fillObj
    local function GetFuelPercent()
        if not (fillObj and fillObj.Parent) then
            fillObj = U.Path(workspace, "Map", "Campground", "MainFire", "Center",
                "BillboardGui", "Frame", "Background", "Fill")
        end
        return fillObj and math.clamp(fillObj.Size.X.Scale * 100, 0, 100) or nil
    end

    ------------------------------------------------------------------
    -- Items zum Feuer bringen / verbrennen
    ------------------------------------------------------------------
    -- bereitet Remote / Feuer / Ziel vor; nil = Feuer nicht gefunden
    local function prepareBurn()
        local remote = getRemote()
        local tp = useTeleport()
        if not remote then
            tp = true
            U.Log("Campfire", "RequestBurnItem nicht gefunden, nutze Teleport")
        end

        local fire = getMainFire()
        if remote and not fire then return nil end

        local target
        if tp then
            local campfireCFrame = U.GetCampfireCFrame()
            if not campfireCFrame then return nil end
            local yOffset = Options.CampfireYOffset and Options.CampfireYOffset.Value or 20
            target = campfireCFrame + Vector3.new(0, yOffset, 0)
        end

        return { remote = remote, tp = tp, fire = fire, target = target }
    end

    -- ein Item zum Feuer schicken (Teleport und/oder Remote)
    local function burnItem(plan, item)
        if not (item and item.Parent) then return false end
        if plan.tp then
            U.TeleportItem(item, plan.target)
            if plan.remote then task.wait(0.1) end -- Item soll beim Remote schon am Feuer liegen
        end
        if plan.remote and item.Parent then
            task.spawn(callRemote, plan.remote, plan.fire, item)
        end
        return true
    end

    -- Button "Instant Campfire": ALLE Brennstoff-Items auf einmal.
    -- Gibt die Anzahl behandelter Items zurück (nil = Feuer nicht gefunden).
    local function InstantCampfireItems()
        local items, n = U.Collect(buildItemSet(), true)
        if n == 0 then return 0 end

        local plan = prepareBurn()
        if not plan then return nil end

        local handled = 0
        for i = 1, n do
            if burnItem(plan, items[i]) then
                handled += 1
                task.wait(0.05)
            end
        end
        return handled
    end

    -- Auto Campfire: ein Item nach dem anderen, bis das Limit erreicht ist
    local badAt = setmetatable({}, { __mode = "k" }) -- Item -> os.clock(), seit wann es nicht verbrannt wird

    local function nextItem()
        local items, n = U.Collect(buildItemSet(), true)
        local now = os.clock()
        for i = 1, n do
            local item = items[i]
            local bad = badAt[item]
            if item.Parent and (not bad or now - bad > BAD_SKIP) then return item end
        end
        return nil
    end

    local function AutoCampfireCheck()
        local fuel = GetFuelPercent()
        if not fuel then U.Log("Campfire", "Fuel-Wert nicht gefunden") return end
        if fuel >= Options.CampfireLimit.Value then return end

        local plan = prepareBurn()
        if not plan then U.Log("Campfire", "Feuer nicht gefunden") return end

        local stalls = 0
        while fuel < Options.CampfireLimit.Value and Toggles.AutoCampfire.Value and not Library.Unloaded do
            local item = nextItem()
            if not item then U.Log("Campfire", "kein Brennstoff vorhanden") return end

            local before = fuel
            burnItem(plan, item)

            -- bestätigen: Item ist weg oder der Füllstand ist gestiegen
            local t0 = os.clock()
            local confirmed = false
            repeat
                task.wait(0.1)
                local now = GetFuelPercent()
                if not item.Parent or (now and now > before + 0.05) then confirmed = true break end
            until os.clock() - t0 > CONFIRM_TIMEOUT

            task.wait(Options.CampfireStepDelay.Value) -- Füllbalken nachziehen lassen
            local after = GetFuelPercent()
            if not after then U.Log("Campfire", "Fuel-Wert nicht gefunden") return end
            fuel = after

            if confirmed then
                stalls = 0
                U.Log("Campfire", item.Name, "verbrannt, Feuer bei", string.format("%.0f%%", fuel))
            else
                badAt[item] = os.clock()
                stalls += 1
                U.Log("Campfire", item.Name, "nicht verbrannt (Versuch", stalls, ")")
                if stalls >= 3 then
                    U.Log("Campfire", "Items werden nicht verbrannt, breche ab")
                    return
                end
            end
        end
    end

    local start = U.Loop("AutoCampfire", function() return Options.CampfireInterval.Value end, AutoCampfireCheck)

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Campfire")
    local Status = Box:AddLabel("Campfire: Lade...", true)

    Box:AddToggle("AutoCampfire", {
        Text = "Auto Campfire (1 Item, dann prüfen)",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddToggle("CampfireUseTeleport", {
        Text = "Teleport + Remote (aus = nur Remote)",
        Default = false,
        Tooltip = "An: Item zuerst über das Feuer teleportieren, dann RequestBurnItem senden. Aus: nur der Remote",
    })
    Box:AddSlider("CampfireLimit", { Text = "Auffüllen unter", Default = 25, Min = 1, Max = 100, Rounding = 0, Suffix = "%" })
    Box:AddSlider("CampfireStepDelay", { Text = "Pause nach jedem Item", Default = 0.5, Min = 0.1, Max = 3, Rounding = 1, Suffix = "s" })
    Box:AddSlider("CampfireYOffset", { Text = "Abwurf-Höhe (nur Teleport)", Default = 20, Min = 10, Max = 40, Rounding = 0, Suffix = " studs" })
    Box:AddSlider("CampfireInterval", { Text = "Prüf-Intervall", Default = 5, Min = 1, Max = 30, Rounding = 0, Suffix = "s" })
    Box:AddButton({ Text = "Instant Campfire (alle Items)", Func = function()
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
