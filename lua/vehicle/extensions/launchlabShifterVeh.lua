-- Author: DankeQT

local M = {}

local gearbox = nil
local resolvedGearboxName = "none"
local cfg = {}
local shiftCooldownTimer = 0
local pendingShiftTimer = 0
local pendingShiftFromGear = nil
local pendingTargetGear = nil
local pulseReleaseTimer = 0
local pulseReleaseKind = nil
local wasOnTransbrake = false
local statusTimer = 0
local lastShiftReason = "init"
local lastShiftMethod = "none"
local lastShiftSuccess = false
local shiftRearmBlocked = false
local detectedTransmissionLabel = "Detecting..."
local detectedTransmissionKind = "unknown"
local detectedGearCount = 0
local gearboxRetryTimer = 0
local gearboxRetryCount = 0

local GEARBOX_RETRY_INTERVAL = 0.5
local GEARBOX_RETRY_MAX = 10

local SHIFT_TRIGGER_LEAD_RPM = 150
local POST_SHIFT_SETTLE_SEC = 0.45

local getShiftLogicController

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

local function containsText(value, needle)
  if type(value) ~= "string" then return false end
  return value:lower():find(needle, 1, true) ~= nil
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

local function sendState(reason)
  if not (obj and obj.queueGameEngineLua) then return end
  local payload = {
    attachedVehId = obj:getID(),
    enabled = cfg.enabled,
    transmissionType = cfg.transmissionType,
    detectedTransmissionLabel = detectedTransmissionLabel,
    detectedTransmissionKind = detectedTransmissionKind,
    detectedGearCount = detectedGearCount,
    resolvedGearboxName = resolvedGearboxName,
    gearIndex = 0,
    rpm = 0,
    throttlePct = 0,
    transbrakeActive = false,
    shiftCooldownMs = math.floor((shiftCooldownTimer or 0) * 1000 + 0.5),
    pendingShiftMs = math.floor((pendingShiftTimer or 0) * 1000 + 0.5),
    pendingShiftFromGear = pendingShiftFromGear,
    pendingTargetGear = pendingTargetGear,
    pulseReleaseMs = math.floor((pulseReleaseTimer or 0) * 1000 + 0.5),
    hasGearbox = gearbox ~= nil,
    lastShiftReason = lastShiftReason,
    lastShiftMethod = lastShiftMethod,
    lastShiftSuccess = lastShiftSuccess,
    reason = reason or "update"
  }

  local e = electrics and electrics.values or nil
  if e then
    payload.rpm = numOr(e.rpmTacho, numOr(e.engineRpm, numOr(e.rpm, 0)))
    local throttle = numOr(e.throttle, nil)
    if throttle == nil then throttle = numOr(e.throttle_input, nil) end
    if throttle == nil then throttle = numOr(e.throttleFactor, 0) end
    if throttle <= 1.001 then throttle = throttle * 100 end
    payload.throttlePct = clamp(throttle, 0, 100)
    payload.gearIndex = tonumber(e.gearIndex) or 0
    local transbrake = tonumber(e.transbrake)
    if transbrake == nil then transbrake = tonumber(e.transbrakeActive) end
    if transbrake == nil then transbrake = tonumber(e.transbrake_input) end
    payload.transbrakeActive = transbrake ~= nil and transbrake > 0.5
  end

  if payload.gearIndex == 0 and gearbox and gearbox.gearIndex ~= nil then
    payload.gearIndex = tonumber(gearbox.gearIndex) or 0
  end

  obj:queueGameEngineLua(string.format("extensions.hook(%q, %s)", "onDragAutoShifterState", toLua(payload)))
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

local function getCurrentShiftTargetRPM(gearIndex)
  -- Don't shift when already in the last gear (or beyond)
  if detectedGearCount > 0 and gearIndex >= detectedGearCount then return nil end
  if gearIndex == 1 then return cfg.shift12RPM end
  if gearIndex == 2 then return cfg.shift23RPM end
  if gearIndex == 3 then return cfg.shift34RPM end
  if gearIndex == 4 then return cfg.shift45RPM end
  if gearIndex == 5 then return cfg.shift56RPM end
  return nil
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

local function getTransbrakeActive()
  local e = electrics and electrics.values or nil
  if not e then return false end
  local value = tonumber(e.transbrake)
  if value == nil then value = tonumber(e.transbrakeActive) end
  if value == nil then value = tonumber(e.transbrake_input) end
  return value ~= nil and value > 0.5
