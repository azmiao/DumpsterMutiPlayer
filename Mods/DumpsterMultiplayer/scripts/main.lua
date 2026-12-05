local function log(message, ...)
    print(string.format("[DumpsterMultiplayer] " .. message .. "\n", ...))
end

local scriptDir = assert(debug.getinfo(1, "S").source:match("^@(.*[/\\])"))
local config, err = loadfile(scriptDir .. "config.lua", "t", {})
if not config then
    log("Disabled: cannot load config.lua: %s", err)
    return
end

local ok, settings = pcall(config)
if not ok then
    log("Disabled: config.lua failed: %s", tostring(settings))
    return
end

local maxPlayers = type(settings) == "table" and settings.MaxPlayers
if type(maxPlayers) ~= "number" or maxPlayers % 1 ~= 0 or maxPlayers < 4 or maxPlayers > 250 then
    log("Disabled: config.lua MaxPlayers must be an integer from 4 to 250.")
    return
end

local UEHelpers = require("UEHelpers")
local MAIN_MENU = "/Game/Maps/MainMenu."
local activeHost
local nextRequestAt = 0

local function valid(object)
    return object ~= nil and object:IsValid()
end

local function isMainMenu(object)
    return object:GetFullName():find(MAIN_MENU, 1, true) ~= nil
end

local function clearHost()
    local host = activeHost
    activeHost = nil
    if valid(host.instance) and host.instance.MaxPlayers == maxPlayers then
        host.instance.MaxPlayers = host.previousLimit
    end
end

RegisterInitGameStatePostHook(function(context)
    if not activeHost then return end

    -- UE4SS passes the authoritative AGameModeBase, not the GameState.
    local mode = context:get()
    if isMainMenu(mode) then
        clearHost()
        return
    end

    local session = mode.GameSession
    if valid(session) and session.MaxPlayers ~= maxPlayers then
        session.MaxPlayers = maxPlayers
        log("GameSession.MaxPlayers=%d", session.MaxPlayers)
    end
end)

RegisterKeyBind(Key.F8, function()
    ExecuteInGameThread(function()
        local now = os.time()
        if now < nextRequestAt then return end

        local world = UEHelpers.GetWorld()
        if not valid(world) or not isMainMenu(world) then
            log("F8 only creates a lobby from the main menu.")
            return
        end

        local menu = FindFirstOf("MainMenu_V2_C")
        local instance = UEHelpers.GetGameInstance()
        local previousLimit = valid(instance) and instance.MaxPlayers
        if not valid(menu) or not menu:IsInViewport() or type(previousLimit) ~= "number" then
            log("Cannot host: expected main-menu or GameInstance API is unavailable.")
            return
        end

        -- Keep the previous value if an earlier asynchronous request failed and left us here.
        if not activeHost then
            activeHost = { instance = instance, previousLimit = previousLimit }
        end
        local sent, requestError = pcall(function()
            instance.MaxPlayers = maxPlayers
            menu:ServerSettingsCompleted_Event(maxPlayers, true)
        end)
        if not sent then
            clearHost()
            log("Lobby request failed: %s", tostring(requestError))
            return
        end

        nextRequestAt = now + 5
        log("Requested lobby: MaxPlayers=%d", maxPlayers)
    end)
end)

log("Ready: F8 hosts from the main menu, MaxPlayers=%d", maxPlayers)
