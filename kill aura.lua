-- 99 Nights Hub | Modul: Kill Aura v3 (Luau, Obsidian UI)
-- Aus dem "Standalone Kill Aura - Advanced Version" deines Scripts (OnlyKillAura.txt):
--  * merkt sich das Item, das das Spiel selbst an EquipItemHandle / UnequipItemHandle schickt (__namecall-Hook),
--  * holt pro Angriff eine frische Hit-ID aus PlayerScripts.Client.EnemyHandler (GetHitRegId),
--  * ruft ToolDamageObject:InvokeServer(target, item, hitRegId, CFrame) für jedes Ziel in Workspace.Characters auf.
-- Spieler-Charaktere werden nie angegriffen. Eigenständig (braucht das Core-Modul nicht, nutzt es aber für Signale).
-- Optimiert in v2:
--  * Zielliste per ChildAdded/ChildRemoved gepflegt statt GetChildren() 30x pro Sekunde,
--  * Humanoid / Zielteil / Spieler-Check pro Mob gecacht,
--  * Distanz-Check ohne sqrt (quadrierter Abstand), keine Closure pro Angriff,
--  * Mob-Liste fürs Menü nur bei Änderungen (alle 3 s), Statuslabel 2x pro Sekunde und nur bei Änderung.
-- Server-Schutz in v3:
--  * v2 schickte bis zu 33 InvokeServer pro Sekunde PRO MOB, jeder in einem eigenen Thread ohne Obergrenze.
--    Bei 20 Mobs = über 600 Aufrufe/s, bei Server-Lag stauten sich die Threads endlos.
--  * Jetzt: jedes Ziel höchstens alle "Pause pro Ziel" Sekunden, nächste Ziele zuerst,
--    alle Treffer zusammen höchstens U.Rates.aura pro Sekunde, nie mehr als U.MaxInFlight offene Aufrufe.
--    Was nicht passt, wird verworfen statt gestaut.

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local Workspace = game:GetService("Workspace")
    local Player = Players.LocalPlayer
    local U = ctx.Util or {}

    local function log(...)
        local t = Toggles.DebugLog
        if t and t.Value then print("[99N][KillAura]", ...) end
    end

    local function signal(conn)
        if Library.GiveSignal then Library:GiveSignal(conn) end
        return conn
    end

    local RemoteEvents = ReplicatedStorage:FindFirstChild("RemoteEvents")
        or ReplicatedStorage:WaitForChild("RemoteEvents", 3)
    local EquipRemote = RemoteEvents and RemoteEvents:FindFirstChild("EquipItemHandle")
    local UnequipRemote = RemoteEvents and RemoteEvents:FindFirstChild("UnequipItemHandle")

    local EnemyHandler = nil
    local CachedToolDamageObject = nil
    local selectedMobs = {} -- Set der gewählten Mob-Namen (Modus "Selected")

    ------------------------------------------------------------------
    -- Equip-Hook: merkt sich das Item, das das Spiel selbst sendet
    ------------------------------------------------------------------
    local env = (getgenv and getgenv()) or _G

    do
        local ok, hook = pcall(function() return hookmetamethod end)
        if ok and type(hook) == "function" and type(newcclosure) == "function"
            and type(getnamecallmethod) == "function" then
            if not env.__99Nights_EquipHookInstalled then
                env.__99Nights_EquipHookInstalled = true
                env.__99Nights_EquippedItem = nil
                env.__99Nights_LastEquippedItem = nil

                local oldNamecall
                oldNamecall = hook(game, "__namecall", newcclosure(function(self, ...)
                    if getnamecallmethod() == "FireServer"
                        and ((EquipRemote and self == EquipRemote) or (UnequipRemote and self == UnequipRemote)) then
                        local args = { ... }
                        local item = args[2]
                        if args[1] == "FireAllClients" and typeof(item) == "Instance" then
                            env.__99Nights_EquippedItem = item
                            env.__99Nights_LastEquippedItem = item
                        end
                    end
                    return oldNamecall(self, ...)
                end))
            end
        else
            log("hookmetamethod/newcclosure/getnamecallmethod fehlt - nur Fallback-Erkennung aktiv")
        end
    end

    local function GetCapturedEquippedItem()
        local item = env.__99Nights_EquippedItem or env.__99Nights_LastEquippedItem
        if typeof(item) == "Instance" and item.Parent then return item end
        return nil
    end

    -- Fallback, falls das Script gestartet wurde, während schon ein Item ausgerüstet war
    local function GetEquippedItemFallback()
        local inventory = Player:FindFirstChild("Inventory")
        local character = Player.Character
        if not inventory or not character then return nil end
        for _, child in ipairs(character:GetChildren()) do
            local inventoryItem = inventory:FindFirstChild(child.Name)
            if inventoryItem then return inventoryItem end
        end
        return nil
    end

    local function GetEquippedItem()
        return GetCapturedEquippedItem() or GetEquippedItemFallback()
    end

    ------------------------------------------------------------------
    -- Hit-ID aus dem EnemyHandler des Spiels
    ------------------------------------------------------------------
    local function GetEnemyHandler()
        if EnemyHandler then return EnemyHandler end

        local playerScripts = Player:FindFirstChild("PlayerScripts")
        local clientModule = playerScripts and playerScripts:FindFirstChild("Client")
        local module = clientModule and clientModule:FindFirstChild("EnemyHandler")
        if not module or not module:IsA("ModuleScript") then return nil end

        local ok, result = pcall(require, module)
        if ok and type(result) == "table" and type(result.GetHitRegId) == "function" then
            EnemyHandler = result
            return result
        end
        return nil
    end

    local function GetDynamicHitRegId()
        local handler = EnemyHandler or GetEnemyHandler()
        if not handler then return nil end
        local ok, result = pcall(handler.GetHitRegId)
        if ok and type(result) == "string" then return result end
        return nil
    end

    local function GetToolDamageRemote()
        if CachedToolDamageObject and CachedToolDamageObject.Parent then return CachedToolDamageObject end
        local remote = RemoteEvents and RemoteEvents:FindFirstChild("ToolDamageObject")
        if remote and remote:IsA("RemoteFunction") then
            CachedToolDamageObject = remote
            return remote
        end
        return nil
    end

    ------------------------------------------------------------------
    -- Zielliste (per Events gepflegt) + Cache pro Mob
    ------------------------------------------------------------------
    local targetSet = {}                                   -- model -> true
    local targetCache = setmetatable({}, { __mode = "k" }) -- model -> { name, player, hum, part }
    local mobsDirty = false
    local bound = false

    local function addTarget(model)
        if model:IsA("Model") then
            targetSet[model] = true
            mobsDirty = true
        end
    end

    local function removeTarget(model)
        targetSet[model] = nil
        targetCache[model] = nil
        mobsDirty = true
    end

    local function ensureBound()
        if bound then return end
        local folder = Workspace:FindFirstChild("Characters")
        if not folder then return end
        bound = true
        for _, model in ipairs(folder:GetChildren()) do addTarget(model) end
        signal(folder.ChildAdded:Connect(addTarget))
        signal(folder.ChildRemoved:Connect(removeTarget))
    end

    local function resolve(model)
        local c = targetCache[model]
        if c == nil then
            c = { name = model.Name, player = Players:GetPlayerFromCharacter(model) ~= nil }
            targetCache[model] = c
        end
        if c.player then return nil end
        if not (c.hum and c.hum.Parent) then
            c.hum = model:FindFirstChildOfClass("Humanoid")
        end
        if not (c.part and c.part.Parent) then
            c.part = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChildWhichIsA("BasePart", true)
        end
        return c
    end

    -- ein Worker pro Angriff, ohne neue Closure
    local function invoke(remote, target, item, hitRegId, cframe)
        pcall(remote.InvokeServer, remote, target, item, hitRegId, cframe)
    end

    local lastHit = setmetatable({}, { __mode = "k" }) -- model -> os.clock() des letzten Treffers
    local inFlight = 0 -- nur für den Fallback ohne Core v6
    local candidates = {}
    local function byDistance(a, b) return a.dist < b.dist end

    ------------------------------------------------------------------
    -- Angriff
    ------------------------------------------------------------------
    local function auraStep()
        local remote = GetToolDamageRemote()
        if not remote then return end
        local item = GetEquippedItem()
        if not item then return end
        local character = Player.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        if not root then return end

        local rootPos = root.Position
        local radius = Options.AuraRadius.Value
        local radiusSq = radius * radius
        local selectedOnly = Options.AuraMode.Value == "Selected"

        local now = os.clock()
        local cooldown = Options.AuraTargetCooldown and Options.AuraTargetCooldown.Value or 0.3
        local n = 0
        for model in pairs(targetSet) do
            local c = resolve(model)
            if c and c.hum and c.part and c.hum.Health > 0 and (not selectedOnly or selectedMobs[c.name])
                and now - (lastHit[model] or 0) >= cooldown then
                local pos = c.part.Position
                local d = pos - rootPos
                local distSq = d:Dot(d)
                if distSq <= radiusSq then
                    n += 1
                    local entry = candidates[n]
                    if not entry then
                        entry = {}
                        candidates[n] = entry
                    end
                    entry.model, entry.pos, entry.dist = model, pos, distSq
                end
            end
        end
        for i = n + 1, #candidates do candidates[i] = nil end
        if n == 0 then return end
        if n > 1 then table.sort(candidates, byDistance) end

        for i = 1, n do
            local entry = candidates[i]
            local hitRegId = GetDynamicHitRegId()
            if not hitRegId then break end
            local sent
            if U.CallAsync then
                sent = U.CallAsync(remote, "aura", entry.model, item, hitRegId, CFrame.new(entry.pos))
            elseif inFlight < 6 then
                inFlight += 1
                task.spawn(function(...)
                    invoke(...)
                    inFlight -= 1
                end, remote, entry.model, item, hitRegId, CFrame.new(entry.pos))
                sent = true
            end
            if not sent then break end -- Budget für diesen Durchlauf aufgebraucht
            lastHit[entry.model] = now
        end
    end

    local gen = 0
    local function start()
        gen += 1
        local my = gen
        task.spawn(function()
            ensureBound()
            GetToolDamageRemote()
            GetEnemyHandler()
            while Toggles.KillAura.Value and my == gen and not Library.Unloaded do
                local ok, err = pcall(auraStep)
                if not ok then log("Fehler:", err) end
                task.wait(Options.AuraInterval.Value)
            end
        end)
    end

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Box = (ctx.Tabs.Combat or ctx.Tabs.Main):AddLeftGroupbox("Kill Aura")
    local Status = Box:AddLabel("Status: AUS", true)

    Box:AddToggle("KillAura", {
        Text = "Kill Aura",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("AuraInterval", {
        Text = "Attack Interval", Default = 0.1, Min = 0.05, Max = 0.5, Rounding = 2, Suffix = "s",
    })
    Box:AddSlider("AuraTargetCooldown", {
        Text = "Pause pro Ziel", Default = 0.3, Min = 0.1, Max = 2, Rounding = 2, Suffix = "s",
        Tooltip = "So oft wird ein einzelner Mob höchstens getroffen. Kleiner = mehr Last auf dem Server",
    })
    Box:AddSlider("AuraRadius", {
        Text = "Radius", Default = 200, Min = 10, Max = 500, Rounding = 0, Suffix = " studs",
    })
    Box:AddDropdown("AuraMode", { Text = "Ziele", Values = { "All", "Selected" }, Default = 1 })
    Box:AddDropdown("AuraTargets", {
        Text = "Ausgewählte Mobs (Modus Selected)",
        Values = {},
        Multi = true,
        Searchable = true,
        Callback = function(value)
            selectedMobs = {}
            for k, v in pairs(value or {}) do
                if v == true then selectedMobs[k] = true end
            end
        end,
    })

    -- Mob-Liste fürs Menü: nur neu berechnen, wenn sich Characters geändert hat
    local lastMobKey = ""
    local function scanMobs()
        ensureBound()
        if not mobsDirty then return end
        mobsDirty = false
        local set, names = {}, {}
        for model in pairs(targetSet) do
            local c = resolve(model)
            if c and c.hum and not set[c.name] then
                set[c.name] = true
                names[#names + 1] = c.name
            end
        end
        table.sort(names)
        local key = table.concat(names, "|")
        if key ~= lastMobKey then
            lastMobKey = key
            pcall(function() Options.AuraTargets:SetValues(names) end)
        end
    end

    task.spawn(function()
        while not Library.Unloaded do
            pcall(scanMobs)
            task.wait(3)
        end
    end)

    -- Statusanzeige (2x pro Sekunde, nur bei Änderung und offenem Menü)
    task.spawn(function()
        while not Library.Unloaded do
            local item = GetEquippedItem()
            local text = string.format(
                "Status: %s | Interval: %.2fs | Item: %s | HitReg: %s",
                Toggles.KillAura.Value and "AN" or "AUS",
                Options.AuraInterval.Value,
                item and item.Name or "none",
                EnemyHandler and "OK" or (GetEnemyHandler() and "OK" or "FAIL")
            )
            if U.SetLabel then
                U.SetLabel(Status, text)
            else
                pcall(function() Status:SetText(text) end)
            end
            task.wait(0.5)
        end
    end)
end