end

local function tryShiftUpWith(device, label)
  if not device then return false end
  if type(device.shiftUp) == "function" then
    local ok = pcall(device.shiftUp, device)
    if ok then lastShiftMethod = label .. ".shiftUp" return true end
  end
  if type(device.shiftToGearIndex) == "function" then
    local gearIndex = getGearIndex()
    local ok = pcall(device.shiftToGearIndex, device, gearIndex + 1)
    if ok then lastShiftMethod = label .. ".shiftToGearIndex" return true end
  end
  if type(device.setGearIndex) == "function" then
    local gearIndex = getGearIndex()
    local ok = pcall(device.setGearIndex, device, gearIndex + 1, 0)
    if ok then lastShiftMethod = label .. ".setGearIndex(,0)" return true end
    ok = pcall(device.setGearIndex, device, gearIndex + 1)
    if ok then lastShiftMethod = label .. ".setGearIndex" return true end
  end
  if type(device.changeGearIndex) == "function" then
    local ok = pcall(device.changeGearIndex, device, 1)
    if ok then lastShiftMethod = label .. ".changeGearIndex" return true end
  end
  return false
end

local function getForwardGearCount(device)
  if type(device) ~= "table" then return nil end

  -- maxGearIndex = highest forward gear index = forward gear count
  -- (gearCount includes reverse gears, so we skip it)
  local maxGearIndex = tonumber(device.maxGearIndex)
  if maxGearIndex and maxGearIndex > 0 then
    return math.floor(maxGearIndex)
  end

  -- fallback: count positive-index entries with a valid ratio in gearRatios
  if type(device.gearRatios) ~= "table" then return nil end
  local count = 0
  for gearIndex = 1, 12 do
    local ratio = tonumber(device.gearRatios[gearIndex])
    if ratio and ratio ~= 0 then
      count = count + 1
    else
      break  -- gearRatios is sequential; first missing slot = end of table
    end
  end
  if count > 0 then return count end
  return nil
end

local function detectTransmissionInfo()
  local name = type(resolvedGearboxName) == "string" and resolvedGearboxName:lower() or ""

  if containsText(name, "powerglide") or containsText(name, "glide") then
    return "powerglide", "Powerglide", "automatic"
  end
  if containsText(name, "th400") or containsText(name, "turbo400") then
    return "th400", "TH400", "automatic"
  end
  if containsText(name, "t56") then
    return nil, "T56 Manual", "manual"
  end
  if containsText(name, "lenco") then
    return nil, "Lenco", "manual"
  end

  local shiftCtrl, shiftLabel = getShiftLogicController()
  local shiftName = type(shiftLabel) == "string" and shiftLabel:lower() or ""
  local gearboxType = gearbox and tostring(gearbox.type or ""):lower() or ""
  local hasClutch = powertrain and type(powertrain.getDevice) == "function" and powertrain.getDevice("clutch") ~= nil
  local hasTorqueConverter = powertrain and type(powertrain.getDevice) == "function" and powertrain.getDevice("torqueConverter") ~= nil
  local forwardGearCount = getForwardGearCount(gearbox)

  if containsText(gearboxType, "manual") or containsText(shiftName, "manual") then
    return nil, forwardGearCount and (tostring(forwardGearCount) .. "-Speed Manual") or "Manual", "manual"
  end
  if containsText(gearboxType, "sequential") or containsText(shiftName, "sequential") then
    return nil, forwardGearCount and (tostring(forwardGearCount) .. "-Speed Sequential") or "Sequential", "sequential"
  end
  if containsText(gearboxType, "automatic") or containsText(shiftName, "automatic") or hasTorqueConverter then
    if forwardGearCount == 2 then
      return "powerglide", "Powerglide", "automatic"
    end
    if forwardGearCount == 3 then
      return "th400", "TH400", "automatic"
    end
    if forwardGearCount and forwardGearCount > 0 then
      return nil, tostring(forwardGearCount) .. "-Speed Auto", "automatic"
    end
    return nil, "Automatic", "automatic"
  end
  if hasClutch and not hasTorqueConverter then
    return nil, forwardGearCount and (tostring(forwardGearCount) .. "-Speed Manual") or "Manual", "manual"
  end
  if forwardGearCount == 2 then
    return "powerglide", "Powerglide", "automatic"
  end
  if forwardGearCount == 3 then
    return "th400", "TH400", "automatic"
  end
  if forwardGearCount and forwardGearCount >= 4 then
    return nil, tostring(forwardGearCount) .. "-Speed", "unknown"
  end

  return nil, "Unknown", "unknown"
