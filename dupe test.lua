-- 99 Nights Hub | Modul: Dupe Test v1 (Luau, Obsidian UI)
-- Braucht das Core-Modul (v6) und einen Sack im Inventar. Der Live Recorder sollte an sein.
-- Prüft mit EINEM Item, ob es sich wie bei Infinite Acorn verdoppeln lässt: der Server zählt das Item
-- (Campground-Zähler steigt), das Item selbst bleibt aber erhalten (in der Welt oder im Sack).
--
-- Varianten (jeweils 1 Item; im schlechtesten Fall ist es danach weg):
--   A  Scrapper + sofort einsacken   Item in den Scrapper, danach 2 s lang alle 0,05 s RequestBagStoreItem
--   B  gleichzeitig                  RequestBagStoreItem und Teleport in den Scrapper im selben Moment
--   C  einsacken nach Zählung        Item in den Scrapper, warten bis der Zähler steigt, dann sofort einsacken
--   D  Drag halten                   Drag starten, Item in den Scrapper, KEIN Stop-Drag, danach einsacken
--   E  aus dem Sack in den Scrapper  Item erst einsacken, dann über RequestBagDropItem direkt über dem Scrapper
--                                    droppen und im selben Moment wieder einsacken
-- Ergebnis pro Variante: Zähler vorher/nachher, Item noch da?, Sack-Inhalt vorher/nachher, Urteil.
-- Alles landet zusätzlich im Live Recorder (Zeilen TEST) und in dumps/dupe-test.txt.

