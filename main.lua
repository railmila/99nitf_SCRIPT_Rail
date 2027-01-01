-- 99 Nights Hub | Main v25
-- Luau / Obsidian UI
--
-- Module-Quelle:
-- https://github.com/railmila/99nitf_SCRIPT_Rail
-- TESTVERSION: lädt vom Branch "long-run-dev" (main bleibt unverändert)
--
-- Aktuell im Repo:
--   core
--   auto biofuel
--   auto campfire
--   auto collect
--   auto cook
--   auto eat
--   auto scrap
--   auto wood
--   auto gems
--   auto jungle temple
--   auto stronghold
--   kill aura
--   anti hit
--   performance
--   infinite acorn
--   auto fishing
--   auto set bear trap
--   auto candy
--   zones
--   auto night skip       (NEU in v15)
--   auto share stew       (NEU in v15)
--   auto recycler         (NEU in v17)
--   auto build            (NEU in v18)
--   auto kids             (NEU in v19)
--   auto loot             (NEU in v20)
--   bring item            (NEU in v20)
--   long run              (NEU in v23: Anti-AFK, Lauf-Log, Auto Rejoin)
--
-- v24: liegt jetzt selbst im Repo (main.lua) und wird über den Loader gestartet (loader.lua).
--      Der Loader übergibt den neuesten Commit (getgenv().__99N_Ref); alle Module werden dann
--      genau von diesem Stand geladen, ohne GitHub-Cache. Ohne Loader gilt wie bisher der Branch.
--      Module werden bis zu 3x versucht, eine 404-Seite gilt als Fehler.
--   live recorder         (NEU in v25: nimmt dauerhaft nach dumps/live/ auf)
--   dupe test             (NEU in v25: prüft, ob sich ein Item verdoppeln lässt)
--
-- Alle 29 Module werden über ihre exakten Dateinamen (+ ".lua") aus dem Repo geladen.
--
-- Beim Start wählst du die Version:
--   Normal   = alle Module (auch alle Long-Run-Module)
--   Long Run = nur Module mit `LongRun = true` in der Modul-Liste
-- Ein neues Long-Run-Modul landet dadurch automatisch auch in Normal, umgekehrt nie.
--
-- Core wird zuerst geladen.
-- Jedes Modul ist fest einem Tab zugeordnet.
-- Änderungen an bestehenden Repo-Dateien werden beim nächsten Start geladen.
-- Module lassen sich einzeln (oder alle) zur Laufzeit neu laden:
--   UI Settings -> "Module neu laden" (Dropdown + Button). Beim Reload wird das Modul frisch aus dem
--   Repo geholt (Cache umgangen), das alte entladen (Boxen zerstört, Toggles aus, Signale getrennt)
--   und das neue geladen. Einstellungen (Toggles/Slider/Dropdowns) werden optional übernommen.

--------------------------------------------------------------------------
-- Module
--
-- File = EXAKTER Dateiname im Repo, ohne ".lua"
-- Tab  = Ziel-Tab
-- LongRun = true -> Modul wird auch in der Long-Run-Version geladen
--                (in Normal wird immer jedes Modul geladen)
--
-- Core wird zuerst geladen.
--------------------------------------------------------------------------

