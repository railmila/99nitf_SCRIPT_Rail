-- 99 Nights Hub | Modul: Performance (Luau, Obsidian UI)
-- RAM-Cleanup jede Minute + FPS-Boost. Eigenständig (nutzt Core-Cleanup-Hooks, falls vorhanden).
--
-- RAM & Cleanup:
--   * Auto-RAM-Cleanup (Standard: aus, Intervall 60 s): ruft alle Cleanup-Hooks der Module auf
--     (verwaiste Item-Index-Einträge etc.) und führt danach einen vollständigen Garbage-Collect aus.
--   * Anzeige: Lua-Speicher und Gesamt-Client-Speicher.
-- FPS Boost (alles einzeln schaltbar, Standard: aus):
--   * Effekte entfernen: Partikel, Trails, Beams, Feuer/Rauch/Funken, Blur/Bloom/SunRays/DepthOfField
--     (auch für neu erzeugte; nicht umkehrbar bis Rejoin),
--   * Qualität senken (Level 1) + Schatten aus (umkehrbar),
--   * Wasser/Terrain vereinfachen (umkehrbar),
--   * Materialien vereinfachen: SmoothPlastic, keine Decals/Texturen (nicht umkehrbar bis Rejoin),
--   * 3D-Rendering aus (schwarzer Bildschirm, ideal zum AFK-Farmen; wird beim Unload wieder eingeschaltet),
--   * FPS-Limit (0 = unbegrenzt).

