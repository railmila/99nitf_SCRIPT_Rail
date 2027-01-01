-- 99 Nights Hub | Loader v1 (Luau)
-- Startet immer die neueste Version aus dem Repo railmila/99nitf_SCRIPT_Rail (Branch long-run-dev).
-- Passt auch in den autoexec-Ordner (z.B. für Auto Rejoin).
--
--   1) Fragt GitHub nach dem neuesten Commit des Branches (bis zu 3 Versuche).
--   2) Lädt main.lua genau von diesem Commit. Die Main lädt dann auch alle Module von diesem Commit
--      (getgenv().__99N_Ref), also nie ein alter Stand aus dem GitHub-Cache und nie ein Mischstand.
--   3) Klappt die Abfrage nicht (z.B. GitHub-Limit von 60 Anfragen pro Stunde erreicht), wird der
--      Branch mit Cache-Buster geladen, danach über jsDelivr als zweite Quelle.
--   Jede Quelle wird mehrmals versucht. Schlägt alles fehl, gibt es eine Meldung statt eines stillen Abbruchs.
--   Wird der Loader doppelt ausgeführt, während er noch lädt, passiert beim zweiten Mal nichts.

local REPO = "railmila/99nitf_SCRIPT_Rail"
local BRANCH = "long-run-dev"
local MAIN_FILE = "main.lua"
local ROUNDS = 3 -- Durchläufe über alle Quellen

local genv = (getgenv and getgenv()) or _G
if genv.__99N_Loading then return end
genv.__99N_Loading = true

local function notify(text, duration)
    print("[99 Nights Loader] " .. text)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", {
            Title = "99 Nights Hub",
            Text = text,
            Duration = duration or 5,
        })
    end)
end

local function finish()
    genv.__99N_Loading = nil
end

local ok, err = pcall(function()
    if not game:IsLoaded() then game.Loaded:Wait() end
    local HttpService = game:GetService("HttpService")

    local function get(url)
        local okGet, body = pcall(function() return game:HttpGet(url) end)
        if not okGet then return nil, tostring(body) end
        if type(body) ~= "string" or #body == 0 then return nil, "leere Antwort" end
        if body:sub(1, 3) == "404" or body:sub(1, 15) == "Couldn't find t" then return nil, "nicht gefunden" end
        return body
    end

    -- 1) neuester Commit
    local sha
    for attempt = 1, 3 do
        local body = get("https://api.github.com/repos/" .. REPO .. "/commits/" .. BRANCH
            .. "?cb=" .. os.time() .. math.random(1000, 9999))
        if body then
            local okJson, data = pcall(HttpService.JSONDecode, HttpService, body)
            if okJson and type(data) == "table" and type(data.sha) == "string" and #data.sha == 40 then
                sha = data.sha
                break
            end
        end
        task.wait(attempt)
    end

    -- 2) Quellen für die Main, beste zuerst
    local sources = {}
    -- { Name, Adresse, gepinnt (= genau der neueste Commit) }
    if sha then
        table.insert(sources, { "GitHub @" .. sha:sub(1, 7), "https://raw.githubusercontent.com/" .. REPO .. "/" .. sha .. "/" .. MAIN_FILE, true })
    end
    table.insert(sources, { "GitHub " .. BRANCH, "https://raw.githubusercontent.com/" .. REPO .. "/" .. BRANCH .. "/" .. MAIN_FILE, false })
    table.insert(sources, { "jsDelivr", "https://cdn.jsdelivr.net/gh/" .. REPO .. "@" .. (sha or BRANCH) .. "/" .. MAIN_FILE, sha ~= nil })

    local lastError = "keine Quelle erreichbar"
    for round = 1, ROUNDS do
        for _, source in ipairs(sources) do
            local name, url, pinned = source[1], source[2], source[3]
            if not pinned then
                -- ungepinnte Adresse: Cache umgehen
                url = url .. "?cb=" .. os.time() .. math.random(1000, 9999)
            end
            local body, getError = get(url)
            if body then
                local fn, compileError = loadstring(body, "=99NightsMain")
                if fn then
                    -- Nur ein Commit aus der API ist sicher der neueste; sonst lädt die Main vom Branch
                    genv.__99N_Ref = pinned and sha or nil
                    notify("Lade " .. (sha and ("Stand " .. sha:sub(1, 7)) or "neuesten Stand") .. " (" .. name .. ")", 4)
                    finish()
                    local okRun, runError = pcall(fn)
                    if not okRun then
                        notify("Fehler in der Main: " .. tostring(runError), 10)
                    end
                    return
                end
                lastError = name .. ": " .. tostring(compileError)
            else
                lastError = name .. ": " .. tostring(getError)
            end
        end
        task.wait(2 * round)
    end

    notify("Laden fehlgeschlagen: " .. lastError, 10)
end)

finish()
if not ok then notify("Loader-Fehler: " .. tostring(err), 10) end
