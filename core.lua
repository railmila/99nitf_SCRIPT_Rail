-- 99 Nights Hub | Modul: Core v2 (Luau)
-- MUSS als ERSTES Modul geladen werden. Stellt gemeinsame Helfer in ctx.Util bereit.
-- Optimiert: Workspace.Items wird einmal indexiert (ChildAdded/ChildRemoved) statt dauernd
-- per GetChildren() durchsucht; Positionen werden gecacht; Loops schlafen statt zu pollen.

return function(ctx)
    local Library, Toggles = ctx.Library, ctx.Toggles
    local RS = game:GetService("ReplicatedStorage")
    local WS = game:GetService("Workspace")

    local U = ctx.Util or {}
    ctx.Util = U

    U.Items = WS:WaitForChild("Items", 10)
    U.Start = RS:FindFirstChild("RequestStartDraggingItem", true)
    U.Stop = RS:FindFirstChild("StopDraggingItem", true)
    U.Y_OFFSET = 10 -- SCRAPPER_Y_OFFSET aus dem Original

    -- Mahlzeiten, die wie Stew behandelt werden (Priorität = Reihenfolge)
    U.Meals = { ["Stew"] = true, ["Pumpkin Soup"] = true, ["Steak Dinner"] = true }
    U.MealOrder = { "Stew", "Pumpkin Soup", "Steak Dinner" }
    U.GemItems = { ["Cultist Gem"] = true, ["Gem of the Forest Fragment"] = true }

    local function signal(conn)
        if Library.GiveSignal then Library:GiveSignal(conn) end
        return conn
    end
    U.Signal = signal

    function U.Log(tag, ...)
        local t = Toggles.DebugLog
        if t and t.Value then print("[99N][" .. tostring(tag) .. "]", ...) end
    end

    -- Cleanup-Hooks (werden vom Performance-Modul jede Minute aufgerufen)
    U.Cleanups = {}
    function U.RegisterCleanup(fn) table.insert(U.Cleanups, fn) end

    ------------------------------------------------------------------
    -- Item-Index: Name -> Set der Items
    ------------------------------------------------------------------
    local Index = {}
    U.Index = Index

    local function track(item)
        local set = Index[item.Name]
        if not set then
            set = {}
            Index[item.Name] = set
        end
        set[item] = true
    end

    if U.Items then
        for _, item in ipairs(U.Items:GetChildren()) do track(item) end
        signal(U.Items.ChildAdded:Connect(track))
        signal(U.Items.ChildRemoved:Connect(function(item)
            local set = Index[item.Name]
            if set then set[item] = nil end
        end))
    else
        Library:Notify("Core: Workspace.Items nicht gefunden", 5)
    end

    U.RegisterCleanup(function() -- verwaiste Einträge entfernen
        for name, set in pairs(Index) do
            for item in pairs(set) do
                if not item.Parent then set[item] = nil end
            end
            if next(set) == nil then Index[name] = nil end
        end
    end)

    -- Snapshot-Array aller Items, deren Name in namesSet steht (sicher bei Yield). Gibt (array, anzahl) zurück.
    function U.Collect(namesSet)
        local out, n = {}, 0
        for name in pairs(namesSet) do
            local set = Index[name]
            if set then
                for item in pairs(set) do
                    if item.Parent then
                        n += 1
                        out[n] = item
                    end
                end
            end
        end
        return out, n
    end

    -- Erstes vorhandenes Item aus einer Namensliste (Reihenfolge = Priorität)
    function U.FirstItem(orderList)
        for _, name in ipairs(orderList) do
            local set = Index[name]
            if set then
                for item in pairs(set) do
                    if item.Parent then return item end
                end
            end
        end
        return nil
    end

    ------------------------------------------------------------------
    -- Pfade & Positionen (gecacht)
    ------------------------------------------------------------------
    function U.Path(root, ...)
        local obj = root
        for _, name in ipairs({ ... }) do
            obj = obj and obj:FindFirstChild(name)
        end
        return obj
    end

    function U.CFrameOf(object)
        if not object then return nil end
        if object:IsA("BasePart") then return object.CFrame end
        if object:IsA("Model") then return object:GetPivot() end
        local part = object:FindFirstChildWhichIsA("BasePart", true)
        return part and part.CFrame or nil
    end

    local cache = {}
    local function cachedCFrame(key, path)
        local obj = cache[key]
        if not (obj and obj.Parent) then
            obj = U.Path(WS, table.unpack(path))
            cache[key] = obj
        end
        return U.CFrameOf(obj)
    end

    local SCRAPPER_PATH = { "Map", "Campground", "Scrapper", "GlowEffect" }
    local CAMPFIRE_PATH = { "Map", "Campground", "MainFire", "InnerTouchZone" }

    function U.GetScrapperCFrame() return cachedCFrame("scrapper", SCRAPPER_PATH) end
    function U.GetCampfireCFrame() return cachedCFrame("campfire", CAMPFIRE_PATH) end

    ------------------------------------------------------------------
    -- Item-Teleport
    ------------------------------------------------------------------
    function U.TeleportItem(item, targetCFrame)
        if not item or not item.Parent or not targetCFrame then return end
        pcall(function()
            if U.Start then
                U.Start:FireServer(item)
                task.wait(0.03)
            end
            if item:IsA("Model") then
                item:PivotTo(targetCFrame)
            elseif item:IsA("BasePart") then
                item.CFrame = targetCFrame
            end
            if U.Stop then U.Stop:FireServer(item) end
        end)
    end

    function U.TeleportItemToScrapper(item, scrapperCFrame)
        U.TeleportItem(item, scrapperCFrame + Vector3.new(0, U.Y_OFFSET, 0))
    end

    -- Alle Items aus namesSet zum Scrapper bringen; gibt die Anzahl zurück (nil = Scrapper fehlt)
    function U.BringToScrapper(namesSet, delay)
        local items, n = U.Collect(namesSet)
        if n == 0 then return 0 end
        local scrapperCFrame = U.GetScrapperCFrame()
        if not scrapperCFrame then return nil end
        for i = 1, n do
            U.TeleportItemToScrapper(items[i], scrapperCFrame)
            task.wait(delay or 0.05)
        end
        return n
    end

    function U.BringGems()
        return U.BringToScrapper(U.GemItems, 0.1)
    end

    ------------------------------------------------------------------
    -- E-Prompt einer Maschine auslösen, OHNE den Spieler zu bewegen. Die Reichweite des Prompts wird dafür
    -- kurz lokal hochgesetzt. Ob der Server auch aus der Ferne mitmacht, entscheidet das Spiel.
    -- opts.reacted:  optional, function() -> true, wenn das Spiel schon reagiert hat
    -- opts.after:    optional, läuft nach erfolgreichem Auslösen
    -- Gibt (ausgelöst?, Text) zurück. Es läuft immer nur ein Prompt gleichzeitig.
    ------------------------------------------------------------------
    local promptBusy = false

    local function findPrompt(model)
        local fallback
        for _, object in ipairs(model:GetDescendants()) do
            if object:IsA("ProximityPrompt") and object.Enabled then
                if object.Name == "ProximityInteraction" then return object end
                fallback = fallback or object
            end
        end
        return fallback
    end

    -- Abstand Spieler <-> Objekt in studs (nil = nicht geladen)
    function U.DistanceTo(object)
        local char = game:GetService("Players").LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local cf = U.CFrameOf(object)
        return root and cf and (root.Position - cf.Position).Magnitude or nil
    end

    local function pressPrompt(model, opts)
        local prompt = findPrompt(model)
        if not prompt then return false, "kein E-Prompt gefunden" end

        local range, sight = prompt.MaxActivationDistance, prompt.RequiresLineOfSight
        local near = (U.DistanceTo(model) or math.huge) <= range
        local triggered = false
        local conn = prompt.Triggered:Connect(function() triggered = true end)

        local function wait(seconds)
            local start = os.clock()
            while os.clock() - start < seconds do
                if triggered or (opts.reacted and opts.reacted()) then return true end
                task.wait(0.05)
            end
            return triggered
        end

        local hold = prompt.HoldDuration + 0.2
        local methods = {
            { "Prompt", function() -- offizieller Weg: Taste am Prompt gedrückt halten
                prompt:InputHoldBegin()
                wait(hold)
                prompt:InputHoldEnd()
            end },
            { "fireproximityprompt", function()
                if type(fireproximityprompt) == "function" then fireproximityprompt(prompt) end
            end },
        }
        if near then -- echter Tastendruck nur direkt davor, sonst träfe E etwas anderes
            table.insert(methods, { "Taste", function()
                local vim = game:GetService("VirtualInputManager")
                vim:SendKeyEvent(true, prompt.KeyboardKeyCode, false, game)
                task.wait(hold)
                vim:SendKeyEvent(false, prompt.KeyboardKeyCode, false, game)
            end })
        end

        local name
        local ok, err = pcall(function()
            prompt.MaxActivationDistance = 100000
            prompt.RequiresLineOfSight = false
            task.wait(0.2)
            for _, method in ipairs(methods) do
                local fine, problem = pcall(method[2])
                if not fine then U.Log("Prompt", method[1], "Fehler:", problem) end
                if wait(0.7) then name = method[1] break end
            end
        end)
        conn:Disconnect()
        pcall(function()
            prompt.MaxActivationDistance = range
            prompt.RequiresLineOfSight = sight
        end)
        if not ok then return false, "Fehler: " .. tostring(err) end
        if not name then return false, "E-Prompt hat nicht reagiert" end
        if opts.after then opts.after() end
        return true, name
    end

    function U.PressPrompt(model, opts)
        if promptBusy then return false, "anderer E-Prompt läuft gerade" end
        promptBusy = true
        local ok, pressed, note = pcall(pressPrompt, model, opts or {})
        promptBusy = false
        if not ok then return false, "Fehler: " .. tostring(pressed) end
        return pressed, note
    end

    ------------------------------------------------------------------
    -- Loop-Runner: fn sofort beim Einschalten, danach alle getInterval() Sekunden,
    -- solange der Toggle `id` an ist. Fehler stoppen die Schleife nicht.
    ------------------------------------------------------------------
    function U.Loop(id, getInterval, fn)
        local gen = 0
        local busy = false
        return function()
            gen += 1
            local my = gen
            task.spawn(function()
                local function alive()
                    local t = Toggles[id]
                    return t and t.Value and my == gen and not Library.Unloaded
                end
                while alive() do
                    if not busy then
                        busy = true
                        local ok, err = pcall(fn)
                        busy = false
                        if not ok then U.Log(id, "Fehler:", err) end
                    end
                    local interval = math.max(getInterval(), 0.03)
                    if interval <= 1 then
                        task.wait(interval)
                    else
                        local waited = 0
                        while waited < interval and alive() do
                            task.wait(0.5)
                            waited += 0.5
                        end
                    end
                end
            end)
        end
    end

    -- Label nur aktualisieren, wenn sich der Text geändert hat und das Menü sichtbar ist
    function U.SetLabel(label, text)
        if label == nil or label.__lastText == text then return end
        if Library.Toggled == false then return end
        label.__lastText = text
        pcall(function() label:SetText(text) end)
    end
end