end

local function getMainController()
  if controller then
    if type(controller.getController) == "function" then
      local names = { "vehicleController", "mainController" }
      for _, name in ipairs(names) do
        local ok, ctrl = pcall(controller.getController, name)
        if ok and type(ctrl) == "table" then return ctrl, name end
      end
    end
    if type(controller.mainController) == "table" then return controller.mainController, "mainController" end
  end
  return nil, "none"
end

getShiftLogicController = function()
  if not (controller and type(controller.getController) == "function") then return nil, "none" end
  local names = {
    "shiftLogic-automaticGearbox",
    "shiftLogic-sequentialGearbox",
    "shiftLogic-manualGearbox",
    "automaticGearbox",
    "sequentialGearbox",
    "manualGearbox"
  }
  for _, name in ipairs(names) do
    local ok, ctrl = pcall(controller.getController, name)
    if ok and type(ctrl) == "table" then return ctrl, name end
  end
  return nil, "none"
end

local function withMutedGuihooksMessage(func)
  if type(func) ~= "function" then return false end
  if not guihooks or type(guihooks.message) ~= "function" then
    return pcall(func)
  end

  local originalMessage = guihooks.message
  guihooks.message = function() end
  local ok, result = pcall(func)
  guihooks.message = originalMessage
  return ok, result
end

local function ensureRealisticBehaviorSilently(mainCtrl, label)
  if type(mainCtrl) ~= "table" or type(mainCtrl.setGearboxBehavior) ~= "function" then return false end
  if mainCtrl.gearboxBehavior == "realistic" then return true end

  local ok = withMutedGuihooksMessage(function()
    return mainCtrl.setGearboxBehavior("realistic")
  end)

  if ok then
    lastShiftMethod = label .. ".setGearboxBehavior(realistic:silent)"
    return true
  end

  return false
end

local function requestShiftUpPulse()
  local mainCtrl, mainLabel = getMainController()

  ensureRealisticBehaviorSilently(mainCtrl, mainLabel)

  if type(mainCtrl) == "table" and type(mainCtrl.shiftUpOnDown) == "function" then
    local ok = pcall(mainCtrl.shiftUpOnDown)
    if ok then
      pulseReleaseKind = "mainController"
      pulseReleaseTimer = 0.05
      lastShiftMethod = mainLabel .. ".shiftUpOnDown"
      return true
    end
  end

  local shiftCtrl, shiftLabel = getShiftLogicController()
  if type(shiftCtrl) == "table" and type(shiftCtrl.shiftUp) == "function" then
    local ok = pcall(shiftCtrl.shiftUp)
    if ok then
      lastShiftMethod = shiftLabel .. ".shiftUp"
      return true
    end
  end

  if input and type(input.event) == "function" then
    local ok = pcall(input.event, "gearUp", 1)
    if ok then
      pulseReleaseKind = "input"
      pulseReleaseTimer = 0.05
      lastShiftMethod = 'input.event("gearUp",1)'
      return true
    end
  end

  return false
end

local function releaseShiftPulse()
  if pulseReleaseKind == "mainController" then
    local mainCtrl = getMainController()
    if type(mainCtrl) == "table" and type(mainCtrl.shiftUpOnUp) == "function" then
      pcall(mainCtrl.shiftUpOnUp)
      lastShiftMethod = "mainController.shiftUpOnUp"
    end
  elseif pulseReleaseKind == "input" then
    if input and type(input.event) == "function" then
      pcall(input.event, "gearUp", 0)
      lastShiftMethod = 'input.event("gearUp",0)'
    end
  end
  pulseReleaseKind = nil
  pulseReleaseTimer = 0
end

local function tryShiftViaMainController(mainCtrl, label)
  if type(mainCtrl) ~= "table" then return false end
  ensureRealisticBehaviorSilently(mainCtrl, label)
  if requestShiftUpPulse() then return true end

  if type(mainCtrl.shiftUpOnDown) == "function" then
    local ok = pcall(mainCtrl.shiftUpOnDown)
    if ok then
      if type(mainCtrl.shiftUpOnUp) == "function" then
        pcall(mainCtrl.shiftUpOnUp)
      end
      lastShiftMethod = label .. ".shiftUpOnDown"
      return true
    end
  end

  return false
