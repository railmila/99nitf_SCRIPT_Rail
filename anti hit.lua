-- 99 Nights Hub | Anti Hit
-- Luau / Obsidian UI
--
-- Blockiert zwei RemoteEvents (clientseitig, FireServer wird verworfen):
--   ClientTriggerNPCAttack
--   NPCProjectileDamagePlayer
--
-- Gist-Dateiname: "anti hit"
-- Tab: Combat
--
-- Benötigt einen Executor mit hookmetamethod und/oder hookfunction.

return function(ctx)
    local Library = ctx.Library
    local Log = ctx.Util.Log or function() end

    local BLOCKED = {
        ClientTriggerNPCAttack = true,
        NPCProjectileDamagePlayer = true,
    }

    local enabled = false
    local installed = false
    local blockedCount = 0

    local function isBlocked(obj)
        return typeof(obj) == "Instance"
            and obj.ClassName == "RemoteEvent"
            and BLOCKED[obj.Name] == true
    end

    local function install()
        if installed then
            return true
        end

        local hooks = 0

        -- 1) __namecall: remote:FireServer(...)
        if hookmetamethod and getnamecallmethod and newcclosure then
            local ok = pcall(function()
                local oldNamecall
                oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
                    if enabled then
                        local method = getnamecallmethod()

                        if (method == "FireServer" or method == "fireServer")
                            and not (checkcaller and checkcaller())
                            and isBlocked(self)
                        then
                            blockedCount += 1
                            return nil
                        end
                    end

                    return oldNamecall(self, ...)
                end))
            end)

            if ok then
                hooks += 1
            end
        end

        -- 2) Direktaufruf: remote.FireServer(remote, ...)
        if hookfunction and newcclosure then
            local ok = pcall(function()
                local oldFire
                oldFire = hookfunction(
                    Instance.new("RemoteEvent").FireServer,
                    newcclosure(function(self, ...)
                        if enabled
                            and not (checkcaller and checkcaller())
                            and isBlocked(self)
                        then
                            blockedCount += 1
                            return nil
                        end

                        return oldFire(self, ...)
                    end)
                )
            end)

            if ok then
                hooks += 1
            end
        end

        installed = hooks > 0
        Log("Anti Hit: Hooks installiert =", hooks)

        return installed
    end

    local Box = ctx.Tabs.Main:AddRightGroupbox("Anti Hit")

    Box:AddToggle("AntiHit", {
        Text = "Anti Hit",
        Default = false,
        Tooltip = "Blockiert ClientTriggerNPCAttack und NPCProjectileDamagePlayer",
        Callback = function(value)
            if value then
                if not install() then
                    enabled = false

                    pcall(function()
                        Library:Notify("Anti Hit: Executor unterstützt kein Hooking", 5)
                    end)

                    return
                end

                enabled = true
                Log("Anti Hit: AN")
            else
                enabled = false
                Log("Anti Hit: AUS (blockiert:", blockedCount, ")")
            end
        end,
    })

    -- Hooks bleiben nach Unload als Passthrough bestehen, blockieren aber nichts mehr.
    pcall(function()
        Library:OnUnload(function()
            enabled = false
        end)
    end)
end
