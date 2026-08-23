-- Author: DankeQT
-- Standalone GE extension for the 4-Link Analyzer HTML/JS app.
-- Completely independent of launchlabProcessor.lua (ImGui app).
-- Both apps coexist; this one will remain when ImGui is removed.

local M = {}

local jbeamIO = require('jbeam/io')
local _httpsOk, https = pcall(require, 'ssl.https')
local _ltn12Ok, ltn12 = pcall(require, 'ltn12')
local _socketOk, socket = pcall(require, 'socket')

-- ─── Constants ───────────────────────────────────────────────────────────────
local APP_VERSION          = "0.3.11"
local IN_PER_M             = 39.37007874015748
local DEFAULT_TIRE_DIAM_IN = 28.0
local DEFAULT_CG_Z_M       = 0.50
local DEFAULT_WHEELBASE_IN = 101.0
local DEFAULT_LOG_STOP_DISTANCE_M = 402.0
local LOG_TRANSBRAKE_THRESHOLD    = 0.5
local LOG_BRAKE_THRESHOLD         = 0.05
local UPDATER_RELEASE_PAGE        = "https://github.com/DankeQT-Tech/LaunchLab-release/releases/latest"
local UPDATER_TARGET_VPATH        = "/mods/LaunchLab.zip"
local UPDATER_TEMP_VPATH          = "/mods/LaunchLab.update.zip"

-- ─── Settings — adjusted by JS via public API ────────────────────────────────
local cfg = {
  rearTireDiameterIn  = DEFAULT_TIRE_DIAM_IN,
  frontTireDiameterIn = DEFAULT_TIRE_DIAM_IN,
  wheelbaseManualIn   = DEFAULT_WHEELBASE_IN,
  manualRearTire      = false,
  manualFrontTire     = false,
  manualWheelbase     = false,
  useMetric           = false,
  useCogOverride      = false,
  cgY_m               = 0.0,
  cgZ_m               = DEFAULT_CG_Z_M,
  useRLSides          = false,
}

-- ─── Runtime state ───────────────────────────────────────────────────────────
local lastPacket         = nil
local lastCalc           = nil
local lastTuningVars     = nil   -- cached separately so UI always has them even when lastCalc is nil
local _tuningVarsDirty   = true  -- set true whenever vars may have changed; read only then
local _lastVarsFingerprint = nil  -- detect parts changes: fingerprint of tuning var names
local _lastKnownVehicleId = nil  -- detect vehicle switches without a respawn
local _vehicleKey         = nil  -- stable cross-session key: mainPartName_configName
local _lastTCConfig        = nil   -- last TC config JSON; saved to disk, re-sent after respawn
local _lastConverterConfig = nil   -- last converter config JSON; re-sent after respawn
local _lastTwoStepConfig   = nil   -- last two-step config JSON; re-sent after respawn
local _respawnTwoStepResendTimer = nil
local _lltbActive        = false  -- last forwarded LLT state
local _lltbResendTimer   = 0
local _lastBumpTime      = 0.1    -- transbrake bump duration in seconds
local forceRefresh       = false
local injectLastWallT    = 0
local geTickLastWallT    = 0
local _lastDetPrio       = nil
local lastBeamDetect     = nil
local lastBeamDetectVehId = nil
local beamDetectReq      = { vehId = nil, t = -1e9 }
local requestSuspensionBeamDetect  -- forward declaration
local _ensureConverterLoaded       -- forward declaration
local _ensureEcuLoaded             -- forward declaration
local LOG_COLS = {
  "distance_m",
  "shockFL_m",
  "shockFR_m",
  "shockRL_m",
  "shockRR_m",
  "frontTravel_m",
  "rearTravel_m",
  "frontShockVel_mps",
  "rearShockVel_mps",
  "rideFront_m",
  "rideRear_m",
  "antiSquat_pct",
  "icHeight_in",
  "upper_deg",
  "lower_deg",
  "axleSteer_deg",
  "pinion_deg",
  "pitch_deg",
  "speed_mps",
  "frontWheelSpeed_mps",
  "rearWheelSpeed_mps",
  "driveshaft_rpm",
  "throttle_pct",
  "boost_kpa",
  "engineRpm",
  "gear",
  "converterSlip_pct",
  "gLong",
  "brakeInput",
  "nitrous",
}
local logState = {
  active = false,
  paused = false,
  masterEnabled = true,
  autoStartOnTransbrake = true,
  stopOnBrake = true,
  stopOnMissionRestart = true,
  stopAtDistance = true,
  stopDistanceM = DEFAULT_LOG_STOP_DISTANCE_M,
  startWallT = 0,
  lastSampleWallT = nil,
  sampleCount = 0,
  distanceM = 0,
  vehicleId = nil,
  transbrakeArmed = false,
  baselineShockFL = nil,
  baselineShockFR = nil,
  baselineShockRL = nil,
  baselineShockRR = nil,
  prevFrontTravelM = nil,
  prevRearTravelM = nil,
  lastStopReason = nil,
}

-- ─── HTML bridge ─────────────────────────────────────────────────────────────
local _uiSendTimer    = 0
local _uiSendInterval = 1 / 30  -- 30 Hz

-- ─── Math helpers ────────────────────────────────────────────────────────────
local function safeNode(nodes, name)
  if not nodes then return nil end
  local n = nodes[name]
  if not n or n.x == nil or n.y == nil or n.z == nil then return nil end
  return n
end

local function midpoint(a, b)
  return { x = (a.x+b.x)*0.5, y = (a.y+b.y)*0.5, z = (a.z+b.z)*0.5 }
end

local function wheelCenter(nodes, n1, n2)
  local a, b = safeNode(nodes, n1), safeNode(nodes, n2)
  if not a or not b then return nil end
  return midpoint(a, b)
end

local function dist3DIn(a, b)
  local dx, dy, dz = a.x-b.x, a.y-b.y, a.z-b.z
  return math.sqrt(dx*dx + dy*dy + dz*dz) * IN_PER_M
end

local function intersectYZ(p1, p2, p3, p4)
  local x1, y1 = p1.y, p1.z
  local x2, y2 = p2.y, p2.z
  local x3, y3 = p3.y, p3.z
  local x4, y4 = p4.y, p4.z
  local den = (x1-x2)*(y3-y4) - (y1-y2)*(x3-x4)
  if math.abs(den) < 1e-9 then return nil end
  local px = ((x1*y2-y1*x2)*(x3-x4) - (x1-x2)*(x3*y4-y3*x4)) / den
  local py = ((x1*y2-y1*x2)*(y3-y4) - (y1-y2)*(x3*y4-y3*x4)) / den
  if px ~= px or py ~= py then return nil end  -- NaN guard
  return { y = px, z = py }
end

local function angleDegWrapped(a, b)
  local dy, dz = b.y-a.y, b.z-a.z
  local deg = math.deg(math.atan2(dz, dy))
  if deg >  90 then deg = deg - 180 end
  if deg < -90 then deg = deg + 180 end
  return deg
end

local function avg2(a, b)
  if type(a) == "number" and type(b) == "number" then return (a + b) * 0.5 end
  if type(a) == "number" then return a end
  if type(b) == "number" then return b end
  return nil
end

local function transbrakeActive(packet)
  if type(packet) ~= "table" then return false end
  local tb = tonumber(packet.transbrake)
  if tb == nil and type(packet.transbrakeEngaged) == "boolean" then
    tb = packet.transbrakeEngaged and 1 or 0
  end
  return type(tb) == "number" and tb >= LOG_TRANSBRAKE_THRESHOLD
end

local function brakePressed(packet)
  local brake = type(packet) == "table" and tonumber(packet.brakeInput) or nil
  return type(brake) == "number" and brake > LOG_BRAKE_THRESHOLD
end

local function triggerLogUpdate(row)
  if not guihooks then return end
  local payload = {
    active = logState.active,
    paused = logState.paused,
    transbrakeArmed = logState.transbrakeArmed,
    sampleCount = logState.sampleCount,
    distanceM = logState.distanceM,
    cols = LOG_COLS,
    settings = {
      masterEnabled = logState.masterEnabled,
      autoStartOnTransbrake = logState.autoStartOnTransbrake,
      stopOnBrake = logState.stopOnBrake,
      stopOnMissionRestart = logState.stopOnMissionRestart,
      stopAtDistance = logState.stopAtDistance,
      stopDistanceM = logState.stopDistanceM,
    },
  }
  if row then payload.row = row end
  pcall(guihooks.trigger, "LaunchLabLogUpdate", payload)
end

local function resetLogRuntime(vehicleId)
  logState.startWallT = os.clock() or 0
  logState.lastSampleWallT = nil
  logState.sampleCount = 0
  logState.distanceM = 0
  logState.vehicleId = vehicleId
  logState.baselineShockFL = nil
  logState.baselineShockFR = nil
  logState.baselineShockRL = nil
  logState.baselineShockRR = nil
  logState.prevFrontTravelM = nil
  logState.prevRearTravelM = nil
  logState.lastStopReason = nil
end

local function stopLogForReason(reason)
  local wasActive = logState.active or logState.paused or logState.transbrakeArmed
  logState.active = false
  logState.paused = false
  logState.transbrakeArmed = false
  logState.lastSampleWallT = nil
  logState.lastStopReason = reason or "manual"
  if wasActive then
    triggerLogUpdate()
  end
end

local updaterState = {
  currentVersion = APP_VERSION,
  latestVersion = "",
  latestTag = "",
  releaseUrl = UPDATER_RELEASE_PAGE,
  downloadUrl = "",
  status = "idle",
  message = "",
  error = "",
  progress = 0,
  bytesNow = 0,
  bytesTotal = 0,
  speedBps = 0,
  canAutoUpdate = _httpsOk and _ltn12Ok and _socketOk,
  needsReload = false,
  updateAvailable = false,
}

local function _updaterPayload()
  local payload = {}
  for k, v in pairs(updaterState) do payload[k] = v end
  return payload
end

local function triggerUpdaterState()
  if not guihooks then return end
  pcall(guihooks.trigger, "LaunchLabUpdaterState", _updaterPayload())
end

local function _setUpdaterState(status, message, extra)
  if status ~= nil then updaterState.status = status end
  if message ~= nil then updaterState.message = message end
  if extra then
    for k, v in pairs(extra) do
      updaterState[k] = v
    end
  end
  triggerUpdaterState()
end

local function _updaterActiveInstallInfo()
  if not (core_modmanager and core_modmanager.getModDB) then return nil end
  local db = core_modmanager.getModDB('launchlab') or core_modmanager.getModDB('LaunchLab')
  if type(db) ~= "table" then return nil end
  return db
end

local function _updaterIsLaunchLabBasename(basename)
  if type(basename) ~= "string" or basename == "" then return false end
  basename = string.lower(basename)
  return basename == "launchlab"
    or basename == "launchlab.update"
    or string.match(basename, "^launchlab %(%d+%)$") ~= nil
    or string.startswith(basename, "launchlab-v")
end

local function _updaterLaunchLabZipPresent()
  local files = FS:findFiles('/mods', '*', 0, false, false) or {}
  for _, vpath in pairs(files) do
    local lower = string.lower(tostring(vpath or ""))
    local basename = lower:match("([^/]+)%.zip$")
    if basename and _updaterIsLaunchLabBasename(basename) then
      return true
    end
  end
  return false
end

