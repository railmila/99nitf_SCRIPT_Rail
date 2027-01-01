-- 99 Nights Hub | Modul: Infinite Acorn v3 (Luau, Obsidian UI)
-- Braucht das Core-Modul und einen Executor mit hookmetamethod + getnamecallmethod.
--
-- Prinzip: Das Modul fängt den Remote RequestPlantAcorn ab. Sobald der Client ihn feuert
-- (du pflanzt ein Acorn ganz normal im Spiel), geht der Pflanz-Aufruf unverändert durch und
-- direkt danach schickt das Modul RequestBagStoreItem:
--      1 = Players.LocalPlayer.Inventory["Giant Sack"] (Instance)
--      2 = das Acorn aus Argument 1 des abgefangenen RequestPlantAcorn-Aufrufs (Instance)
-- Das Acorn landet also sofort wieder im Sack.
--
-- Das Modul pflanzt selbst nichts, es reagiert nur auf deine Pflanz-Aufrufe.
-- Beide Remotes werden je nach Typ per InvokeServer (RemoteFunction) oder FireServer (RemoteEvent) genutzt.
--
-- Gist-Dateiname: "infinite acorn"
-- Tab: Survival

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local Player = Players.LocalPlayer
    local U = ctx.Util
    if not (U and U.Log) then
        Library:Notify("Infinite Acorn: Core-Modul fehlt (muss zuerst geladen werden)", 5)
        return
    end

    if not (hookmetamethod and getnamecallmethod) then
        Library:Notify("Infinite Acorn: Executor unterstützt hookmetamethod/getnamecallmethod nicht", 6)
        return
    end

    ------------------------------------------------------------------
    -- Konfiguration
    ------------------------------------------------------------------
    local PLANT_REMOTE = "RequestPlantAcorn"
    local STORE_REMOTE = "RequestBagStoreItem"
    local SACK_NAME = "Giant Sack" -- Fallback: erstes Inventory-Item mit "sack" im Namen

    ------------------------------------------------------------------
    -- Helfer
    ------------------------------------------------------------------
    local cache = {}

    local function findRemote(name)
        local r = cache[name]
        if r and r.Parent then return r end
        r = ReplicatedStorage:FindFirstChild(name, true)
        if r and (r:IsA("RemoteEvent") or r:IsA("RemoteFunction")) then
            cache[name] = r
            return r
        end
        return nil
    end

    local function callRemote(remote, ...)
        if U and U.Call then return U.Call(remote, ...) end
        if remote:IsA("RemoteFunction") then
            return pcall(remote.InvokeServer, remote, ...)
        end
        return pcall(remote.FireServer, remote, ...)
    end

    local function getSack()
        local inventory = Player:FindFirstChild("Inventory")
        if not inventory then return nil end
        local sack = inventory:FindFirstChild(SACK_NAME)
        if sack then return sack end
        for _, item in ipairs(inventory:GetChildren()) do
            if string.find(string.lower(item.Name), "sack", 1, true) then return item end
        end
        return nil
    end

    ------------------------------------------------------------------
    -- Reaktion auf einen abgefangenen Pflanz-Aufruf
    ------------------------------------------------------------------
    local stored = 0
    local StatusLabel

    local function setStatus(text)
        if StatusLabel then U.SetLabel(StatusLabel, text) end
    end

    local function onPlant(acorn)
        local storeRemote = findRemote(STORE_REMOTE)
        if not storeRemote then
            setStatus("Infinite Acorn: " .. STORE_REMOTE .. " nicht gefunden")
            U.Log("Acorn", STORE_REMOTE .. " nicht gefunden")
            return
        end

        local sack = getSack()
        if not sack then
            setStatus("Infinite Acorn: Kein Sack im Inventory")
            U.Log("Acorn", "kein Sack im Inventory")
            return
        end

        local delay = Options.AcornStoreDelay and Options.AcornStoreDelay.Value or 0
        if delay > 0 then task.wait(delay) end

        local ok = callRemote(storeRemote, sack, acorn)
        if ok then
            stored += 1
            setStatus("Infinite Acorn: " .. stored .. "x eingesammelt")
            U.Log("Acorn", "eingesammelt", stored, acorn)
        else
            setStatus("Infinite Acorn: Einsammeln fehlgeschlagen")
            U.Log("Acorn", "RequestBagStoreItem fehlgeschlagen")
        end
    end

    ------------------------------------------------------------------
    -- Hook auf __namecall: RequestPlantAcorn abfangen
    ------------------------------------------------------------------
    local wrap = newcclosure or function(f) return f end
    local oldNamecall
    oldNamecall = hookmetamethod(game, "__namecall", wrap(function(self, ...)
        local method = getnamecallmethod()

        if (method == "InvokeServer" or method == "FireServer")
            and typeof(self) == "Instance"
            and self.Name == PLANT_REMOTE then
            local toggle = Toggles.InfiniteAcorn
            if toggle and toggle.Value and not Library.Unloaded then
                local acorn = (...)
                if typeof(acorn) == "Instance" then
                    -- defer: läuft erst, nachdem der Pflanz-Aufruf unten rausgegangen ist
                    task.defer(onPlant, acorn)
                end
            end
        end

        if setnamecallmethod then setnamecallmethod(method) end
        return oldNamecall(self, ...)
    end))

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddLeftGroupbox("Infinite Acorn")
    Box:AddToggle("InfiniteAcorn", {
        Text = "Infinite Acorn",
        Default = false,
        Tooltip = "Fängt RequestPlantAcorn ab und sammelt das Acorn sofort per RequestBagStoreItem wieder in den Sack ein",
        Callback = function(v)
            if v then
                setStatus("Infinite Acorn: aktiv, pflanze ein Acorn")
            else
                setStatus("Infinite Acorn: aus (" .. stored .. "x eingesammelt)")
            end
        end,
    })
    Box:AddSlider("AcornStoreDelay", {
        Text = "Verzögerung vor Einsammeln",
        Default = 0,
        Min = 0,
        Max = 1,
        Rounding = 2,
        Suffix = "s",
    })
    StatusLabel = Box:AddLabel("Infinite Acorn: Bereit", true)
end