local allModules = {
    {
        Name = "Core",
        File = "core",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Auto Biofuel",
        File = "auto biofuel",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Auto Campfire",
        File = "auto campfire",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Auto Collect",
        File = "auto collect",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Auto Cook",
        File = "auto cook",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Auto Eat",
        File = "auto eat",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Auto Scrap",
        File = "auto scrap",
        Tab = "Scrapper",
        LongRun = true,
    },

    {
        Name = "Auto Wood",
        File = "auto wood",
        Tab = "Scrapper",
        LongRun = true,
    },

    {
        Name = "Auto Gems",
        File = "auto gems",
        Tab = "Scrapper",
        LongRun = true,
    },

    {
        Name = "Auto Jungle Temple",
        File = "auto jungle temple",
        Tab = "Jungle",
        LongRun = true,
    },

    {
        Name = "Auto Stronghold",
        File = "auto stronghold",
        Tab = "Stronghold",
    },

    {
        Name = "Kill Aura",
        File = "kill aura",
        Tab = "Combat",
    },

    {
        Name = "Anti Hit",
        File = "anti hit",
        Tab = "Combat",
        LongRun = true,
    },

    {
        Name = "Performance",
        File = "performance",
        Tab = "Performance",
        LongRun = true,
    },

    {
        Name = "Long Run",
        File = "long run",
        Tab = "Performance",
        LongRun = true,
    },

    {
        Name = "Live Recorder",
        File = "live recorder",
        Tab = "Performance",
        LongRun = true,
    },

    {
        Name = "Zones",
        File = "zones",
        Tab = "Performance",
    },

    {
        Name = "Infinite Acorn",
        File = "infinite acorn",
        Tab = "Survival",
    },

    {
        Name = "Auto Fishing",
        File = "auto fishing",
        Tab = "Survival",
    },

    {
        Name = "Auto Set Bear Trap",
        File = "auto set bear trap",
        Tab = "Survival",
    },

    {
        Name = "Auto Candy",
        File = "auto candy",
        Tab = "Survival",
    },

    {
        Name = "Auto Night Skip",
        File = "auto night skip",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Auto Share Stew",
        File = "auto share stew",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Auto Recycler",
        File = "auto recycler",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Auto Build",
        File = "auto build",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Auto Kinder",
        File = "auto kids",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Auto Loot",
        File = "auto loot",
        Tab = "Survival",
        LongRun = true,
    },

    {
        Name = "Bring Item",
        File = "bring item",
        Tab = "Survival",
        LongRun = true,
    },
    {
        Name = "Dupe Test",
        File = "dupe test",
        Tab = "Survival",
        LongRun = true,
    },
}

--------------------------------------------------------------------------
-- Versions-Auswahl (vor dem Laden)
--------------------------------------------------------------------------

local function askVersion()
    local GUI_NAME = "99NightsHubVersion"
    local parent = (gethui and gethui()) or game:GetService("CoreGui")

    -- Auswahl eines früheren Starts entfernen (der alte Start bricht dadurch ab)
    local old = parent:FindFirstChild(GUI_NAME)

    if old then
        old:Destroy()
    end

    local choice = nil

    local gui = Instance.new("ScreenGui")
    gui.Name = GUI_NAME
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = 1000

    local frame = Instance.new("Frame")
    frame.AnchorPoint = Vector2.new(0.5, 0.5)
    frame.Position = UDim2.fromScale(0.5, 0.5)
    frame.Size = UDim2.fromOffset(300, 184)
    frame.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.Parent = gui

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 6)
    corner.Parent = frame

    local title = Instance.new("TextLabel")
    title.Position = UDim2.fromOffset(12, 8)
    title.Size = UDim2.new(1, -24, 0, 28)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 16
    title.TextColor3 = Color3.fromRGB(255, 255, 255)
    title.Text = "99 Nights Hub: Version wählen"
    title.Parent = frame

    local function addButton(y, text, value)
        local button = Instance.new("TextButton")
        button.Position = UDim2.fromOffset(12, y)
        button.Size = UDim2.new(1, -24, 0, 58)
        button.BackgroundColor3 = Color3.fromRGB(45, 45, 45)
        button.BorderSizePixel = 0
        button.Font = Enum.Font.Gotham
        button.TextSize = 14
        button.TextColor3 = Color3.fromRGB(255, 255, 255)
        button.Text = text
        button.Parent = frame

        local buttonCorner = Instance.new("UICorner")
        buttonCorner.CornerRadius = UDim.new(0, 4)
        buttonCorner.Parent = button

        button.Activated:Connect(function()
            choice = choice or value
        end)
    end

    addButton(44, "Normal\nAlle Module", "normal")
    addButton(112, "Long Run\nNur Long-Run-Module", "longrun")

    gui.Parent = parent

    while not choice and gui.Parent do
        task.wait(0.1)
    end

    gui:Destroy()

    return choice
end

local version = askVersion()

if not version then
    return -- Auswahl wurde durch einen neuen Start ersetzt
end

local isLongRun = version == "longrun"
local versionName = isLongRun and "Long Run" or "Normal"

-- Aktive Module der gewählten Version. Alles Weitere (Laden, Reload, Tabs) nutzt nur diese Liste.
local modules = {}
local usedTabs = {}

for _, info in ipairs(allModules) do
    if not isLongRun or info.LongRun then
        table.insert(modules, info)
        usedTabs[info.Tab] = true
    end
end

--------------------------------------------------------------------------
-- Obsidian
--------------------------------------------------------------------------

