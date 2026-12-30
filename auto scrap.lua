-- 99 Nights Hub | Modul: Auto Scrap (Luau, Obsidian UI)
-- Portiert aus AutoScrapItems des Original-Scripts. Braucht das Core-Modul.
-- Neu: echte Schleife (Intervall einstellbar, Standard 30 s), sofortiger Start beim Einschalten

return function(ctx)
    local Options, Toggles = ctx.Options, ctx.Toggles
    local U = ctx.Util

    local ScrapItems = {
        ["Broken Fan"] = true, ["Bolt"] = true, ["Sheet Metal"] = true, ["Tyre"] = true,
        ["Metal Chair"] = true, ["Old Car Engine"] = true, ["Broken Microwave"] = true,
        ["Old Radio"] = true, ["Cultist Prototype"] = true,
    }

    local function AutoScrapItems()
        local count = U.BringToScrapper(ScrapItems, 0.05)
        if count == nil then U.Log("Scrap", "Scrapper nicht gefunden") return end
        U.Log("Scrap", count, "Items zum Scrapper gebracht")
    end

    local start = U.Loop("AutoScrap", function() return Options.ScrapInterval.Value end, AutoScrapItems)

    local Box = (ctx.Tabs.Scrapper or ctx.Tabs.Main):AddLeftGroupbox("Auto Scrap")
    Box:AddToggle("AutoScrap", {
        Text = "Auto-Scrap",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("ScrapInterval", { Text = "Intervall", Default = 30, Min = 5, Max = 120, Rounding = 0, Suffix = "s" })
    Box:AddButton({ Text = "Einmal ausführen", Func = function() task.spawn(function() pcall(AutoScrapItems) end) end })
end
