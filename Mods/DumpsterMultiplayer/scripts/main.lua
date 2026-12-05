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
local CREATE_LOBBY = "/Game/BP/Online/BP_OnlineManager.BP_OnlineManager_C:CreateLobby"
local WIN_LEVEL = "/Game/BP/BP_GameState.BP_GameState_C:RaccoonsWinThisLevel"
local ESCAPE_SAMPLE_MS = 2000
local HOST_TIMEOUT_MS = 30000
local activeHost
local lobbyHookRegistered = false
local winHookRegistered = false

local function valid(object)
    return object ~= nil and object:IsValid()
end

local function isMainMenu(object)
    return object:GetFullName():find(MAIN_MENU, 1, true) ~= nil
end

local function logNetworkTopology()
    local world = UEHelpers.GetWorld()
    if not valid(world) then
        log("NET mode=unknown driver=unknown route=unknown (no active world)")
        return
    end

    local kismet = UEHelpers.GetKismetSystemLibrary()
    local mode
    if kismet:IsStandalone(world) then
        mode = "NM_Standalone"
    elseif kismet:IsDedicatedServer(world) then
        mode = "NM_DedicatedServer"
    elseif kismet:IsServer(world) then
        mode = "NM_ListenServer"
    else
        mode = "NM_Client"
    end

    local driver = world.NetDriver
    if not valid(driver) then
        log("NET mode=%s driver=none route=unknown world=%s", mode, world:GetFullName())
        return
    end

    local eosP2P = driver.bIsUsingP2PSockets
    local socketSetting = type(eosP2P) == "boolean" and (" eos_p2p_sockets=" .. tostring(eosP2P)) or ""
    log("NET mode=%s driver=%s%s route=unknown world=%s",
        mode, driver:GetClass():GetFullName(), socketSetting, world:GetFullName())
end

RegisterKeyBind(Key.F7, function()
    ExecuteInGameThread(logNetworkTopology)
end)

local function clearHost(host)
    if activeHost ~= host then return end
    activeHost = nil
    if valid(host.instance) and host.instance.MaxPlayers == maxPlayers then
        host.instance.MaxPlayers = host.previousLimit
    end
end

local function logLobbyCapacity(_, capacity)
    local host = activeHost
    if not host or host.confirmed then return end

    local actual = capacity:get()
    if actual == maxPlayers then
        log("CreateLobby(MaxPlayers=%d)", actual)
    else
        log("CreateLobby(MaxPlayers=%s); requested %d", tostring(actual), maxPlayers)
    end
end

local function readEscape(sample)
    local escaped, total = sample.escaped, sample.total
    escaped.EscapedPlayers, total.TotalPlayers = nil, nil
    local query, state = sample.query, sample.state
    local ok, err = pcall(query, state, escaped, total, sample.extra)
    if ok and type(escaped.EscapedPlayers) == "number" and type(total.TotalPlayers) == "number" then
        return escaped.EscapedPlayers, total.TotalPlayers
    end
    if not sample.queryWarning then
        sample.queryWarning = true
        log("Cannot read escape progress: %s", ok and "missing player counts" or tostring(err))
    end
end

local function logSettlement(context)
    local sample = activeHost and activeHost.escape
    if not sample or sample.finished or context:get() ~= sample.state then return end

    sample.finished = true
    local escaped, total = readEscape(sample)
    local players = sample.state.PlayerArray
    log("SETTLEMENT event=win player_states=%s escaped=%s total=%s",
        players and tostring(#players) or "unknown", escaped or "unknown", total or "unknown")
end

local function startEscapeDiagnostics(host, state)
    host.escape = nil
    if not valid(state) then return end
    local query = state.QueryEscapeProgress
    if not query then return end

    if not winHookRegistered then
        local registered, err = pcall(RegisterHook, WIN_LEVEL, logSettlement)
        winHookRegistered = registered
        if not registered then
            log("Cannot observe win settlement: %s", tostring(err))
        end
    end

    local sample = { state = state, query = query, escaped = {}, total = {}, extra = {} }
    host.escape = sample
    local function poll()
        if activeHost ~= host or host.escape ~= sample or sample.finished or not valid(state) then return end
        local escaped, total = readEscape(sample)
        if escaped and (escaped ~= sample.lastEscaped or total ~= sample.lastTotal) then
            sample.lastEscaped, sample.lastTotal = escaped, total
            log("ESCAPE escaped=%d total=%d", escaped, total)
        end
        ExecuteInGameThreadWithDelay(ESCAPE_SAMPLE_MS, poll)
    end
    ExecuteInGameThreadWithDelay(ESCAPE_SAMPLE_MS, poll)
end

RegisterInitGameStatePostHook(function(context)
    local host = activeHost
    if not host then return end

    -- UE4SS passes the authoritative AGameModeBase, not the GameState.
    local mode = context:get()
    if isMainMenu(mode) then
        clearHost(host)
        return
    end

    if UEHelpers.GetKismetSystemLibrary():IsStandalone(mode) then
        clearHost(host)
        return
    end
    host.confirmed = true

    local session = mode.GameSession
    if valid(session) and session.MaxPlayers ~= maxPlayers then
        session.MaxPlayers = maxPlayers
        log("GameSession.MaxPlayers=%d", session.MaxPlayers)
    end
    startEscapeDiagnostics(host, mode.GameState)
end)

RegisterKeyBind(Key.F8, function()
    ExecuteInGameThread(function()
        if activeHost then return end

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

        if not lobbyHookRegistered then
            local registered, hookError = pcall(RegisterHook, CREATE_LOBBY, logLobbyCapacity)
            lobbyHookRegistered = registered
            if not registered then
                log("Cannot observe CreateLobby capacity: %s", tostring(hookError))
            end
        end

        local host = { instance = instance, previousLimit = previousLimit }
        activeHost = host
        local sent, requestError = pcall(function()
            ExecuteInGameThreadWithDelay(HOST_TIMEOUT_MS, function()
                if activeHost ~= host or host.confirmed then return end
                clearHost(host)
                log("Lobby request timed out after %d seconds; restored original limit.", HOST_TIMEOUT_MS // 1000)
            end)
            instance.MaxPlayers = maxPlayers
            menu:ServerSettingsCompleted_Event(maxPlayers, true)
        end)
        if not sent then
            clearHost(host)
            log("Lobby request failed: %s", tostring(requestError))
            return
        end

        log("Requested lobby: MaxPlayers=%d", maxPlayers)
    end)
end)

log("Ready: F8 hosts from the main menu, MaxPlayers=%d; F7 logs network topology", maxPlayers)
