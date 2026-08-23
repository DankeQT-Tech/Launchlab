-- Author: DankeQT

local M = {}

local activeVehId = -1
local syncTimer = 0
local forceResync = true
local runtimeHeartbeatTimer = math.huge
local runtimeReloadGraceTimer = 0

local RUNTIME_HEARTBEAT_TIMEOUT = 0.5
local RUNTIME_RESYNC_INTERVAL = 0.35
local RUNTIME_RELOAD_GRACE = 0.75
local needsHardResync = false
local _configDirty = true

local cfg = {
  enabled = true,
  transmissionType = "th400",
  shift12RPM = 7600,
  shift23RPM = 7450,
  shift34RPM = 7300,
  shift45RPM = 7200,
  shift56RPM = 7100,
  minThrottlePct = 88,
  minShiftIntervalMs = 180
}

local state = {
  attachedVehId = nil,
  enabled = true,
  transmissionType = "th400",
  detectedTransmissionLabel = "Detecting...",
  gearIndex = 0,
  rpm = 0,
  throttlePct = 0,
  transbrakeActive = false,
  shiftCooldownMs = 0,
  connected = false,
  reason = "init"
}

local function clamp(value, minValue, maxValue)
  if value < minValue then return minValue end
  if value > maxValue then return maxValue end
  return value
end

local function boolOr(value, fallback)
  if type(value) == "boolean" then return value end
  return fallback
end

local function numOr(value, fallback)
  value = tonumber(value)
  if value == nil then return fallback end
  return value
end

