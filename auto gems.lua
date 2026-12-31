-- 99 Nights Hub | Modul: Auto Bring Gems (Luau, Obsidian UI)
-- Portiert aus AutoJungleTempleScrapGems des Original-Scripts
-- (Cultist Gem und Gem of the Forest Fragment -> Scrapper). Braucht das Core-Modul.
-- Neu: echte Schleife (Intervall einstellbar, Standard 30 s), sofortiger Start beim Einschalten

return function(ctx)
    local Options = ctx.Options
    local U = ctx.Util

    local function BringGems()
        local count = U.BringGems()
        if count == nil then U.Log("Gems", "Scrapper nicht gefunden") return end
        U.Log("Gems", count, "Gems zum Scrapper gebracht")
    end

    local start = U.Loop("AutoGems", function() return Options.GemsInterval.Value end, BringGems)

    local Box = (ctx.Tabs.Scrapper or ctx.Tabs.Main):AddLeftGroupbox("Auto Bring Gems")
    Box:AddToggle("AutoGems", {
        Text = "Auto Bring Gems",
        Default = false,
        Tooltip = "Bringt geladene Cultist Gems und Gems of the Forest (auch Fragmente) zum Scrapper",
        Callback = function(v) if v then start() end end,
    })
    Box:AddSlider("GemsInterval", { Text = "Intervall", Default = 30, Min = 5, Max = 120, Rounding = 0, Suffix = "s" })
    Box:AddButton({ Text = "Einmal ausführen", Func = function() task.spawn(function() pcall(BringGems) end) end })
end