local function _updaterDevInstallPresent()
  local active = _updaterActiveInstallInfo()
  if active then
    local fullpath = string.lower(tostring(active.fullpath or ""))
    local filetype = string.lower(tostring(active.stat and active.stat.filetype or ""))
    if filetype == "dir" then return true end
    if string.find(fullpath, "/mods/unpacked/launchlab", 1, true) then return true end
    if filetype == "file" then return false end
  end
  if _updaterLaunchLabZipPresent() then return false end
  return FS:directoryExists('/mods/unpacked/launchlab') or FS:directoryExists('/mods/unpacked/LaunchLab')
end

local function _updaterHasDownloadBackend()
  return (core_online and core_online.download) or (_httpsOk and _ltn12Ok and _socketOk)
end

local function _refreshUpdaterEligibility()
  updaterState.canAutoUpdate = _updaterHasDownloadBackend() and not _updaterDevInstallPresent()
  if not updaterState.canAutoUpdate and _updaterDevInstallPresent() and updaterState.error == "" then
    updaterState.message = "Unpacked install detected"
  end
end

-- ─── Geometry & payload calculation ─────────────────────────────────────────
-- Returns a browser-ready table directly (no separate _buildUiPayload step).
local function getCgMeters(packet)
  if cfg.useCogOverride then
    return { y = cfg.cgY_m, z = cfg.cgZ_m }
  end
  if packet and type(packet.cog) == "table"
    and type(packet.cog.y) == "number"
    and type(packet.cog.z) == "number" then
    return { y = packet.cog.y, z = packet.cog.z }
  end
  return { y = cfg.cgY_m, z = cfg.cgZ_m }
end

-- ─── Vehicle tuning variables ────────────────────────────────────────────────
-- ─── Presets ─────────────────────────────────────────────────────────────────
local _tunePresets    = nil   -- cached list; nil = not yet loaded
local _presetsDirty   = true  -- send to UI on next tick

local PRESETS_PATH  = "temp/launchlab/presets.json"
local SETTINGS_PATH = "temp/launchlab/settings.json"

-- Persist TC config + log options so they survive Lua reload.
local function _saveSettings()
  pcall(function() FS:directoryCreate('temp/launchlab') end)
  local s = {
    tcConfig      = _lastTCConfig,
    twoStepConfig = _lastTwoStepConfig,
    bumpTime      = _lastBumpTime,
    logMaster            = logState.masterEnabled,
    logAutoStart         = logState.autoStartOnTransbrake,
    logStopOnBrake       = logState.stopOnBrake,
    logStopOnRestart     = logState.stopOnMissionRestart,
    logStopAtDistance    = logState.stopAtDistance,
    logStopDistanceM     = logState.stopDistanceM,
    useMetric            = cfg.useMetric,
  }
  pcall(jsonWriteFile, SETTINGS_PATH, s)
end

local _settingsDirty = true  -- send to UI once after load

local function _loadSettings()
  local ok, s = pcall(jsonReadFile, SETTINGS_PATH)
  if not ok or type(s) ~= "table" then return end
  if type(s.tcConfig)      == "string" then _lastTCConfig      = s.tcConfig      end
  if type(s.twoStepConfig) == "string" then _lastTwoStepConfig = s.twoStepConfig end
  if type(s.bumpTime)      == "number" then _lastBumpTime      = math.max(0.02, math.min(1.0, s.bumpTime)) end
  if type(s.logMaster)         == "boolean" then logState.masterEnabled          = s.logMaster        end
  if type(s.logAutoStart)      == "boolean" then logState.autoStartOnTransbrake  = s.logAutoStart     end
  if type(s.logStopOnBrake)    == "boolean" then logState.stopOnBrake            = s.logStopOnBrake   end
  if type(s.logStopOnRestart)  == "boolean" then logState.stopOnMissionRestart   = s.logStopOnRestart end
  if type(s.logStopAtDistance) == "boolean" then logState.stopAtDistance         = s.logStopAtDistance end
  if type(s.logStopDistanceM)  == "number"  then logState.stopDistanceM          = s.logStopDistanceM end
  if type(s.useMetric)         == "boolean" then cfg.useMetric                   = s.useMetric        end
  _settingsDirty = true
end

local function _ensurePresets()
  if _tunePresets ~= nil then return end
  local ok, data = pcall(jsonReadFile, PRESETS_PATH)
  _tunePresets = (ok and type(data) == "table") and data or {}
  _presetsDirty = true
end

local function _buildVehicleKey()
  local ok, result = pcall(function()
    local pv = core_vehicle_manager and core_vehicle_manager.getPlayerVehicleData()
    if not pv or not pv.config then return nil end
    local main = tostring(pv.config.mainPartName or "unknown")
    local pcf  = type(pv.config.partConfigFilename) == "string" and pv.config.partConfigFilename or ""
    local cfgName = pcf:match("([^/]+)%.pc$") or "default"
    return main .. "_" .. cfgName
  end)
  return (ok and result) or nil
end

local function _presetsPayload()
  _ensurePresets()
  if not _presetsDirty then return nil end
  _presetsDirty = false
  return _tunePresets
end

local function _updaterIsLaunchLabArchive(vpath)
  if type(vpath) ~= "string" then return false end
  local lower = string.lower(vpath)
  local basename = lower:match("([^/]+)%.zip$")
  if not basename then return false end
  return _updaterIsLaunchLabBasename(basename)
end

