local main = "Mods/DumpsterMultiplayer/scripts/main.lua"
local mainMenu = "/Game/Maps/MainMenu.MainMenu"
local mission = "/Game/Maps/Mission.Mission"

local function object(path)
    return {
        IsValid = function() return true end,
        GetFullName = function() return path end,
    }
end

local function boot(configText)
    local game = { requests = {}, log = {}, timers = {} }
    game.escapeTimers = {}
    game.world = object(mainMenu)
    game.instance = { IsValid = function() return true end, MaxPlayers = 4 }
    game.menu = {
        IsValid = function() return true end,
        IsInViewport = function() return not game.hidden end,
        ServerSettingsCompleted_Event = function(_, players, enableOnline)
            if game.failRequest then error("host event rejected") end
            assert(game.instance.MaxPlayers == players and enableOnline == true)
            table.insert(game.requests, players)
            if game.createLobby then
                game.createLobby(nil, { get = function() return game.forwardedCapacity or players end })
            end
        end,
    }

    local env = setmetatable({
        loadfile = configText and function(_, chunkMode, configEnv)
            return load(configText, "@test-config.lua", chunkMode, configEnv)
        end or loadfile,
        require = function(name)
            assert(name == "UEHelpers")
            return {
                GetWorld = function() return game.world end,
                GetGameInstance = function() return game.instance end,
                GetKismetSystemLibrary = function()
                    return {
                        IsStandalone = function(_, world) return world.standalone or world.netMode == "NM_Standalone" end,
                        IsDedicatedServer = function(_, world) return world.netMode == "NM_DedicatedServer" end,
                        IsServer = function(_, world)
                            return world.netMode == "NM_ListenServer" or world.netMode == "NM_Standalone"
                        end,
                    }
                end,
            }
        end,
        RegisterHook = function(path, fn)
            if path == "/Game/BP/BP_GameState.BP_GameState_C:RaccoonsWinThisLevel" then
                game.win = fn
                return
            end
            assert(path == "/Game/BP/Online/BP_OnlineManager.BP_OnlineManager_C:CreateLobby")
            if game.missingCreateLobby then error("CreateLobby not loaded") end
            game.createLobby = fn
        end,
        Key = { F7 = 118, F8 = 119 },
        RegisterKeyBind = function(key, fn)
            if key == 118 then
                game.inspectNetwork = fn
            else
                assert(key == 119)
                game.host = fn
            end
        end,
        FindFirstOf = function(class)
            assert(class == "MainMenu_V2_C")
            return game.menu
        end,
        ExecuteInGameThread = function(fn) fn() end,
        ExecuteInGameThreadWithDelay = function(delay, fn)
            if delay == 2000 then
                table.insert(game.escapeTimers, fn)
            else
                assert(delay == 30000)
                table.insert(game.timers, fn)
            end
        end,
        RegisterInitGameStatePostHook = function(fn) game.init = fn end,
        print = function(message) table.insert(game.log, message) end,
    }, { __index = _G })
    assert(loadfile(main, "t", env))()
    return game
end

local function initializeMap(game, path, standalone, state)
    local mode = object(path .. ":PersistentLevel.GameMode")
    mode.standalone = standalone
    mode.GameSession = { IsValid = function() return true end, MaxPlayers = 4 }
    mode.GameState = state
    game.init({ get = function() return mode end })
    return mode.GameSession.MaxPlayers
end

local function logged(game, message)
    for _, line in ipairs(game.log) do
        if line:find(message, 1, true) then return true end
    end
    return false
end

for _, requested in ipairs({ 4, 5, 12, 250 }) do
    local game = boot("return { MaxPlayers = " .. requested .. " }")
    game.host()
    assert(game.requests[1] == requested, "F8 must pass the configured capacity")
    assert(logged(game, ("CreateLobby(MaxPlayers=%d)"):format(requested)), "log must report capacity received by CreateLobby")
    assert(initializeMap(game, mission) == requested, "host travel must keep the configured capacity")
end

for _, malformed in ipairs({ "return {", "error('invalid')", "return nil", "return {}", "return {MaxPlayers='8'}",
                               "return {MaxPlayers=3}", "return {MaxPlayers=8.5}", "return {MaxPlayers=251}" }) do
    local game = boot(malformed)
    assert(not game.host and not game.init, "invalid config must leave the game unmodified")
    assert(game.log[1]:find("Disabled", 1, true), "invalid config must be reported")
end

