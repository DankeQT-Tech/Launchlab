-- Author: DankeQT
-- Vehicle extension: torque converter live telemetry and parameter override.
-- Part of the LaunchLab telemetry mod.

local M = {}

-- ─── State ────────────────────────────────────────────────────────────────────
local _hasConverter      = false
local _deviceName        = nil
local _origParams        = nil
local _overrideActive    = false
local _liveTimer         = 0
local _LIVE_INTERVAL     = 0.1
local _overrideValues    = nil
local _curveSent         = false  -- send torque curve once per vehicle load
local _redetectTimer     = 0       -- cooldown between expensive re-detect scans
local _REDETECT_INTERVAL = 2.0     -- seconds between re-detect attempts when device is missing

-- ─── Device lookup ────────────────────────────────────────────────────────────
local function _findConverterDevice()
  if not (powertrain and powertrain.getDevice) then return nil, nil end

  -- A real physics torque converter always has kFactorCoef (set in new()).
  -- impellerClutchCoef may be absent on custom mod converters — don't require it.
  local function isRealTC(d)
    return d and d.kFactorCoef ~= nil
  end

  -- Strategy 1: well-known names (fast path)
  local names = {
    "torqueConverter", "torqueConverter_1", "torque_converter",
    "TorqueConverter", "torqueConverter2", "torqueConverterS",
  }
  for _, n in ipairs(names) do
    local d = powertrain.getDevice(n)
    if isRealTC(d) then return d, n end
  end

  -- Strategy 2: full device map — scan ALL devices
  -- First pass: viscouscoupling category (most reliable)
  -- Second pass: any device with kFactorCoef
  if powertrain.getDevicesMap then
    local ok, devMap = pcall(powertrain.getDevicesMap)
    if ok and type(devMap) == "table" then
      local fallback_d, fallback_n = nil, nil
      for n, d in pairs(devMap) do
        if isRealTC(d) then
          if d.deviceCategories and d.deviceCategories.viscouscoupling then
            return d, n
          end
          if not fallback_d then fallback_d, fallback_n = d, n end
        end
      end
      if fallback_d then return fallback_d, fallback_n end
    end
  end

  return nil, nil
end

-- ─── Snapshot factory params ──────────────────────────────────────────────────
local function _detectTorqueCurveAxis(curve, engMaxRPM)
  if type(curve) ~= "table" then return "rpm" end
  local maxKey = 0
  for k, _ in pairs(curve) do
    if type(k) == "number" and k > maxKey then
      maxKey = k
    end
  end
  if maxKey <= 0 then return "rpm" end

  local rpmDirect = maxKey
  local rpmFromRad = maxKey * 30 / math.pi
  local maxRPM = tonumber(engMaxRPM) or 0
  if maxRPM > 0 then
    return math.abs(rpmFromRad - maxRPM) < math.abs(rpmDirect - maxRPM) and "rad" or "rpm"
  end

  return maxKey < 1200 and "rad" or "rpm"
end

local function _torqueCurveKeyToRPM(key, axisMode)
  if type(key) ~= "number" then return nil end
  if axisMode == "rad" then
    return math.floor(key * 30 / math.pi + 0.5)
  end
  return math.floor(key + 0.5)
end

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
    converterTorque       = dev.converterTorque,
  }
  -- Stash on device object so it survives extension force-reloads
  dev._launchlabOrigParams = _origParams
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
  if _hasConverter and dev then
    -- Recover factory snapshot from device if we lost ours (e.g., extension force-reload)
    if not _origParams and dev._launchlabOrigParams then
      _origParams = dev._launchlabOrigParams
    end
    if not _origParams then
      _snapshotOrigParams(dev)
    end
  end
  _notifyState(reason or "init")
end

-- ─── Extension lifecycle ──────────────────────────────────────────────────────
local function onExtensionLoaded()
  _origParams = nil  -- clear so _reinit will snapshot fresh values
  _curveSent  = false
  _reinit("loaded")
end