end

local function isShiftCapableDevice(device)
  if type(device) ~= "table" then return false end
  return type(device.shiftUp) == "function"
    or type(device.shiftToGearIndex) == "function"
    or type(device.setGearIndex) == "function"
    or type(device.changeGearIndex) == "function"
    or device.gearIndex ~= nil
end

local function scoreDevice(name, device)
  if not isShiftCapableDevice(device) then return -1 end
  local score = 0
  if type(name) == "string" then
    local lname = name:lower()
    if lname == "gearbox" then score = score + 100 end
    if lname == cfg.gearboxName then score = score + 120 end
    if lname:find("gearbox", 1, true) then score = score + 50 end
    if lname:find("trans", 1, true) then score = score + 35 end
    if lname:find("auto", 1, true) then score = score + 20 end
    if lname:find("gear", 1, true) then score = score + 15 end
    if lname:find("diff", 1, true) then score = score - 80 end
    if lname:find("engine", 1, true) then score = score - 60 end
  end
  if type(device.shiftUp) == "function" then score = score + 40 end
  if type(device.shiftToGearIndex) == "function" then score = score + 25 end
  if type(device.setGearIndex) == "function" then score = score + 20 end
  if type(device.changeGearIndex) == "function" then score = score + 15 end
  if device.gearIndex ~= nil then score = score + 10 end
  return score
end

local function pickBestDeviceFromTable(tbl, prefix, best)
  if type(tbl) ~= "table" then return best end
  for key, value in pairs(tbl) do
    local name = type(key) == "string" and key or tostring(key)
    local fullName = prefix and (prefix .. "." .. name) or name
    local score = scoreDevice(name, value)
    if score > (best.score or -1) then
      best.score = score
      best.name = name
      best.fullName = fullName
      best.device = value
    end
  end
  return best
end

local function requestShiftUp()
  lastShiftMethod = "none"
  if requestShiftUpPulse() then return true end
  if tryShiftUpWith(gearbox, resolvedGearboxName ~= "none" and resolvedGearboxName or "gearbox") then return true end

  local mainCtrl, mainLabel = getMainController()
  if tryShiftViaMainController(mainCtrl, mainLabel) then return true end

  if controller and type(controller.getController) == "function" then
    local names = {
      "shiftLogic-automaticGearbox",
      "shiftLogic-manualGearbox",
      "shiftLogic-sequentialGearbox",
      "automaticGearbox",
      "manualGearbox"
    }
    for _, name in ipairs(names) do
      local ok, ctrl = pcall(controller.getController, name)
      if ok and ctrl and tryShiftUpWith(ctrl, name) then return true end
    end
  end
  if input and type(input.event) == "function" then
    local ok = pcall(input.event, "gearUp", 1)
    if ok then lastShiftMethod = 'input.event("gearUp")' return true end
  end
  return false
end

local function refreshGearbox()
  gearbox = nil
  resolvedGearboxName = "none"
  if not powertrain then
    lastShiftReason = "powertrain_missing"
    return
  end

  local requestedName = tostring(cfg.gearboxName or "")
  if requestedName ~= "" and requestedName ~= "auto" and type(powertrain.getDevice) == "function" then
    gearbox = powertrain.getDevice(requestedName)
    if gearbox then resolvedGearboxName = requestedName end
  end

  if not gearbox and type(powertrain.getDevice) == "function" then
    local commonNames = {
      "gearbox",
      "transmission",
      "gearBox",
      "gearboxA",
      "gearbox1",
      "autoGearbox",
      "automaticGearbox"
    }
    for _, name in ipairs(commonNames) do
      local dev = powertrain.getDevice(name)
      if isShiftCapableDevice(dev) then
        gearbox = dev
        resolvedGearboxName = name
        break
      end
    end
  end

  if not gearbox then
    local best = { score = -1, device = nil, name = nil, fullName = nil }
    best = pickBestDeviceFromTable(powertrain, nil, best)
    if type(powertrain.devices) == "table" then
      best = pickBestDeviceFromTable(powertrain.devices, "devices", best)
    end
    if best.device then
      gearbox = best.device
      resolvedGearboxName = best.name or best.fullName or "auto_detected"
    end
  end

  if gearbox then
    local detectedType, detectedLabel, detectedKind = detectTransmissionInfo()
    if detectedKind == "automatic" and (detectedType == "powerglide" or detectedType == "th400") then
      cfg.transmissionType = detectedType
    end
    detectedTransmissionLabel = detectedLabel
    detectedTransmissionKind = detectedKind
    detectedGearCount = getForwardGearCount(gearbox) or 0
    lastShiftReason = "gearbox_found"
    local mainCtrl, mainLabel = getMainController()
    ensureRealisticBehaviorSilently(mainCtrl, mainLabel)
  else
    detectedTransmissionLabel = "No Gearbox"
    detectedTransmissionKind = "unknown"
    detectedGearCount = 0
    lastShiftReason = "gearbox_missing"
  end