local function toLua(v)
  local t = type(v)
  if t == "number" then
    if v ~= v then return "0" end
    return tostring(v)
  end
  if t == "boolean" then return v and "true" or "false" end
  if t == "string" then return string.format("%q", v) end
  if t == "table" then
    local parts = { "{" }
    local first = true
    for k, val in pairs(v) do
      if not first then parts[#parts + 1] = "," end
      first = false

      local key
      if type(k) == "string" and k:match("^[%a_][%w_]*$") then
        key = k
      else
        key = "[" .. toLua(k) .. "]"
      end
      parts[#parts + 1] = key .. "=" .. toLua(val)
    end
    parts[#parts + 1] = "}"
    return table.concat(parts)
  end
  return "nil"
end

local function buildTransmissionLabel()
  if type(state.detectedTransmissionLabel) == "string" and state.detectedTransmissionLabel ~= "" and state.detectedTransmissionLabel ~= "Detecting..." then
    return state.detectedTransmissionLabel
  end
  if state.detectedTransmissionKind == "manual" then return "Manual" end
  if state.detectedTransmissionKind == "sequential" then return "Sequential" end
  if type(state.resolvedGearboxName) == "string" and state.resolvedGearboxName ~= "" and state.resolvedGearboxName ~= "none" then
    return state.resolvedGearboxName
  end
  return "Detecting..."
end

local function pushUiState(reason)
  state.reason = reason or state.reason or "update"
  state.detectedTransmissionLabel = buildTransmissionLabel()
  if _configDirty or state.config == nil then
    state.config = {
      enabled = cfg.enabled,
      transmissionType = cfg.transmissionType,
      shift12RPM = cfg.shift12RPM,
      shift23RPM = cfg.shift23RPM,
      shift34RPM = cfg.shift34RPM,
      shift45RPM = cfg.shift45RPM,
      shift56RPM = cfg.shift56RPM,
      minThrottlePct = cfg.minThrottlePct,
      minShiftIntervalMs = cfg.minShiftIntervalMs
    }
    _configDirty = false
  end
  if guihooks and type(guihooks.trigger) == "function" then
    guihooks.trigger("DragAutoShifterState", state)
  end
end

local function sanitizeConfig(partial)
  if type(partial) ~= "table" then return end
  if partial.enabled ~= nil then cfg.enabled = boolOr(partial.enabled, cfg.enabled) end
  if partial.transmissionType ~= nil then
    local mode = tostring(partial.transmissionType):lower()
    if mode == "powerglide" or mode == "th400" then cfg.transmissionType = mode end
  end
  if partial.shift12RPM ~= nil then cfg.shift12RPM = clamp(numOr(partial.shift12RPM, cfg.shift12RPM), 3000, 12000) end
  if partial.shift23RPM ~= nil then cfg.shift23RPM = clamp(numOr(partial.shift23RPM, cfg.shift23RPM), 3000, 12000) end
  if partial.shift34RPM ~= nil then cfg.shift34RPM = clamp(numOr(partial.shift34RPM, cfg.shift34RPM), 3000, 12000) end
  if partial.shift45RPM ~= nil then cfg.shift45RPM = clamp(numOr(partial.shift45RPM, cfg.shift45RPM), 3000, 12000) end
  if partial.shift56RPM ~= nil then cfg.shift56RPM = clamp(numOr(partial.shift56RPM, cfg.shift56RPM), 3000, 12000) end
  if partial.minThrottlePct ~= nil then cfg.minThrottlePct = clamp(numOr(partial.minThrottlePct, cfg.minThrottlePct), 0, 100) end
  if partial.minShiftIntervalMs ~= nil then cfg.minShiftIntervalMs = clamp(numOr(partial.minShiftIntervalMs, cfg.minShiftIntervalMs), 0, 2000) end
  _configDirty = true
end

local function getPlayerVehicle()
  if not (be and be.getPlayerVehicle) then return nil end
  return be:getPlayerVehicle(0)
end

local function syncRuntime(force)
  local veh = getPlayerVehicle()
  if not veh then
    runtimeHeartbeatTimer = math.huge
    runtimeReloadGraceTimer = 0
    if state.connected or state.attachedVehId ~= nil then
      state.connected = false
      state.attachedVehId = nil
      pushUiState("no_vehicle")
    end
    return
  end

  local vehId = veh:getID()
  local changedVeh = vehId ~= activeVehId
  if not force and not changedVeh and not forceResync then return end

  activeVehId = vehId
  state.attachedVehId = vehId
  state.connected = runtimeHeartbeatTimer < RUNTIME_HEARTBEAT_TIMEOUT and runtimeReloadGraceTimer <= 0

  local cfgStr = toLua(cfg)
  local command
  if needsHardResync then
    -- Only fall back to a hard reload when the vehicle runtime genuinely stopped responding.
    needsHardResync = false
    runtimeHeartbeatTimer = 0
    runtimeReloadGraceTimer = RUNTIME_RELOAD_GRACE
    command = string.format([[pcall(function() if extensions.launchlabShifterVeh then extensions.unload("launchlabShifterVeh") end extensions.load("launchlabShifterVeh") end) if extensions and extensions.launchlabShifterVeh and extensions.launchlabShifterVeh.setConfig then extensions.launchlabShifterVeh.setConfig(%s) end]], cfgStr)
  else
    command = string.format([[if extensions and extensions.load then if not extensions.launchlabShifterVeh then pcall(function() extensions.load("launchlabShifterVeh") end) end end if extensions and extensions.launchlabShifterVeh and extensions.launchlabShifterVeh.setConfig then extensions.launchlabShifterVeh.setConfig(%s) end]], cfgStr)
  end
  veh:queueLuaCommand(command)
  forceResync = false
  pushUiState(changedVeh and "vehicle_changed" or "sync")
end

local function setConfig(partial)
  sanitizeConfig(partial)
  forceResync = true
  syncRuntime(true)
end

local function setEnabled(value)
  setConfig({ enabled = value and true or false })
end

local function refresh()
  forceResync = true
  pushUiState("refresh")
  syncRuntime(true)
end

function M.onDragAutoShifterState(data)
  if type(data) ~= "table" then return end
  runtimeHeartbeatTimer = 0
  runtimeReloadGraceTimer = 0
  needsHardResync = false
  for k, v in pairs(data) do
    state[k] = v
  end
  if data.transmissionType == "powerglide" or data.transmissionType == "th400" then
    cfg.transmissionType = data.transmissionType
  end
  state.connected = true
  if state.attachedVehId == nil then state.attachedVehId = activeVehId end
  -- Runtime just (re)loaded — re-push config so it has current settings after part swap
  if data.reason == "loaded" then
    forceResync = true
  end
  pushUiState(data.reason or "vehicle_state")
end

function M.onUpdate(dt)
  local dtSafe = tonumber(dt) or 0
  syncTimer = syncTimer + dtSafe
  runtimeHeartbeatTimer = runtimeHeartbeatTimer + dtSafe
  if runtimeReloadGraceTimer > 0 then
    runtimeReloadGraceTimer = math.max(0, runtimeReloadGraceTimer - dtSafe)
  end

  if runtimeReloadGraceTimer <= 0 and runtimeHeartbeatTimer >= RUNTIME_HEARTBEAT_TIMEOUT then
    state.connected = false
    forceResync = true
    needsHardResync = true
  end

  if forceResync or syncTimer >= RUNTIME_RESYNC_INTERVAL then
    syncTimer = 0
    syncRuntime(false)
  end
end

function M.onExtensionLoaded()
  pushUiState("manager_loaded")
  syncRuntime(true)
end

function M.onVehicleActiveChanged(vehId)
  forceResync = true
  runtimeHeartbeatTimer = 0
  runtimeReloadGraceTimer = RUNTIME_RELOAD_GRACE
  state.connected = false
  activeVehId = -1
  pushUiState("vehicle_changed")
  syncRuntime(true)
end

function M.onVehicleSpawned(vehId)
  local playerVeh = getPlayerVehicle()
  if not playerVeh then return end
  if playerVeh:getID() == vehId then
    forceResync = true
    needsHardResync = false
    runtimeHeartbeatTimer = 0
    runtimeReloadGraceTimer = RUNTIME_RELOAD_GRACE
    activeVehId = -1
    -- Don't call syncRuntime immediately; let the VM settle first
  end
end

function M.onVehicleReset(vehId)
  local playerVeh = getPlayerVehicle()
  if not playerVeh then return end
  if playerVeh:getID() == vehId then
    forceResync = true
    needsHardResync = false
    runtimeHeartbeatTimer = 0
    runtimeReloadGraceTimer = RUNTIME_RELOAD_GRACE
    state.connected = false
    -- Don't call syncRuntime immediately; the VM is just being rebuilt
  end
end

M.setConfig = setConfig
M.setEnabled = setEnabled
M.refresh = refresh
M.onVehicleResetted = M.onVehicleReset  -- BeamNG uses both spellings

return M
