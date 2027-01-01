-- 99 Nights Hub | Modul: Dupe Test v4 (Luau, Obsidian UI)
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
--
-- v2, nach der ersten Aufnahme (01.01.2027): Das Scrappen meldet der CLIENT. LoadClient schiebt das Item nach
-- ReplicatedStorage/TempStorage und ruft RequestScrapItem:InvokeServer(Campground.CraftingBench, Item) auf, rund 0,2 s
-- später steigt TotalGems. Darum setzen F bis I direkt an diesem Aufruf an:
--   F  doppelt scrappen              zweimal RequestScrapItem mit demselben Item im selben Moment
--   G  aus dem Sack scrappen         Item einsacken, dann RequestScrapItem mit dem Item, das im Sack steckt
--   H  aus der Ferne scrappen        RequestScrapItem mit einem Item, das irgendwo in der Welt liegt (nicht bewegt)
--   I  scrappen + einsacken          RequestScrapItem und im selben Moment RequestBagStoreItem
--
-- v3, nach der zweiten Aufnahme: Der Server nimmt RequestScrapItem nur an, wenn das Item nah genug an der
-- CraftingBench liegt (30 studs: abgelehnt, ~12 studs: ok). Einsacken geht nur mit dem Sack in der Hand
-- (das Spiel schickt vorher EquipItemHandle). Darum:
--   J  Reichweite messen             Item neben die Werkbank legen, von weit nach nah je 1x scrappen, bis es zählt
--   K  Doppel-Scrap nah              Item 4 studs neben die Werkbank legen, dann 3x RequestScrapItem gleichzeitig
--   L  Sack in der Hand + scrappen   Sack ausrüsten, einsacken, dann das Item aus dem Sack heraus scrappen
--   einsacken rüstet jetzt immer zuerst den Sack aus (gilt auch für A, B, E, G, I)
--
-- v4, nach der dritten Aufnahme: RequestScrapItem wird auch 30 studs neben der Werkbank angenommen, wenn das Item
-- vorher gezogen wurde. Bei K lag das Item 4 studs daneben, also im Trichter: das Spiel hat es selbst sofort
-- gescrappt, unsere 3 Aufrufe kamen 0,6 s zu spät. Darum:
--   M  echter Doppel-Scrap           Item 20 studs neben die Werkbank ziehen (außerhalb vom Trichter), dann
--                                    5x RequestScrapItem im selben Frame, direkt ohne Drossel
-- Auswertung v2: 6 s warten, nur das Original-Item zählt (in Workspace.Items oder beim Spieler = noch da,
-- TempStorage oder gelöscht = verbraucht). Das kurz sichtbare Modell am Scrapper ist kein Beweis mehr.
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
    local WAIT_RESULT = 6 -- s nach der Aktion, bis ausgewertet wird (das Modell am Scrapper verschwindet nach ~3 s)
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

    local function pickItem(name, farthest)
        local items = U.Collect and select(1, U.Collect({ [name] = true }, true)) or {}
        local root = Player.Character and Player.Character:FindFirstChild("HumanoidRootPart")
        local best, bestDist
        for _, item in ipairs(items) do
            local cf = U.CFrameOf(item)
            local d = (cf and root) and (cf.Position - root.Position).Magnitude or 0
            if item.Parent and (not best or (farthest and d > bestDist) or (not farthest and d < bestDist)) then
                best, bestDist = item, d
            end
        end
        return best
    end

    local equippedAt = 0
    local function equipSack(sack)
        if os.clock() - equippedAt < 5 then return end
        local r = remote("EquipItemHandle")
        if r then
            U.Call(r, "FireAllClients", sack)
            equippedAt = os.clock()
            task.wait(0.3)
        end
    end

    local function store(sack, item)
        local r = remote("RequestBagStoreItem")
        if not r then return false, "RequestBagStoreItem fehlt" end
        equipSack(sack)
        return U.Call(r, sack, item)
    end
    local function storeAsync(sack, item)
        local r = remote("RequestBagStoreItem")
        if not r then return end
        equipSack(sack)
        task.spawn(U.Call, r, sack, item)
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

    local function bench()
        return U.Path(workspace, "Map", "Campground", "CraftingBench")
    end

    local function scrap(item)
        local r, b = remote("RequestScrapItem"), bench()
        if not (r and b) then return false, "RequestScrapItem oder CraftingBench fehlt" end
        return U.Call(r, b, item)
    end

    local function findHeld(item)
        for _, folder in ipairs(Player:GetChildren()) do
            if folder.Name ~= "PlayerGui" and folder.Name ~= "PlayerScripts" then
                if item:IsDescendantOf(folder) then return item end
            end
        end
        return nil
    end

    variants.F = { "doppelt scrappen", function(item)
        local a, b
        task.spawn(function() a = table.pack(scrap(item)) end)
        task.spawn(function() b = table.pack(scrap(item)) end)
        local t0 = os.clock()
        while not (a and b) and os.clock() - t0 < 5 do task.wait() end
        record("  F: Antworten " .. tostring(a and a[2]) .. " / " .. tostring(b and b[2]))
    end }

    variants.G = { "aus dem Sack scrappen", function(item, sack)
        store(sack, item)
        local t0 = os.clock()
        while not findHeld(item) and os.clock() - t0 < 2 do task.wait(0.05) end
        if not findHeld(item) then
            record("  G: Item kam nicht in den Sack, übersprungen")
            return
        end
        local ok, reply = scrap(item)
        record("  G: Antwort " .. tostring(ok) .. " / " .. tostring(reply))
    end }

    variants.H = { "aus der Ferne scrappen", function(item)
        local distance = U.DistanceTo(item)
        local ok, reply = scrap(item)
        record(string.format("  H: %.0f studs entfernt, Antwort %s / %s", distance or -1, tostring(ok), tostring(reply)))
    end }

    variants.I = { "scrappen + einsacken", function(item, sack)
        local r = remote("RequestBagStoreItem")
        if r then task.spawn(U.Call, r, sack, item) end
        local ok, reply = scrap(item)
        record("  I: Antwort " .. tostring(ok) .. " / " .. tostring(reply))
    end }

    -- Punkt neben der Werkbank, auf der Seite zum Spieler hin (nicht in den Scrapper hinein)
    local function besideBench(distance)
        local b = U.CFrameOf(bench())
        if not b then return nil end
        local root = Player.Character and Player.Character:FindFirstChild("HumanoidRootPart")
        local dir = root and (root.Position - b.Position) * Vector3.new(1, 0, 1) or Vector3.new(1, 0, 0)
        if dir.Magnitude < 0.1 then dir = Vector3.new(1, 0, 0) end
        return CFrame.new(b.Position + dir.Unit * distance + Vector3.new(0, 1, 0))
    end

    local function counterValue(name)
        local c = camp()
        return c and tonumber(c:GetAttribute(name)) or 0
    end

    variants.J = { "Reichweite messen", function(item, _, counterName)
        for _, d in ipairs({ 30, 24, 20, 16, 12, 8, 4 }) do
            if not item.Parent then break end
            local spot = besideBench(d)
            if not spot then record("  J: Werkbank nicht gefunden") return end
            U.TeleportItem(item, spot)
            task.wait(0.5)
            local before = counterValue(counterName)
            local ok, reply = scrap(item)
            task.wait(1)
            local counted = counterValue(counterName) > before
            record(string.format("  J: %d studs -> Antwort %s / %s, %s", d, tostring(ok), tostring(reply),
                counted and "GEZÄHLT" or "nicht gezählt"))
            if counted then
                record("  J: Reichweite liegt zwischen " .. d .. " und der vorherigen Stufe")
                break
            end
        end
    end }

    variants.K = { "Doppel-Scrap nah", function(item)
        local spot = besideBench(4)
        if not spot then record("  K: Werkbank nicht gefunden") return end
        U.TeleportItem(item, spot)
        task.wait(0.5)
        local replies, done = {}, 0
        for i = 1, 3 do
            task.spawn(function()
                local ok, reply = scrap(item)
                replies[i] = tostring(ok) .. "/" .. tostring(reply)
                done += 1
            end)
        end
        local t0 = os.clock()
        while done < 3 and os.clock() - t0 < 5 do task.wait() end
        record("  K: Antworten " .. table.concat(replies, " , "))
    end }

    variants.L = { "Sack in der Hand + scrappen", function(item, sack)
        local spot = besideBench(4)
        if spot then U.TeleportItem(item, spot) task.wait(0.3) end
        store(sack, item)
        local t0 = os.clock()
        while not findHeld(item) and os.clock() - t0 < 3 do task.wait(0.05) end
        if not findHeld(item) then
            record("  L: Item kam auch mit Sack in der Hand nicht in den Sack")
            return
        end
        local ok, reply = scrap(item)
        record("  L: aus dem Sack gescrappt, Antwort " .. tostring(ok) .. " / " .. tostring(reply))
    end }

    local COUNTER = { ["Cultist Gem"] = "TotalGems", ["Gem of the Forest"] = "TotalGreenGems" }

    -- Wo steckt das Original-Item? "Welt", "Spieler", "TempStorage", "weg" oder der Name des Parents
    local function whereIs(item)
        if item.Parent == nil then return "weg" end
        local items = U.Items or workspace:FindFirstChild("Items")
        if items and item.Parent == items then return "Welt" end
        if findHeld(item) then return "Spieler" end
        return item.Parent.Name
    end

    variants.M = { "echter Doppel-Scrap", function(item)
        local spot = besideBench(20)
        local r, b = remote("RequestScrapItem"), bench()
        if not (spot and r and b) then record("  M: Werkbank oder RequestScrapItem fehlt") return end
        U.TeleportItem(item, spot)
        task.wait(0.5)
        if not item.Parent or item.Parent ~= (U.Items or workspace:FindFirstChild("Items")) then
            record("  M: Item ist vor dem Test schon weg (" .. whereIs(item) .. ")")
            return
        end
        local replies, done = {}, 0
        for i = 1, 5 do
            task.spawn(function()
                local ok, reply = pcall(r.InvokeServer, r, b, item)
                replies[i] = tostring(ok) .. "/" .. (type(reply) == "table" and tostring(reply.Success) or tostring(reply))
                done += 1
            end)
        end
        local t0 = os.clock()
        while done < 5 and os.clock() - t0 < 8 do task.wait() end
        record("  M: Antworten (Success) " .. table.concat(replies, " , "))
    end }


    local function runVariant(key, name)
        local variant = variants[key]
        local sack = getSack()
        if not sack then return "kein Sack im Inventar" end
        if sackCount(sack) >= (tonumber(sack:GetAttribute("Capacity")) or 0) then return "Sack ist voll" end
        local item = pickItem(name, key == "H")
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
        local place = whereIs(item)
        local itemAlive = place == "Welt" or place == "Spieler"
        local kept = itemAlive
        local gain = 0
        for k, v in pairs(campAfter) do
            if k == (COUNTER[name] or "TotalGems") then gain = v - (campBefore[k] or 0) end
        end

        local verdict
        if gain >= 2 then
            verdict = "DUPE: 1 Item, Zähler +" .. gain
        elseif counted and kept then
            verdict = "DUPE: gezählt UND Item noch da (" .. place .. ")"
        elseif counted then
            verdict = "kein Dupe: normal gezählt, Item verbraucht"
        elseif itemAlive then
            verdict = "kein Dupe: nicht gezählt, Item noch da"
        else
            verdict = "Item weg, nichts gezählt (verloren)"
        end
        record(string.format("  Zähler: %s | Item: %s (%s) | Welt %d->%d, beim Spieler %d->%d, Sack %d->%d",
            counted and table.concat(diff, ", ") or "unverändert",
            itemAlive and "noch da" or "verbraucht", place,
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
    Box:AddButton({ Text = "Variante M 3x nacheinander (3 Items)", Func = function() run({ "M", "M", "M" }) end })
    for _, key in ipairs({ "M", "J", "K", "L", "F", "G", "H", "I", "A", "B", "C", "D", "E" }) do
        Box:AddButton({ Text = "Variante " .. key .. ": " .. variants[key][1], Func = function() run({ key }) end })
    end
    Status = Box:AddLabel("Dupe Test: -", true)
end