local repo = "https://raw.githubusercontent.com/deividcomsono/Obsidian/main/"
local HttpService = game:GetService("HttpService")

local Library = loadstring(game:HttpGet(repo .. "Library.lua"))()
local ThemeManager = loadstring(game:HttpGet(repo .. "addons/ThemeManager.lua"))()
local SaveManager = loadstring(game:HttpGet(repo .. "addons/SaveManager.lua"))()

local Window = Library:CreateWindow({
    Title = "99 Nights Hub",
    Footer = "99 Nights Hub | v25 | " .. versionName,
    NotifySide = "Right",
    ShowCustomCursor = true,
})

--------------------------------------------------------------------------
-- Context
--------------------------------------------------------------------------

local ctx = {
    Library = Library,
    Window = Window,
    Options = Library.Options,
    Toggles = Library.Toggles,
    Util = {},
    Tabs = {},

    Services = setmetatable({}, {
        __index = function(t, k)
            local service = game:GetService(k)
            t[k] = service
            return service
        end,
    }),
}

--------------------------------------------------------------------------
-- Tabs
--------------------------------------------------------------------------

local tabList = {
    { "Survival", "utensils" },
    { "Scrapper", "wrench" },
    { "Jungle", "map" },
    { "Stronghold", "castle" },
    { "Combat", "sword" },
    { "Performance", "zap" },
}

-- Nur Tabs anlegen, die von der gewählten Version gebraucht werden
for _, tab in ipairs(tabList) do
    if usedTabs[tab[1]] then
        ctx.Tabs[tab[1]] = Window:AddTab(tab[1], tab[2])
    end
end

ctx.Tabs.Settings = Window:AddTab("UI Settings", "settings")

-- Fallback für Module, die ctx.Tabs.Main verwenden.
ctx.Tabs.Main = ctx.Tabs.Survival

--------------------------------------------------------------------------
-- Box-Dragging
--------------------------------------------------------------------------

local origPopOut = setmetatable({}, { __mode = "k" })
local lastDisabled = nil

local function forEachBox(fn)
    local seen = {}

    for _, tab in pairs(ctx.Tabs) do
        if not seen[tab] then
            seen[tab] = true

            for _, box in pairs(tab.Groupboxes or {}) do
                fn(box)
            end

            for _, box in pairs(tab.Tabboxes or {}) do
                fn(box)
            end
        end
    end
end

local function applyBoxDrag(force)
    local toggle = Library.Toggles.DisableBoxDrag
    local disabled = (toggle and toggle.Value) and true or false

    if not force and not disabled and lastDisabled == false then
        return
    end

    lastDisabled = disabled

    forEachBox(function(box)
        if origPopOut[box] == nil then
            origPopOut[box] = (box.PopOutEnabled ~= false)
        end

        if disabled then
            if box.PoppedOut then
                pcall(function()
                    box:SetPoppedOut(false)
                end)
            end

            if box.PopOutEnabled ~= false then
                box.PopOutEnabled = false
            end
        else
            box.PopOutEnabled = origPopOut[box]
        end
    end)
end

--------------------------------------------------------------------------
-- UI Settings
--------------------------------------------------------------------------

local Menu = ctx.Tabs.Settings:AddLeftGroupbox("Menu")

Menu:AddToggle("DisableBoxDrag", {
    Text = "Box-Dragging deaktivieren",
    Default = true,
    Tooltip = "Verhindert, dass sich die Boxen aus dem Menü herauslösen lassen",
    Callback = function()
        pcall(applyBoxDrag, true)
    end,
})

Menu:AddToggle("DebugLog", {
    Text = "Debug-Log (Konsole)",
    Default = false,
})

--------------------------------------------------------------------------
-- Debug-Log
--
-- Module nutzen: ctx.Util.Log("Text", wert, ...)
--
-- Der gespeicherte Toggle-Wert wird erst durch LoadAutoloadConfig()
-- (ganz unten) geladen. Bis dahin werden Einträge gepuffert und danach
-- ausgegeben, falls der Toggle aktiv ist.
--------------------------------------------------------------------------

local logBuffer = {}
local logReady = false

local function formatLog(...)
    local parts = table.pack(...)

    for i = 1, parts.n do
        parts[i] = tostring(parts[i])
    end

    return table.concat(parts, " ", 1, parts.n)
end

