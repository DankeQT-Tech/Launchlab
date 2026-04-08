-- Author: DankeQT
-- Vehicle extension: torque converter live telemetry and parameter override.
-- Part of the LaunchLab telemetry mod.

local M = {}

-- ─── State ────────────────────────────────────────────────────────────────────
local _hasConverter      = false
local _deviceName        = nil     -- name used to look up device each tick
local _origParams        = nil     -- snapshot of factory parameters
local _overrideActive    = false
local _liveTimer         = 0
local _LIVE_INTERVAL     = 0.1     -- seconds between live-data pushes to GE (~10 Hz)

-- ─── Device lookup ────────────────────────────────────────────────────────────
local function _findConverterDevice()
  if not (powertrain and powertrain.getDevice) then return nil, nil end

  -- Strategy 1: well-known names (fast path, works on all BeamNG versions)
  local names = {
    "torqueConverter", "torqueConverter_1", "torque_converter",
    "TorqueConverter", "torqueConverter2", "torqueConverterS",
  }
  for _, n in ipairs(names) do
    local d = powertrain.getDevice(n)
    if d and d.deviceCategories and d.deviceCategories.viscouscoupling then
      return d, n
    end
  end

  -- Strategy 2: full device map (BeamNG 0.28+) — catches any custom-named converter
  if powertrain.getDevicesMap then
    local ok, devMap = pcall(powertrain.getDevicesMap)
    if ok and type(devMap) == "table" then
      for n, d in pairs(devMap) do
        if d and d.deviceCategories and d.deviceCategories.viscouscoupling then
          return d, n
        end
      end
    end
  end

  return nil, nil
end

-- ─── Snapshot factory params ──────────────────────────────────────────────────
local function _snapshotOrigParams(dev)
  _origParams = {
    stallTorqueRatio      = dev.stallTorqueRatio,
    couplingAVRatio       = dev.couplingAVRatio,
    converterStiffness    = dev.converterStiffness,
    converterDiameter     = dev.converterDiameter,
    lockupClutchTorque    = dev.lockupClutchTorque,
    lockupClutchDampRatio = dev.lockupClutchDampRatio,
    fluidDensity          = dev.fluidDensity or 844,
    kFactorCoef           = dev.kFactorCoef,
  }
end

-- ─── GE notification helpers ─────────────────────────────────────────────────
local function _notifyState(reason)
  if not (obj and obj.queueGameEngineLua) then return end
  obj:queueGameEngineLua(string.format(
    'if extensions and extensions.hook then extensions.hook("onLaunchlabConverterState", {hasConverter=%s, reason=%q}) end',
    _hasConverter and "true" or "false",
    tostring(reason or "status")
  ))
end

-- ─── Shared init / re-init ────────────────────────────────────────────────────
local function _reinit(reason)
  local dev, name = _findConverterDevice()
  _hasConverter = (dev ~= nil)
  _deviceName   = name
  if _hasConverter and dev and not _origParams then
    -- Only snapshot once per vehicle load so we preserve true factory values
    _snapshotOrigParams(dev)
  end
  _notifyState(reason or "init")
end

-- ─── Extension lifecycle ──────────────────────────────────────────────────────
local function onExtensionLoaded()
  _origParams = nil  -- clear so _reinit will snapshot fresh values
  _reinit("loaded")
end

-- Called by BeamNG when the vehicle is reset (F7 / respawn) without full reload.
-- The powertrain is re-built, so we must re-detect and re-snapshot.
local function onVehicleReset()
  _origParams = nil
  _overrideActive = false
  _reinit("reset")
end