-- Called by BeamNG when the vehicle is reset (F7 / respawn) without full reload.
-- The powertrain is re-built, so we must re-detect and re-snapshot.
local function onVehicleReset()
  _origParams    = nil
  _overrideActive = false
  _overrideValues = nil
  _curveSent      = false
  _redetectTimer  = 0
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
      log("W", "launchlabConverterVeh", "setConfig: no converter device found, aborting")
      return  -- truly no converter on this vehicle
    end
  end

  local dev = _deviceName and powertrain and powertrain.getDevice and powertrain.getDevice(_deviceName)
  if not dev then
    -- Device name stale (e.g. after parts change) — try re-finding
    local d, n = _findConverterDevice()
    if not d then
      log("W", "launchlabConverterVeh", "setConfig: stale device name and re-find failed")
      return
    end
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
      dev.converterTorque      = _origParams.converterTorque
    end
    dev:calculateInertia()
    _overrideValues = nil  -- stop per-tick enforcement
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

  -- converterTorque is BeamNG's absorption clamp:
  --   inputTorque = clamp(kFactor × kFC × ω², -converterTorque, converterTorque)
  -- If this cap is lower than the engine's stall absorption, the engine revs straight
  -- through stall. Always set it to engine_peak × stallTorqueRatio × 1.5 safety margin
  -- so the converter can actually absorb the engine's torque.
  --
  -- Priority for engPeak:
  --  1. cfg.engPeakNm (sent by JS from the live packet — most reliable for modded engines)
  --  2. eng.torqueData.maxTorque / eng.maxTorque (standard fields)
  --  3. scan eng.torqueCurve (many modded engines only populate this table)
  --  4. back-derive from original converterTorque cap
  local engPeak = tonumber(cfg.engPeakNm) or 0
  if engPeak <= 0 then
    local eng = dev.parent
    if eng then
      if eng.torqueData then
        engPeak = eng.torqueData.maxTorque or eng.maxTorque or 0
      else
        engPeak = eng.maxTorque or 0
      end
      -- Scan torqueCurve — works for modded engines that skip torqueData
      if engPeak <= 0 and type(eng.torqueCurve) == "table" then
        for _, nm in pairs(eng.torqueCurve) do
          if type(nm) == "number" and nm > engPeak then
            engPeak = nm
          end
        end
      end
    end
  end
  if engPeak <= 0 and _origParams then
    -- Fallback: derive from original cap that BeamNG set at init
    -- (it was enginePeak * 1.25 + inertia term), so divide by 1.25 as an estimate
    engPeak = (_origParams.converterTorque or 500) / 1.25
  end
  -- converterTorque cap must exceed the converter's max possible absorption at
  -- any RPM the engine can reach.  Use 15 000 RPM as a conservative upper bound
  -- (covers all stock and modded engines).  Also honour any pre-computed cap from
  -- the GE side (cfg.converterTorqueCap).
  local kFPeak = 0.004 * dev.converterStiffness / (1 + dev.converterStiffness)
  local maxAV  = 15000 * 3.14159265 / 30   -- ~1571 rad/s
  local maxAbsorb = kFPeak * dev.kFactorCoef * maxAV * maxAV
  local newCap = math.max(
    engPeak * (cfg.stallTorqueRatio or dev.stallTorqueRatio or 2) * 1.5,
    _origParams and _origParams.converterTorque or 500,
    maxAbsorb * 2.0,
    tonumber(cfg.converterTorqueCap) or 0
  )
  dev.converterTorque = newCap

  -- Recalculate inertia so lockupClutchSpring / lockupClutchDamp are consistent
  dev:calculateInertia()

  -- Snapshot all values for per-tick enforcement in updateGFX.
  -- This ensures even if BeamNG rebuilds or resets the device object,
  -- our override values are re-applied within one frame.
  _overrideValues = {
    kFactorCoef          = dev.kFactorCoef,
    converterTorque      = dev.converterTorque,
    stallTorqueRatio     = dev.stallTorqueRatio,
    couplingAVRatio      = dev.couplingAVRatio,
    converterStiffness   = dev.converterStiffness,
    converterDiameter    = dev.converterDiameter,
    fluidDensity         = dev.fluidDensity,
    lockupClutchTorque   = dev.lockupClutchTorque,
    lockupClutchDampRatio = dev.lockupClutchDampRatio,
  }

end

