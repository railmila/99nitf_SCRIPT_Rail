-- 99 Nights Hub | Modul: Bring Item v1 (Luau, Obsidian UI)
-- Braucht das Core-Modul.
-- Holt alle geladenen Items mit dem eingegebenen Namen zu dir. Groß- und Kleinschreibung ist egal. Gibt es keinen
-- genauen Treffer, zählen alle Items, in deren Name der Text vorkommt.
-- Namen, zu denen etwas gefunden wurde, werden gespeichert (99NightsHub/bring-items.json) und stehen im Dropdown.

return function(ctx)
    local Library, Options = ctx.Library, ctx.Options
    local HttpService = game:GetService("HttpService")
    local Player = game:GetService("Players").LocalPlayer
    local U = ctx.Util
    if not (U and U.TeleportItem and U.Index and U.CFrameOf) then
        Library:Notify("Bring Item: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    local FOLDER = "99NightsHub"
    local FILE = FOLDER .. "/bring-items.json"
    local AHEAD = 5           -- studs vor dir
    local HERE = 10           -- studs, was so nah liegt, wird nicht noch einmal geholt
    local FIXED = { ItemChest = true, Currency = true } -- lassen sich nicht ziehen

    local names = {}
    local running = 0         -- hochzählen bricht den laufenden Durchgang ab
    local busy = false
    local Status

    ------------------------------------------------------------------
    -- Gespeicherte Namen
    ------------------------------------------------------------------
    local function load()
        pcall(function()
            if type(readfile) ~= "function" or not isfile(FILE) then return end
            for _, name in ipairs(HttpService:JSONDecode(readfile(FILE))) do
                if type(name) == "string" and name ~= "" then names[#names + 1] = name end
            end
        end)
    end

    local function save()
        local ok = pcall(function()
            if type(makefolder) == "function" and not (isfolder and isfolder(FOLDER)) then makefolder(FOLDER) end
            writefile(FILE, HttpService:JSONEncode(names))
        end)
        if not ok then Library:Notify("Bring Item: Datei konnte nicht gespeichert werden", 5) end
        Options.BringSaved:SetValues(table.clone(names))
    end

    local function indexOf(name)
        for i, saved in ipairs(names) do
            if string.lower(saved) == string.lower(name) then return i end
        end
        return nil
    end

    local function remember(name)
        if name == "" or indexOf(name) then return false end
        names[#names + 1] = name
        table.sort(names, function(a, b) return string.lower(a) < string.lower(b) end)
        save()
        return true
    end

    local function typed()
        return (string.gsub(Options.BringName.Value or "", "^%s*(.-)%s*$", "%1"))
    end

    ------------------------------------------------------------------
    -- Holen
    ------------------------------------------------------------------
    -- Rückgabe: Liste der Items, Name wie im Spiel (nur bei genauem Treffer)
    local function find(text)
        local wanted = string.lower(text)
        local exact, partial, realName = {}, {}, nil
        for name, set in pairs(U.Index) do
            local lower = string.lower(name)
            local list = lower == wanted and exact or string.find(lower, wanted, 1, true) and partial or nil
            if list then
                for item in pairs(set) do
                    if item.Parent == U.Items and not FIXED[item:GetAttribute("Interaction")] then
                        list[#list + 1] = item
                        if list == exact then realName = name end
                    end
                end
            end
        end
        if #exact > 0 then return exact, realName end
        return partial, nil
    end

    local function bring()
        if busy then -- zweiter Druck bricht ab
            running += 1
            return
        end
        local text = typed()
        if text == "" then
            Library:Notify("Bring Item: erst einen Namen eingeben oder auswählen", 4)
            return
        end
        local items, realName = find(text)
        if #items == 0 then
            U.SetLabel(Status, text .. ": nichts geladen")
            return
        end
        remember(realName or text)

        busy = true
        running += 1
        local my, count = running, 0
        local ok, err = pcall(function()
            for i, item in ipairs(items) do
                local char = Player.Character
                local root = char and char:FindFirstChild("HumanoidRootPart")
                if my ~= running or Library.Unloaded or not root then break end
                local cf = item.Parent == U.Items and U.CFrameOf(item)
                if cf and (cf.Position - root.Position).Magnitude > HERE then
                    local side = ((i - 1) % 5 - 2) * 1.2 -- nebeneinander, nicht alle auf einen Punkt
                    U.TeleportItem(item, root.CFrame * CFrame.new(side, 1, -AHEAD))
                    count += 1
                    U.SetLabel(Status, string.format("%s: %d geholt", text, count))
                    task.wait(0.05)
                end
            end
        end)
        busy = false
        if not ok then U.Log("Bring", "Fehler:", err) end
        U.SetLabel(Status, string.format("%s: %d geholt, %d gefunden%s", text, count, #items,
            my ~= running and " (abgebrochen)" or ""))
    end

    ------------------------------------------------------------------
    -- UI
    ------------------------------------------------------------------
    load()

    local Box = (ctx.Tabs.Survival or ctx.Tabs.Main):AddLeftGroupbox("Bring Item")
    Box:AddInput("BringName", {
        Text = "Item-Name",
        Default = "",
        Placeholder = "z.B. Coal",
        Finished = false,
    })
    Box:AddDropdown("BringSaved", {
        Text = "Gespeicherte Namen",
        Values = table.clone(names),
        AllowNull = true,
        Tooltip = "Auswählen trägt den Namen oben ein",
        Callback = function(name)
            if type(name) == "string" and name ~= "" then Options.BringName:SetValue(name) end
        end,
    })
    Box:AddButton({ Text = "Zu mir holen (nochmal = Stopp)", Func = function() task.spawn(bring) end })
    Box:AddButton({ Text = "Namen speichern", Func = function()
        local name = typed()
        local text = name == "" and "erst einen Namen eingeben" or remember(name) and name .. " gespeichert"
            or name .. " ist schon gespeichert"
        Library:Notify("Bring Item: " .. text, 4)
    end })
    Box:AddButton({ Text = "Namen löschen", Func = function()
        local name = typed()
        local i = indexOf(name)
        if i then
            table.remove(names, i)
            save()
        end
        Library:Notify("Bring Item: " .. (i and name .. " gelöscht" or "Name ist nicht gespeichert"), 4)
    end })
    Status = Box:AddLabel("Bring Item: -", true)
end