local game = boot()
assert(initializeMap(game, mission) == 4, "ordinary gameplay must not change capacity")
game.world = object(mission)
game.host()
assert(#game.requests == 0, "F8 outside the main menu must not create a lobby")
game.world = object(mainMenu)
game.hidden = true
game.host()
assert(#game.requests == 0, "a hidden menu must not create a lobby")
game.hidden = false
game.failRequest = true
game.host()
assert(game.instance.MaxPlayers == 4 and initializeMap(game, mission) == 4, "failed host requests must restore the original limits")
game.forwardedCapacity = 4
game.failRequest = false
game.host()
game.host()
assert(#game.requests == 1 and game.requests[1] == 16, "default is 16 and repeated key presses must not duplicate the request")
assert(logged(game, "CreateLobby(MaxPlayers=4); requested 16"), "log must show when the game forwards a different capacity")
assert(initializeMap(game, mission) == 16, "host session must enforce the default capacity")
game.timers[2]()
assert(game.instance.MaxPlayers == 16 and initializeMap(game, mission) == 16, "expiry must not reset a confirmed host")
assert(initializeMap(game, mainMenu) == 4 and game.instance.MaxPlayers == 4, "returning to the main menu must restore original limits")
assert(initializeMap(game, mission) == 4, "the next ordinary game must not inherit the larger capacity")
game.host()
assert(#game.requests == 2 and initializeMap(game, mission) == 16, "hosting must work again after returning to the menu")

local retry = boot()
retry.missingCreateLobby = true
retry.host()
assert(retry.requests[1] == 16 and logged(retry, "Cannot observe CreateLobby capacity"), "missing diagnostics must not block hosting")
retry.timers[1]()
assert(retry.instance.MaxPlayers == 4 and logged(retry, "Lobby request timed out"), "an asynchronous failure with no travel must restore the limit")
assert(initializeMap(retry, mission) == 4, "late travel must not reactivate an expired attempt")
retry.missingCreateLobby = false
retry.host()
assert(#retry.requests == 2 and logged(retry, "CreateLobby(MaxPlayers=16)"), "host and diagnostics must retry after expiry")
assert(initializeMap(retry, mission, true) == 4 and retry.instance.MaxPlayers == 4, "solo travel during a pending request must restore the limit")
retry.host()
retry.timers[2]()
assert(retry.instance.MaxPlayers == 16 and initializeMap(retry, mission) == 16, "an older timer must not reset a newer attempt")

local diagnostics = boot()
local state = object(mission)
state.PlayerArray = { true, true, true, true, true }
state.escaped = 0
state.QueryEscapeProgress = function(self, escaped, total)
    escaped.EscapedPlayers = self.escaped
    if not self.missingTotal then total.TotalPlayers = #self.PlayerArray end
end

initializeMap(diagnostics, mission, false, state)
assert(#diagnostics.escapeTimers == 0, "ordinary gameplay must not start diagnostics")
diagnostics.host()
initializeMap(diagnostics, mission, false, state)
diagnostics.escapeTimers[1]()
assert(logged(diagnostics, "ESCAPE escaped=0 total=5"), "zero escaped and the fifth player must be reported")
local logCount = #diagnostics.log
diagnostics.escapeTimers[2]()
assert(#diagnostics.log == logCount, "unchanged counts must not repeat")
state.escaped = 3
diagnostics.escapeTimers[3]()
assert(logged(diagnostics, "ESCAPE escaped=3 total=5"), "progress after an escape must be reported")
diagnostics.win({ get = function() return object(mission) end })
assert(not logged(diagnostics, "SETTLEMENT"), "another game state must not log this host's settlement")
state.escaped = 4
diagnostics.win({ get = function() return state end })
assert(logged(diagnostics, "SETTLEMENT event=win player_states=5 escaped=4 total=5"), "win logs must use fresh counts, not the last poll")
diagnostics.escapeTimers[4]()
assert(#diagnostics.escapeTimers == 4, "polling must stop after settlement")

initializeMap(diagnostics, mission, false, state)
diagnostics.escapeTimers[5]()
state.missingTotal = true
diagnostics.win({ get = function() return state end })
assert(logged(diagnostics, "SETTLEMENT event=win player_states=5 escaped=unknown total=unknown"), "missing output must not reuse stale counts")
initializeMap(diagnostics, mission, false, state)
initializeMap(diagnostics, mainMenu)
local timerCount = #diagnostics.escapeTimers
state.missingTotal = false
state.escaped = 5
diagnostics.escapeTimers[timerCount]()
assert(#diagnostics.escapeTimers == timerCount and not logged(diagnostics, "ESCAPE escaped=5"), "travel must invalidate old samples")

local network = boot()
network.world = nil
network.inspectNetwork()
assert(logged(network, "NET mode=unknown driver=unknown route=unknown"), "an unavailable world must not be classified")

network.world = object(mainMenu)
network.world.netMode = "NM_Standalone"
network.inspectNetwork()
assert(logged(network, "NET mode=NM_Standalone driver=none route=unknown"), "standalone mode must not be reported as a host")

network.world = object(mission)
network.world.netMode = "NM_ListenServer"
local steam = "/Script/SteamSockets.SteamSocketsNetDriver"
network.world.NetDriver = object(steam)
network.world.NetDriver.GetClass = function() return object(steam) end
network.inspectNetwork()
assert(logged(network, "NET mode=NM_ListenServer driver=" .. steam .. " route=unknown"), "log the host mode and its active driver without inferring the route")

network.world.netMode = "NM_Client"
local eos = "/Script/SocketSubsystemEOS.NetDriverEOSBase"
network.world.NetDriver.GetClass = function() return object(eos) end
network.world.NetDriver.bIsUsingP2PSockets = true
network.inspectNetwork()
assert(logged(network, "NET mode=NM_Client driver=" .. eos .. " eos_p2p_sockets=true route=unknown"), "an unmodded-host connection must be diagnosable without running F8")

network.world.netMode = "NM_DedicatedServer"
network.world.NetDriver.bIsUsingP2PSockets = false
network.inspectNetwork()
assert(logged(network, "NET mode=NM_DedicatedServer driver=" .. eos .. " eos_p2p_sockets=false route=unknown"), "dedicated mode and an explicit false socket setting must be preserved")

print("Lobby, escape, settlement and network topology regressions: PASS")
