-- 99 Nights Hub | Modul: Auto Scrap v2 (Luau, Obsidian UI)
-- Braucht das Core-Modul.
-- Bringt jedes Item zum Scrapper, das das Spiel selbst als verschrottbar markiert (Attribut Scrappable = Menge Scrap).
-- Damit sind auch Items dabei, die in der alten Namensliste fehlten (z.B. Washing Machine).
-- Es zählen nur Items, die gerade geladen sind. Der Spieler bewegt sich nicht.

return function(ctx)
    local Library, Options = ctx.Library, ctx.Options
    local U = ctx.Util
    if not (U and U.Loop and U.TeleportItemToScrapper and U.GetScrapperCFrame and U.CanBring) then
        Library:Notify("Auto Scrap: Core-Modul fehlt oder ist zu alt", 5)
        return
    end

    local RESEND_AFTER = 10 -- s, bis ein liegen gebliebenes Item noch einmal geschickt wird
    local sentAt = setmetatable({}, { __mode = "k" })
    local Status

    local function run()
        local scrapper = U.GetScrapperCFrame()
        if not (scrapper and U.Items) then
            U.SetLabel(Status, "Scrapper nicht geladen")
            return
        end
        local count, scrap = 0, 0
        for _, item in ipairs(U.Items:GetChildren()) do
            local value = tonumber(item:GetAttribute("Scrappable")) or 0
            local last = sentAt[item]
            if value > 0 and item.Parent == U.Items and not (last and os.clock() - last < RESEND_AFTER)
                and U.CanBring(item) then
                sentAt[item] = os.clock()
                U.TeleportItemToScrapper(item, scrapper)
                count += 1
                scrap += value
                task.wait(0.05)
            end
        end
        U.Log("Scrap", count, "Items zum Scrapper gebracht")
        U.SetLabel(Status, string.format("letzter Durchgang: %d Items (%d Scrap)", count, scrap))
    end

    local start = U.Loop("AutoScrap", function() return Options.ScrapInterval.Value end, run)

    local Box = (ctx.Tabs.Scrapper or ctx.Tabs.Main):AddLeftGroupbox("Auto Scrap")
    Box:AddToggle("AutoScrap", {
        Text = "Auto Scrap",
        Default = false,
        Tooltip = "Bringt alle geladenen Schrott-Items zum Scrapper",
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("ScrapInterval", { Text = "Intervall", Default = 30, Min = 5, Max = 120, Rounding = 0, Suffix = "s" })
    Box:AddButton({ Text = "Einmal ausführen", Func = function() task.spawn(function() pcall(run) end) end })
    Status = Box:AddLabel("letzter Durchgang: -", true)
end