function ctx.Util.Log(...)
    local msg = formatLog(...)

    if not logReady then
        table.insert(logBuffer, msg)
        return
    end

    local toggle = Library.Toggles.DebugLog

    if toggle and toggle.Value then
        print("[99 Nights Hub] " .. msg)
    end
end

--------------------------------------------------------------------------
-- GitHub Repo
--------------------------------------------------------------------------

local REPO_RAW = "https://raw.githubusercontent.com/railmila/99nitf_SCRIPT_Rail/"
local BRANCH = "long-run-dev"

-- Commit, den der Loader als neuesten ermittelt hat (40 Hex-Zeichen), sonst nil
local loaderEnv = (getgenv and getgenv()) or _G
local startRef = loaderEnv.__99N_Ref
if type(startRef) ~= "string" or #startRef ~= 40 or not startRef:match("^%x+$") then
    startRef = nil
end

local MODULE_RAW_BASE = REPO_RAW .. BRANCH .. "/"

local function fetchModuleFile(fileName, bust)
    local encodedName = HttpService:UrlEncode(fileName .. ".lua")
    local url

    if startRef and not bust then
        -- Start über den Loader: exakt der Commit, den auch die Main hat (kein Cache, kein Mischstand)
        url = REPO_RAW .. startRef .. "/" .. encodedName
    else
        url = MODULE_RAW_BASE .. encodedName
        -- Beim Reload einen eindeutigen Parameter anhängen, damit kein gecachter Stand geliefert wird
        if bust then
            url = url .. "?cb=" .. tostring(os.time()) .. tostring(math.random(1000, 9999))
        end
    end

    local lastError = "unbekannt"

    for attempt = 1, 3 do
        local ok, result = pcall(function()
            return game:HttpGet(url)
        end)

        if not ok then
            lastError = tostring(result)
        elseif type(result) ~= "string" or #result == 0 then
            lastError = "Leere Antwort"
        elseif result:sub(1, 3) == "404" then
            return nil, "Datei nicht im Repo (404)"
        else
            return result
        end

        task.wait(attempt)
    end

    return nil, lastError
end

--------------------------------------------------------------------------
-- Modul-Verwaltung (laden, entladen, neu laden)
--
-- Jedes Modul bekommt einen eigenen Kontext (eigene Library-Sicht, fester Tab-Alias "Main").
-- Dadurch weiß Main, was ein Modul erzeugt hat:
--   * Groupboxen / Tabboxen            -> werden beim Entladen zerstört
--   * Options- / Toggles-IDs           -> werden entfernt (Werte vorher gemerkt)
--   * Library:GiveSignal / OnUnload    -> Signale getrennt, Unload-Callbacks einmal aufgerufen
--   * Library.Unloaded                 -> wird für das entladene Modul true, dadurch enden
--                                         "while not Library.Unloaded"-Schleifen und alte Hooks
--                                         werden zu reinen Durchläufern
-- Nicht rückgängig machbar: hookmetamethod-/hookfunction-Hooks (bleiben als Passthrough bestehen).
--------------------------------------------------------------------------

local moduleState = {}      -- [File] = rec
local managerBusy = false

-- diese Typen werden beim Reload nicht per SetValue wiederhergestellt
local SKIP_TYPES = { KeyPicker = true, ColorPicker = true, Button = true, Label = true }

local function snapshotBoxes()
    local set = {}

    for _, tab in pairs(ctx.Tabs) do
        for _, box in pairs(tab.Groupboxes or {}) do
            set[box] = true
        end

        for _, box in pairs(tab.Tabboxes or {}) do
            set[box] = true
        end
    end

    return set
end

local function snapshotIds()
    local set = {}

    for id in pairs(Library.Options) do
        set[id] = true
    end

    for id in pairs(Library.Toggles) do
        set[id] = true
    end

    return set
end

local function destroyBox(box)
    -- aus den Tab-Tabellen austragen
    for _, tab in pairs(ctx.Tabs) do
        for key, b in pairs(tab.Groupboxes or {}) do
            if b == box then
                tab.Groupboxes[key] = nil
            end
        end

        for key, b in pairs(tab.Tabboxes or {}) do
            if b == box then
                tab.Tabboxes[key] = nil
            end
        end
    end

    -- Oberfläche entfernen (je nach Obsidian-Version unterschiedlich benannt)
    local destroyed = false

    if type(box.Destroy) == "function" then
        destroyed = pcall(box.Destroy, box)
    end

    if not destroyed then
        for _, key in ipairs({ "BoxHolder", "Holder" }) do
            local inst = box[key]

            if typeof(inst) == "Instance" then
                pcall(inst.Destroy, inst)
                destroyed = true
                break
            end
        end
    end
