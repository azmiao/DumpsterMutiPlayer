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
    local game = { now = 100, requests = {}, log = {} }
    game.world = object(mainMenu)
    game.instance = { IsValid = function() return true end, MaxPlayers = 4 }
    game.menu = {
        IsValid = function() return true end,
        IsInViewport = function() return not game.hidden end,
        ServerSettingsCompleted_Event = function(_, players, enableOnline)
            if game.failRequest then error("host event rejected") end
            assert(game.instance.MaxPlayers == players and enableOnline == true)
            table.insert(game.requests, players)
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
            }
        end,
        os = { time = function() return game.now end },
        Key = { F8 = 119 },
        RegisterKeyBind = function(key, fn)
            assert(key == 119)
            game.host = fn
        end,
        FindFirstOf = function(class)
            assert(class == "MainMenu_V2_C")
            return game.menu
        end,
        ExecuteInGameThread = function(fn) fn() end,
        RegisterInitGameStatePostHook = function(fn) game.init = fn end,
        print = function(message) table.insert(game.log, message) end,
    }, { __index = _G })
    assert(loadfile(main, "t", env))()
    return game
end

local function initializeMap(game, path)
    local mode = object(path .. ":PersistentLevel.GameMode")
    mode.GameSession = { IsValid = function() return true end, MaxPlayers = 4 }
    game.init({ get = function() return mode end })
    return mode.GameSession.MaxPlayers
end

for _, requested in ipairs({ 4, 5, 12, 250 }) do
    local game = boot("return { MaxPlayers = " .. requested .. " }")
    game.host()
    assert(game.requests[1] == requested, "F8 must pass the configured capacity")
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
game.failRequest = false
game.host()
game.host()
assert(#game.requests == 1 and game.requests[1] == 16, "default is 16 and repeated key presses must not duplicate the request")
assert(initializeMap(game, mission) == 16, "host session must enforce the default capacity")
assert(initializeMap(game, mainMenu) == 4 and game.instance.MaxPlayers == 4, "returning to the main menu must restore original limits")
assert(initializeMap(game, mission) == 4, "the next ordinary game must not inherit the larger capacity")
game.now = game.now + 5
game.host()
assert(#game.requests == 2 and initializeMap(game, mission) == 16, "hosting must work again after returning to the menu")

print("Lobby configuration, hosting, map travel and reset: PASS")