-- ─── Physics-tick: send live telemetry to GE ──────────────────────────────────
local function updateGFX(dt)
  if not _hasConverter then return end
  if not (obj and obj.queueGameEngineLua) then return end

  local dev = _deviceName and powertrain and powertrain.getDevice and powertrain.getDevice(_deviceName)
  if not dev then
    -- Rate-limit expensive full-powertrain scan to avoid flooding every physics tick.
    _redetectTimer = _redetectTimer + dt
    if _redetectTimer < _REDETECT_INTERVAL then return end
    _redetectTimer = 0
    local d, n = _findConverterDevice()
    if not d then return end
    _deviceName = n
    dev = d
  else
    _redetectTimer = 0
  end

  -- ── Per-tick enforcement: re-apply override values only when a key field was reverted ──
  -- Checking two independent fields (kFactorCoef + converterTorque) catches both a full
  -- device rebuild and a partial reset without writing 9 fields unconditionally every tick.
  if _overrideActive and _overrideValues
    and (dev.kFactorCoef    ~= _overrideValues.kFactorCoef
      or dev.converterTorque ~= _overrideValues.converterTorque) then
    dev.kFactorCoef          = _overrideValues.kFactorCoef
    dev.converterTorque      = _overrideValues.converterTorque
    dev.stallTorqueRatio     = _overrideValues.stallTorqueRatio
    dev.couplingAVRatio      = _overrideValues.couplingAVRatio
    dev.converterStiffness   = _overrideValues.converterStiffness
    dev.converterDiameter    = _overrideValues.converterDiameter
    dev.fluidDensity         = _overrideValues.fluidDensity
    dev.lockupClutchTorque   = _overrideValues.lockupClutchTorque
    dev.lockupClutchDampRatio = _overrideValues.lockupClutchDampRatio
    dev:calculateInertia()
  end

  -- ── 10 Hz live data ───────────────────────────────────────────────────────
  _liveTimer = _liveTimer + dt
  if _liveTimer >= _LIVE_INTERVAL then
    _liveTimer = 0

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

    local lockupRatio = 0
    if electrics and electrics.values and dev.lockupClutchRatioName then
      lockupRatio = electrics.values[dev.lockupClutchRatioName] or 0
    end

    local pIn  = math.abs(inputAV  * (dev.torqueDiff   or 0))
    local pOut = math.abs(outputAV * (dev.outputTorque1 or 0))
    local efficiency = 0
    if pIn > 0.5 then
      efficiency = math.max(0, math.min(1, pOut / pIn))
    end

    -- Engine peak data — read once per tick and inline into the live packet.
    -- No separate hook needed; GE just reads these fields from the same table.
    local engPeakNm  = 0
    local engPeakRPM = 0
    local engMaxRPM  = 0
    local eng = dev.parent
    if eng then
      engMaxRPM = eng.maxRPM or 0
      if eng.torqueData then
        engPeakNm  = eng.torqueData.maxTorque    or eng.maxTorque or 0
        engPeakRPM = eng.torqueData.maxTorqueRPM or 0
        if engMaxRPM == 0 then engMaxRPM = eng.torqueData.maxRPM or 0 end
      else
        engPeakNm = eng.maxTorque or 0
      end
      -- Fallback: scan torqueCurve for peak (works for modded engines)
      -- Some mods expose keys in RPM, others in rad/s, so normalize first.
      if engPeakNm == 0 and type(eng.torqueCurve) == "table" then
        local axisMode = _detectTorqueCurveAxis(eng.torqueCurve, engMaxRPM)
        for r, nm in pairs(eng.torqueCurve) do
          if type(nm) == "number" and nm > engPeakNm then
            engPeakNm  = nm
            engPeakRPM = _torqueCurveKeyToRPM(r, axisMode) or 0
          end
        end
      end
    end

    local pkt = {
      inputRPM=inputRPM, outputRPM=outputRPM, speedRatio=speedRatio,
      slipRPM=slipRPM, lockupRatio=lockupRatio, efficiency=efficiency,
      kFactorCoef=dev.kFactorCoef or 0, converterTorque=dev.converterTorque or 0,
      converterDiameter=dev.converterDiameter or 0, converterStiffness=dev.converterStiffness or 10,
      stallTorqueRatio=dev.stallTorqueRatio or 2, couplingAVRatio=dev.couplingAVRatio or 0.85,
      fluidDensity=dev.fluidDensity or 844, overrideActive=_overrideActive,
      engPeakNm=engPeakNm, engPeakRPM=engPeakRPM, engMaxRPM=engMaxRPM,
    }

    -- Send the NET torque curve once per vehicle load so the stall calculator
    -- can find the exact RPM where converter demand crosses engine output.
    --
    -- combustionEngine.lua builds torqueData.curves[1].torque by subtracting
    -- engine friction and dynamic friction from the raw JBeam torqueCurve —
    -- this is the authoritative net crank-torque curve BeamNG uses in physics.
    -- Keys are (RPM + 1) → net Nm.
    --
    -- The raw eng.torqueCurve table is used as a fallback for custom engine
    -- implementations that skip torqueData. Some expose RPM keys directly,
    -- others expose angular-speed keys, so we normalize to RPM first.
    -- It carries fuel torque before friction subtraction, so it slightly
    -- over-estimates available torque, but is still far better than the
    -- single-point peak-torque fallback.
    --
    -- Both sources may be dense (one entry per RPM).  We downsample at 100 RPM
    -- steps to keep the packet small.
    if not _curveSent and eng then
      local pts = {}

      -- Strategy 1: NET torque from torqueData.curves[1].torque (friction included)
      if type(eng.torqueData) == "table"
          and type(eng.torqueData.curves) == "table"
          and #eng.torqueData.curves > 0 then
        local tc = eng.torqueData.curves[1]
        if tc and type(tc.torque) == "table" then
          local allPts = {}
          for idx, nm in pairs(tc.torque) do
            if type(idx) == "number" and type(nm) == "number" and nm > 0 then
              local rpm = idx - 1   -- torqueData stores at key = RPM + 1
              if rpm >= 0 then
                table.insert(allPts, { rpm = rpm, nm = nm })
              end
            end
          end
          table.sort(allPts, function(a, b) return a.rpm < b.rpm end)
          local lastRPM = -math.huge
          for _, pt in ipairs(allPts) do
            if pt.rpm - lastRPM >= 100 then
              table.insert(pts, pt)
              lastRPM = pt.rpm
            end
          end
          -- Always include the last point (near redline)
          if #allPts > 0 then
            local last = allPts[#allPts]
            if #pts == 0 or pts[#pts].rpm ~= last.rpm then
              table.insert(pts, last)
            end
          end
        end
      end

      -- Strategy 2: raw fuel torque fallback (no friction subtraction)
      if #pts == 0 and type(eng.torqueCurve) == "table" then
        local allPts = {}
        local axisMode = _detectTorqueCurveAxis(eng.torqueCurve, engMaxRPM)
        for r, nm in pairs(eng.torqueCurve) do
          if type(r) == "number" and type(nm) == "number" and nm > 0 then
            local rpm = _torqueCurveKeyToRPM(r, axisMode)
            if rpm and rpm >= 0 then
              table.insert(allPts, { rpm = rpm, nm = nm })
            end
          end
        end
        table.sort(allPts, function(a, b) return a.rpm < b.rpm end)
        local lastRPM = -math.huge
        for _, pt in ipairs(allPts) do
          if pt.rpm - lastRPM >= 100 then
            table.insert(pts, pt)
            lastRPM = pt.rpm
          end
        end
      end

      if #pts >= 4 then
        local parts = {}
        for _, pt in ipairs(pts) do
          table.insert(parts, string.format("%d,%.1f", pt.rpm, pt.nm))
        end
        pkt.engineData = { maxRPM = engMaxRPM, curve = table.concat(parts, ",") }
        _curveSent = true
      end
    end

    obj:queueGameEngineLua(string.format(
      'if extensions and extensions.hook then extensions.hook("onLaunchlabConverterLive",jsonDecode(%q)) end',
      jsonEncode(pkt)
    ))
  end
end

-- ─── Fix cap (called from GE inline, works even on older vehicle Lua) ─────────
local function _fixCap(minCap)
  minCap = tonumber(minCap) or 0
  if minCap <= 0 then return end
  local dev = _deviceName and powertrain and powertrain.getDevice and powertrain.getDevice(_deviceName)
  if dev and dev.converterTorque and dev.converterTorque < minCap then
    dev.converterTorque = minCap
  end
  if _overrideValues and _overrideValues.converterTorque and _overrideValues.converterTorque < minCap then
    _overrideValues.converterTorque = minCap
  end
end

-- ─── Exports ──────────────────────────────────────────────────────────────────
M.onExtensionLoaded = onExtensionLoaded
M.onVehicleReset    = onVehicleReset
M.setConfig         = setConfig
M.updateGFX         = updateGFX
M.notifyState       = _notifyState  -- called by GE when extension is already loaded
M._fixCap           = _fixCap       -- called by GE to force minimum cap

return M