end

local function makeModuleCtx(info, rec)
    local proxy = {}

    function proxy:GiveSignal(signal)
        if signal then
            table.insert(rec.signals, signal)
        end

        if Library.GiveSignal then
            return Library:GiveSignal(signal)
        end

        return signal
    end

    function proxy:OnUnload(callback)
        if type(callback) ~= "function" then
            if Library.OnUnload then
                return Library:OnUnload(callback)
            end

            return
        end

        -- nur einmal ausführen: entweder beim Modul-Reload oder beim globalen Unload
        local called = false
        local function once()
            if not called then
                called = true
                callback()
            end
        end

        table.insert(rec.unloads, once)

        if Library.OnUnload then
            return Library:OnUnload(once)
        end
    end

    setmetatable(proxy, {
        __index = function(_, key)
            if key == "Unloaded" then
                return Library.Unloaded or rec.dead
            end

            return Library[key]
        end,

        __newindex = function(_, key, value)
            Library[key] = value
        end,
    })

    local tabs = setmetatable({
        Main = ctx.Tabs[info.Tab] or ctx.Tabs.Survival,
    }, { __index = ctx.Tabs })

    return setmetatable({
        Library = proxy,
        Tabs = tabs,
    }, {
        __index = ctx,
        __newindex = ctx,
    })
end

local function prepareModule(info, bust)
    local source, fetchError = fetchModuleFile(info.File, bust)

    if not source then
        error(
            "Download fehlgeschlagen: "
            .. info.File
            .. " | "
            .. tostring(fetchError),
            0
        )
    end

    local moduleFunction, compileError = loadstring(source)

    if not moduleFunction then
        error(
            "Syntaxfehler in "
            .. info.File
            .. ": "
            .. tostring(compileError),
            0
        )
    end

    local initializer = moduleFunction()

    if type(initializer) ~= "function" then
        error(
            "Modul "
            .. info.File
            .. " muss `return function(ctx)` zurückgeben.",
            0
        )
    end

    return initializer
end

-- Entlädt ein Modul und gibt dessen gemerkte Einstellungen zurück
local function unloadModule(info)
    local rec = moduleState[info.File]

    if not rec then
        return nil
    end

    moduleState[info.File] = nil

    -- 1) Einstellungen merken
    local saved = {}

    for _, id in ipairs(rec.ids) do
        local obj = Library.Options[id] or Library.Toggles[id]

        if obj and not SKIP_TYPES[obj.Type] then
            local okValue, value = pcall(function()
                return obj.Value
            end)

            if okValue then
                saved[id] = value
            end
        end
    end

    -- 2) Toggles ausschalten (stoppt laufende Schleifen)
    for _, id in ipairs(rec.ids) do
        local toggle = Library.Toggles[id]

        if toggle and toggle.Value == true then
            pcall(function()
                toggle:SetValue(false)
            end)
        end
    end

    task.wait()
    rec.dead = true

    -- 3) Modul-eigene Aufräum-Callbacks
    for _, callback in ipairs(rec.unloads) do
        pcall(callback)
    end

    -- 4) Signale trennen
    for _, signal in ipairs(rec.signals) do
        pcall(function()
            signal:Disconnect()
        end)
    end

    -- 5) Oberfläche entfernen
    for _, box in ipairs(rec.boxes) do
        destroyBox(box)
    end

    -- 6) IDs freigeben
    for _, id in ipairs(rec.ids) do
        Library.Options[id] = nil
        Library.Toggles[id] = nil
    end

    return saved
end

local function restoreValues(saved)
    if not saved then
        return
    end

    for id, value in pairs(saved) do
        local obj = Library.Options[id] or Library.Toggles[id]

        if obj and not SKIP_TYPES[obj.Type] and type(obj.SetValue) == "function" then
            pcall(function()
                obj:SetValue(value)
            end)
        end
    end
end

