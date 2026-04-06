-- DankeQT ECU Timing Controller
-- Vehicle extension: modifies engine torque curve in real-time based on a timing map.
-- Works on ALL vehicles — no jbeam ECU parts required.
-- Author: DankeQT

local M = {}

-- ─── Vehicle → GE messaging ───────────────────────────────────────────────────

local function _toLua(v)
  local t = type(v)
  if t == "number"  then return (v ~= v) and "0" or tostring(v) end
  if t == "boolean" then return v and "true" or "false" end
  if t == "string"  then return string.format("%q", v) end
  if t == "nil"     then return "nil" end
  if t == "table"   then
    local parts = {"{"}
    for k, val in pairs(v) do
      local key = (type(k) == "string" and k:match("^[%a_][%w_]*$")) and k
                  or ("[" .. _toLua(k) .. "]")
      parts[#parts + 1] = key .. "=" .. _toLua(val)
      parts[#parts + 1] = ","
    end
    parts[#parts + 1] = "}"
    return table.concat(parts)
  end
  return "nil"
end

local function _sendToGE(eventName, payload)
  if obj and obj.queueGameEngineLua then
    obj:queueGameEngineLua(string.format("extensions.hook(%q, %s)", eventName, _toLua(payload)))
  end
end

-- ─── State ────────────────────────────────────────────────────────────────────

local _engineDevice    = nil   -- live powertrain device reference
local _baseTorqueCurve = nil   -- cached original torqueCurve {[rpm] = Nm, ...}
local _enabled         = false
local _timingTable     = {}    -- [{rpm, degrees}, ...] sorted ascending by rpm
local _globalTrim      = 0     -- global degrees offset applied on top of per-RPM map
local _lastApplied     = nil   -- JSON string of last applied config (for respawn re-apply)

-- ─── Helpers ──────────────────────────────────────────────────────────────────

-- Degrees offset from baseline → torque multiplier.
--   0°  = no change (1.0)
--  -10° ≈ 82%   (retard, realistic ECU detuning)
--  -20° ≈ 58%
--  -30° ≈ 28%
--  +5°  ≈ 1.02  (small advance gain, quickly reverses — over-advance / knock territory)
--  +10° ≈ 0.80  (heavy knock retard kicks in)
local function _degreesToMultiplier(deg)
  if deg <= 0 then
    -- Retard: power falls off quadratically
    local r = -deg
    return math.max(0, 1 - r * 0.015 - r * r * 0.0003)
  else
    -- Advance beyond baseline: tiny benefit, rapid reversal past ~4-5°
    return math.max(0, 1 + deg * 0.012 - deg * deg * 0.003)
  end
end

-- Linear interpolation of degrees at a given rpm from the user timing table.
local function _degAtRPM(rpm)
  if #_timingTable == 0 then return _globalTrim end
  if rpm <= _timingTable[1].rpm   then return _timingTable[1].degrees + _globalTrim end
  if rpm >= _timingTable[#_timingTable].rpm then return _timingTable[#_timingTable].degrees + _globalTrim end
  for i = 1, #_timingTable - 1 do
    local a, b = _timingTable[i], _timingTable[i + 1]
    if rpm >= a.rpm and rpm <= b.rpm then
      local t = (rpm - a.rpm) / (b.rpm - a.rpm)
      return a.degrees + t * (b.degrees - a.degrees) + _globalTrim
    end
  end
  return _globalTrim
end

local function _findEngineDevice()
  if not powertrain then return nil end
  -- Common names used in BeamNG jbeam files
  local common = {"mainEngine", "Engine", "engine", "combustionEngine"}
  for _, name in ipairs(common) do
    local d = powertrain.getDevice(name)
    if d and d.type == "combustionEngine" and d.torqueCurve then return d end
  end
  -- Fallback: scan by type
  local devs = powertrain.getDevicesByType("combustionEngine")
  if devs and devs[1] then return devs[1] end
  return nil
end

local function _cacheBaseCurve(dev)
  _baseTorqueCurve = {}
  for k, v in pairs(dev.torqueCurve) do
    _baseTorqueCurve[k] = v
  end
end

local function _rebuildCurve()
  if not _engineDevice or not _baseTorqueCurve then return end
  if not _enabled then
    -- Restore original curve
    for k, v in pairs(_baseTorqueCurve) do
      _engineDevice.torqueCurve[k] = v
    end
    return
  end
  -- Apply timing-adjusted multiplier to every RPM entry
  for k, v in pairs(_baseTorqueCurve) do
    local deg  = _degAtRPM(k)
    local mult = _degreesToMultiplier(deg)
    _engineDevice.torqueCurve[k] = v * mult
  end
end

local function _sendState()
  local maxTorque, maxRPM = -math.huge, 0
  if _engineDevice and _engineDevice.torqueCurve and _baseTorqueCurve then
    for k in pairs(_baseTorqueCurve) do
      local t = _engineDevice.torqueCurve[k] or 0
      if t > maxTorque then maxTorque = t; maxRPM = k end
    end
  end
  _sendToGE("onLaunchlabEcuState", {
    enabled      = _enabled,
    globalTrim   = _globalTrim,
    engineName   = _engineDevice and _engineDevice.name or false,
    engineFound  = _engineDevice ~= nil,
    maxTorqueNm  = (maxTorque ~= -math.huge) and maxTorque or false,
    maxTorqueRPM = (maxRPM > 0) and maxRPM or false,
  })
end

-- ─── Public API ───────────────────────────────────────────────────────────────

-- Receives JSON: { enabled, globalTrim, timingTable:[{rpm,degrees},...] }
-- Sent from GE extension via queueLuaCommand / be:queueObjectLua
function M.applyTimingTable(jsonStr)
  local ok, data = pcall(jsonDecode, jsonStr)
  if not ok or type(data) ~= "table" then
    log("E", "ecuController", "applyTimingTable: invalid JSON: " .. tostring(jsonStr))
    return
  end
  _lastApplied = jsonStr
  if type(data.timingTable) == "table" then
    _timingTable = data.timingTable
    table.sort(_timingTable, function(a, b) return (a.rpm or 0) < (b.rpm or 0) end)
  end
  if data.globalTrim ~= nil then
    _globalTrim = tonumber(data.globalTrim) or 0
  end
  _enabled = (data.enabled ~= false)
  _rebuildCurve()
  _sendState()
end

-- Disable ECU and restore original torque curve immediately.
function M.resetTiming()
  _enabled    = false
  _lastApplied = nil
  _rebuildCurve()
  _sendState()
end

-- ─── Extension lifecycle ──────────────────────────────────────────────────────

function M.onExtensionLoaded()
  _engineDevice = _findEngineDevice()
  if _engineDevice then
    _cacheBaseCurve(_engineDevice)
    log("I", "ecuController", "ECU controller ready. Engine: " .. tostring(_engineDevice.name))
  else
    log("W", "ecuController", "No combustion engine found on this vehicle.")
  end
end

-- Called after respawn / vehicle reset — re-find device and re-apply settings.
function M.onReset()
  _engineDevice = _findEngineDevice()
  if _engineDevice then
    _cacheBaseCurve(_engineDevice)
    if _enabled and _lastApplied then
      _rebuildCurve()
    end
  end
end

return M