end

local function resetState()
  shiftCooldownTimer = 0
  pendingShiftTimer = 0
  pendingShiftFromGear = nil
  pendingTargetGear = nil
  pulseReleaseTimer = 0
  pulseReleaseKind = nil
  wasOnTransbrake = false
  lastShiftSuccess = false
  shiftRearmBlocked = false
end

local function _disableConflictingShifters()
  -- If Airshifter's own controller/extension are also loaded, disable them so they
  -- don't shift at their jbeam-default RPM values independently of this extension.
  if controller and type(controller.getController) == "function" then
    local das = nil
    local ok, result = pcall(controller.getController, "dragAutoShifter")
    if ok then das = result end
    if das and type(das.setEnabled) == "function" then
      pcall(das.setEnabled, false)
    end
  end
  if extensions and extensions.dragAutoShifterRuntime and type(extensions.dragAutoShifterRuntime.setEnabled) == "function" then
    pcall(extensions.dragAutoShifterRuntime.setEnabled, false)
  end
end

local function setConfig(newCfg)
  newCfg = newCfg or {}
  cfg.enabled = boolOr(newCfg.enabled, cfg.enabled ~= false)
  cfg.transmissionType = tostring(newCfg.transmissionType or cfg.transmissionType or "th400"):lower()
  if cfg.transmissionType ~= "powerglide" then cfg.transmissionType = "th400" end
  cfg.gearboxName = "auto"
  cfg.shift12RPM = numOr(newCfg.shift12RPM, cfg.shift12RPM or 7600)
  cfg.shift23RPM = numOr(newCfg.shift23RPM, cfg.shift23RPM or 7450)
  cfg.shift34RPM = numOr(newCfg.shift34RPM, cfg.shift34RPM or 7300)
  cfg.shift45RPM = numOr(newCfg.shift45RPM, cfg.shift45RPM or 7200)
  cfg.shift56RPM = numOr(newCfg.shift56RPM, cfg.shift56RPM or 7100)
  cfg.minThrottlePct = clamp(numOr(newCfg.minThrottlePct, cfg.minThrottlePct or 88), 0, 100)
  cfg.minShiftIntervalMs = math.max(0, numOr(newCfg.minShiftIntervalMs, cfg.minShiftIntervalMs or 180))
  if cfg.enabled then _disableConflictingShifters() end
  gearboxRetryTimer = 0
  gearboxRetryCount = 0
  refreshGearbox()
  resetState()
  sendState("config")
end

local function shouldShift(gearIndex, rpm)
  local targetRPM = getCurrentShiftTargetRPM(gearIndex)
  if not targetRPM then return false end
  return rpm >= math.max(1000, targetRPM - SHIFT_TRIGGER_LEAD_RPM)
end

local function canRearmShift(gearIndex, rpm)
  if not shiftRearmBlocked then return true end
  -- Once the cooldown settle period is over, allow shifting regardless of RPM.
  -- (RPM never drops during WOT drag, so an RPM-drop check would block forever.)
  if shiftCooldownTimer <= 0 then
    shiftRearmBlocked = false
    return true
  end
  return false
end