-- Führt den Initializer eines Moduls aus und merkt sich, was es erzeugt hat
local function initModule(info, initializer, saved)
    local rec = {
        info = info,
        boxes = {},
        ids = {},
        signals = {},
        unloads = {},
        dead = false,
    }

    local boxesBefore = snapshotBoxes()
    local idsBefore = snapshotIds()

    moduleState[info.File] = rec

    local mctx = makeModuleCtx(info, rec)
    local ok, err = pcall(initializer, mctx)

    for box in pairs(snapshotBoxes()) do
        if not boxesBefore[box] then
            table.insert(rec.boxes, box)
        end
    end

    for id in pairs(snapshotIds()) do
        if not idsBefore[id] then
            table.insert(rec.ids, id)
        end
    end

    if not ok then
        -- Teilreste direkt aufräumen, dann Fehler weiterreichen
        pcall(unloadModule, info)
        error(err, 0)
    end

    restoreValues(saved)
    ctx.Util.Log("Loaded:", info.File, "->", info.Tab)

    return rec
end

--------------------------------------------------------------------------
-- Module laden (Start)
--------------------------------------------------------------------------

local function reportModuleError(info, err)
    -- Fehler bleiben immer sichtbar, unabhängig vom Debug-Toggle.
    warn(
        "[99 Nights Hub] Modul '"
        .. info.Name
        .. "' ("
        .. info.File
        .. ") fehlgeschlagen: "
        .. tostring(err)
    )

    pcall(function()
        Library:Notify("Modul '" .. info.Name .. "' fehlgeschlagen", 5)
    end)
end

for _, info in ipairs(modules) do
    local ok, err = pcall(function()
        local initializer = prepareModule(info, false)
        initModule(info, initializer, nil)
    end)

    if not ok then
        reportModuleError(info, err)
    end
end

ctx.Tabs.Main = ctx.Tabs.Survival

--------------------------------------------------------------------------
-- Module neu laden (UI Settings)
--------------------------------------------------------------------------

local ReloadBox = ctx.Tabs.Settings:AddRightGroupbox("Module neu laden")
local ReloadStatus -- Label, wird am Ende der Box angelegt

local moduleNames = {}
local moduleByName = {}

for _, info in ipairs(modules) do
    table.insert(moduleNames, info.Name)
    moduleByName[info.Name] = info
end

local function setReloadStatus(text, notify)
    pcall(function()
        ReloadStatus:SetText(text)
    end)

    if notify then
        pcall(function()
            Library:Notify(text, 4)
        end)
    end
end

local function keepValues()
    local toggle = ctx.Toggles.ReloadKeepValues
    return toggle == nil or toggle.Value
end

local function reloadOne(info)
    -- erst herunterladen und kompilieren: bei einem Fehler bleibt das laufende Modul unangetastet
    setReloadStatus("Lade " .. info.Name .. "...")

    local okPrepare, initializer = pcall(prepareModule, info, true)

    if not okPrepare then
        warn("[99 Nights Hub] Reload '" .. info.Name .. "' fehlgeschlagen: " .. tostring(initializer))
        setReloadStatus(info.Name .. ": Fehler beim Laden (Konsole)", true)
        return false
    end

    local saved = unloadModule(info)

    if not keepValues() then
        saved = nil
    end

    local okInit, err = pcall(initModule, info, initializer, saved)

    if not okInit then
        reportModuleError(info, err)
        setReloadStatus(info.Name .. ": Fehler beim Start (Konsole)", true)
        return false
    end

    setReloadStatus(info.Name .. " neu geladen (" .. os.date("%H:%M:%S") .. ")", true)
    return true
end

local function reloadAll()
    -- 1) alle Module vorbereiten, bevor irgendetwas entladen wird
    local prepared = {}

    for _, info in ipairs(modules) do
        setReloadStatus("Lade " .. info.Name .. "...")

        local ok, initializer = pcall(prepareModule, info, true)

        if not ok then
            warn("[99 Nights Hub] Reload '" .. info.Name .. "' fehlgeschlagen: " .. tostring(initializer))
            setReloadStatus(info.Name .. ": Fehler beim Laden, nichts geändert", true)
            return false
        end

        prepared[info.File] = initializer
    end

    -- 2) alle entladen (umgekehrte Reihenfolge, Core zuletzt)
    local saved = {}

    for i = #modules, 1, -1 do
        local info = modules[i]
        saved[info.File] = unloadModule(info)
    end

    -- 3) alle neu starten (Core zuerst)
    local failed = 0

    for _, info in ipairs(modules) do
        local values = keepValues() and saved[info.File] or nil
        local ok, err = pcall(initModule, info, prepared[info.File], values)

        if not ok then
            failed += 1
            reportModuleError(info, err)
        end
    end

    ctx.Tabs.Main = ctx.Tabs.Survival

    if failed > 0 then
        setReloadStatus("Alle Module neu geladen, " .. failed .. " fehlgeschlagen (Konsole)", true)
    else
        setReloadStatus("Alle Module neu geladen (" .. os.date("%H:%M:%S") .. ")", true)
    end

    return failed == 0
