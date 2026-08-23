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

-- Turbo / boost curve state
local _hasTurbo             = false
local _turboName            = nil
local _origWastegateP       = nil   -- snapshot for restore on disable
local _boostEnabled         = false
local _boostPoints          = {}    -- sorted [{rpm,value}] Pa after parse
local _gearBoostLimits      = {}    -- per-gear multiplier [gear1, gear2, ...] (0-1)

-- Timing / ignition curve state
local _timingEnabled        = false
local _timingPoints         = {}    -- sorted [{rpm,value}] coef after parse
local _boostRetardPoints    = {}    -- sorted [{rpm=psi,value=coef}] retard per boost PSI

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

local _TURBO_NAMES = { "turbo1", "turbo", "turbo_1", "turbo2", "supercharger", "supercharger1" }
local function _findTurboDevice()
  if not powertrain then return nil, nil end
  for _, name in ipairs(_TURBO_NAMES) do
    local d = powertrain.getDevice and powertrain.getDevice(name)
    if d ~= nil and d.wastegateP ~= nil then
      return d, name
    end
  end
  return nil, nil
end

-- Linear interpolation over a sorted array of {rpm, value} pairs
local function _interpCurve(points, rpm)
  local n = #points
  if n == 0 then return nil end
  if rpm <= points[1].rpm then return points[1].value end
  if rpm >= points[n].rpm then return points[n].value end
  for i = 1, n - 1 do
    local a, b = points[i], points[i + 1]
    if rpm >= a.rpm and rpm <= b.rpm then
      local t = (rpm - a.rpm) / (b.rpm - a.rpm)
      return a.value + t * (b.value - a.value)
    end
  end
  return points[n].value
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
  if dev and dev.idleAV then
    idleRPM = math.floor(dev.idleAV / RPM_TO_AV + 0.5)
  end
  local stockBoostPsi = _origWastegateP and ((_origWastegateP - 100000) / 6894.76) or 0
  obj:queueGameEngineLua(string.format(
    'if extensions and extensions.hook then extensions.hook("onLaunchlabEcuState",' ..
    '{hasEngine=%s,origMaxRPM=%d,origMaxTorqueNm=%.1f,idleRPM=%d,' ..
    'currentRevLimiterRPM=%d,hasTurbo=%s,stockBoostPsi=%.2f,reason=%q}) end',
    _hasEngine and "true" or "false",
    _origRevLimiterRPM or 0,
    maxTorqueNm,
    idleRPM,
    _currentRevLimiterRPM or (_origRevLimiterRPM or 0),
    _hasTurbo and "true" or "false",
    stockBoostPsi,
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

  -- Detect turbo device and snapshot stock wastegate pressure
  local td, tname = _findTurboDevice()
  _hasTurbo  = (td ~= nil)
  _turboName = tname
  if _hasTurbo and td then
    _origWastegateP = td.wastegateP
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

-- ─── Boost curve apply ───────────────────────────────────────────────────────
-- jsonStr: { enabled, points:[[rpm,psi],...], gearLimits:[g1pct,g2pct,...] }
local function applyBoostCurve(jsonStr)
  if type(jsonStr) ~= "string" then return end
  local ok, cfg = pcall(jsonDecode, jsonStr)
  if not ok or type(cfg) ~= "table" then return end
  _boostEnabled = cfg.enabled == true
  _boostPoints  = {}
  if type(cfg.points) == "table" then
    for _, pt in ipairs(cfg.points) do
      if type(pt) == "table" and pt[1] and pt[2] then
        local pa = 100000 + (tonumber(pt[2]) or 0) * 6894.76
        table.insert(_boostPoints, { rpm = tonumber(pt[1]) or 0, value = pa })
      end
    end
    table.sort(_boostPoints, function(a, b) return a.rpm < b.rpm end)
  end
  -- Parse per-gear boost limits (percentages 0-100 → 0.0-1.0)
  _gearBoostLimits = {}
  if type(cfg.gearLimits) == "table" then
    for i, v in ipairs(cfg.gearLimits) do
      _gearBoostLimits[i] = math.max(0, math.min(1, (tonumber(v) or 100) / 100))
    end
  end
  if not _boostEnabled and _hasTurbo and _origWastegateP then
    local td = _turboName and powertrain and powertrain.getDevice and powertrain.getDevice(_turboName)
    if td then td.wastegateP = _origWastegateP end
  end
end

-- ─── Ignition / timing curve apply ───────────────────────────────────────────
-- jsonStr: { enabled, points:[[rpm,coef],...], boostRetard:[[psi,retardCoef],...] }
-- coef: 1.0=stock, >1=advance; retardCoef is subtracted from base coef per boost PSI
local function applyIgnitionCurve(jsonStr)
  if type(jsonStr) ~= "string" then return end
  local ok, cfg = pcall(jsonDecode, jsonStr)
  if not ok or type(cfg) ~= "table" then return end
  _timingEnabled = cfg.enabled == true
  _timingPoints  = {}
  if type(cfg.points) == "table" then
    for _, pt in ipairs(cfg.points) do
      if type(pt) == "table" and pt[1] and pt[2] then
        table.insert(_timingPoints, { rpm = tonumber(pt[1]) or 0, value = tonumber(pt[2]) or 1.0 })
      end
    end
    table.sort(_timingPoints, function(a, b) return a.rpm < b.rpm end)
  end
  -- Parse boost-based timing retard table: [[psi, retardCoef],...]
  -- retardCoef is the coef amount to SUBTRACT from base ignition coef
  _boostRetardPoints = {}
  if type(cfg.boostRetard) == "table" then
    for _, pt in ipairs(cfg.boostRetard) do
      if type(pt) == "table" and pt[1] ~= nil and pt[2] ~= nil then
        table.insert(_boostRetardPoints, { rpm = tonumber(pt[1]) or 0, value = tonumber(pt[2]) or 0 })
      end
    end
    table.sort(_boostRetardPoints, function(a, b) return a.rpm < b.rpm end)
  end
  if not _timingEnabled and _hasEngine then
    local dev = _engineName and powertrain and powertrain.getDevice and powertrain.getDevice(_engineName)
    if dev then dev.ignitionCoef = 1.0 end
  end
end

-- ─── Per-frame curve application ─────────────────────────────────────────────
local function updateGFX(dt)
  if not _hasEngine then return end
  local rpm   = (electrics and electrics.values and electrics.values.rpm) or 0

  -- Read current boost PSI from turbo pressure ratio (1.0 = no boost)
  local boostPsi = 0
  if _hasTurbo and _turboName then
    local td = powertrain and powertrain.getDevice and powertrain.getDevice(_turboName)
    if td and td.pressureRatio then
      -- pressureRatio = outlet/inlet; >1.0 means positive boost
      boostPsi = math.max(0, (td.pressureRatio - 1.0) * 14.696)
    end
  end

  -- ── Boost curve with per-gear limit (FuelTech style) ────────────────────
  if _boostEnabled and _hasTurbo and _turboName then
    local td = powertrain and powertrain.getDevice and powertrain.getDevice(_turboName)
    if td and #_boostPoints > 0 then
      local targetPa  = _interpCurve(_boostPoints, rpm)
      -- Apply gear-based boost limit
      local gear      = math.max(1, math.floor(tonumber(
                          electrics and electrics.values and electrics.values.gear) or 1))
      local gearLimit = _gearBoostLimits[gear] or (_gearBoostLimits[#_gearBoostLimits]) or 1.0
      if gearLimit < 1.0 then
        -- Convert Pa→PSI, apply limit factor, convert back
        local targetPsi   = (targetPa - 100000) / 6894.76
        targetPa = 100000 + targetPsi * gearLimit * 6894.76
      end
      td.wastegateP = targetPa
    end
  end

  -- ── Ignition curve + boost-based retard (FuelTech style) ────────────────
  if _timingEnabled and _hasEngine and _engineName then
    if #_timingPoints > 0 then
      local dev = powertrain and powertrain.getDevice and powertrain.getDevice(_engineName)
      if dev then
        local baseCoef   = _interpCurve(_timingPoints, rpm)
        -- Boost retard table: subtract retard coef based on current boost PSI
        local retardCoef = 0
        if #_boostRetardPoints > 0 then
          retardCoef = _interpCurve(_boostRetardPoints, boostPsi)
        end
        dev.ignitionCoef = math.max(0.5, math.min(1.5, baseCoef - retardCoef))
      end
    end
  end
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
    -- Restore stock ignition
    if dev then dev.ignitionCoef = 1.0 end
  end
  -- Restore stock boost
  if _hasTurbo and _origWastegateP then
    local td = _turboName and powertrain and powertrain.getDevice and powertrain.getDevice(_turboName)
    if td then td.wastegateP = _origWastegateP end
  end
  _boostEnabled  = false
  _timingEnabled = false
  _notifyState("reset")
end

-- ─── Exports ──────────────────────────────────────────────────────────────────
M.onExtensionLoaded  = onExtensionLoaded
M.applyTimingTable   = applyTimingTable
M.applyBoostCurve    = applyBoostCurve
M.applyIgnitionCurve = applyIgnitionCurve
M.updateGFX          = updateGFX
M.resetTiming        = resetTiming
M.notifyState        = _notifyState  -- called by GE when extension is already loaded

return M
