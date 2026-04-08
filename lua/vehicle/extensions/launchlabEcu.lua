-- Author: DankeQT
-- Vehicle extension: ECU tuning — global torque scale + rev limiter override.
-- Part of the LaunchLab telemetry mod.

local M = {}

-- ─── State ────────────────────────────────────────────────────────────────────
local _hasEngine            = false
local _engineName           = nil
local _origRevLimiterRPM    = nil
local _origRevLimiterAV     = nil
local _currentRevLimiterRPM = nil

local RPM_TO_AV = math.pi / 30       -- multiply RPM → angular velocity (rad/s)

-- ─── Device lookup ────────────────────────────────────────────────────────────
local function _findEngineDevice()
  if not (powertrain and powertrain.getDevicesByCategory) then return nil, nil end
  local devices = powertrain.getDevicesByCategory("engine")
  if devices and #devices > 0 then
    return devices[1], devices[1].name
  end
  return nil, nil
end

-- ─── GE notification helper ───────────────────────────────────────────────────
local function _notifyState(reason)
  if not (obj and obj.queueGameEngineLua) then return end
  -- Derive max torque from the engine device for display
  local maxTorqueNm = 0
  local dev = _engineName and powertrain and powertrain.getDevice and powertrain.getDevice(_engineName)
  if dev then
    -- Read peak torque from the live curve (includes friction offset already)
    for k, t in pairs(dev.torqueCurve or {}) do
      if type(t) == "number" and t > maxTorqueNm then maxTorqueNm = t end
    end
  end
  -- Read current idle RPM from device
  local idleRPM = 0
  local dev = _engineName and powertrain and powertrain.getDevice and powertrain.getDevice(_engineName)
  if dev and dev.idleAV then
    idleRPM = math.floor(dev.idleAV / RPM_TO_AV + 0.5)
  end
  obj:queueGameEngineLua(string.format(
    'if extensions and extensions.hook then extensions.hook("onLaunchlabEcuState",' ..
    '{hasEngine=%s,origMaxRPM=%d,origMaxTorqueNm=%.1f,idleRPM=%d,' ..
    'currentRevLimiterRPM=%d,reason=%q}) end',
    _hasEngine and "true" or "false",
    _origRevLimiterRPM or 0,
    maxTorqueNm,
    idleRPM,
    _currentRevLimiterRPM or (_origRevLimiterRPM or 0),
    tostring(reason or "status")
  ))
end

-- ─── Extension lifecycle ──────────────────────────────────────────────────────
local function onExtensionLoaded()
  local dev, name = _findEngineDevice()
  _hasEngine  = (dev ~= nil)
  _engineName = name

  if _hasEngine and dev then
    -- Snapshot rev limiter so we can restore it
    _origRevLimiterRPM    = dev.revLimiterRPM or dev.maxRPM or 7500
    _origRevLimiterAV     = dev.revLimiterAV  or (_origRevLimiterRPM * RPM_TO_AV)
    _currentRevLimiterRPM = _origRevLimiterRPM
  end

  _notifyState("loaded")
end

-- ─── Config apply (called from GE via queueObjectLua) ─────────────────────────
-- jsonStr: { enabled, torqueScale (0.7–1.3), revLimiterRPM }
local function applyTimingTable(jsonStr)
  if type(jsonStr) ~= "string" then return end
  local ok, cfg = pcall(jsonDecode, jsonStr)
  if not ok or type(cfg) ~= "table" then return end
  if not _hasEngine then return end
  local dev = _engineName and powertrain and powertrain.getDevice and powertrain.getDevice(_engineName)
  if not dev then return end

  if not cfg.enabled then
    -- Restore factory rev limiter
    if _origRevLimiterRPM then
      dev.revLimiterRPM = _origRevLimiterRPM
      dev.revLimiterAV  = _origRevLimiterAV
    end
    _currentRevLimiterRPM = _origRevLimiterRPM
  else
    local rlRPM = tonumber(cfg.revLimiterRPM) or _origRevLimiterRPM

    -- Override rev limiter
    if rlRPM and rlRPM > 0 then
      dev.revLimiterRPM = rlRPM
      dev.revLimiterAV  = rlRPM * RPM_TO_AV
    end

    _currentRevLimiterRPM = rlRPM
  end

  _notifyState("applied")
end

-- ─── Reset to factory (called from GE resetEcuTiming) ────────────────────────
local function resetTiming()
  if _hasEngine then
    local dev = _engineName and powertrain and powertrain.getDevice and powertrain.getDevice(_engineName)
    if dev and _origRevLimiterRPM then
      dev.revLimiterRPM = _origRevLimiterRPM
      dev.revLimiterAV  = _origRevLimiterAV
    end
    _currentRevLimiterRPM = _origRevLimiterRPM
  end
  _notifyState("reset")
end

-- ─── Exports ──────────────────────────────────────────────────────────────────
M.onExtensionLoaded = onExtensionLoaded
M.applyTimingTable  = applyTimingTable
M.resetTiming       = resetTiming
M.notifyState       = _notifyState  -- called by GE when extension is already loaded

return M