local function updateGFX(dt)
  local dtSafe = tonumber(dt) or 0

  -- Retry gearbox detection if powertrain wasn't ready on first call
  if not gearbox and gearboxRetryCount < GEARBOX_RETRY_MAX then
    gearboxRetryTimer = gearboxRetryTimer + dtSafe
    if gearboxRetryTimer >= GEARBOX_RETRY_INTERVAL then
      gearboxRetryTimer = 0
      gearboxRetryCount = gearboxRetryCount + 1
      refreshGearbox()
      if gearbox then sendState("gearbox_retry") end
    end
  end

  if not cfg.enabled then
    lastShiftReason = "disabled"
    statusTimer = statusTimer + dtSafe
    if statusTimer >= 0.25 then
      statusTimer = 0
      sendState("disabled")
    end
    return
  end

  local throttlePct = getThrottlePct()

  if pulseReleaseTimer > 0 then
    pulseReleaseTimer = math.max(0, pulseReleaseTimer - dtSafe)
    if pulseReleaseTimer <= 0 then
      releaseShiftPulse()
    end
  end

  if shiftCooldownTimer > 0 then
    shiftCooldownTimer = math.max(0, shiftCooldownTimer - dtSafe)
  end

  local gearIndex = getGearIndex()
  if pendingShiftTimer > 0 then
    pendingShiftTimer = math.max(0, pendingShiftTimer - dtSafe)
    if pendingTargetGear ~= nil and gearIndex >= pendingTargetGear then
      pendingShiftTimer = 0
      pendingShiftFromGear = nil
      pendingTargetGear = nil
      lastShiftSuccess = true
      lastShiftReason = "shift_success"
      shiftRearmBlocked = true
      shiftCooldownTimer = math.max(shiftCooldownTimer, POST_SHIFT_SETTLE_SEC)
      sendState("shift_confirmed")
    elseif pendingShiftTimer <= 0 then
      pendingShiftFromGear = nil
      pendingTargetGear = nil
      lastShiftSuccess = false
      lastShiftReason = "shift_timeout"
      -- Gear didn't confirm within the window; reset full cooldown so we don't
      -- immediately re-fire a second shift while the transmission is still processing.
      shiftRearmBlocked = true
      shiftCooldownTimer = POST_SHIFT_SETTLE_SEC
    end
  end

  local rpm = getEngineRPM()

  if pendingShiftTimer > 0 then
    lastShiftReason = "shift_pending"
  elseif throttlePct < cfg.minThrottlePct then
    lastShiftReason = "below_throttle_threshold"
  elseif shiftCooldownTimer > 0 then
    lastShiftReason = "shift_cooldown"
  elseif not canRearmShift(gearIndex, rpm) then
    lastShiftReason = "waiting_for_rearm"
  elseif not shouldShift(gearIndex, rpm) then
    if cfg.transmissionType == "powerglide" and gearIndex ~= 1 then
      lastShiftReason = "waiting_for_first_gear"
    elseif cfg.transmissionType == "th400" and gearIndex ~= 1 and gearIndex ~= 2 then
      lastShiftReason = "waiting_for_shift_gear"
    else
      lastShiftReason = "below_shift_rpm"
    end
  else
    local beforeGear = gearIndex
    local requested = requestShiftUp()
    if requested then
      shiftCooldownTimer = math.max(cfg.minShiftIntervalMs / 1000, POST_SHIFT_SETTLE_SEC)
      -- Pending window must outlast the cooldown so "shift_pending" stays active
      -- until the cooldown expires. Prevents a second shift firing if the transmission
      -- is slow to report the gear change (the race condition that caused 1→3 shifts).
      pendingShiftTimer = shiftCooldownTimer + 0.2
      pendingShiftFromGear = beforeGear
      pendingTargetGear = beforeGear + 1
      lastShiftSuccess = false
      lastShiftReason = "shift_requested"
      sendState("shift_requested")
    else
      pendingShiftTimer = 0
      pendingShiftFromGear = nil
      pendingTargetGear = nil
      lastShiftSuccess = false
      lastShiftReason = "no_shift_method_worked"
    end
  end

  statusTimer = statusTimer + dtSafe
  if statusTimer >= 0.2 then
    statusTimer = 0
    sendState("tick")
  end
end

local function init(jbeamData)
  setConfig(jbeamData or {})
end

local function setEnabled(value)
  cfg.enabled = value and true or false
  if not cfg.enabled then
    resetState()
  end
  sendState("enabled")
end

local function onExtensionLoaded()
  _disableConflictingShifters()
  refreshGearbox()
  sendState("loaded")
end

M.init = init
M.onExtensionLoaded = onExtensionLoaded
M.updateGFX = updateGFX
M.setConfig = setConfig
M.setEnabled = setEnabled

return M