return function(ctx)
    local Library, Options = ctx.Library, ctx.Options
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local Player = Players.LocalPlayer
    local U = ctx.Util
    if not (U and U.Call and U.TeleportItemToScrapper and U.GetScrapperCFrame) then
        Library:Notify("Dupe Test: Core v6 fehlt", 5)
        return
    end

    local RESULT_FILE = "99NightsHub/dumps/dupe-test.txt"
    local WAIT_RESULT = 3 -- s nach der Aktion, bis ausgewertet wird
    local ITEMS = { "Cultist Gem", "Gem of the Forest", "Gem of the Forest Fragment", "Diamond", "Bolt", "Sheet Metal" }
    local running = false
    local Status

    ------------------------------------------------------------------
    -- Helfer
    ------------------------------------------------------------------
    local function record(text)
        print("[99N][DupeTest] " .. text)
        if U.Record then U.Record("TEST", text) end
        pcall(function()
            local line = os.date("%Y-%m-%d %H:%M:%S ") .. text .. "\n"
            if type(appendfile) == "function" and type(isfile) == "function" and isfile(RESULT_FILE) then
                appendfile(RESULT_FILE, line)
            elseif type(writefile) == "function" then
                local old = (type(isfile) == "function" and isfile(RESULT_FILE) and readfile(RESULT_FILE)) or ""
                writefile(RESULT_FILE, old .. line)
            end
        end)
    end

    local function remote(name)
        return ReplicatedStorage:FindFirstChild(name, true)
    end

    local function camp()
        return U.Path(workspace, "Map", "Campground")
    end

    local function campSnapshot()
        local c = camp()
        local out = {}
        if c then
            for k, v in pairs(c:GetAttributes()) do
                if type(v) == "number" then out[k] = v end
            end
        end
        return out
    end

    local function campDiff(before, after)
        local parts = {}
        for k, v in pairs(after) do
            local old = before[k]
            if old ~= v then parts[#parts + 1] = string.format("%s %s->%s", k, tostring(old), tostring(v)) end
        end
        table.sort(parts)
        return parts
    end

    local function getSack()
        local inventory = Player:FindFirstChild("Inventory")
        local best
        for _, item in ipairs(inventory and inventory:GetChildren() or {}) do
            local size = item:GetAttribute("ToolName") == "Item Bag" and tonumber(item:GetAttribute("Capacity"))
            if size and (not best or size > best:GetAttribute("Capacity")) then best = item end
        end
        return best
    end

    local function sackCount(sack)
        return sack and tonumber(sack:GetAttribute("NumberItems")) or 0
    end

    -- Alle Instanzen mit diesem Namen: in der Welt (Items) und irgendwo unter dem Spieler (Sack)
    local function countEverywhere(name)
        local world, held = 0, 0
        local items = U.Items or workspace:FindFirstChild("Items")
        for _, item in ipairs(items and items:GetChildren() or {}) do
            if item.Name == name then world += 1 end
        end
        for _, folder in ipairs(Player:GetChildren()) do
            if folder.Name ~= "PlayerGui" and folder.Name ~= "PlayerScripts" then
                for _, object in ipairs(folder:GetDescendants()) do
                    if object.Name == name and object:IsA("Model") then held += 1 end
                end
            end
        end
        return world, held
    end

    local function pickItem(name)
        local items = U.Collect and select(1, U.Collect({ [name] = true }, true)) or {}
        local root = Player.Character and Player.Character:FindFirstChild("HumanoidRootPart")
        local best, bestDist
        for _, item in ipairs(items) do
            local cf = U.CFrameOf(item)
            local d = (cf and root) and (cf.Position - root.Position).Magnitude or 0
            if item.Parent and (not best or d < bestDist) then best, bestDist = item, d end
        end
        return best
    end

    local function store(sack, item)
        local r = remote("RequestBagStoreItem")
        if r then return U.Call(r, sack, item) end
        return false, "RequestBagStoreItem fehlt"
    end
    local function storeAsync(sack, item)
        local r = remote("RequestBagStoreItem")
        if r then task.spawn(U.Call, r, sack, item) end
    end

    local function scrapperTarget()
        local cf = U.GetScrapperCFrame()
        return cf and (cf + Vector3.new(0, U.Y_OFFSET or 10, 0))
    end

    local function moveRaw(item, cf)
        pcall(function()
            if item:IsA("Model") then item:PivotTo(cf) elseif item:IsA("BasePart") then item.CFrame = cf end
        end)
    end

    ------------------------------------------------------------------
    -- Varianten
    ------------------------------------------------------------------
    local variants = {}

    variants.A = { "Scrapper + sofort einsacken", function(item, sack)
        U.TeleportItemToScrapper(item, U.GetScrapperCFrame())
        local t0 = os.clock()
        while os.clock() - t0 < 2 do
            if item.Parent == nil then break end
            storeAsync(sack, item)
            task.wait(0.05)
        end
    end }

    variants.B = { "gleichzeitig", function(item, sack)
        local target = scrapperTarget()
        storeAsync(sack, item)
        U.TeleportItem(item, target)
    end }

    variants.C = { "einsacken nach Zählung", function(item, sack, counterName)
        local c = camp()
        local before = c and c:GetAttribute(counterName)
        U.TeleportItemToScrapper(item, U.GetScrapperCFrame())
        local t0 = os.clock()
        while os.clock() - t0 < 3 do
            if c and c:GetAttribute(counterName) ~= before then
                record("  C: Zähler hat sich geändert nach " .. string.format("%.2f s", os.clock() - t0)
                    .. ", Item " .. (item.Parent and "noch da" or "schon weg"))
                break
            end
            task.wait()
        end
        if item.Parent then store(sack, item) end
    end }

    variants.D = { "Drag halten", function(item, sack)
        local target = scrapperTarget()
        if U.Start then U.Call(U.Start, item) end
        task.wait(0.05)
        moveRaw(item, target)
        task.wait(1.5)
        if item.Parent then store(sack, item) end
        if U.Stop and item.Parent then U.Call(U.Stop, item) end
    end }

    variants.E = { "aus dem Sack in den Scrapper", function(item, sack)
        local okStore = store(sack, item)
        task.wait(0.5)
        local drop = remote("RequestBagDropItem")
        if not (okStore and drop) then
            record("  E: einsacken oder RequestBagDropItem fehlgeschlagen, Variante übersprungen")
            return
        end
        -- Item steckt jetzt irgendwo unter dem Spieler
        local held
        for _, folder in ipairs(Player:GetChildren()) do
            for _, object in ipairs(folder:GetDescendants()) do
                if object == item then held = object end
            end
        end
        local target = scrapperTarget()
        task.spawn(U.Call, drop, sack, held or item)
        local t0 = os.clock()
        while os.clock() - t0 < 2 do
            if item.Parent == (U.Items or workspace:FindFirstChild("Items")) then
                moveRaw(item, target)
                storeAsync(sack, item)
                break
            end
            task.wait()
        end
    end }

    local COUNTER = { ["Cultist Gem"] = "TotalGems", ["Gem of the Forest"] = "TotalGreenGems" }

    local function runVariant(key, name)
        local variant = variants[key]
        local sack = getSack()
        if not sack then return "kein Sack im Inventar" end
        if sackCount(sack) >= (tonumber(sack:GetAttribute("Capacity")) or 0) then return "Sack ist voll" end
        local item = pickItem(name)
        if not item then return "kein " .. name .. " geladen (in der Welt)" end
        if not U.GetScrapperCFrame() then return "Scrapper nicht gefunden" end

        local campBefore = campSnapshot()
        local worldBefore, heldBefore = countEverywhere(name)
        local sackBefore = sackCount(sack)
        record(string.format("== Variante %s (%s) mit %s | Welt %d, beim Spieler %d, Sack %d",
            key, variant[1], name, worldBefore, heldBefore, sackBefore))

        local ok, err = pcall(variant[2], item, sack, COUNTER[name] or "TotalGems")
        if not ok then record("  Fehler: " .. tostring(err)) end
        task.wait(WAIT_RESULT)

        local campAfter = campSnapshot()
        local worldAfter, heldAfter = countEverywhere(name)
        local sackAfter = sackCount(sack)
        local diff = campDiff(campBefore, campAfter)
        local counted = #diff > 0
        local itemAlive = item.Parent ~= nil
        local kept = itemAlive or heldAfter > heldBefore or (worldAfter + heldAfter) >= (worldBefore + heldBefore)

        local verdict
        if counted and kept then
            verdict = "MÖGLICHER DUPE: gezählt UND Item noch vorhanden"
        elseif counted then
            verdict = "kein Dupe: normal gezählt, Item verbraucht"
        elseif itemAlive then
            verdict = "kein Dupe: nicht gezählt, Item noch da"
        else
            verdict = "Item weg, nichts gezählt (verloren)"
        end
        record(string.format("  Zähler: %s | Item: %s (%s) | Welt %d->%d, beim Spieler %d->%d, Sack %d->%d",
            counted and table.concat(diff, ", ") or "unverändert",
            itemAlive and "noch da" or "weg", itemAlive and (item.Parent and item.Parent.Name or "?") or "-",
            worldBefore, worldAfter, heldBefore, heldAfter, sackBefore, sackAfter))
        record("  => " .. verdict)
        return verdict
    end

    local function run(keys)
        if running then
            Library:Notify("Dupe Test läuft schon", 3)
            return
        end
        running = true
        task.spawn(function()
            local name = Options.DupeItem.Value
            local results = {}
            for _, key in ipairs(keys) do
                local verdict = runVariant(key, name)
                results[#results + 1] = key .. ": " .. verdict
                if U.SetLabel then U.SetLabel(Status, table.concat(results, "\n")) end
                task.wait(1)
            end
            running = false
            Library:Notify("Dupe Test fertig, Ergebnis in dumps/dupe-test.txt", 6)
        end)
    end

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddRightGroupbox("Dupe Test")
    Box:AddDropdown("DupeItem", { Text = "Item", Values = ITEMS, Default = 1 })
    Box:AddLabel("Jede Variante kostet im schlechtesten Fall 1 Item. Sack muss Platz haben.", true)
    for _, key in ipairs({ "A", "B", "C", "D", "E" }) do
        Box:AddButton({ Text = "Variante " .. key .. ": " .. variants[key][1], Func = function() run({ key }) end })
    end
    Box:AddButton({ Text = "Alle Varianten nacheinander (5 Items)", Func = function() run({ "A", "B", "C", "D", "E" }) end })
    Status = Box:AddLabel("Dupe Test: -", true)
end