local function _updaterListLaunchLabArchives()
  local files = FS:findFiles('/mods', '*', -1, false, false) or {}
  local out = {}
  local seen = {}
  for _, vpath in pairs(files) do
    if _updaterIsLaunchLabArchive(vpath) and not seen[vpath] then
      out[#out + 1] = vpath
      seen[vpath] = true
    end
  end
  return out
end

local function _updaterCleanupTemp()
  if FS:fileExists(UPDATER_TEMP_VPATH) then
    FS:removeFile(UPDATER_TEMP_VPATH)
  end
end

local function _updaterDeleteArchive(vpath)
  if type(vpath) ~= "string" or not FS:fileExists(vpath) then return true end
  local _, basename = path.splitWithoutExt(vpath)
  local modname = string.lower(tostring(basename or ""))
  local db = core_modmanager and core_modmanager.getModDB and core_modmanager.getModDB(modname) or nil
  if db and db.fullpath == vpath and core_modmanager.deleteMod then
    local ok = core_modmanager.deleteMod(modname)
    return ok ~= false
  end
  return FS:removeFile(vpath) == 0
end

local function _updaterEnableAutoMount()
  if core_modmanager and core_modmanager.enableAutoMount then
    pcall(core_modmanager.enableAutoMount)
  end
end

local function _updaterFail(message)
  _updaterCleanupTemp()
  _updaterEnableAutoMount()
  _refreshUpdaterEligibility()
  _setUpdaterState("idle", "", {
    error = tostring(message or "Update failed"),
    progress = 0,
    bytesNow = 0,
    bytesTotal = 0,
    speedBps = 0,
    needsReload = false,
  })
end

local function _updaterAbsoluteUrl(baseUrl, location)
  if not location or location == "" then return nil end
  if string.find(location, '^https?://') then return location end
  if string.sub(location, 1, 1) == '/' then
    local origin = string.match(baseUrl or "", '^(https?://[^/]+)')
    if origin then return origin .. location end
  end
  return location
end

local function _updaterResolveRedirects(url, maxHops)
  if not (_httpsOk and _ltn12Ok) then
    return nil, 0, nil, "HTTPS modules unavailable"
  end
  local current = url
  for _ = 1, (maxHops or 6) do
    local _, code, headers, status = https.request({
      url = current,
      method = "HEAD",
      headers = {
        ["user-agent"] = "LaunchLab-Updater/" .. APP_VERSION,
        ["accept"] = "application/octet-stream,*/*;q=0.9",
      },
      sink = ltn12.sink.null()
    })
    code = tonumber(code) or 0
    if code >= 300 and code < 400 then
      local location = headers and (headers.location or headers.Location)
      current = _updaterAbsoluteUrl(current, location)
      if not current then
        return nil, 0, nil, "Redirect without location"
      end
    else
      return current, code, headers, status
    end
  end
  return nil, 0, nil, "Too many redirects"
end

local function _updaterFinalizeInstall(version, tag, downloadUrl)
  _setUpdaterState("installing", "Installing", {
    error = "",
    needsReload = false,
    progress = 1,
  })

  for _, vpath in ipairs(_updaterListLaunchLabArchives()) do
    if vpath ~= UPDATER_TEMP_VPATH and not _updaterDeleteArchive(vpath) then
      return false, "Failed to remove old LaunchLab archive"
    end
  end

  if FS:fileExists(UPDATER_TARGET_VPATH) and not _updaterDeleteArchive(UPDATER_TARGET_VPATH) then
    return false, "Failed to remove previous LaunchLab.zip"
  end

  if FS:renameFile(UPDATER_TEMP_VPATH, UPDATER_TARGET_VPATH) ~= 0 then
    return false, "Failed to move new LaunchLab.zip into mods"
  end

  if core_modmanager and core_modmanager.workOffChangedMod then
    pcall(core_modmanager.workOffChangedMod, UPDATER_TARGET_VPATH, 'added')
  end
  _updaterEnableAutoMount()

  updaterState.latestVersion = tostring(version or updaterState.latestVersion or "")
  updaterState.latestTag = tostring(tag or updaterState.latestTag or "")
  updaterState.downloadUrl = tostring(downloadUrl or updaterState.downloadUrl or "")
  updaterState.currentVersion = updaterState.latestVersion ~= "" and updaterState.latestVersion or updaterState.currentVersion
  updaterState.updateAvailable = false

  _setUpdaterState("idle", "Update installed", {
    error = "",
    progress = 1,
    bytesNow = 0,
    bytesTotal = 0,
    speedBps = 0,
    needsReload = true,
  })
  return true
end

local function _updaterCanUseCoreOnline()
  return core_online
    and core_online.download
    and settings
    and settings.getValue
    and settings.getValue('onlineFeatures') == 'enable'
    and Engine and Engine.Online and Engine.Online.isAuthenticated
    and Engine.Online.isAuthenticated()
end

local function _updaterDownloadBlocking(downloadUrl)
  if not (_httpsOk and _ltn12Ok and _socketOk) then
    return false, "HTTPS download modules unavailable"
  end

  local resolvedUrl, _, headHeaders, headStatus = _updaterResolveRedirects(downloadUrl, 6)
  if not resolvedUrl then
    return false, tostring(headStatus or "Could not resolve update URL")
  end

  local totalBytes = tonumber(headHeaders and (headHeaders["content-length"] or headHeaders["Content-Length"])) or 0
  local nativePath = FS:expandFilename(UPDATER_TEMP_VPATH)
  local fileHandle, fileErr = io.open(nativePath, "wb")
  if not fileHandle then
    return false, "Could not open temp update file: " .. tostring(fileErr)
  end

  local startTime = socket.gettime and socket.gettime() or os.clock()
  local lastPush = startTime
  local bytesNow = 0

  local _, code, _, status = https.request({
    url = resolvedUrl,
    method = "GET",
    headers = {
      ["user-agent"] = "LaunchLab-Updater/" .. APP_VERSION,
      ["accept"] = "application/octet-stream,*/*;q=0.9",
    },
    sink = function(chunk)
      if chunk then
        local okWrite, writeErr = fileHandle:write(chunk)
        if not okWrite then return nil, writeErr or "File write failed" end
        bytesNow = bytesNow + #chunk
        local now = socket.gettime and socket.gettime() or os.clock()
        if now - lastPush >= 0.15 then
          local elapsed = math.max(now - startTime, 0.001)
          _setUpdaterState("downloading", "Downloading", {
            error = "",
            progress = totalBytes > 0 and (bytesNow / totalBytes) or 0,
            bytesNow = bytesNow,
            bytesTotal = totalBytes,
            speedBps = bytesNow / elapsed,
            needsReload = false,
          })
          lastPush = now
        end
      end
      return 1
    end
  })

  fileHandle:close()
  code = tonumber(code) or 0
  local endTime = socket.gettime and socket.gettime() or os.clock()
  local elapsed = math.max(endTime - startTime, 0.001)

  if code ~= 200 then
    return false, "HTTP " .. tostring(code or status or "download error")
  end
  if not FS:fileExists(UPDATER_TEMP_VPATH) then
    return false, "Downloaded file missing"
  end

  _setUpdaterState("downloading", "Downloaded", {
    error = "",
    progress = 1,
    bytesNow = bytesNow,
    bytesTotal = totalBytes,
    speedBps = bytesNow / elapsed,
    needsReload = false,
  })
  return true
end

M.savePresetsJson = function(jsonStr)
  local ok, data = pcall(jsonDecode, jsonStr)
  if not ok or type(data) ~= "table" then return end
  _tunePresets = data
  pcall(function() FS:directoryCreate('temp/launchlab') end)
  pcall(jsonWriteFile, PRESETS_PATH, data)
  _presetsDirty = true
end

M.requestPresets = function()
  -- Called by UI on app start to ensure presets are sent even if dirty flag was already consumed
  _tunePresets = nil  -- force reload from file
  _presetsDirty = true
end

M.saveCsv = function(csvStr)
  pcall(function()
    FS:directoryCreate('temp/launchlab')
    local ts = os.date('%Y%m%d_%H%M%S')
    local path = 'temp/launchlab/launchlab_log_' .. ts .. '.csv'
    local f = io.open(path, 'w')
    if f then
      f:write(csvStr)
      f:close()
    end
  end)
end

local function getTuningVars()
  local ok, playerVehicle = pcall(function()
    return core_vehicle_manager and core_vehicle_manager.getPlayerVehicleData()
  end)
  if not ok or not playerVehicle then return nil end
  local vdata = playerVehicle.vdata
  if not vdata or type(vdata.variables) ~= "table" then return nil end
  -- config.vars holds the actual tuned values (overrides over defaults)
  local cfgVars = (playerVehicle.config and playerVehicle.config.vars) or {}
  local out = {}
  for _, vv in pairs(vdata.variables) do
    if type(vv) == "table" and vv.type == "range" and type(vv.val) == "number" then
      local actual = vv.val
      if type(cfgVars[vv.name]) == "number" then
        actual = cfgVars[vv.name]
      end
      -- Display-scale variants (BeamNG may map internal val range to a different display range)
      local minDis  = type(vv.minDis)  == "number" and vv.minDis  or vv.min
      local maxDis  = type(vv.maxDis)  == "number" and vv.maxDis  or vv.max
      local stepDis = type(vv.stepDis) == "number" and vv.stepDis or vv.step
      -- Compute valDis: map actual from [min,max] into [minDis,maxDis]
      local valDis
      local rng = (vv.max ~= nil and vv.min ~= nil) and (vv.max - vv.min) or 0
      if rng ~= 0 then
        valDis = ((actual - vv.min) / rng) * (maxDis - minDis) + minDis
      else
        valDis = actual
      end
      out[#out + 1] = {
        name        = tostring(vv.name or ""),
        title       = tostring(vv.title or ""),
        description = tostring(vv.description or ""),
        category    = tostring(vv.category or ""),
        val         = actual,
        min         = vv.min,
        max         = vv.max,
        step        = vv.step,
        unit        = tostring(vv.unit or ""),
        valDis      = valDis,
        minDis      = minDis,
        maxDis      = maxDis,
        stepDis     = stepDis,
      }
    end
  end
  return #out > 0 and out or nil
end

local function calculate(packet)
  local nodes = (packet and packet.nodes) or {}
  if not packet or type(nodes) ~= "table" then return nil end

  local RL = wheelCenter(nodes, "rw1ll", "rw1l")
  local RR = wheelCenter(nodes, "rw1rr", "rw1r")
  local FL = wheelCenter(nodes, "fw1ll", "fw1l")
  local FR = wheelCenter(nodes, "fw1rr", "fw1r")

  local rearAxle  = (RL and RR) and midpoint(RL, RR) or nil
  local frontAxle = (FL and FR) and midpoint(FL, FR) or nil
  if not rearAxle then return nil end

  local function toInYZ(n) return { y = n.y*IN_PER_M, z = n.z*IN_PER_M } end

  local rearAx_in  = toInYZ(rearAxle)
  local frontAx_in = frontAxle and toInYZ(frontAxle) or nil

  -- Tire diameters
  local rearDiaIn  = DEFAULT_TIRE_DIAM_IN
  local frontDiaIn = DEFAULT_TIRE_DIAM_IN
  if type(packet.rearWheelRadiusM) == "number" and packet.rearWheelRadiusM > 0 then
    rearDiaIn = (packet.rearWheelRadiusM * 2.0) * IN_PER_M
  end
  if type(packet.frontWheelRadiusM) == "number" and packet.frontWheelRadiusM > 0 then
    frontDiaIn = (packet.frontWheelRadiusM * 2.0) * IN_PER_M
  else
    frontDiaIn = rearDiaIn
  end
  if cfg.manualRearTire  then rearDiaIn  = cfg.rearTireDiameterIn  end
  if cfg.manualFrontTire then frontDiaIn = cfg.frontTireDiameterIn end

  local rearRadiusIn  = rearDiaIn  * 0.5
  local frontRadiusIn = frontDiaIn * 0.5

  local groundZ_in = rearAx_in.z - rearRadiusIn
  local function Z0(p) return { y = p.y, z = p.z - groundZ_in } end

  local rearWheelCenter  = Z0(rearAx_in)
  local frontWheelCenter = frontAx_in and Z0(frontAx_in) or nil

  local wheelbaseAutoIn = frontWheelCenter and (frontWheelCenter.y - rearWheelCenter.y) or nil
  local wheelbaseIn = (cfg.manualWheelbase and cfg.wheelbaseManualIn)
                   or (wheelbaseAutoIn or cfg.wheelbaseManualIn)

  local y0 = rearWheelCenter.y
  local function shiftY(p) if not p then return nil end return { y = p.y-y0, z = p.z } end

  rearWheelCenter  = shiftY(rearWheelCenter)
  frontWheelCenter = shiftY(frontWheelCenter)

  local cgM = getCgMeters(packet)
  if (not cgM.y) or math.abs(cgM.y) < 1e-9 then
    cgM = { y = (wheelbaseIn * 0.5) / IN_PER_M, z = cgM.z }
  end
  local cg_in = { y = cgM.y*IN_PER_M, z = cgM.z*IN_PER_M }
  local cg0   = shiftY(Z0(cg_in))

  -- Driveshaft
  local dsFrom, dsTo = nil, nil
  do
    local ds = type(packet.driveshaftNodes) == "table" and packet.driveshaftNodes or nil
    local fromKey = (ds and type(ds.from) == "string") and ds.from or "tra1"
    local toKey   = (ds and type(ds.to)   == "string") and ds.to   or "ax3"
    local pFrom = safeNode(nodes, fromKey)
    local pTo   = safeNode(nodes, toKey)
    if pFrom and pTo then
      dsFrom = shiftY(Z0(toInYZ(pFrom)))
      dsTo   = shiftY(Z0(toInYZ(pTo)))
    end
  end

  -- Bar geometry helpers
  local function ptsSide(rx2, ax4, rx1, axsh)
    return shiftY(Z0(toInYZ(rx2))), shiftY(Z0(toInYZ(ax4))),
           shiftY(Z0(toInYZ(rx1))), shiftY(Z0(toInYZ(axsh)))
  end
  local function buildSideGeom(rx2, ax4, rx1, axsh)
    if not (rx2 and ax4 and rx1 and axsh) then return nil end
    local sUc, sUa, sLc, sLa = ptsSide(rx2, ax4, rx1, axsh)
    if not (sUc and sUa and sLc and sLa) then return nil end
    return {
      Uc = sUc, Ua = sUa, Lc = sLc, La = sLa,
      upperLenIn = dist3DIn(rx2, ax4),
      lowerLenIn = dist3DIn(rx1, axsh),
      upperDeg   = angleDegWrapped(sUc, sUa),
      lowerDeg   = angleDegWrapped(sLc, sLa),
      ic         = intersectYZ(sUc, sUa, sLc, sLa),
    }
  end

  local side, Uc, Ua, Lc, La = nil, nil, nil, nil, nil
  local upperLenIn, lowerLenIn, upperDeg, lowerDeg = nil, nil, nil, nil
  local _detPrio = nil  -- which priority set the geometry
  local sel    = type(packet.launchlabSel)    == "table" and packet.launchlabSel    or nil
  local barPts = type(packet.launchlabBarPts) == "table" and packet.launchlabBarPts or nil

  -- Priority 1: beam-detected bar points
  if barPts then
    local ul, ur = barPts.upperL, barPts.upperR
    local ll, lr = barPts.lowerL, barPts.lowerR
    local haveL = ul and ul.chassis and ul.axle and ll and ll.chassis and ll.axle
    local haveR = ur and ur.chassis and ur.axle and lr and lr.chassis and lr.axle
    if haveL or haveR then
      side = haveL and "L" or "R"
      if side == "L" then
        Uc, Ua, Lc, La = ptsSide(ul.chassis, ul.axle, ll.chassis, ll.axle)
        upperLenIn = dist3DIn(ul.chassis, ul.axle)
        lowerLenIn = dist3DIn(ll.chassis, ll.axle)
      else
        Uc, Ua, Lc, La = ptsSide(ur.chassis, ur.axle, lr.chassis, lr.axle)
        upperLenIn = dist3DIn(ur.chassis, ur.axle)
        lowerLenIn = dist3DIn(lr.chassis, lr.axle)
      end
      upperDeg = angleDegWrapped(Uc, Ua)
      lowerDeg = angleDegWrapped(Lc, La)
      _detPrio = "1:barPts"
    end
  end

  -- Priority 2: explicit node selection
  local selOtherSideGeom = nil  -- for storing the other side from sel.otherSide
  if (not side) and sel and sel.rx2 and sel.ax4 and sel.rx1 and sel.axsh then
    local rx2  = safeNode(nodes, sel.rx2)
    local ax4  = safeNode(nodes, sel.ax4)
    local rx1  = safeNode(nodes, sel.rx1)
    local axsh = safeNode(nodes, sel.axsh)
    if rx2 and ax4 and rx1 and axsh then
      side = sel.side or "L"
      Uc, Ua, Lc, La = ptsSide(rx2, ax4, rx1, axsh)
      upperLenIn = dist3DIn(rx2, ax4)
      lowerLenIn = dist3DIn(rx1, axsh)
      upperDeg   = angleDegWrapped(Uc, Ua)
      lowerDeg   = angleDegWrapped(Lc, La)
      _detPrio = "2:sel(" .. tostring(sel.rx2) .. "," .. tostring(sel.ax4) .. "," .. tostring(sel.rx1) .. "," .. tostring(sel.axsh) .. ")"
    end
    -- Build the other side if available
    local os = sel.otherSide
    if os and os.rx2 and os.ax4 and os.rx1 and os.axsh then
      local oRx2  = safeNode(nodes, os.rx2)
      local oAx4  = safeNode(nodes, os.ax4)
      local oRx1  = safeNode(nodes, os.rx1)
      local oAxsh = safeNode(nodes, os.axsh)
      if oRx2 and oAx4 and oRx1 and oAxsh then
        selOtherSideGeom = buildSideGeom(oRx2, oAx4, oRx1, oAxsh)
        selOtherSideGeom._side = os.side
      end
    end
  end

  -- Priority 2.5: Adjustable4Link external mod (flrx* chassis + flax4*/flaxsh* axle)
  if not side then
    local flrx2l  = safeNode(nodes,"flrx2l");  local flax4l  = safeNode(nodes,"flax4l")
    local flrx1l  = safeNode(nodes,"flrx1l");  local flaxshl = safeNode(nodes,"flaxshl")
    local flrx2r  = safeNode(nodes,"flrx2r");  local flax4r  = safeNode(nodes,"flax4r")
    local flrx1r  = safeNode(nodes,"flrx1r");  local flaxshr = safeNode(nodes,"flaxshr")
    local haveFL  = flrx2l and flax4l and flrx1l and flaxshl
    local haveFR  = flrx2r and flax4r and flrx1r and flaxshr
    if haveFL or haveFR then
      side = haveFL and "L" or "R"
      if haveFL then
        Uc, Ua, Lc, La = ptsSide(flrx2l, flax4l, flrx1l, flaxshl)
        upperLenIn = dist3DIn(flrx2l, flax4l);  lowerLenIn = dist3DIn(flrx1l, flaxshl)
      else
        Uc, Ua, Lc, La = ptsSide(flrx2r, flax4r, flrx1r, flaxshr)
        upperLenIn = dist3DIn(flrx2r, flax4r);  lowerLenIn = dist3DIn(flrx1r, flaxshr)
      end
      upperDeg = angleDegWrapped(Uc, Ua);  lowerDeg = angleDegWrapped(Lc, La)
      _detPrio = "2.5:Adj4Link"
    end
  end

  -- Priority 2.6: Race Truck on Back Half Frame (4LinkUpper* chassis + flax4*/flaxsh* axle)
  if not side then
    local bhUR = safeNode(nodes,"4LinkUpperRight"); local bhAR = safeNode(nodes,"flax4r")
    local bhLR = safeNode(nodes,"4LinkLowerRight"); local bhSR = safeNode(nodes,"flaxshr")
    local bhUL = safeNode(nodes,"4LinkUpperLeft");  local bhAL = safeNode(nodes,"flax4l")
    local bhLL = safeNode(nodes,"4LinkLowerLeft");  local bhSL = safeNode(nodes,"flaxshl")
    local haveBHL = bhUL and bhAL and bhLL and bhSL
    local haveBHR = bhUR and bhAR and bhLR and bhSR
    if haveBHL or haveBHR then
      side = haveBHL and "L" or "R"
      if haveBHL then
        Uc, Ua, Lc, La = ptsSide(bhUL, bhAL, bhLL, bhSL)
        upperLenIn = dist3DIn(bhUL, bhAL);  lowerLenIn = dist3DIn(bhLL, bhSL)
      else
        Uc, Ua, Lc, La = ptsSide(bhUR, bhAR, bhLR, bhSR)
        upperLenIn = dist3DIn(bhUR, bhAR);  lowerLenIn = dist3DIn(bhLR, bhSR)
      end
      upperDeg = angleDegWrapped(Uc, Ua);  lowerDeg = angleDegWrapped(Lc, La)
      _detPrio = "2.6:BackHalf"
    end
  end

  -- Priority 2.7: Pro Drag 4-Link (axsr1l/r are the upper link axle ends)
  if not side then
    local pd_rx2l  = safeNode(nodes,"rx2l");   local pd_axsr1l = safeNode(nodes,"axsr1l")
    local pd_rx1l  = safeNode(nodes,"rx1l");   local pd_axshl  = safeNode(nodes,"axshl")
    local pd_rx2r  = safeNode(nodes,"rx2r");   local pd_axsr1r = safeNode(nodes,"axsr1r")
    local pd_rx1r  = safeNode(nodes,"rx1r");   local pd_axshr  = safeNode(nodes,"axshr")
    local pdL = pd_rx2l and pd_axsr1l and pd_rx1l and pd_axshl
    local pdR = pd_rx2r and pd_axsr1r and pd_rx1r and pd_axshr
    if pdL or pdR then
      side = pdL and "L" or "R"
      if pdL then
        Uc, Ua, Lc, La = ptsSide(pd_rx2l, pd_axsr1l, pd_rx1l, pd_axshl)
        upperLenIn = dist3DIn(pd_rx2l, pd_axsr1l);  lowerLenIn = dist3DIn(pd_rx1l, pd_axshl)
      else
        Uc, Ua, Lc, La = ptsSide(pd_rx2r, pd_axsr1r, pd_rx1r, pd_axshr)
        upperLenIn = dist3DIn(pd_rx2r, pd_axsr1r);  lowerLenIn = dist3DIn(pd_rx1r, pd_axshr)
      end
      upperDeg = angleDegWrapped(Uc, Ua);  lowerDeg = angleDegWrapped(Lc, La)
      _detPrio = "2.7:ProDrag"
    end
  end

  -- Priority 2.8: Slammed 4-Link (axsr1+axsr12 single nodes, rx12r = left upper chassis)
  if not side then
    local sl_axsr12 = safeNode(nodes,"axsr12")
    local sl_rx12r  = safeNode(nodes,"rx12r")
    if sl_axsr12 and sl_rx12r then
      -- Right side: rx2r→axsr1, Left side: rx12r→axsr12
      local sl_rx2r  = safeNode(nodes,"rx2r"); local sl_axsr1  = safeNode(nodes,"axsr1")
      local sl_rx1r  = safeNode(nodes,"rx1r"); local sl_axshr  = safeNode(nodes,"axshr")
      local sl_rx1l  = safeNode(nodes,"rx1l"); local sl_axshl  = safeNode(nodes,"axshl")
      local haveR = sl_rx2r and sl_axsr1 and sl_rx1r and sl_axshr
      local haveL = sl_rx12r and sl_axsr12 and sl_rx1l and sl_axshl
      if haveR or haveL then
        side = haveR and "R" or "L"
        if haveR then
          Uc, Ua, Lc, La = ptsSide(sl_rx2r, sl_axsr1, sl_rx1r, sl_axshr)
          upperLenIn = dist3DIn(sl_rx2r, sl_axsr1); lowerLenIn = dist3DIn(sl_rx1r, sl_axshr)
        else
          Uc, Ua, Lc, La = ptsSide(sl_rx12r, sl_axsr12, sl_rx1l, sl_axshl)
          upperLenIn = dist3DIn(sl_rx12r, sl_axsr12); lowerLenIn = dist3DIn(sl_rx1l, sl_axshl)
        end
        upperDeg = angleDegWrapped(Uc, Ua);  lowerDeg = angleDegWrapped(Lc, La)
        _detPrio = "2.8:Slammed"
      end
    end
  end

  -- Priority 2.9: AFM 4-Link (axsr1 single node, no L/R suffix, right side only)
  if not side then
    local afm_axsr1 = safeNode(nodes,"axsr1")
    if afm_axsr1 and not safeNode(nodes,"axsr1r") and not safeNode(nodes,"axsr12") then
      local afm_rx2r  = safeNode(nodes,"rx2r")
      local afm_rx1r  = safeNode(nodes,"rx1r")
      local afm_axshr = safeNode(nodes,"axshr")
      if afm_rx2r and afm_rx1r and afm_axshr then
        side = "R"
        Uc, Ua, Lc, La = ptsSide(afm_rx2r, afm_axsr1, afm_rx1r, afm_axshr)
        upperLenIn = dist3DIn(afm_rx2r, afm_axsr1); lowerLenIn = dist3DIn(afm_rx1r, afm_axshr)
        upperDeg = angleDegWrapped(Uc, Ua);  lowerDeg = angleDegWrapped(Lc, La)
        _detPrio = "2.9:AFM"
      end
    end
  end

  -- Priority 3: well-known node names
  if not side then
    local rx2l  = safeNode(nodes,"rx2l")  or safeNode(nodes,"flrx2l") or safeNode(nodes,"f6ll") or safeNode(nodes,"f6l") or safeNode(nodes,"f6L")
    local ax4l  = safeNode(nodes,"ax4l")  or safeNode(nodes,"flax4l")
    local rx1l  = safeNode(nodes,"rx1l")  or safeNode(nodes,"flrx1l") or safeNode(nodes,"rs2l")
    local axshl = safeNode(nodes,"ax3l")  or safeNode(nodes,"axshl")  or safeNode(nodes,"flaxshl")
    local rx2r  = safeNode(nodes,"rx2r")  or safeNode(nodes,"flrx2r") or safeNode(nodes,"f6rr") or safeNode(nodes,"f6r") or safeNode(nodes,"f6R")
    local ax4r  = safeNode(nodes,"ax4r")  or safeNode(nodes,"flax4r")
    local rx1r  = safeNode(nodes,"rx1r")  or safeNode(nodes,"flrx1r") or safeNode(nodes,"rs2r")
    local axshr = safeNode(nodes,"ax3r")  or safeNode(nodes,"axshr")  or safeNode(nodes,"flaxshr")
    local haveL = rx2l and ax4l and rx1l and axshl
    local haveR = rx2r and ax4r and rx1r and axshr
    if haveL or haveR then
      side = haveL and "L" or "R"
      if haveL then
        Uc, Ua, Lc, La = ptsSide(rx2l, ax4l, rx1l, axshl)
        upperLenIn = dist3DIn(rx2l, ax4l);  lowerLenIn = dist3DIn(rx1l, axshl)
      else
        Uc, Ua, Lc, La = ptsSide(rx2r, ax4r, rx1r, axshr)
        upperLenIn = dist3DIn(rx2r, ax4r);  lowerLenIn = dist3DIn(rx1r, axshr)
      end
      upperDeg = angleDegWrapped(Uc, Ua);  lowerDeg = angleDegWrapped(Lc, La)
      _detPrio = "3:Standard"
    end
  end

  if _detPrio ~= _lastDetPrio then
    log("I", "launchlab.geo", "detection: prio=" .. tostring(_detPrio) .. " side=" .. tostring(side) .. " sel=" .. tostring(sel and sel.rx2 or "nil"))
    _lastDetPrio = _detPrio
  end

  local ic = (Uc and Ua and Lc and La) and intersectYZ(Uc, Ua, Lc, La) or nil

  -- Build both-side geometry
  local sideGeom = { L = nil, R = nil }
  if barPts then
    local ul, ur, ll, lr = barPts.upperL, barPts.upperR, barPts.lowerL, barPts.lowerR
    if ul and ul.chassis and ul.axle and ll and ll.chassis and ll.axle then
      sideGeom.L = buildSideGeom(ul.chassis, ul.axle, ll.chassis, ll.axle)
    end
    if ur and ur.chassis and ur.axle and lr and lr.chassis and lr.axle then
      sideGeom.R = buildSideGeom(ur.chassis, ur.axle, lr.chassis, lr.axle)
    end
  end
  if side and Uc and Ua and Lc and La and not sideGeom[side] then
    sideGeom[side] = { Uc=Uc, Ua=Ua, Lc=Lc, La=La,
      upperLenIn=upperLenIn, lowerLenIn=lowerLenIn, upperDeg=upperDeg, lowerDeg=lowerDeg, ic=ic }
  end
  -- Insert other-side geometry from sel.otherSide if available
  if selOtherSideGeom and selOtherSideGeom._side and not sideGeom[selOtherSideGeom._side] then
    local oSide = selOtherSideGeom._side
    selOtherSideGeom._side = nil
    sideGeom[oSide] = selOtherSideGeom
  end
  if not (sideGeom.L or sideGeom.R) then sideGeom = nil end

  -- IC for anti-squat (averaged L+R when both available and useRLSides)
  local icForAntiSquat = ic
  if type(sideGeom) == "table" then
    local lIc = sideGeom.L and sideGeom.L.ic
    local rIc = sideGeom.R and sideGeom.R.ic
    if cfg.useRLSides and lIc and rIc
      and type(lIc.y) == "number" and type(rIc.y) == "number" then
      icForAntiSquat = { y = (lIc.y+rIc.y)*0.5, z = (lIc.z+rIc.z)*0.5 }
    elseif lIc then icForAntiSquat = lIc
    elseif rIc then icForAntiSquat = rIc
    end
  end

  local antiSquatAtCogPct = nil
  if icForAntiSquat and cg0 and cg0.z and cg0.z > 1e-6 then
    local dy = icForAntiSquat.y
    if math.abs(dy) > 1e-6 then
      local slope = icForAntiSquat.z / dy
      if cg0.y and math.abs(cg0.y) > 1e-6 then
        antiSquatAtCogPct = (slope * cg0.y / cg0.z) * 100.0
      end
    end
  end

  local icM = icForAntiSquat or ic
  local icLengthIn = (type(icM) == "table" and type(icM.y) == "number") and icM.y or nil
  local icHeightIn = (type(icM) == "table" and type(icM.z) == "number") and icM.z or nil

  local separationIn = (Ua and La) and math.abs(Ua.z - La.z) or nil
  local axleSteerDeg = nil
  if RL and RR then
    local dx, dy2 = RR.x-RL.x, RR.y-RL.y
    axleSteerDeg = math.deg(math.atan2(dy2, dx))
    if axleSteerDeg >  90 then axleSteerDeg = axleSteerDeg - 180 end
    if axleSteerDeg < -90 then axleSteerDeg = axleSteerDeg + 180 end
  end

  local frontPct, rearPct = nil, nil
  local massKg = tonumber(packet.massKg)
  if massKg and type(packet.weightFrontFrac) == "number" and type(packet.weightRearFrac) == "number" then
    frontPct = packet.weightFrontFrac * 100.0
    rearPct  = packet.weightRearFrac  * 100.0
  end
  if (not frontPct) and cg0 and wheelbaseIn and wheelbaseIn > 1e-6 then
    local f = math.max(0, math.min(1, cg0.y / wheelbaseIn))
    frontPct = f * 100.0;  rearPct = (1-f) * 100.0
  end

  -- Helper: extract {y,z} for browser serialisation
  local function pt(p)
    if type(p) ~= "table" then return nil end
    return { y = p.y or 0, z = p.z or 0 }
  end
  local function sgfmt(g)
    if not g then return nil end
    return { Uc=pt(g.Uc), Ua=pt(g.Ua), Lc=pt(g.Lc), La=pt(g.La), ic=pt(g.ic),
      upperLenIn=g.upperLenIn, lowerLenIn=g.lowerLenIn, upperDeg=g.upperDeg, lowerDeg=g.lowerDeg }
  end

  local susp = type(packet.suspBeamLen) == "table" and packet.suspBeamLen or {}

  return {
    hasData          = true,
    vehicleId        = packet.vehicleId,
    side             = side,
    antiSquatPct     = antiSquatAtCogPct,
    icLengthIn       = icLengthIn,
    icHeightIn       = icHeightIn,
    pinionAngleDeg   = tonumber(packet.pinionAngleDeg),
    wheelbaseIn      = wheelbaseIn,
    massKg           = massKg,
    frontPct         = frontPct,
    rearPct          = rearPct,
    upperLenIn       = upperLenIn,
    lowerLenIn       = lowerLenIn,
    upperDeg         = upperDeg,
    lowerDeg         = lowerDeg,
    separationIn     = separationIn,
    axleSteerDeg     = axleSteerDeg,
    pitchDeg         = tonumber(packet.pitchDeg),
    rearRadiusIn     = rearRadiusIn,
    frontRadiusIn    = frontRadiusIn,
    Uc               = pt(Uc),
    Ua               = pt(Ua),
    Lc               = pt(Lc),
    La               = pt(La),
    cg0              = pt(cg0),
    autoCogOk        = packet.autoCogOk,
    cogMethod        = packet.cogMethod,
    launchlabSel     = packet.launchlabSel,
    _detPrio         = _detPrio,
    ic               = pt(icForAntiSquat or ic),
    dsFrom           = pt(dsFrom),
    dsTo             = pt(dsTo),
    sideGeomL        = sgfmt(sideGeom and sideGeom.L),
    sideGeomR        = sgfmt(sideGeom and sideGeom.R),
    speedMS          = tonumber(packet.speedMS),
    throttleInput    = tonumber(packet.throttleInput),
    throttleSource   = packet.throttleSource,
    boostKPa         = tonumber(packet.boostKPa),
    boostSource      = packet.boostSource,
    engineRpm        = tonumber(packet.engineRpm),
    gearIndex        = packet.gearIndex,
    shockFL_m        = tonumber(susp.frontL),
    shockFR_m        = tonumber(susp.frontR),
    shockRL_m        = tonumber(susp.rearL),
    shockRR_m        = tonumber(susp.rearR),
    rideHeightFrontM = tonumber(packet.rideHeightFrontM),
    rideHeightRearM  = tonumber(packet.rideHeightRearM),
    tuningVars       = getTuningVars(),
    presets          = _presetsPayload(),
  }
end

-- ─── Collector injection ─────────────────────────────────────────────────────
local function deriveShockMetrics(packet, dt)
  local susp = type(packet.suspBeamLen) == "table" and packet.suspBeamLen or {}
  local shockFL = tonumber(susp.frontL)
  local shockFR = tonumber(susp.frontR)
  local shockRL = tonumber(susp.rearL)
  local shockRR = tonumber(susp.rearR)

  if type(shockFL) == "number" and logState.baselineShockFL == nil then logState.baselineShockFL = shockFL end
  if type(shockFR) == "number" and logState.baselineShockFR == nil then logState.baselineShockFR = shockFR end
  if type(shockRL) == "number" and logState.baselineShockRL == nil then logState.baselineShockRL = shockRL end
  if type(shockRR) == "number" and logState.baselineShockRR == nil then logState.baselineShockRR = shockRR end

  local frontTravelM = avg2(
    (type(shockFL) == "number" and type(logState.baselineShockFL) == "number") and (shockFL - logState.baselineShockFL) or nil,
    (type(shockFR) == "number" and type(logState.baselineShockFR) == "number") and (shockFR - logState.baselineShockFR) or nil
  )
  local rearTravelM = avg2(
    (type(shockRL) == "number" and type(logState.baselineShockRL) == "number") and (shockRL - logState.baselineShockRL) or nil,
    (type(shockRR) == "number" and type(logState.baselineShockRR) == "number") and (shockRR - logState.baselineShockRR) or nil
  )

  local frontShockVel = nil
  local rearShockVel = nil
  if type(dt) == "number" and dt > 1e-6 then
    if type(frontTravelM) == "number" and type(logState.prevFrontTravelM) == "number" then
      frontShockVel = (frontTravelM - logState.prevFrontTravelM) / dt
    end
    if type(rearTravelM) == "number" and type(logState.prevRearTravelM) == "number" then
      rearShockVel = (rearTravelM - logState.prevRearTravelM) / dt
    end
  end

  logState.prevFrontTravelM = type(frontTravelM) == "number" and frontTravelM or nil
  logState.prevRearTravelM = type(rearTravelM) == "number" and rearTravelM or nil

  return {
    shockFL_m = shockFL,
    shockFR_m = shockFR,
    shockRL_m = shockRL,
    shockRR_m = shockRR,
    frontTravel_m = frontTravelM,
    rearTravel_m = rearTravelM,
    frontShockVel_mps = frontShockVel,
    rearShockVel_mps = rearShockVel,
  }
end

local function buildLogRow(packet, now, shock)
  if type(packet) ~= "table" then return nil end
  shock = type(shock) == "table" and shock or {}
  local throttleInput = tonumber(packet.throttleInput)
  -- Reuse the cached geometry result when available (same vehicleId).
  -- calculate() is expensive (IC math, all priority checks) and is also called
  -- from onUpdate; no need to run it a second time for the same packet.
  local calc
  if lastCalc and type(lastCalc) == "table" and lastCalc.vehicleId == packet.vehicleId then
    calc = lastCalc
  else
    local ok, res = pcall(calculate, packet)
    if ok then calc = res; lastCalc = res end
  end
  return {
    t = math.max(0, (now or 0) - (logState.startWallT or 0)),
    distance_m = logState.distanceM,
    shockFL_m = shock.shockFL_m,
    shockFR_m = shock.shockFR_m,
    shockRL_m = shock.shockRL_m,
    shockRR_m = shock.shockRR_m,
    frontTravel_m = shock.frontTravel_m,
    rearTravel_m = shock.rearTravel_m,
    frontShockVel_mps = shock.frontShockVel_mps,
    rearShockVel_mps = shock.rearShockVel_mps,
    rideFront_m = tonumber(packet.rideHeightFrontM),
    rideRear_m = tonumber(packet.rideHeightRearM),
    antiSquat_pct = calc and tonumber(calc.antiSquatPct) or nil,
    icHeight_in = calc and tonumber(calc.icHeightIn) or nil,
    upper_deg = calc and tonumber(calc.upperDeg) or nil,
    lower_deg = calc and tonumber(calc.lowerDeg) or nil,
    axleSteer_deg = calc and tonumber(calc.axleSteerDeg) or nil,
    pinion_deg = tonumber(packet.pinionAngleDeg),
    pitch_deg = tonumber(packet.pitchDeg),
    speed_mps = tonumber(packet.speedMS),
    frontWheelSpeed_mps = tonumber(packet.frontWheelSpeedMS),
    rearWheelSpeed_mps = tonumber(packet.rearWheelSpeedMS),
    driveshaft_rpm = tonumber(packet.driveshaftRpm),
    throttle_pct = throttleInput and (throttleInput * 100.0) or nil,
    boost_kpa = tonumber(packet.boostKPa),
    engineRpm = tonumber(packet.engineRpm),
    gear = packet.gearIndex,
    converterSlip_pct = tonumber(packet.converterSlipPct),
    gLong = tonumber(packet.gLong),
    brakeInput = tonumber(packet.brakeInput),
    nitrous      = tonumber(packet.nitrousActive),
  }
end

local function sampleLog(packet)
  if not logState.active or logState.paused or type(packet) ~= "table" then return end

  local vehicleId = packet.vehicleId
  if logState.vehicleId ~= vehicleId then
    resetLogRuntime(vehicleId)
  end

  local now = os.clock() or 0
  local dt = nil
  if logState.lastSampleWallT then
    dt = now - logState.lastSampleWallT
    if dt > 0 then
      -- Always accumulate distance, but clamp dt so a single stutter frame
      -- (e.g. loading pause > 0.5 s) doesn't produce an unrealistic distance spike.
      logState.distanceM = logState.distanceM + math.abs(tonumber(packet.speedMS) or 0) * math.min(dt, 0.5)
      -- Suppress shock velocity for stutter frames — the large dt would yield
      -- unrealistically small velocity values that pollute the shock data.
      if dt >= 0.5 then dt = nil end
    else
      dt = nil
    end
  end
  local shock = deriveShockMetrics(packet, dt)
  logState.lastSampleWallT = now
  logState.sampleCount = logState.sampleCount + 1
  triggerLogUpdate(buildLogRow(packet, now, shock))

  if logState.stopAtDistance then
    local stopDistanceM = tonumber(logState.stopDistanceM) or DEFAULT_LOG_STOP_DISTANCE_M
    if stopDistanceM < 1 then stopDistanceM = 1 end
    if logState.distanceM >= stopDistanceM then
      logState.active = false
      logState.paused = false
      logState.lastStopReason = "distance"
      triggerLogUpdate()
    end
  end
end

local function ensureCollectorLoaded()
  local now = os.clock() or 0
  if (now - injectLastWallT) < 0.5 then return end
  injectLastWallT = now
  if not (be and be.getPlayerVehicle) then return end
  local veh = be:getPlayerVehicle(0)
  if not veh then return end
  veh:queueLuaCommand([[
    if extensions and extensions.load then
      if not extensions.launchlabCollector then
        local ok, err = pcall(function() extensions.load("launchlabCollector") end)
        if not ok then
          log("E", "launchlabCollector", "LOAD FAILED: " .. tostring(err))
        elseif extensions.launchlabCollector then
          log("I", "launchlabCollector", "loaded OK")
        else
          log("W", "launchlabCollector", "load returned ok but extension not present")
        end
      end
    end
  ]])
end

local function requestCollectorTick(dt)
  -- Poll only while paused (dt ~ 0) so geometry updates even when stopped
  local pausedLike = (type(dt) ~= "number") or (math.abs(dt) <= 1e-6)
  if not pausedLike then return end
  local now = os.clock() or 0
  if (now - geTickLastWallT) < 0.05 then return end
  geTickLastWallT = now
  if not (be and be.getPlayerVehicle) then return end
  local veh = be:getPlayerVehicle(0)
  if not veh then return end
  veh:queueLuaCommand([[
    if extensions and extensions.launchlabCollector and extensions.launchlabCollector.tryCollectNow then
      extensions.launchlabCollector.tryCollectNow("ge_tick_paused")
    end
  ]])
end

requestSuspensionBeamDetect = function(force)
  if not (be and be.getPlayerVehicle) then return end
  local veh = be:getPlayerVehicle(0)
  if not veh then return end
  local vehId = (lastPacket and lastPacket.vehicleId) or -1
  local now = os.clock() or 0
  if (not force) and beamDetectReq.vehId == vehId and (now - beamDetectReq.t) < 1.5 then return end
  beamDetectReq.vehId = vehId
  beamDetectReq.t = now
  veh:queueLuaCommand([[
    if extensions and extensions.launchlabCollector and extensions.launchlabCollector.detectSuspensionBeams then
      extensions.launchlabCollector.detectSuspensionBeams()
    end
  ]])
end

-- ─── Packet handlers (broadcast from launchlabCollector via extensions.hook) ──
-- TC state forwarded from vehicle extension → UI
local lastTCState        = nil
local lastConverterState = nil  -- {hasConverter=bool, reason=string}
local lastConverterLive  = nil  -- live telemetry from launchlabConverterVeh
local lastEngineData     = nil  -- engine torque curve data (low-frequency)
local lastEcuState       = nil  -- {hasEngine, origMaxRPM, origMaxTorqueNm, idleRPM, ...}
function M.onLaunchlabTCState(data)
  if type(data) ~= "table" then return end
  lastTCState = data
end

function M.onLaunchlabConverterState(data)
  if type(data) ~= "table" then return end
  lastConverterState = data
end

function M.onLaunchlabConverterLive(data)
  if type(data) ~= "table" then return end
  -- Inject GE-side patch info so the debug box can verify the new code is active
  data.gePatchVer = 2
  lastConverterLive = data
end

function M.onLaunchlabEngineData(data)
  if type(data) ~= "table" then return end
  lastEngineData = data
end

function M.onLaunchlabDataCollected(data)
  if type(data) ~= "table" then return end
  data.nodes   = data.nodes   or {}
  data.missing = data.missing or {}
  local reason = tostring(data.reason or "")
  if reason == "collector_loaded"
    or reason == "collector_NOT_loaded"
    or reason == "no_extensions_load"
    or reason:match("^inject_error:")
    or reason == "collector_error" then
    return
  end
  lastPacket = data
  if data.vehicleId ~= lastBeamDetectVehId then
    lastBeamDetect = nil
    lastBeamDetectVehId = data.vehicleId
    requestSuspensionBeamDetect(true)
  end
  if data.vehicleId ~= _lastKnownVehicleId then
    _lastKnownVehicleId  = data.vehicleId
    _vehicleKey          = _buildVehicleKey()
    _tuningVarsDirty     = true
    _lastVarsFingerprint = nil
    -- Clear stale converter/ECU state so the new vehicle doesn't briefly
    -- inherit stale data from the previous vehicle.
    lastConverterState   = nil
    lastConverterLive    = nil
    lastEngineData       = nil
    lastEcuState         = nil
  elseif lastBeamDetect == nil then
    requestSuspensionBeamDetect(false)
  end
  forceRefresh = true

  local prevTransbrakeArmed = logState.transbrakeArmed
  if logState.masterEnabled and not logState.active then
    if logState.autoStartOnTransbrake then
      if transbrakeActive(data) then
        logState.transbrakeArmed = true
      elseif logState.transbrakeArmed then
        M.startLog("transbrake_release")
        logState.transbrakeArmed = false
      end
    else
      logState.transbrakeArmed = false
    end
  elseif not logState.active then
    logState.transbrakeArmed = false
  end

  sampleLog(data)

  if logState.transbrakeArmed ~= prevTransbrakeArmed and not logState.active then
    triggerLogUpdate()
  end

  if logState.masterEnabled
    and logState.active
    and (not logState.paused)
    and logState.stopOnBrake
    and logState.sampleCount > 2
    and brakePressed(data) then
    M.stopLog("brake")
  end
end

function M.onLaunchlabBeamDetect(data)
  if type(data) ~= "table" then return end
  if not data.ok then lastBeamDetect = nil; return end
  lastBeamDetect = (type(data.result) == "table") and data.result or {}
  if lastPacket and lastPacket.vehicleId ~= nil then
    lastBeamDetectVehId = lastPacket.vehicleId
  end
end

function M.onLaunchlabBarBeamDetect() end  -- handled by the collector side

-- ─── Main loop ───────────────────────────────────────────────────────────────
-- TC config is re-sent after veh:respawn() in applyTuningVars
local _respawnTCResendTimer        = nil
local _lastEcuConfig               = nil  -- last ECU JSON, re-sent after respawn
local _lastEcuBoostConfig          = nil  -- last boost curve JSON
local _lastEcuIgnitionConfig       = nil  -- last ignition curve JSON
local _respawnEcuResendTimer       = nil
local _respawnConverterResendTimer = nil

function M.onResetGameplay(playerID)
  if logState.stopOnMissionRestart then
    stopLogForReason("reset_gameplay")
  end
  _tuningVarsDirty = true
end

function M.onScenarioRestarted(scenario)
  if logState.stopOnMissionRestart then
    stopLogForReason("scenario_restarted")
  end
end

-- Called by BeamNG's extensions.hook("ll_transbrake", val) when the bound key is pressed/released
function M.ll_transbrake(val)
  _lltbActive = (tonumber(val) or 0) >= 0.5
  local veh = be and be:getPlayerVehicle(0)
  if veh then
    be:queueObjectLua(veh:getID(), string.format(
      'if extensions and extensions.launchlabCollector and extensions.launchlabCollector.setLLTBState then extensions.launchlabCollector.setLLTBState(%s) end',
      tostring(_lltbActive)
    ))
  end
end

-- Called by BeamNG when the ll_bump key is pressed
function M.ll_bump(val)
  if (tonumber(val) or 0) < 0.5 then return end
  local veh = be and be:getPlayerVehicle(0)
  if not veh then return end
  -- Try native bumpbox controller first (e.g. kzn_foxbody), else use launchlab bump
  be:queueObjectLua(veh:getID(), [[
    local bb = controller and controller.getControllerSafe and controller.getControllerSafe('bumpbox')
    if bb and bb.bumpForward then
      bb.bumpForward()
    elseif extensions and extensions.launchlabCollector and extensions.launchlabCollector.llBumpPress then
      extensions.launchlabCollector.llBumpPress()
    end
  ]])
end

function M.setLLTBBumpTime(t)
  t = math.max(0.02, math.min(1.0, tonumber(t) or 0.1))
  _lastBumpTime = t
  _saveSettings()
  local veh = be and be:getPlayerVehicle(0)
  if veh then
    be:queueObjectLua(veh:getID(), string.format(
      'if extensions and extensions.launchlabCollector and extensions.launchlabCollector.setLLTBBumpTime then extensions.launchlabCollector.setLLTBBumpTime(%f) end',
      t
    ))
  end
end

function M.onUpdate(dt)
  -- Periodically resend LLT state so vehicle reload (Ctrl+R) picks it up within ~100ms
  _lltbResendTimer = _lltbResendTimer + (dt or 0)
  if _lltbResendTimer >= 0.1 then
    _lltbResendTimer = 0
    local veh = be and be:getPlayerVehicle(0)
    if veh then
      if _lltbActive then
        be:queueObjectLua(veh:getID(),
          'if extensions and extensions.launchlabCollector and extensions.launchlabCollector.setLLTBState then extensions.launchlabCollector.setLLTBState(true) end'
        )
      end
      -- Always resend bump time so vehicle reload gets the saved value
      be:queueObjectLua(veh:getID(), string.format(
        'if extensions and extensions.launchlabCollector and extensions.launchlabCollector.setLLTBBumpTime then extensions.launchlabCollector.setLLTBBumpTime(%f) end',
        _lastBumpTime
      ))
    end
  end

  local ok, err = pcall(function()
    ensureCollectorLoaded()
    requestCollectorTick(dt)
    if forceRefresh and lastPacket then
      local res = calculate(lastPacket)
      lastCalc = res
      forceRefresh = false
    end
  end)
  if not ok then
    log("E", "launchlab", "onUpdate: " .. tostring(err))
    lastCalc = nil
    forceRefresh = false
  end

  -- Re-send TC config after respawn (vehicle Lua has time to load before timer expires)
  if _respawnTCResendTimer then
    _respawnTCResendTimer = _respawnTCResendTimer - (dt or 0)
    if _respawnTCResendTimer <= 0 then
      _respawnTCResendTimer = nil
      if _lastTCConfig then
        local veh = be and be:getPlayerVehicle(0)
        if veh then
          be:queueObjectLua(veh:getID(), string.format(
            'if extensions and extensions.launchlabCollector and extensions.launchlabCollector.setTractionConfig then extensions.launchlabCollector.setTractionConfig(%q) end',
            _lastTCConfig
          ))
        end
      end
    end
  end

  -- Re-send ECU config after respawn
  if _respawnEcuResendTimer then
    _respawnEcuResendTimer = _respawnEcuResendTimer - (dt or 0)
    if _respawnEcuResendTimer <= 0 then
      _respawnEcuResendTimer = nil
      local veh = be and be:getPlayerVehicle(0)
      if veh then
        _ensureEcuLoaded(veh)
        if _lastEcuConfig then
          be:queueObjectLua(veh:getID(), string.format(
            'if extensions and extensions.launchlabEcu and extensions.launchlabEcu.applyTimingTable then extensions.launchlabEcu.applyTimingTable(%q) end',
            _lastEcuConfig
          ))
        end
        if _lastEcuBoostConfig then
          be:queueObjectLua(veh:getID(), string.format(
            'if extensions and extensions.launchlabEcu and extensions.launchlabEcu.applyBoostCurve then extensions.launchlabEcu.applyBoostCurve(%q) end',
            _lastEcuBoostConfig
          ))
        end
        if _lastEcuIgnitionConfig then
          be:queueObjectLua(veh:getID(), string.format(
            'if extensions and extensions.launchlabEcu and extensions.launchlabEcu.applyIgnitionCurve then extensions.launchlabEcu.applyIgnitionCurve(%q) end',
            _lastEcuIgnitionConfig
          ))
        end
      end
    end
  end

  -- Re-send converter config after respawn
  if _respawnConverterResendTimer then
    _respawnConverterResendTimer = _respawnConverterResendTimer - (dt or 0)
    if _respawnConverterResendTimer <= 0 then
      _respawnConverterResendTimer = nil
      if _lastConverterConfig then
        M.setConverterConfig(_lastConverterConfig)
      end
    end
  end

  -- Re-send two-step config after respawn
  if _respawnTwoStepResendTimer then
    _respawnTwoStepResendTimer = _respawnTwoStepResendTimer - (dt or 0)
    if _respawnTwoStepResendTimer <= 0 then
      _respawnTwoStepResendTimer = nil
      if _lastTwoStepConfig then
        local veh = be and be:getPlayerVehicle(0)
        if veh then
          be:queueObjectLua(veh:getID(), string.format(
            'if extensions and extensions.launchlabCollector and extensions.launchlabCollector.setTwoStepConfig then extensions.launchlabCollector.setTwoStepConfig(%q) end',
            _lastTwoStepConfig
          ))
        end
      end
    end
  end

  _uiSendTimer = _uiSendTimer + (dt or 0)
  if _uiSendTimer >= _uiSendInterval then
    _uiSendTimer = 0
    if guihooks then
      -- Only refresh tuning vars when something changed (respawn, vehicle switch, reset)
      -- Also detect parts changes: build a fingerprint of current var names each tick
      -- and mark dirty when it differs (same vehicleId but different parts loaded).
      if not _tuningVarsDirty then
        local ok2, fp = pcall(function()
          local pv = core_vehicle_manager and core_vehicle_manager.getPlayerVehicleData()
          if not pv or not pv.vdata or type(pv.vdata.variables) ~= "table" then return nil end
          local names = {}
          for _, vv in pairs(pv.vdata.variables) do
            if type(vv) == "table" and vv.type == "range" then
              names[#names + 1] = tostring(vv.name or "")
            end
          end
          table.sort(names)
          return table.concat(names, "|")
        end)
        if ok2 and fp and fp ~= _lastVarsFingerprint then
          _lastVarsFingerprint = fp
          _tuningVarsDirty = true
        end
      end
      if _tuningVarsDirty then
        local tv = getTuningVars()
        if tv then lastTuningVars = tv; _tuningVarsDirty = false end
      end
      -- Build payload: copy lastCalc (or empty) then attach fresh tuningVars
      local base = lastCalc or { hasData = false }
      local payload = {}
      for k, v in pairs(base) do payload[k] = v end
      payload.vehicleKey      = _vehicleKey
      payload.tuningVars      = lastTuningVars
      payload.tc = lastTCState            -- traction control live state
      -- Torque converter: static state + live telemetry merged into one table
      local cvp = { hasConverter = lastConverterState and lastConverterState.hasConverter }
      if cvp.hasConverter and lastConverterLive then
        -- Copy ALL fields from the live packet to the UI payload.
        -- This ensures new fields added in vehicle Lua or injected in GE
        -- automatically propagate without needing explicit field-by-field copy.
        for _k, _v in pairs(lastConverterLive) do
          cvp[_k] = _v
        end
      end
      payload.converter = cvp
      payload.ecu = lastEcuState  -- ECU engine state (may be nil until extension loads)
      local p = _presetsPayload()
      if p then payload.presets = p end  -- only sent when dirty (after reload/save)
      if _settingsDirty then
        _vehicleKey = _vehicleKey or _buildVehicleKey()  -- ensure key is set before savedSettings fires
        payload.savedSettings = {
          tcConfig             = _lastTCConfig,
          bumpTime             = _lastBumpTime,
          logMaster            = logState.masterEnabled,
          logAutoStart         = logState.autoStartOnTransbrake,
          logStopOnBrake       = logState.stopOnBrake,
          logStopOnRestart     = logState.stopOnMissionRestart,
          logStopAtDistance    = logState.stopAtDistance,
          logStopDistanceM     = logState.stopDistanceM,
          useMetric            = cfg.useMetric,
        }
        _settingsDirty = false
      end
      pcall(guihooks.trigger, "LaunchLabUpdate", payload)
    end
  end
end

-- ─── JS public API (called via bngApi.engineLua from app.js) ─────────────────
function M.refresh()
  _loadSettings()   -- restore TC config + log options from disk after reload
  _refreshUpdaterEligibility()
  triggerUpdaterState()
  -- Re-send TC config to vehicle (may have been lost during GE reload)
  if _lastTCConfig then _respawnTCResendTimer = 0.3 end
  if _lastEcuConfig or _lastEcuBoostConfig or _lastEcuIgnitionConfig then _respawnEcuResendTimer = 0.3 end
  if _lastConverterConfig then _respawnConverterResendTimer = 0.5 end
  if _lastTwoStepConfig then _respawnTwoStepResendTimer = 0.5 end
  -- Always force-reload vehicle converter extension from disk so code changes take effect.
  -- _lastConverterConfig may be nil after GE reload (module state is lost), but the vehicle
  -- extension still needs fresh code loaded.  JS will re-send config via applyConverterConfig.
  local veh = be and be:getPlayerVehicle(0)
  if veh then _ensureConverterLoaded(veh) end
  forceRefresh = true
  triggerLogUpdate()
end

function M.requestUpdaterState()
  _refreshUpdaterEligibility()
  triggerUpdaterState()
end

function M.installUpdate(jsonStr)
  if type(jsonStr) ~= "string" or jsonStr == "" then
    _updaterFail("Missing update payload")
    return
  end
  if updaterState.status == "downloading" or updaterState.status == "installing" then
    return
  end

  local ok, payload = pcall(jsonDecode, jsonStr)
  if not ok or type(payload) ~= "table" then
    _updaterFail("Invalid update payload")
    return
  end

  _refreshUpdaterEligibility()
  if not updaterState.canAutoUpdate then
    _updaterFail("Auto update unavailable for unpacked/dev install")
    return
  end

  local downloadUrl = tostring(payload.url or "")
  local version = tostring(payload.version or "")
  local tag = tostring(payload.tag or "")
  if downloadUrl == "" or not string.find(downloadUrl, '^https?://') then
    _updaterFail("Invalid update URL")
    return
  end

  updaterState.latestVersion = version
  updaterState.latestTag = tag
  updaterState.downloadUrl = downloadUrl
  updaterState.updateAvailable = true
  updaterState.needsReload = false
  updaterState.error = ""
  updaterState.bytesNow = 0
  updaterState.bytesTotal = 0
  updaterState.speedBps = 0
  updaterState.progress = 0
  _setUpdaterState("downloading", "Downloading", nil)

  _updaterCleanupTemp()
  if core_modmanager and core_modmanager.disableAutoMount then
    pcall(core_modmanager.disableAutoMount)
  end

  local function finishInstall()
    local installOk, installErr = _updaterFinalizeInstall(version, tag, downloadUrl)
    if not installOk then
      _updaterFail(installErr)
    end
  end

  if _updaterCanUseCoreOnline() then
    local started = false
    started = core_online.download(
      downloadUrl,
      function(result)
        local responseCode = tonumber(result and result.responseCode) or 0
        if responseCode ~= 200 then
          _updaterFail("Download failed with HTTP " .. tostring(responseCode))
          return
        end
        if not FS:fileExists(UPDATER_TEMP_VPATH) then
          _updaterFail("Downloaded file missing")
          return
        end
        finishInstall()
      end,
      nil,
      UPDATER_TEMP_VPATH,
      'get',
      function(result)
        local total = tonumber(result and result.dltotal) or 0
        local now = tonumber(result and result.dlnow) or 0
        local speed = tonumber(result and result.dlspeed) or 0
        _setUpdaterState("downloading", "Downloading", {
          error = "",
          progress = total > 0 and (now / total) or 0,
          bytesNow = now,
          bytesTotal = total,
          speedBps = speed,
          needsReload = false,
        })
      end
    )
    if started ~= false then
      return
    end
  end

  local dlOk, dlErr = _updaterDownloadBlocking(downloadUrl)
  if not dlOk then
    _updaterFail(dlErr)
    return
  end
  finishInstall()
end

function M.reset()
  lastPacket        = nil
  lastCalc          = nil
  lastTuningVars    = nil
  _tuningVarsDirty  = true
  cfg.manualRearTire      = false
  cfg.manualFrontTire     = false
  cfg.manualWheelbase     = false
  cfg.useCogOverride      = false
  cfg.rearTireDiameterIn  = DEFAULT_TIRE_DIAM_IN
  cfg.frontTireDiameterIn = DEFAULT_TIRE_DIAM_IN
  cfg.wheelbaseManualIn   = DEFAULT_WHEELBASE_IN
  cfg.cgY_m               = 0.0
  cfg.cgZ_m               = DEFAULT_CG_Z_M
  resetLogRuntime(nil)
  logState.active = false
  logState.paused = false
  logState.transbrakeArmed = false
  triggerLogUpdate()
  forceRefresh = true
end

function M.setMetric(v)
  cfg.useMetric = (v == true or v == "true")
  _saveSettings()
end

function M.setTuningVar(name, value)
  if type(name) ~= "string" or name == "" then return end
  if type(value) ~= "number" then return end
  local playerVehicle = core_vehicle_manager and core_vehicle_manager.getPlayerVehicleData()
  if not playerVehicle or not playerVehicle.config then return end
  local vehCfg = playerVehicle.config
  if not vehCfg.vars then vehCfg.vars = {} end
  vehCfg.vars[name] = value
  local veh = be and be:getPlayerVehicle(0)
  if veh then veh:respawn(serialize(vehCfg)) end
  _tuningVarsDirty = true
end

-- Apply multiple tuning vars in a single respawn (called by Apply button)
function M.applyTuningVars(varsJson)
  if type(varsJson) ~= "string" then return end
  local ok, decoded = pcall(jsonDecode, varsJson)
  if not ok or type(decoded) ~= "table" then return end
  local playerVehicle = core_vehicle_manager and core_vehicle_manager.getPlayerVehicleData()
  if not playerVehicle or not playerVehicle.config then return end
  local vehCfg = playerVehicle.config
  if not vehCfg.vars then vehCfg.vars = {} end
  for name, value in pairs(decoded) do
    if type(name) == "string" and type(value) == "number" then
      vehCfg.vars[name] = value
    end
  end
  local veh = be and be:getPlayerVehicle(0)
  if veh then veh:respawn(serialize(vehCfg)) end
  _tuningVarsDirty = true
  _respawnTCResendTimer  = 0.5  -- vehicle Lua has time to initialize before config is sent
  if _lastEcuConfig or _lastEcuBoostConfig or _lastEcuIgnitionConfig then _respawnEcuResendTimer = 0.5 end
  if _lastConverterConfig then _respawnConverterResendTimer = 0.7 end
  if _lastTwoStepConfig then _respawnTwoStepResendTimer = 0.7 end
end

-- Send traction control config to vehicle extension
function M.setTractionConfig(jsonStr)
  if type(jsonStr) ~= "string" then return end
  _lastTCConfig = jsonStr  -- save for re-use after respawn
  _saveSettings()
  local veh = be and be:getPlayerVehicle(0)
  if not veh then return end
  local vehId = veh:getID()
  be:queueObjectLua(vehId, string.format(
    'if extensions and extensions.launchlabCollector and extensions.launchlabCollector.setTractionConfig then extensions.launchlabCollector.setTractionConfig(%q) end',
    jsonStr
  ))
end

-- ─── Converter bridge ─────────────────────────────────────────────────────────
_ensureConverterLoaded = function(veh)
  veh:queueLuaCommand([[
    if extensions and extensions.load then
      if not extensions.launchlabConverterVeh then
        pcall(function() extensions.load("launchlabConverterVeh") end)
      end
      if extensions.launchlabConverterVeh and extensions.launchlabConverterVeh.notifyState then
        extensions.launchlabConverterVeh.notifyState("requested")
      end
    end
  ]])
end

-- Send torque converter override config to the vehicle extension.
-- The vehicle extension (v3+) handles per-tick enforcement via _overrideValues.
-- Monkey-patching updateGFX doesn't work because BeamNG caches hook references
-- at extension load time — changing the module table has no effect.
function M.setConverterConfig(jsonStr)
  if type(jsonStr) ~= "string" then return end
  _lastConverterConfig = jsonStr
  local veh = be and be:getPlayerVehicle(0)
  if not veh then return end
  _ensureConverterLoaded(veh)

  -- Pre-compute the minimum converterTorque cap from converter dimensions.
  -- This ensures the BeamNG absorption clamp never limits the converter,
  -- even if the vehicle Lua is an older version without the kFC-based cap fix.
  local minCap = 0
  local ok, cfg = pcall(jsonDecode, jsonStr)
  if ok and cfg and cfg.overrideEnabled ~= false then
    local d = tonumber(cfg.converterDiameter) or 0.3
    local S = tonumber(cfg.converterStiffness) or 10
    local density = tonumber(cfg.fluidDensity) or 844
    local kFC = density * d * d * d * d * d
    local kFPeak = 0.004 * S / (1 + S)
    local maxAV = 15000 * math.pi / 30   -- conservative upper bound
    minCap = kFPeak * kFC * maxAV * maxAV * 2.0
  end

  be:queueObjectLua(veh:getID(), string.format(
    'if extensions and extensions.launchlabConverterVeh then ' ..
    'local _m = extensions.launchlabConverterVeh; ' ..
    'if _m.setConfig then _m.setConfig(%q) end; ' ..
    'if _m._fixCap then _m._fixCap(%.1f) end ' ..
    'end',
    jsonStr, minCap
  ))
end

-- Load the converter vehicle extension and ask it to report its state back.
-- Called by the UI on tab open and on vehicle change.
function M.requestConverterState()
  local veh = be and be:getPlayerVehicle(0)
  if not veh then return end
  lastConverterState   = nil  -- clear stale state from previous vehicle
  lastConverterLive    = nil
  _ensureConverterLoaded(veh)
end

function M.reloadApp()
  -- Full CEF reload — reloads ALL JS/HTML/CSS from disk.
  -- Safe now because the HTML button uses onclick (not ng-click),
  -- so the old cached JS with $scope.$destroy is never called.
  -- All BeamNG apps blink once — this is expected.
  if type(reloadUI) == "function" then
    reloadUI()
  end
end

function M.startLog()
  logState.active = true
  logState.paused = false
  logState.transbrakeArmed = false
  resetLogRuntime(lastPacket and lastPacket.vehicleId or nil)
  triggerLogUpdate()
end

function M.stopLog(reason)
  stopLogForReason(reason or "manual")
end

function M.pauseLog()
  if not logState.active then return end
  logState.paused = true
  logState.lastSampleWallT = nil
  triggerLogUpdate()
end

function M.resumeLog()
  if not logState.active then return end
  logState.paused = false
  logState.lastSampleWallT = nil
  triggerLogUpdate()
end

function M.clearLog()
  resetLogRuntime(lastPacket and lastPacket.vehicleId or nil)
  triggerLogUpdate()
end

function M.setLogMaster(v)
  logState.masterEnabled = (v == true or v == "true")
  if not logState.masterEnabled and logState.active then
    logState.active = false
    logState.paused = false
  end
  if not logState.masterEnabled then
    logState.transbrakeArmed = false
  end
  _saveSettings()
  triggerLogUpdate()
end

function M.setLogAutoStartOnTransbrake(v)
  logState.autoStartOnTransbrake = (v == true or v == "true")
  if not logState.autoStartOnTransbrake then
    logState.transbrakeArmed = false
  end
  _saveSettings()
  triggerLogUpdate()
end

function M.setLogStopOnBrake(v)
  logState.stopOnBrake = (v == true or v == "true")
  _saveSettings()
  triggerLogUpdate()
end

function M.setLogStopOnMissionRestart(v)
  logState.stopOnMissionRestart = (v == true or v == "true")
  _saveSettings()
  triggerLogUpdate()
end

function M.setLogStopAtDistance(v)
  logState.stopAtDistance = (v == true or v == "true")
  _saveSettings()
  triggerLogUpdate()
end

function M.setLogStopDistanceM(v)
  local num = tonumber(v) or DEFAULT_LOG_STOP_DISTANCE_M
  if num < 1 then num = 1 end
  if num > 5000 then num = 5000 end
  logState.stopDistanceM = num
  _saveSettings()
  triggerLogUpdate()
end

-- ─── ECU Timing Controller bridge ────────────────────────────────────────────

-- Ensure ecuController vehicle extension is loaded on the player vehicle.
-- Always calls notifyState so we get fresh state whether just loaded or already present.
_ensureEcuLoaded = function(veh)
  veh:queueLuaCommand([[
    if extensions and extensions.load then
      if not extensions.launchlabEcu then
        pcall(function() extensions.load("launchlabEcu") end)
      end
      if extensions.launchlabEcu and extensions.launchlabEcu.notifyState then
        extensions.launchlabEcu.notifyState("requested")
      end
    end
  ]])
end

-- Receive onLaunchlabEcuState from vehicle extension, cache it, and forward to UI.
function M.onLaunchlabEcuState(data)
  if type(data) ~= "table" then return end
  lastEcuState = data
  if guihooks then
    guihooks.trigger("onLaunchlabEcuState", data)
  end
end

-- Apply timing table from UI. jsonStr: { enabled, globalTrim, timingTable:[{rpm,degrees},...] }
function M.applyEcuTiming(jsonStr)
  if type(jsonStr) ~= "string" then return end
  _lastEcuConfig = jsonStr  -- persist for respawn re-apply
  local veh = be and be:getPlayerVehicle(0)
  if not veh then return end
  _ensureEcuLoaded(veh)
  be:queueObjectLua(veh:getID(), string.format(
    'if extensions and extensions.launchlabEcu and extensions.launchlabEcu.applyTimingTable then extensions.launchlabEcu.applyTimingTable(%q) end',
    jsonStr
  ))
end

-- Apply boost curve from UI. jsonStr: { enabled, points:[[rpm,psi],...] }
function M.applyEcuBoost(jsonStr)
  if type(jsonStr) ~= "string" then return end
  _lastEcuBoostConfig = jsonStr
  local veh = be and be:getPlayerVehicle(0)
  if not veh then return end
  _ensureEcuLoaded(veh)
  be:queueObjectLua(veh:getID(), string.format(
    'if extensions and extensions.launchlabEcu and extensions.launchlabEcu.applyBoostCurve then extensions.launchlabEcu.applyBoostCurve(%q) end',
    jsonStr
  ))
end

-- Apply ignition/timing curve from UI. jsonStr: { enabled, points:[[rpm,coef],...] }
function M.applyEcuIgnition(jsonStr)
  if type(jsonStr) ~= "string" then return end
  _lastEcuIgnitionConfig = jsonStr
  local veh = be and be:getPlayerVehicle(0)
  if not veh then return end
  _ensureEcuLoaded(veh)
  be:queueObjectLua(veh:getID(), string.format(
    'if extensions and extensions.launchlabEcu and extensions.launchlabEcu.applyIgnitionCurve then extensions.launchlabEcu.applyIgnitionCurve(%q) end',
    jsonStr
  ))
end

-- Reset ECU and restore original torque curve.
function M.resetEcuTiming()
  _lastEcuConfig         = nil  -- clear persistence so respawn doesn't re-apply
  _lastEcuBoostConfig    = nil
  _lastEcuIgnitionConfig = nil
  _respawnEcuResendTimer = nil
  local veh = be and be:getPlayerVehicle(0)
  if not veh then return end
  be:queueObjectLua(veh:getID(),
    'if extensions and extensions.launchlabEcu and extensions.launchlabEcu.resetTiming then extensions.launchlabEcu.resetTiming() end'
  )
end

-- Load ecuController on current vehicle (called by UI on startup / tab open).
function M.requestEcuState()
  local veh = be and be:getPlayerVehicle(0)
  if not veh then return end
  lastEcuState = nil  -- clear stale state so JS waits for fresh reply
  _ensureEcuLoaded(veh)  -- always calls notifyState after load
end

-- ─── Two-step launch control bridge ──────────────────────────────────────────

-- Receive two-step telemetry from vehicle extension and forward to UI.
function M.onLaunchlabTwoStepState(data)
  if type(data) ~= "table" then return end
  -- If vehicle reports disabled but saved config wants it enabled, re-send (e.g. after vehicle reload)
  if data.enabled == false and _lastTwoStepConfig and not _respawnTwoStepResendTimer then
    local ok, saved = pcall(jsonDecode, _lastTwoStepConfig)
    if ok and type(saved) == "table" and saved.enabled then
      _respawnTwoStepResendTimer = 0.3
    end
  end
  if guihooks then
    guihooks.trigger("onLaunchlabTwoStepState", data)
  end
end

function M.onLaunchlabLLTBState(data)
  if type(data) ~= "table" then return end
  if guihooks then
    guihooks.trigger("onLaunchlabLLTBState", data)
  end
end

-- Apply two-step config from UI. jsonStr: { enabled, launchRPM, cutStyle }
function M.setTwoStepConfig(jsonStr)
  if type(jsonStr) ~= "string" then return end
  _lastTwoStepConfig = jsonStr
  _saveSettings()
  local veh = be and be:getPlayerVehicle(0)
  if not veh then return end
  be:queueObjectLua(veh:getID(), string.format(
    'if extensions and extensions.launchlabCollector and extensions.launchlabCollector.setTwoStepConfig then extensions.launchlabCollector.setTwoStepConfig(%q) end',
    jsonStr
  ))
end

return M