return function(ctx)
    local Library, Options, Toggles = ctx.Library, ctx.Options, ctx.Toggles
    local RunService = game:GetService("RunService")
    local Lighting = game:GetService("Lighting")
    local Workspace = game:GetService("Workspace")
    local Stats = game:GetService("Stats")
    local U = ctx.Util or {}

    local Tab = ctx.Tabs.Performance or ctx.Tabs.Main

    ------------------------------------------------------------------
    -- RAM-Cleanup
    ------------------------------------------------------------------
    local function luaMb()
        local ok, kb = pcall(collectgarbage, "count")
        return ok and type(kb) == "number" and kb / 1024 or nil
    end

    local function clientMb()
        local ok, mb = pcall(function() return Stats:GetTotalMemoryUsageMb() end)
        return ok and mb or nil
    end

    local lastInfo = "noch nicht bereinigt"
    local Status

    local function refreshStatus()
        local lua, client = luaMb(), clientMb()
        local text = string.format(
            "Lua: %s MB | Client: %s MB\n%s",
            lua and string.format("%.1f", lua) or "?",
            client and string.format("%.0f", client) or "?",
            lastInfo
        )
        if U.SetLabel then
            U.SetLabel(Status, text)
        else
            pcall(function() Status:SetText(text) end)
        end
    end

    local function clearRam()
        local before = luaMb()
        if U.Cleanups then
            for _, fn in ipairs(U.Cleanups) do pcall(fn) end
        end
        local ok = pcall(collectgarbage, "collect")
        if not ok then pcall(collectgarbage, "step", 100000) end
        local after = luaMb()
        if before and after then
            lastInfo = string.format("zuletzt bereinigt: %.1f -> %.1f MB (%.1f MB frei)", before, after, before - after)
        else
            lastInfo = "zuletzt bereinigt (Garbage-Collect nicht messbar)"
        end
        if U.Log then U.Log("Performance", lastInfo) end
        refreshStatus()
    end

    local ramGen = 0
    local function startRamLoop()
        ramGen += 1
        local my = ramGen
        task.spawn(function()
            while Toggles.AutoRamClear.Value and my == ramGen and not Library.Unloaded do
                -- in 0,5-s-Schritten warten, damit Ausschalten und Intervalländerungen sofort greifen
                local waited, interval = 0, Options.RamInterval.Value
                while waited < interval and Toggles.AutoRamClear.Value and my == ramGen and not Library.Unloaded do
                    task.wait(0.5)
                    waited += 0.5
                end
                if Toggles.AutoRamClear.Value and my == ramGen and not Library.Unloaded then
                    pcall(clearRam)
                end
            end
        end)
    end

    ------------------------------------------------------------------
    -- FPS-Boost
    ------------------------------------------------------------------
    local FX = { ParticleEmitter = true, Trail = true, Beam = true, Smoke = true, Fire = true, Sparkles = true }
    local POST = { BlurEffect = true, BloomEffect = true, SunRaysEffect = true, DepthOfFieldEffect = true }
    local orig = {}
    local fxConn

    local function disableFx(inst)
        if FX[inst.ClassName] then
            pcall(function() inst.Enabled = false end)
        end
    end

    local function sweepEffects()
        task.spawn(function()
            local n = 0
            for _, d in ipairs(Workspace:GetDescendants()) do
                disableFx(d)
                n += 1
                if n % 400 == 0 then task.wait() end -- in Häppchen, damit es nicht ruckelt
            end
            for _, e in ipairs(Lighting:GetChildren()) do
                if POST[e.ClassName] then pcall(function() e.Enabled = false end) end
            end
        end)
    end

    local function setEffects(on)
        if on then
            sweepEffects()
            if not fxConn then
                fxConn = Workspace.DescendantAdded:Connect(function(d)
                    if FX[d.ClassName] then disableFx(d) end
                end)
                if Library.GiveSignal then Library:GiveSignal(fxConn) end
            end
        elseif fxConn then
            fxConn:Disconnect()
            fxConn = nil
        end
    end

    local function setGraphics(on)
        pcall(function()
            local rendering = settings().Rendering
            if on then
                if orig.quality == nil then orig.quality = rendering.QualityLevel end
                rendering.QualityLevel = Enum.QualityLevel.Level01
            elseif orig.quality ~= nil then
                rendering.QualityLevel = orig.quality
            end
        end)
        pcall(function()
            if on then
                if orig.shadows == nil then orig.shadows = Lighting.GlobalShadows end
                Lighting.GlobalShadows = false
            elseif orig.shadows ~= nil then
                Lighting.GlobalShadows = orig.shadows
            end
        end)
    end

    local function setTerrain(on)
        local terrain = Workspace:FindFirstChildOfClass("Terrain")
        if not terrain then return end
        pcall(function()
            if on then
                if not orig.terrain then
                    orig.terrain = { terrain.WaterWaveSize, terrain.WaterWaveSpeed, terrain.WaterReflectance }
                end
                terrain.WaterWaveSize = 0
                terrain.WaterWaveSpeed = 0
                terrain.WaterReflectance = 0
            elseif orig.terrain then
                terrain.WaterWaveSize = orig.terrain[1]
                terrain.WaterWaveSpeed = orig.terrain[2]
                terrain.WaterReflectance = orig.terrain[3]
            end
        end)
        if type(sethiddenproperty) == "function" and (on or orig.terrain) then
            pcall(sethiddenproperty, terrain, "Decoration", not on)
        end
    end

    local function simplifyMaterials()
        task.spawn(function()
            local n = 0
            for _, d in ipairs(Workspace:GetDescendants()) do
                if d:IsA("BasePart") and not d:IsA("Terrain") then
                    pcall(function()
                        d.Material = Enum.Material.SmoothPlastic
                        d.Reflectance = 0
                        d.CastShadow = false
                    end)
                elseif d:IsA("Decal") or d:IsA("Texture") then
                    pcall(function() d.Transparency = 1 end)
                end
                n += 1
                if n % 300 == 0 then task.wait() end
            end
        end)
    end

    local function setRender(off)
        pcall(function() RunService:Set3dRenderingEnabled(not off) end)
    end

    local function applyFpsCap(value)
        if type(setfpscap) == "function" then
            pcall(setfpscap, value == 0 and 999 or value)
        end
    end

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    local Left = Tab:AddLeftGroupbox("RAM & Cleanup")
    Status = Left:AddLabel("Lua: ... | Client: ...", true)

    Left:AddToggle("AutoRamClear", {
        Text = "Auto-RAM-Cleanup",
        Default = false,
        Tooltip = "Leert regelmäßig den Speicher (Cleanup-Hooks der Module + Garbage-Collect)",
        Callback = function(v) if v then startRamLoop() end end,
    })
    Left:AddSlider("RamInterval", { Text = "Intervall", Default = 60, Min = 20, Max = 300, Rounding = 0, Suffix = "s" })
    Left:AddButton({ Text = "Jetzt bereinigen", Func = function() task.spawn(function() pcall(clearRam) end) end })

    local Right = Tab:AddRightGroupbox("FPS Boost")
    Right:AddToggle("PerfEffects", {
        Text = "Effekte entfernen",
        Default = false,
        Tooltip = "Partikel, Trails, Beams, Feuer, Rauch, Blur/Bloom (nicht umkehrbar bis Rejoin)",
        Callback = function(v) setEffects(v) end,
    })
    Right:AddToggle("PerfGraphics", {
        Text = "Qualität senken + Schatten aus",
        Default = false,
        Callback = function(v) setGraphics(v) end,
    })
    Right:AddToggle("PerfTerrain", {
        Text = "Wasser/Terrain vereinfachen",
        Default = false,
        Callback = function(v) setTerrain(v) end,
    })
    Right:AddToggle("PerfMaterials", {
        Text = "Materialien vereinfachen",
        Default = false,
        Tooltip = "SmoothPlastic, keine Decals/Texturen (nicht umkehrbar bis Rejoin)",
        Callback = function(v) if v then simplifyMaterials() end end,
    })
    Right:AddToggle("PerfNoRender", {
        Text = "3D-Rendering aus (AFK-Farm)",
        Default = false,
        Tooltip = "Schwarzer Bildschirm, maximale FPS. Zum Beenden wieder ausschalten.",
        Callback = function(v) setRender(v) end,
    })
    Right:AddSlider("PerfFpsCap", {
        Text = "FPS-Limit (0 = unbegrenzt)", Default = 0, Min = 0, Max = 240, Rounding = 0,
        Callback = function(v) applyFpsCap(v) end,
    })

    -- Standardwerte anwenden (Default = true löst nicht in jeder Version den Callback aus; alles ist idempotent)
    if Toggles.PerfEffects.Value then setEffects(true) end
    if Toggles.PerfGraphics.Value then setGraphics(true) end
    if Toggles.PerfTerrain.Value then setTerrain(true) end
    if Toggles.AutoRamClear.Value then startRamLoop() end

    -- Statusanzeige (alle 5 s, nur bei offenem Menü)
    task.spawn(function()
        while not Library.Unloaded do
            pcall(refreshStatus)
            task.wait(5)
        end
    end)

    -- beim Unload alles Umkehrbare zurücksetzen
    if Library.OnUnload then
        Library:OnUnload(function()
            setRender(false)
            setGraphics(false)
            setTerrain(false)
            setEffects(false)
        end)
    end
end