-- ─── Config apply (called from GE via queueObjectLua) ─────────────────────────
-- cfg: Lua table with optional fields overrideEnabled, stallTorqueRatio,
--       couplingAVRatio, converterStiffness, converterDiameter,
--       lockupClutchTorque, lockupClutchDampRatio, fluidDensity
local function setConfig(jsonStr)
  if type(jsonStr) ~= "string" then return end
  local ok, cfg = pcall(jsonDecode, jsonStr)
  if not ok or type(cfg) ~= "table" then return end

  -- Lazy re-detection: powertrain may not have been ready at load time
  if not _hasConverter then
    local dev, name = _findConverterDevice()
    if dev then
      _hasConverter = true
      _deviceName   = name
      if not _origParams then _snapshotOrigParams(dev) end
      _notifyState("late_detect")
    else
      return  -- truly no converter on this vehicle
    end
  end

  local dev = _deviceName and powertrain and powertrain.getDevice and powertrain.getDevice(_deviceName)
  if not dev then
    -- Device name stale (e.g. after parts change) — try re-finding
    local d, n = _findConverterDevice()
    if not d then return end
    _deviceName = n
    dev = d
    if not _origParams then _snapshotOrigParams(dev) end
  end

  _overrideActive = (cfg.overrideEnabled ~= false)

  if not _overrideActive then
    -- Restore factory parameters
    if _origParams then
      dev.stallTorqueRatio     = _origParams.stallTorqueRatio
      dev.couplingAVRatio      = _origParams.couplingAVRatio
      dev.converterStiffness   = _origParams.converterStiffness
      dev.converterDiameter    = _origParams.converterDiameter
      dev.lockupClutchTorque   = _origParams.lockupClutchTorque
      dev.lockupClutchDampRatio = _origParams.lockupClutchDampRatio
      dev.fluidDensity         = _origParams.fluidDensity or 844
      dev.kFactorCoef          = _origParams.kFactorCoef
    end
    dev:calculateInertia()
    return
  end

  -- Apply override values
  if cfg.stallTorqueRatio     ~= nil then dev.stallTorqueRatio     = tonumber(cfg.stallTorqueRatio)     or dev.stallTorqueRatio     end
  if cfg.couplingAVRatio      ~= nil then dev.couplingAVRatio      = tonumber(cfg.couplingAVRatio)      or dev.couplingAVRatio      end
  if cfg.converterStiffness   ~= nil then dev.converterStiffness   = tonumber(cfg.converterStiffness)   or dev.converterStiffness   end
  if cfg.lockupClutchTorque   ~= nil then dev.lockupClutchTorque   = tonumber(cfg.lockupClutchTorque)   or dev.lockupClutchTorque   end
  if cfg.lockupClutchDampRatio ~= nil then dev.lockupClutchDampRatio = tonumber(cfg.lockupClutchDampRatio) or dev.lockupClutchDampRatio end

  -- Diameter and fluid density both feed kFactorCoef = density * D^5
  local needKFactor = false
  if cfg.converterDiameter ~= nil then
    dev.converterDiameter = tonumber(cfg.converterDiameter) or dev.converterDiameter
    needKFactor = true
  end
  if cfg.fluidDensity ~= nil then
    dev.fluidDensity = tonumber(cfg.fluidDensity) or dev.fluidDensity
    needKFactor = true
  end
  if needKFactor then
    local d = dev.converterDiameter
    dev.kFactorCoef = dev.fluidDensity * d * d * d * d * d
  end

  -- Recalculate inertia so lockupClutchSpring / lockupClutchDamp are consistent
  dev:calculateInertia()
end

-- ─── Physics-tick: send live telemetry to GE ──────────────────────────────────
local function updateGFX(dt)
  if not _hasConverter then return end
  _liveTimer = _liveTimer + dt
  if _liveTimer < _LIVE_INTERVAL then return end
  _liveTimer = 0

  local dev = _deviceName and powertrain and powertrain.getDevice and powertrain.getDevice(_deviceName)
  if not dev then
    -- Stale name — attempt re-detection once
    local d, n = _findConverterDevice()
    if not d then return end
    _deviceName = n
    dev = d
  end

  local inputAV  = dev.inputAV  or 0
  local outputAV = dev.outputAV1 or 0

  local inputRPM  = inputAV  * 9.549296585
  local outputRPM = outputAV * 9.549296585
  local speedRatio = 0
  if math.abs(inputAV) > 0.5 then
    speedRatio = outputAV / inputAV
    if speedRatio < 0   then speedRatio = 0   end
    if speedRatio > 1.5 then speedRatio = 1.5 end
  end
  local slipRPM = inputRPM - outputRPM

  -- Lockup ratio from electrics (0 = open, 1 = fully locked)
  local lockupRatio = 0
  if electrics and electrics.values and dev.lockupClutchRatioName then
    lockupRatio = electrics.values[dev.lockupClutchRatioName] or 0
  end

  -- Power efficiency = P_out / P_in
  local pIn  = math.abs(inputAV  * (dev.torqueDiff   or 0))
  local pOut = math.abs(outputAV * (dev.outputTorque1 or 0))
  local efficiency = 0
  if pIn > 0.5 then
    efficiency = pOut / pIn
    if efficiency < 0 then efficiency = 0 end
    if efficiency > 1 then efficiency = 1 end
  end

  if not (obj and obj.queueGameEngineLua) then return end
  obj:queueGameEngineLua(string.format(
    'if extensions and extensions.hook then ' ..
    'extensions.hook("onLaunchlabConverterLive", ' ..
    '{inputRPM=%.1f,outputRPM=%.1f,speedRatio=%.4f,slipRPM=%.1f,lockupRatio=%.3f,efficiency=%.3f}) end',
    inputRPM, outputRPM, speedRatio, slipRPM, lockupRatio, efficiency
  ))
end

-- ─── Exports ──────────────────────────────────────────────────────────────────
M.onExtensionLoaded = onExtensionLoaded
M.onVehicleReset    = onVehicleReset
M.setConfig         = setConfig
M.updateGFX         = updateGFX
M.notifyState       = _notifyState  -- called by GE when extension is already loaded

return M
