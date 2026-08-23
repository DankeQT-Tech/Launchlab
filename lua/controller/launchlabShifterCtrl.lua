-- Author: DankeQT

local M = {}

local gearbox = nil
local cfg = {}
local armed = false
local launchLockoutTimer = 0
local shiftCooldownTimer = 0
local wasOnThrottle = false
local wasOnTransbrake = false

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

local function getThrottlePct()
  local e = electrics and electrics.values or nil
  if not e then return 0 end
  local throttle = numOr(e.throttle, nil)
  if throttle == nil then throttle = numOr(e.throttle_input, nil) end
  if throttle == nil then throttle = numOr(e.throttleFactor, 0) end
  if throttle <= 1.001 then throttle = throttle * 100 end
  return clamp(throttle, 0, 100)
end

local function getEngineRPM()
  local e = electrics and electrics.values or nil
  if not e then return 0 end
  return numOr(e.rpmTacho, numOr(e.engineRpm, numOr(e.rpm, 0)))
end

local function getGearIndex()
  local e = electrics and electrics.values or nil
  if e then
    local gearIndex = tonumber(e.gearIndex)
    if gearIndex ~= nil then return gearIndex end
  end
  if gearbox then
    local gearIndex = tonumber(gearbox.gearIndex)
    if gearIndex ~= nil then return gearIndex end
  end
  return 0
end

local function getSpeedKMH()
  local e = electrics and electrics.values or nil
  if not e then return 0 end
  local speed = numOr(e.wheelspeed, numOr(e.airspeed, 0))
  return speed * 3.6
end

local function getTransbrakeActive()
  local e = electrics and electrics.values or nil
  if not e then return false end
  local value = tonumber(e.transbrake)
  if value == nil then value = tonumber(e.transbrakeActive) end
  if value == nil then value = tonumber(e.transbrake_input) end
  return value ~= nil and value > 0.5
end

local function tryShiftUpWith(device)
  if not device then return false end
  if type(device.shiftUp) == "function" then
    local ok = pcall(device.shiftUp, device)
    if ok then return true end
  end
  if type(device.shiftToGearIndex) == "function" then
    local gearIndex = getGearIndex()
    local ok = pcall(device.shiftToGearIndex, device, gearIndex + 1)
    if ok then return true end
  end
  if type(device.setGearIndex) == "function" then
    local gearIndex = getGearIndex()
    local ok = pcall(device.setGearIndex, device, gearIndex + 1, 0)
    if ok then return true end
    ok = pcall(device.setGearIndex, device, gearIndex + 1)
    if ok then return true end
  end
  if type(device.changeGearIndex) == "function" then
    local ok = pcall(device.changeGearIndex, device, 1)
    if ok then return true end
  end
  return false
end

local function requestShiftUp()
  if tryShiftUpWith(gearbox) then return true end
  if controller and type(controller.getController) == "function" then
    local names = {
      "shiftLogic-automaticGearbox",
      "shiftLogic-manualGearbox",
      "automaticGearbox",
      "manualGearbox"
    }
    for _, name in ipairs(names) do
      local ok, ctrl = pcall(controller.getController, name)
      if ok and ctrl and tryShiftUpWith(ctrl) then return true end
    end
  end
  if input and type(input.event) == "function" then
    local ok = pcall(input.event, "gearUp", 1)
    if ok then return true end
  end
  return false
end

local function resetState()
  armed = not cfg.requireArm
  launchLockoutTimer = 0
  shiftCooldownTimer = 0
  wasOnThrottle = false
  wasOnTransbrake = false
end

local function init(jbeamData)
  jbeamData = jbeamData or {}
  cfg.enabled = boolOr(jbeamData.enabled, true)
  cfg.transmissionType = tostring(jbeamData.transmissionType or "th400"):lower()
  cfg.gearboxName = jbeamData.gearboxName or "gearbox"
  cfg.shift12RPM = numOr(jbeamData.shift12RPM, 7600)
  cfg.shift23RPM = numOr(jbeamData.shift23RPM, 7450)
  cfg.minThrottlePct = numOr(jbeamData.minThrottlePct, 92)
  cfg.launchLockoutMs = numOr(jbeamData.launchLockoutMs, 200)
  cfg.minShiftIntervalMs = numOr(jbeamData.minShiftIntervalMs, 180)
  cfg.requireArm = boolOr(jbeamData.requireArm, false)
  cfg.armOnTransbrakeRelease = boolOr(jbeamData.armOnTransbrakeRelease, true)
  cfg.disarmOnThrottleLift = boolOr(jbeamData.disarmOnThrottleLift, true)

  if powertrain and type(powertrain.getDevice) == "function" then
    gearbox = powertrain.getDevice(cfg.gearboxName)
  end
  resetState()
end

local function shouldShift(gearIndex, rpm)
  if cfg.transmissionType == "powerglide" then
    return gearIndex == 1 and rpm >= cfg.shift12RPM
  end
  if cfg.transmissionType == "th400" then
    if gearIndex == 1 then return rpm >= cfg.shift12RPM end
    if gearIndex == 2 then return rpm >= cfg.shift23RPM end
  end
  return false
end

local function updateGFX(dt)
  if not cfg.enabled then return end

  local throttlePct = getThrottlePct()
  local transbrakeActive = getTransbrakeActive()

  if cfg.armOnTransbrakeRelease then
    if transbrakeActive then
      armed = true
      launchLockoutTimer = cfg.launchLockoutMs / 1000
    elseif wasOnTransbrake and not transbrakeActive then
      launchLockoutTimer = cfg.launchLockoutMs / 1000
    end
  end

  wasOnTransbrake = transbrakeActive

  if shiftCooldownTimer > 0 then
    shiftCooldownTimer = math.max(0, shiftCooldownTimer - dt)
  end
  if launchLockoutTimer > 0 then
    launchLockoutTimer = math.max(0, launchLockoutTimer - dt)
  end

  if cfg.disarmOnThrottleLift and wasOnThrottle and throttlePct < (cfg.minThrottlePct * 0.5) then
    armed = not cfg.requireArm
  end
  wasOnThrottle = throttlePct >= cfg.minThrottlePct

  if not armed then return end
  if throttlePct < cfg.minThrottlePct then return end
  if launchLockoutTimer > 0 or shiftCooldownTimer > 0 then return end
  if getSpeedKMH() < 20 then return end

  local rpm = getEngineRPM()
  local gearIndex = getGearIndex()
  if not shouldShift(gearIndex, rpm) then return end

  if requestShiftUp() then
    shiftCooldownTimer = cfg.minShiftIntervalMs / 1000
  end
end

local function setEnabled(value)
  cfg.enabled = value and true or false
end

local function arm()
  armed = true
end

local function disarm()
  armed = false
end

local function toggleArmed()
  armed = not armed
end

local function reset()
  resetState()
end

M.init = init
M.reset = reset
M.updateGFX = updateGFX
M.setEnabled = setEnabled
M.arm = arm
M.disarm = disarm
M.toggleArmed = toggleArmed

return M