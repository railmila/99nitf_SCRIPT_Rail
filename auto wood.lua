-- 99 Nights Hub | Modul: Auto Wood (Luau, Obsidian UI)
-- Portiert aus AutoWoodItems des Original-Scripts (Log und Chair -> Scrapper). Braucht das Core-Modul.
-- Neu: echte Schleife (Intervall einstellbar, Standard 30 s), sofortiger Start beim Einschalten

return function(ctx)
    local Options = ctx.Options
    local U = ctx.Util

    local WoodItems = { ["Log"] = true, ["Chair"] = true }

    local function AutoWoodItems()
        local count = U.BringToScrapper(WoodItems, 0.05)
        if count == nil then U.Log("Wood", "Scrapper nicht gefunden") return end
        U.Log("Wood", count, "Items zum Scrapper gebracht")
    end

    local start = U.Loop("AutoWood", function() return Options.WoodInterval.Value end, AutoWoodItems)

    local Box = (ctx.Tabs.Scrapper or ctx.Tabs.Main):AddRightGroupbox("Auto Wood")
    Box:AddToggle("AutoWood", {
        Text = "Auto-Wood",
        Default = false,
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("WoodInterval", { Text = "Intervall", Default = 30, Min = 5, Max = 120, Rounding = 0, Suffix = "s" })
    Box:AddButton({ Text = "Einmal ausführen", Func = function() task.spawn(function() pcall(AutoWoodItems) end) end })
end