end

local function guarded(fn)
    return function()
        if managerBusy then
            setReloadStatus("Reload läuft bereits...", true)
            return
        end

        managerBusy = true

        local ok, err = pcall(fn)

        managerBusy = false

        if not ok then
            warn("[99 Nights Hub] Reload-Fehler: " .. tostring(err))
            setReloadStatus("Reload-Fehler (Konsole)", true)
        end
    end
end

local reloadSelected = guarded(function()
    local option = ctx.Options.ReloadModule
    local info = option and moduleByName[option.Value]

    if not info then
        setReloadStatus("Kein Modul gewählt", true)
        return
    end

    if info.File == "core" then
        -- Core wird von allen Modulen genutzt -> alles zusammen neu laden
        setReloadStatus("Core gewählt: lade alle Module neu...")
        reloadAll()
        return
    end

    reloadOne(info)
end)

local reloadEverything = guarded(reloadAll)

ReloadBox:AddDropdown("ReloadModule", {
    Values = moduleNames,
    Default = math.min(2, #moduleNames),
    Text = "Modul",
})

ReloadBox:AddToggle("ReloadKeepValues", {
    Text = "Einstellungen behalten",
    Default = true,
    Tooltip = "Toggles, Slider und Dropdowns des Moduls werden nach dem Reload wiederhergestellt",
})

ReloadBox:AddButton({
    Text = "Ausgewähltes Modul neu laden",
    Func = function()
        task.spawn(reloadSelected)
    end,
})

ReloadBox:AddButton({
    Text = "Alle Module neu laden",
    Func = function()
        task.spawn(reloadEverything)
    end,
})

ReloadStatus = ReloadBox:AddLabel("Reload: bereit", true)

--------------------------------------------------------------------------
-- Menü-Rest
--------------------------------------------------------------------------

Menu:AddLabel("Menü-Taste"):AddKeyPicker("MenuKeybind", {
    Default = "RightShift",
    NoUI = true,
    Text = "Menu keybind",
})

Menu:AddButton("Unload", function()
    Library:Unload()
end)

Library.ToggleKeybind = ctx.Options.MenuKeybind

--------------------------------------------------------------------------
-- Theme Manager
--------------------------------------------------------------------------

ThemeManager:SetLibrary(Library)
ThemeManager:SetFolder("99NightsHub")
ThemeManager:ApplyToTab(ctx.Tabs.Settings)

--------------------------------------------------------------------------
-- Save Manager
--------------------------------------------------------------------------

SaveManager:SetLibrary(Library)
SaveManager:IgnoreThemeSettings()
SaveManager:SetIgnoreIndexes({
    "MenuKeybind",
    "ReloadModule",
})
-- Eigener Ordner für Long Run, damit sich die Configs der Versionen nicht überschreiben
SaveManager:SetFolder(isLongRun and "99NightsHub/configs-longrun" or "99NightsHub/configs")
SaveManager:BuildConfigSection(ctx.Tabs.Settings)
SaveManager:LoadAutoloadConfig()

--------------------------------------------------------------------------
-- Debug-Log freigeben
-- (erst jetzt ist der gespeicherte Toggle-Wert geladen)
--------------------------------------------------------------------------

logReady = true

if ctx.Toggles.DebugLog and ctx.Toggles.DebugLog.Value then
    for _, msg in ipairs(logBuffer) do
        print("[99 Nights Hub] " .. msg)
    end
end

logBuffer = {}

--------------------------------------------------------------------------
-- Box-Dragging anwenden
--------------------------------------------------------------------------

pcall(applyBoxDrag, true)

task.spawn(function()
    while not Library.Unloaded do
        pcall(applyBoxDrag)
        task.wait(0.5)
    end
end)

--------------------------------------------------------------------------
-- Fertig
--------------------------------------------------------------------------

ctx.Util.Log("Repo Loader erfolgreich gestartet. Version:", versionName)
