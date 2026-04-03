-- Author: DankeQT

local M = {}

M.dependencies = { "ui_imgui" }
M._logStopDistanceDefaultM = 402.0
M._tuningSnapshot = nil
M._jsonExportTargetHz = 10.0
M._logTimingStartSpeedMph = 0.7

local im = ui_imgui

local IN_PER_M = 39.37007874015748

local DEFAULT_TIRE_DIAM_IN = 28.0
local DEFAULT_CG_Z_M = 0.50
local DEFAULT_WHEELBASE_IN = 101.0
local DEFAULT_SHOCK_STROKE_IN = 6.0
local DEFAULT_PLOT_ZOOM = 1.0
local MAIN_PLOT_MIN_ZOOM = 0.80
local LOG_PLOT_MIN_ZOOM = 0.80

local _bit = rawget(_G, "bit") or rawget(_G, "bit32")

local function bor(a, b)
  if _bit and _bit.bor then return _bit.bor(a, b) end
  -- Correct bitwise OR fallback when bit library unavailable
  local result, bit = 0, 1
  local aa, bb = a, b
  while aa > 0 or bb > 0 do
    if aa % 2 == 1 or bb % 2 == 1 then result = result + bit end
    aa = math.floor(aa / 2)
    bb = math.floor(bb / 2)
    bit = bit * 2
  end
  return result
end

local function band(a, b)
  if _bit and _bit.band then return _bit.band(a, b) end
  return 0
end

local DBG = {
  lines = {},
  max = 20,
  lastRxT = 0,
  lastRxKey = nil,
  rxLogEnabled = false,
}

local function dbg_add(msg)
  if msg == nil then return end
  DBG.lines[#DBG.lines + 1] = os.date("%H:%M:%S") .. " | " .. tostring(msg)
  while #DBG.lines > DBG.max do
    table.remove(DBG.lines, 1)
  end
end

local function dbg_rx_throttled(packet)
  if not DBG.rxLogEnabled then return end
  if type(packet) ~= "table" then return end

  local reason = tostring(packet.reason or "unknown")
  local found = tostring(packet.foundNodes or "nil")
  local key = reason .. "|" .. found

  local t = os.clock()
  if DBG.lastRxKey ~= key or (t - DBG.lastRxT) > 2.0 then
    DBG.lastRxKey = key
    DBG.lastRxT = t
    dbg_add(string.format("RX | reason=%s | foundNodes=%s", reason, found))
  end
end

local lastPacket, lastStatus = nil, nil
local lastPacketTime = 0
local lastCollectorErrorMsg = nil

local lastCalc, lastError = nil, nil

local lastBeamDetect = nil
local lastBeamDetectVehId = nil
local beamDetectReq = { vehId = nil, t = -1e9 }
local requestSuspensionBeamDetect

local injectLastWallT = 0
local geTickLastWallT = 0
local pendingLuaReload = false

-- Baselines (per vehicle)
local baselineVehId = nil
local baselineSepIn = nil
local baselineAxleSteerDeg = nil

local windowOpenPtr = im.BoolPtr(true)
local activeMainTab = "Main"
local sideTabsLastDrawn = false

local forceRefresh = true
local shockResetRequested = false

local logPlotSmoothOpenPtr = im.BoolPtr(false)
local logPlotAxisOpenPtr = im.BoolPtr(false)
local logPlotFourlinkOpenPtr = im.BoolPtr(false)
local logControlsOptionsOpenPtr = im.BoolPtr(false)
local logMasterEnabledPtr = im.BoolPtr(false)
local logFourShowICPtr = im.BoolPtr(false)
local logFourShowASCogPtr = im.BoolPtr(false)
local logFourShowBarsPtr = im.BoolPtr(false)
local logFourShowAxlePtr = im.BoolPtr(false)
M._logFourShowSpeedPtr = M._logFourShowSpeedPtr or im.BoolPtr(false)
M._logFourShowPitchPtr = M._logFourShowPitchPtr or im.BoolPtr(false)
local logFourShowFWSpeedPtr = im.BoolPtr(false)
local logFourShowRWSpeedPtr = im.BoolPtr(false)
local logFourShowDSSpeedPtr = im.BoolPtr(false)
local logFourShowBoostPtr = im.BoolPtr(false)
local logFourShowRpmPtr = im.BoolPtr(false)
local logFourShowGearPtr = im.BoolPtr(false)
local logFourShowConvSlipPtr = im.BoolPtr(false)
local logFourShowGLongPtr = im.BoolPtr(false)
local logShockShowFrontDeltaPtr = im.BoolPtr(false)
local logShockShowRearDeltaPtr = im.BoolPtr(false)
local logShockShowFrontVelPtr = im.BoolPtr(false)
local logShockShowRearVelPtr = im.BoolPtr(false)
local logShockShowFrontRHPtr = im.BoolPtr(false)
local logShockShowRearRHPtr = im.BoolPtr(false)
local logPlotXAxisModePtr = im.IntPtr(0) -- 0=time, 1=speed
local logAutoStartTransbrakePtr = im.BoolPtr(true)
local logStopOnBrakePtr = im.BoolPtr(true)
local logTransbrakeArmed = false
local keyDumpShowAllPtr = im.BoolPtr(false)
local keyDumpMaxRowsPtr = im.IntPtr(30)
local logPlotSmoothWindowPtr = im.IntPtr(5)
local logPlotSmoothModePtr = im.IntPtr(0) -- 0=average, 1=median
local logPlotNormalizePtr = im.BoolPtr(false)
local logGraphZoomPtr = im.FloatPtr(1.0)
local logGraphPanXPtr = im.FloatPtr(0.0)
local logGraphPanYPtr = im.FloatPtr(0.0)
local logGraphDragState = { active = false, x = 0, y = 0 }
M._logStopAtDistancePtr = im.BoolPtr(true)
M._logStopDistanceMPtr = im.FloatPtr(M._logStopDistanceDefaultM)

local ACTION_LOG = {
  enabled = false,
  lines = {},
  max = 120,
  lastTransbrake = nil,
}
local manualRearTirePtr = im.BoolPtr(false)
local manualFrontTirePtr = im.BoolPtr(false)
local manualWheelbasePtr = im.BoolPtr(false)

local rearTireDiameterInPtr = im.FloatPtr(DEFAULT_TIRE_DIAM_IN)
local frontTireDiameterInPtr = im.FloatPtr(DEFAULT_TIRE_DIAM_IN)
local wheelbaseManualInPtr = im.FloatPtr(DEFAULT_WHEELBASE_IN)

local MM_PER_IN = 25.4

-- Units:
-- Internal calculations remain in inches (existing *In fields).
-- UI can display/edit in Imperial (in) or Metric (mm) safely (no double conversions).
local useMetricPtr = im.BoolPtr(false)
local _lastUseMetric = false

local rearTireDiameterMmPtr = im.FloatPtr(DEFAULT_TIRE_DIAM_IN * MM_PER_IN)
local frontTireDiameterMmPtr = im.FloatPtr(DEFAULT_TIRE_DIAM_IN * MM_PER_IN)
local wheelbaseManualMmPtr = im.FloatPtr(DEFAULT_WHEELBASE_IN * MM_PER_IN)
local frontShockStrokeInPtr = im.FloatPtr(DEFAULT_SHOCK_STROKE_IN)
local rearShockStrokeInPtr = im.FloatPtr(DEFAULT_SHOCK_STROKE_IN)

local FRONT_LOWER_KEYS_L = { "flfh4l", "fh4l" }
local FRONT_LOWER_KEYS_R = { "flfh4r", "fh4r" }

local function uiFromIn(vIn)
  if type(vIn) ~= "number" then return nil end
  return useMetricPtr[0] and (vIn * MM_PER_IN) or vIn
end

local function roundTo(x, decimals)
  if type(x) ~= 'number' then return nil end
  local p = 10 ^ (decimals or 0)
  return math.floor(x * p + 0.5) / p
end

local function clampNearZero(x, eps)
  if type(x) ~= 'number' then return nil end
  eps = eps or 1e-6
  if math.abs(x) < eps then return 0 end
  return x
end

-- Exponential smoothing (stable across variable frame times)
local function expSmooth(x, target, dt, tau)
  if type(x) ~= 'number' or type(target) ~= 'number' then return target end
  if type(dt) ~= 'number' or dt <= 0 then return x end
  tau = (type(tau) == 'number' and tau > 1e-6) and tau or 0.08
  local a = 1 - math.exp(-dt / tau)
  return x + (target - x) * a
end

local function expSmoothVec3(v, t, dt, tau)
  if type(t) ~= 'table' then return v end
  if type(v) ~= 'table' then
    return { x = t.x, y = t.y, z = t.z }
  end
  v.x = expSmooth(v.x, t.x, dt, tau)
  v.y = expSmooth(v.y, t.y, dt, tau)
  v.z = expSmooth(v.z, t.z, dt, tau)
  return v
end

local function uiUnitStr()
  return useMetricPtr[0] and 'mm' or '"'
end

local function joinValueUnit(valueText, unitText)
  valueText = tostring(valueText or "")
  unitText = tostring(unitText or "")
  if unitText == "" then return valueText end
  if unitText == '"' or unitText == "mm" then return valueText .. unitText end
  return valueText .. " " .. unitText
end

local function uiFmtFromIn(valIn, decimals)
  if type(valIn) ~= 'number' then return 'n/a' end
  if useMetricPtr[0] then
    decimals = 0
  else
    decimals = decimals or 1
  end
  local v = uiFromIn(valIn)
  v = roundTo(v, decimals)
  v = clampNearZero(v, 10 ^ (-(decimals + 1)))
  local fmt = string.format('%%.%df', decimals)
  return string.format(fmt, v)
end

local function syncUnitMirrors()
  if _lastUseMetric == useMetricPtr[0] then return end
  _lastUseMetric = useMetricPtr[0]
  rearTireDiameterMmPtr[0] = rearTireDiameterInPtr[0] * MM_PER_IN
  frontTireDiameterMmPtr[0] = frontTireDiameterInPtr[0] * MM_PER_IN
  wheelbaseManualMmPtr[0] = wheelbaseManualInPtr[0] * MM_PER_IN
end

local useCogOverridePtr = im.BoolPtr(false)
local cgY_mPtr = im.FloatPtr(0.0)
local cgZ_mPtr = im.FloatPtr(DEFAULT_CG_Z_M)

local showNodeListPtr = im.BoolPtr(false)

local lockViewPtr = im.BoolPtr(false)
local lockedPacket = nil

-- Plot toggles
local plotShowWheelsPtr = im.BoolPtr(true)
local plotShowLinksPtr = im.BoolPtr(true)
local plotShowProjectionsPtr = im.BoolPtr(true)
local plotShowICPtr = im.BoolPtr(true)
local plotShowNeutralPtr = im.BoolPtr(true)
local plotShowCogPtr = im.BoolPtr(true)
local plotShowSilhouettePtr = im.BoolPtr(false)
local plotShowLabelsPtr = im.BoolPtr(true)
local plotShowSidePointsPtr = im.BoolPtr(true)
local plotShowDriveshaftPtr = im.BoolPtr(false)
local useRLSidesPtr = im.BoolPtr(false)
local plotZoomPtr = im.FloatPtr(DEFAULT_PLOT_ZOOM)
local plotPanYPtr = im.FloatPtr(0.00)
local plotPanZPtr = im.FloatPtr(0.00)
local plotDragState = { active = false, x = 0, y = 0 }
local plotSideView = "L" -- "L", "B" (both), or "R"
local plotSideBtnMouseWasDown = false
M._shockPlotView = M._shockPlotView or {
  zoom = im.FloatPtr(1.0),
  panX = im.FloatPtr(0.0),
  panY = im.FloatPtr(0.0),
  drag = { active = false, x = 0, y = 0 },
}

-- Data transport + smoothing controls
-- Vehicle-driven sampling is the default (collector runs in updateGFX). If you enable
-- GE-driven sampling, GE will actively poll the vehicle at an interval.
local geDrivesSamplingPtr = im.BoolPtr(false)
local verbosePacketPtr = im.BoolPtr(false)

-- Smooth incoming node data in GE so UI looks fluid even at lower packet Hz.
local smoothingEnabledPtr = im.BoolPtr(true)
local smoothTauPosPtr = im.FloatPtr(0.05) -- seconds
local smoothTauValPtr = im.FloatPtr(0.10) -- seconds
local collectorIntervalSecPtr = im.FloatPtr(1 / 60) -- vehicle update interval (seconds)

-- Internal smoothing state (GE-side, lightweight)
local _smooth = {
  vehId = nil,
  has = false,
  tgNodes = {},
  smNodes = {},
}




local function BeginChildCompat(id, size, border)
  local fn = im.BeginChild1 or im.BeginChild
  if fn then return fn(id, size, border) end
  return false
end

local function beginDisabled(disabled)
  if not disabled then return false end
  return pcall(im.BeginDisabled, true)
end

local function endDisabled(wasDisabled)
  if not wasDisabled then return end
  pcall(im.EndDisabled)
end

local function tooltipWrapped(text)
  if im.IsItemHovered() then
    im.BeginTooltip()
    im.PushTextWrapPos(im.GetFontSize() * 45)
    im.TextUnformatted(tostring(text))
    im.PopTextWrapPos()
    im.EndTooltip()
  end
end

local function ColU32(r, g, b, a)
  local R = math.floor((r or 0) * 255 + 0.5)
  local G = math.floor((g or 0) * 255 + 0.5)
  local B = math.floor((b or 0) * 255 + 0.5)
  local A = math.floor((a or 1) * 255 + 0.5)
  return (A * 16777216) + (B * 65536) + (G * 256) + R
end

local THEME = {
  windowBg   = {0.08, 0.09, 0.11, 1.00},   -- Very dark blue-gray
  panelBg    = {0.11, 0.12, 0.14, 1.00},   -- Dark blue-gray
  panelHdr   = {0.13, 0.14, 0.16, 1.00},   -- Slightly lighter panel header
  border     = {0.20, 0.25, 0.30, 0.80},   -- Darker blue-gray border
  borderSoft = {0.18, 0.20, 0.23, 1.00},   -- Softer dark border
  text       = {0.75, 0.77, 0.80, 1.00},   -- Slightly dimmer text
  textDim    = {0.50, 0.52, 0.55, 1.00},   -- More dimmed text
  accent     = {0.35, 0.55, 0.75, 1.00},   -- Darker blue accent
}

local themeApplied = false

local function applyThemeOnce()
  if themeApplied then return end
  themeApplied = true

  -- Try to apply basic theme if functions are available
  local ok, err = pcall(function()
    if not im or not im.GetStyle then return end
    local s = im.GetStyle()
    if not s then return end

    -- Only apply basic rounding if available
    if s.WindowRounding ~= nil then s.WindowRounding = 8 end
    if s.FrameRounding ~= nil then s.FrameRounding = 6 end
    if s.ChildRounding ~= nil then s.ChildRounding = 6 end

    -- Try to apply colors if ImVec4 and color constants are available
    if im.ImVec4 and im.Col_WindowBg and s.Colors then
      local c = s.Colors
      c[im.Col_WindowBg]      = im.ImVec4(THEME.windowBg[1], THEME.windowBg[2], THEME.windowBg[3], THEME.windowBg[4])
      c[im.Col_ChildBg]       = im.ImVec4(0.06, 0.07, 0.08, 1.00)
      c[im.Col_Border]        = im.ImVec4(THEME.border[1], THEME.border[2], THEME.border[3], THEME.border[4])
      c[im.Col_Text]          = im.ImVec4(THEME.text[1], THEME.text[2], THEME.text[3], THEME.text[4])
      c[im.Col_TextDisabled]  = im.ImVec4(THEME.textDim[1], THEME.textDim[2], THEME.textDim[3], THEME.textDim[4])
      
      c[im.Col_FrameBg]       = im.ImVec4(0.09, 0.10, 0.12, 1.00)
      c[im.Col_FrameBgHovered]= im.ImVec4(0.12, 0.14, 0.16, 1.00)
      c[im.Col_FrameBgActive] = im.ImVec4(0.15, 0.17, 0.19, 1.00)
      
      c[im.Col_Button]        = im.ImVec4(0.10, 0.11, 0.13, 1.00)
      c[im.Col_ButtonHovered] = im.ImVec4(0.13, 0.15, 0.18, 1.00)
      c[im.Col_ButtonActive]  = im.ImVec4(0.16, 0.18, 0.21, 1.00)
      
      c[im.Col_Header]        = im.ImVec4(0.12, 0.14, 0.16, 1.00)
      c[im.Col_HeaderHovered] = im.ImVec4(0.15, 0.17, 0.20, 1.00)
      c[im.Col_HeaderActive]  = im.ImVec4(0.18, 0.20, 0.23, 1.00)
      
      c[im.Col_Separator]     = im.ImVec4(THEME.borderSoft[1], THEME.borderSoft[2], THEME.borderSoft[3], 1.0)
      c[im.Col_CheckMark]     = im.ImVec4(THEME.accent[1], THEME.accent[2], THEME.accent[3], THEME.accent[4])
    end
  end)
  
  -- If theme application fails, just continue with default theme
end

local function DL_AddLine(dl, a, b, col, thick)
  if not dl then return end
  if dl.AddLine then dl.AddLine(dl, a, b, col, thick or 1); return end
  if im and im.ImDrawList_AddLine then im.ImDrawList_AddLine(dl, a, b, col, thick or 1); return end
end

local function DL_AddRectFilled(dl, a, b, col, rounding, flags)
  if not dl then return end
  if dl.AddRectFilled then dl.AddRectFilled(dl, a, b, col, rounding or 0, flags or 0); return end
  if im and im.ImDrawList_AddRectFilled then im.ImDrawList_AddRectFilled(dl, a, b, col, rounding or 0, flags or 0); return end
end

local function DL_AddRect(dl, a, b, col, rounding, flags, thick)
  if not dl then return end
  if dl.AddRect then dl.AddRect(dl, a, b, col, rounding or 0, flags or 0, thick or 1); return end
  if im and im.ImDrawList_AddRect then im.ImDrawList_AddRect(dl, a, b, col, rounding or 0, flags or 0, thick or 1); return end
end

local function DL_AddCircleFilled(dl, center, radius, col, segments)
  if not dl then return end
  if dl.AddCircleFilled then dl.AddCircleFilled(dl, center, radius, col, segments or 16); return end
  if im and im.ImDrawList_AddCircleFilled then im.ImDrawList_AddCircleFilled(dl, center, radius, col, segments or 16); return end
end

local function DL_AddCircle(dl, center, radius, col, segments, thickness)
  if not dl then return end
  if dl.AddCircle then dl.AddCircle(dl, center, radius, col, segments or 16, thickness or 1); return end
  if im and im.ImDrawList_AddCircle then im.ImDrawList_AddCircle(dl, center, radius, col, segments or 16, thickness or 1); return end
end

local function DL_AddText(dl, pos, col, text)
  if text == nil then return end
  if dl and dl.AddText then dl.AddText(dl, pos, col, tostring(text)); return end
  if im and im.ImDrawList_AddText then im.ImDrawList_AddText(dl, pos, col, tostring(text)); return end

  local cur = im.GetCursorScreenPos()
  im.SetCursorScreenPos(pos)
  if im.PushStyleColor then im.PushStyleColor(im.Col_Text, col) end
  im.TextUnformatted(tostring(text))
  if im.PopStyleColor then im.PopStyleColor() end
  im.SetCursorScreenPos(cur)
end

local function DL_PushClipRect(dl, a, b, intersectWithCurrent)
  if not dl then return false end
  if dl.PushClipRect then
    dl.PushClipRect(dl, a, b, (intersectWithCurrent == nil) and true or intersectWithCurrent)
    return true
  end
  if im and im.ImDrawList_PushClipRect then
    im.ImDrawList_PushClipRect(dl, a, b, (intersectWithCurrent == nil) and true or intersectWithCurrent)
    return true
  end
  return false
end

local function DL_PopClipRect(dl)
  if not dl then return end
  if dl.PopClipRect then dl.PopClipRect(dl); return end
  if im and im.ImDrawList_PopClipRect then im.ImDrawList_PopClipRect(dl); return end
end

-- Geometry helpers
-- Packet nodes are LOCAL meters: x=right, y=fwd, z=up
local function safeNode(nodes, name)
  if not nodes then return nil end
  local n = nodes[name]
  if not n or n.x == nil or n.y == nil or n.z == nil then return nil end
  return n
end

local function midpoint(a, b)
  return { x = (a.x + b.x) * 0.5, y = (a.y + b.y) * 0.5, z = (a.z + b.z) * 0.5 }
end

local function wheelCenter(nodes, n1, n2)
  local a, b = safeNode(nodes, n1), safeNode(nodes, n2)
  if not a or not b then return nil end
  return midpoint(a, b)
end

local function dist3DIn(a, b)
  local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
  return math.sqrt(dx * dx + dy * dy + dz * dz) * IN_PER_M
end

-- Side-view line intersection (Y/Z plane)
local function intersectYZ(p1, p2, p3, p4)
  local x1, y1 = p1.y, p1.z
  local x2, y2 = p2.y, p2.z
  local x3, y3 = p3.y, p3.z
  local x4, y4 = p4.y, p4.z

  local den = (x1 - x2) * (y3 - y4) - (y1 - y2) * (x3 - x4)
  if math.abs(den) < 1e-9 then return nil end

  local px = ((x1 * y2 - y1 * x2) * (x3 - x4) - (x1 - x2) * (x3 * y4 - y3 * x4)) / den
  local py = ((x1 * y2 - y1 * x2) * (y3 - y4) - (y1 - y2) * (x3 * y4 - y3 * x4)) / den

  return { y = px, z = py }
end

local function angleDegWrapped(a, b)
  local dy, dz = b.y - a.y, b.z - a.z
  local deg = math.deg(math.atan2(dz, dy))
  if deg > 90 then deg = deg - 180 end
  if deg < -90 then deg = deg + 180 end
  return deg
end

local DEG = "\194\176"
local function fmtSignedDeg(deg)
  return string.format("%+.0f%s", deg or 0.0, DEG)
end

M._resetBoolFalsePtrs = {
  manualRearTirePtr,
  manualFrontTirePtr,
  manualWheelbasePtr,
  useCogOverridePtr,
  useMetricPtr,
  useRLSidesPtr,
  logMasterEnabledPtr,
  logControlsOptionsOpenPtr,
  logPlotSmoothOpenPtr,
  logPlotAxisOpenPtr,
  logPlotFourlinkOpenPtr,
  logPlotNormalizePtr,
  logFourShowICPtr,
  logFourShowASCogPtr,
  logFourShowBarsPtr,
  logFourShowAxlePtr,
  logFourShowFWSpeedPtr,
  logFourShowRWSpeedPtr,
  logFourShowDSSpeedPtr,
  logFourShowBoostPtr,
  logFourShowRpmPtr,
  logFourShowGearPtr,
  logFourShowConvSlipPtr,
  logFourShowGLongPtr,
  logShockShowFrontDeltaPtr,
  logShockShowRearDeltaPtr,
  logShockShowFrontVelPtr,
  logShockShowRearVelPtr,
  logShockShowFrontRHPtr,
  logShockShowRearRHPtr,
  lockViewPtr,
}

M._resetBoolTruePtrs = {
  logAutoStartTransbrakePtr,
  logStopOnBrakePtr,
  M._logStopAtDistancePtr,
}

M._resetNumberDefaults = {
  { rearTireDiameterInPtr, DEFAULT_TIRE_DIAM_IN },
  { frontTireDiameterInPtr, DEFAULT_TIRE_DIAM_IN },
  { wheelbaseManualInPtr, DEFAULT_WHEELBASE_IN },
  { rearTireDiameterMmPtr, DEFAULT_TIRE_DIAM_IN * MM_PER_IN },
  { frontTireDiameterMmPtr, DEFAULT_TIRE_DIAM_IN * MM_PER_IN },
  { wheelbaseManualMmPtr, DEFAULT_WHEELBASE_IN * MM_PER_IN },
  { cgY_mPtr, 0.0 },
  { cgZ_mPtr, DEFAULT_CG_Z_M },
  { frontShockStrokeInPtr, DEFAULT_SHOCK_STROKE_IN },
  { rearShockStrokeInPtr, DEFAULT_SHOCK_STROKE_IN },
  { plotZoomPtr, DEFAULT_PLOT_ZOOM },
  { plotPanYPtr, 0.0 },
  { plotPanZPtr, 0.0 },
  { logPlotXAxisModePtr, 0 },
  { logPlotSmoothWindowPtr, 5 },
  { logPlotSmoothModePtr, 0 },
  { M._logStopDistanceMPtr, M._logStopDistanceDefaultM },
  { logGraphZoomPtr, 1.0 },
  { logGraphPanXPtr, 0.0 },
  { logGraphPanYPtr, 0.0 },
}

local function resetInputs()
  for i = 1, #M._resetBoolFalsePtrs do
    M._resetBoolFalsePtrs[i][0] = false
  end
  for i = 1, #M._resetBoolTruePtrs do
    M._resetBoolTruePtrs[i][0] = true
  end
  for i = 1, #M._resetNumberDefaults do
    local row = M._resetNumberDefaults[i]
    row[1][0] = row[2]
  end

  _lastUseMetric = not useMetricPtr[0]
  syncUnitMirrors()
  plotSideView = "L"

  lockedPacket = nil
  activeMainTab = "Main"
  sideTabsLastDrawn = false
  plotDragState.active = false
  logGraphDragState.active = false
  if M._shockPlotView then
    if M._shockPlotView.zoom then M._shockPlotView.zoom[0] = 1.0 end
    if M._shockPlotView.panX then M._shockPlotView.panX[0] = 0.0 end
    if M._shockPlotView.panY then M._shockPlotView.panY[0] = 0.0 end
    if M._shockPlotView.drag then M._shockPlotView.drag.active = false end
  end
  logTransbrakeArmed = false

  forceRefresh = true
  shockResetRequested = true
end

local function getCgMeters(packet)
  if useCogOverridePtr[0] then
    return { y = cgY_mPtr[0], z = cgZ_mPtr[0] }
  end

  if packet and type(packet.cog) == "table" and type(packet.cog.y) == "number" and type(packet.cog.z) == "number" then
    return { y = packet.cog.y, z = packet.cog.z }
  end

  return { y = cgY_mPtr[0], z = cgZ_mPtr[0] }
end

-- Injector: load the vehicle extension (throttled), and keep packet verbosity in sync.
local function ensureCollectorLoaded(dt)
  local now = os.clock() or 0
  if (now - (injectLastWallT or 0)) < 0.5 then return end
  injectLastWallT = now

  if not (be and be.getPlayerVehicle) then return end
  local veh = be:getPlayerVehicle(0)
  if not veh then return end

  local wantVerbose = verbosePacketPtr and verbosePacketPtr[0] and "true" or "false"
  veh:queueLuaCommand(string.format([[
    if extensions and extensions.load then
      if not extensions.fourlinkDataCollector then pcall(function() extensions.load("fourlinkDataCollector") end) end
      if extensions.fourlinkDataCollector then
        if extensions.fourlinkDataCollector.setVerbosePacket then extensions.fourlinkDataCollector.setVerbosePacket(%s) end
      end
    end
  ]], wantVerbose))
end

-- Optional GE-driven sampling (OFF by default). If enabled, GE polls the vehicle at a fixed interval.
-- Also auto-polls while paused (dt ~ 0) so the app can still read values.
local function requestCollectorTick(dt)
  local geDriven = geDrivesSamplingPtr and geDrivesSamplingPtr[0]
  local pausedLike = (type(dt) ~= "number") or (math.abs(dt) <= 1e-6)
  if not geDriven and not pausedLike then return end

  local now = os.clock() or 0
  if (now - (geTickLastWallT or 0)) < 0.05 then return end -- 20 Hz poll
  geTickLastWallT = now

  if not (be and be.getPlayerVehicle) then return end
  local veh = be:getPlayerVehicle(0)
  if not veh then return end

  local reason = pausedLike and "ge_tick_paused" or "ge_tick"
  veh:queueLuaCommand(string.format([[
    if extensions and extensions.fourlinkDataCollector and extensions.fourlinkDataCollector.tryCollectNow then
      extensions.fourlinkDataCollector.tryCollectNow(%q)
    end
  ]], reason))
end

local function requestLuaReload()
  pendingLuaReload = true
  dbg_add("Reload requested (GE + vehicle)...")
end

function M.on4linkDataCollected(data)
  if type(data) ~= "table" then return end
  data.nodes = data.nodes or {}
  data.missing = data.missing or {}
  if data.tuningSnapshot == false then
    M._tuningSnapshot = nil
  elseif type(data.tuningSnapshot) == "table" then
    M._tuningSnapshot = data.tuningSnapshot
  end

  dbg_rx_throttled(data)

  local reason = tostring(data.reason or "")
  if reason == "collector_loaded"
    or reason == "collector_NOT_loaded"
    or reason == "no_extensions_load"
    or reason:match("^inject_error:")
  then
    lastStatus = data
    return
  end
  if reason == "collector_error" then
    lastStatus = data
    lastCollectorErrorMsg = tostring(data.collectorError or "unknown collector error")
    dbg_add("collector_error: " .. lastCollectorErrorMsg)
    return
  end

  lastPacket = data
  lastPacketTime = os.clock() or 0
  lastCollectorErrorMsg = nil

  if data.vehicleId ~= lastBeamDetectVehId then
    lastBeamDetect = nil
    lastBeamDetectVehId = data.vehicleId
    requestSuspensionBeamDetect(true)
  elseif lastBeamDetect == nil then
    requestSuspensionBeamDetect(false)
  end

  -- Update GE-side smoothing targets (cheap: only the nodes we already receive)
  local vehId = data.vehicleId
  if vehId ~= _smooth.vehId then
    _smooth.vehId = vehId
    _smooth.has = false
    _smooth.tgNodes = {}
    _smooth.smNodes = {}
  end
  if type(data.nodes) == "table" then
    _smooth.tgNodes = data.nodes
  end

  if not lockViewPtr[0] then
    forceRefresh = true
  end
end

local function smoothStep(dt)
  if not (smoothingEnabledPtr and smoothingEnabledPtr[0]) then
    return
  end
  if not _smooth.tgNodes or type(_smooth.tgNodes) ~= "table" then
    return
  end
  local tau = smoothTauPosPtr and smoothTauPosPtr[0] or 0.08

  if not _smooth.has then
    -- First sample (or vehicle change): snap to target so we don't "ease in" from nil
    for k, t in pairs(_smooth.tgNodes) do
      if type(t) == "table" and type(t.x) == "number" and type(t.y) == "number" and type(t.z) == "number" then
        _smooth.smNodes[k] = { x = t.x, y = t.y, z = t.z }
      end
    end
    _smooth.has = true
    return
  end

  -- In-place smoothing, no per-frame allocations except when new keys appear
  for k, t in pairs(_smooth.tgNodes) do
    if type(t) == "table" and type(t.x) == "number" and type(t.y) == "number" and type(t.z) == "number" then
      local v = _smooth.smNodes[k]
      if v == nil then
        _smooth.smNodes[k] = { x = t.x, y = t.y, z = t.z }
      else
        expSmoothVec3(v, t, dt, tau)
      end
    end
  end
end

local function packetNodes(packet)
  if packet and smoothingEnabledPtr[0] and _smooth.has and packet.vehicleId == _smooth.vehId then
    return _smooth.smNodes
  end
  return (packet and packet.nodes) or {}
end

requestSuspensionBeamDetect = function(force)
  if not (be and be.getPlayerVehicle) then
    if force then dbg_add("Detect beams: vehicle API unavailable") end
    return
  end
  local veh = be:getPlayerVehicle(0)
  if not veh then
    if force then dbg_add("Detect beams: no player vehicle") end
    return
  end

  local vehId = (lastPacket and lastPacket.vehicleId) or ((veh.getId and veh:getId()) or -1)
  local now = os.clock() or 0
  if (not force) and beamDetectReq.vehId == vehId and (now - (beamDetectReq.t or 0)) < 1.5 then
    return
  end

  beamDetectReq.vehId = vehId
  beamDetectReq.t = now
  veh:queueLuaCommand([[
    if extensions and extensions.fourlinkDataCollector and extensions.fourlinkDataCollector.detectSuspensionBeams then
      extensions.fourlinkDataCollector.detectSuspensionBeams()
    end
  ]])
end

function M.on4linkBeamDetect(data)
  if type(data) ~= "table" then return end
  if not data.ok then
    lastBeamDetect = nil
    return
  end
  local r = (type(data.result) == "table") and data.result or {}
  lastBeamDetect = r
  if lastPacket and lastPacket.vehicleId ~= nil then
    lastBeamDetectVehId = lastPacket.vehicleId
  end
end

function M.on4linkBarBeamDetect(data)
  if type(data) ~= "table" then return end
  if not data.ok then return end
end

local function firstActiveKey(nodesW, nodesL, keys)
  for i = 1, #keys do
    local k = keys[i]
    if (nodesW and nodesW[k]) or (nodesL and nodesL[k]) then
      return k
    end
  end
  return keys[1]
end

local function firstNodePos(nodes, keys)
  for i = 1, #keys do
    local p = nodes[keys[i]]
    if type(p) == "table" and type(p.x) == "number" and type(p.y) == "number" and type(p.z) == "number" then
      return p
    end
  end
  return nil
end

local function calculate(packet)
  lastError = nil
  local nodes = packetNodes(packet)
  if not packet or type(nodes) ~= "table" then
    lastError = "packet.nodes is missing"
    return nil
  end

  -- Wheel centers (local meters)
  local RL = wheelCenter(nodes, "rw1ll", "rw1l")
  local RR = wheelCenter(nodes, "rw1rr", "rw1r")
  local FL = wheelCenter(nodes, "fw1ll", "fw1l")
  local FR = wheelCenter(nodes, "fw1rr", "fw1r")

  local rearAxle = (RL and RR) and midpoint(RL, RR) or nil
  local frontAxle = (FL and FR) and midpoint(FL, FR) or nil

  if not rearAxle then
    lastError = "Missing rear wheel nodes (rw1*)"
    return nil
  end

  local function toInYZ(node)
    return { y = node.y * IN_PER_M, z = node.z * IN_PER_M }
  end

  local rearAx_in = toInYZ(rearAxle)
  local frontAx_in = frontAxle and toInYZ(frontAxle) or nil

  -- Tires
  local rearDiaIn = DEFAULT_TIRE_DIAM_IN
  local frontDiaIn = DEFAULT_TIRE_DIAM_IN

  if type(packet.rearWheelRadiusM) == "number" and packet.rearWheelRadiusM > 0 then
    rearDiaIn = (packet.rearWheelRadiusM * 2.0) * IN_PER_M
  end
  if type(packet.frontWheelRadiusM) == "number" and packet.frontWheelRadiusM > 0 then
    frontDiaIn = (packet.frontWheelRadiusM * 2.0) * IN_PER_M
  else
    frontDiaIn = rearDiaIn
  end

  if manualRearTirePtr[0] then
    rearDiaIn = rearTireDiameterInPtr[0]
  else
    rearTireDiameterInPtr[0] = rearDiaIn
    rearTireDiameterMmPtr[0] = rearDiaIn * MM_PER_IN
  end

  if manualFrontTirePtr[0] then
    frontDiaIn = frontTireDiameterInPtr[0]
  else
    frontTireDiameterInPtr[0] = frontDiaIn
    frontTireDiameterMmPtr[0] = frontDiaIn * MM_PER_IN
  end

  local rearRadiusIn = rearDiaIn * 0.5
  local frontRadiusIn = frontDiaIn * 0.5

  -- Ground at rear contact
  local groundZ_in = rearAx_in.z - rearRadiusIn

  local function Z0(p) return { y = p.y, z = p.z - groundZ_in } end
  local rearWheelCenter = Z0(rearAx_in)
  local frontWheelCenter = frontAx_in and Z0(frontAx_in) or nil

  local wheelbaseAutoIn = frontWheelCenter and (frontWheelCenter.y - rearWheelCenter.y) or nil
  local wheelbaseIn = manualWheelbasePtr[0] and wheelbaseManualInPtr[0] or (wheelbaseAutoIn or wheelbaseManualInPtr[0])
  if not manualWheelbasePtr[0] then wheelbaseManualMmPtr[0] = wheelbaseManualInPtr[0] * MM_PER_IN end

  -- Rear contact patch = origin
  local y0 = rearWheelCenter.y
  local function shiftY(p) if not p then return nil end return { y = p.y - y0, z = p.z } end

  rearWheelCenter = shiftY(rearWheelCenter)
  frontWheelCenter = shiftY(frontWheelCenter)

  local cgM = getCgMeters(packet)
  if (not cgM.y) or math.abs(cgM.y) < 1e-9 then
    cgM = { y = (wheelbaseIn * 0.5) / IN_PER_M, z = cgM.z }
  end

  local cg_in = { y = cgM.y * IN_PER_M, z = cgM.z * IN_PER_M }
  local cg0 = shiftY(Z0(cg_in))

  local dsFrom, dsTo = nil, nil
  do
    local ds = (type(packet.driveshaftNodes) == "table") and packet.driveshaftNodes or nil
    local fromKey = (ds and type(ds.from) == "string") and ds.from or "tra1"
    local toKey = (ds and type(ds.to) == "string") and ds.to or "ax3"
    local pFrom = safeNode(nodes, fromKey)
    local pTo = safeNode(nodes, toKey)
    if pFrom and pTo then
      dsFrom = shiftY(Z0(toInYZ(pFrom)))
      dsTo = shiftY(Z0(toInYZ(pTo)))
    end
  end

  -- 4-link bars (beam-first, node fallback)
  local sel = (packet and type(packet.fourlinkSel) == "table") and packet.fourlinkSel or nil
  local barPts = (packet and type(packet.fourlinkBarPts) == "table") and packet.fourlinkBarPts or nil

  local function ptsSide(rx2, ax4, rx1, axsh)
    return shiftY(Z0(toInYZ(rx2))),
      shiftY(Z0(toInYZ(ax4))),
      shiftY(Z0(toInYZ(rx1))),
      shiftY(Z0(toInYZ(axsh)))
  end

  local function buildSideGeom(rx2, ax4, rx1, axsh)
    if not (rx2 and ax4 and rx1 and axsh) then return nil end
    local sUc, sUa, sLc, sLa = ptsSide(rx2, ax4, rx1, axsh)
    if not (sUc and sUa and sLc and sLa) then return nil end
    return {
      Uc = sUc,
      Ua = sUa,
      Lc = sLc,
      La = sLa,
      upperLenIn = dist3DIn(rx2, ax4),
      lowerLenIn = dist3DIn(rx1, axsh),
      upperDeg = angleDegWrapped(sUc, sUa),
      lowerDeg = angleDegWrapped(sLc, sLa),
      ic = intersectYZ(sUc, sUa, sLc, sLa),
    }
  end

  local side, Uc, Ua, Lc, La = nil, nil, nil, nil, nil
  local upperLenIn, lowerLenIn, upperDeg, lowerDeg = nil, nil, nil, nil

  if barPts then
    local ul, ur = barPts.upperL, barPts.upperR
    local ll, lr = barPts.lowerL, barPts.lowerR
    local haveL = ul and ul.chassis and ul.axle and ll and ll.chassis and ll.axle
    local haveR = ur and ur.chassis and ur.axle and lr and lr.chassis and lr.axle
    local prefLeft = (not sel or tostring(sel.side or "L") == "L")
    if haveL or haveR then
      side = (prefLeft and haveL) and "L" or ((not prefLeft and haveR) and "R" or (haveL and "L" or "R"))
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
    end
  end

  if (not side) and sel and sel.rx2 and sel.ax4 and sel.rx1 and sel.axsh then
    local rx2 = safeNode(nodes, sel.rx2)
    local ax4 = safeNode(nodes, sel.ax4)
    local rx1 = safeNode(nodes, sel.rx1)
    local axsh = safeNode(nodes, sel.axsh)
    if rx2 and ax4 and rx1 and axsh then
      side = sel.side or "L"
      Uc, Ua, Lc, La = ptsSide(rx2, ax4, rx1, axsh)
      upperLenIn = dist3DIn(rx2, ax4)
      lowerLenIn = dist3DIn(rx1, axsh)
      upperDeg = angleDegWrapped(Uc, Ua)
      lowerDeg = angleDegWrapped(Lc, La)
    end
  end

  if not side then
    local rx2l = safeNode(nodes, "rx2l") or safeNode(nodes, "f6ll") or safeNode(nodes, "f6l") or safeNode(nodes, "f6L")
    local ax4l = safeNode(nodes, "ax4l")
    local rx1l = safeNode(nodes, "rx1l")
    local axshl = safeNode(nodes, "axshl")
    local rx2r = safeNode(nodes, "rx2r") or safeNode(nodes, "f6rr") or safeNode(nodes, "f6r") or safeNode(nodes, "f6R")
    local ax4r = safeNode(nodes, "ax4r")
    local rx1r = safeNode(nodes, "rx1r")
    local axshr = safeNode(nodes, "axshr")

    local haveLeft = rx2l and ax4l and rx1l and axshl
    local haveRight = rx2r and ax4r and rx1r and axshr

    if haveLeft or haveRight then
      side = haveLeft and "L" or "R"
      if haveLeft then
        Uc, Ua, Lc, La = ptsSide(rx2l, ax4l, rx1l, axshl)
        upperLenIn = dist3DIn(rx2l, ax4l)
        lowerLenIn = dist3DIn(rx1l, axshl)
      else
        Uc, Ua, Lc, La = ptsSide(rx2r, ax4r, rx1r, axshr)
        upperLenIn = dist3DIn(rx2r, ax4r)
        lowerLenIn = dist3DIn(rx1r, axshr)
      end
      upperDeg = angleDegWrapped(Uc, Ua)
      lowerDeg = angleDegWrapped(Lc, La)
    end
  end
  local ic = nil
  if Uc and Ua and Lc and La then
    ic = intersectYZ(Uc, Ua, Lc, La)
  end

  local sideGeom = { L = nil, R = nil }
  if barPts then
    local ul, ur = barPts.upperL, barPts.upperR
    local ll, lr = barPts.lowerL, barPts.lowerR
    if ul and ul.chassis and ul.axle and ll and ll.chassis and ll.axle then
      sideGeom.L = buildSideGeom(ul.chassis, ul.axle, ll.chassis, ll.axle)
    end
    if ur and ur.chassis and ur.axle and lr and lr.chassis and lr.axle then
      sideGeom.R = buildSideGeom(ur.chassis, ur.axle, lr.chassis, lr.axle)
    end
  end
  if (not sideGeom.L) or (not sideGeom.R) then
    local rx2l = safeNode(nodes, "rx2l") or safeNode(nodes, "f6ll") or safeNode(nodes, "f6l") or safeNode(nodes, "f6L")
    local ax4l = safeNode(nodes, "ax4l")
    local rx1l = safeNode(nodes, "rx1l")
    local axshl = safeNode(nodes, "axshl")
    local rx2r = safeNode(nodes, "rx2r") or safeNode(nodes, "f6rr") or safeNode(nodes, "f6r") or safeNode(nodes, "f6R")
    local ax4r = safeNode(nodes, "ax4r")
    local rx1r = safeNode(nodes, "rx1r")
    local axshr = safeNode(nodes, "axshr")
    if (not sideGeom.L) and rx2l and ax4l and rx1l and axshl then
      sideGeom.L = buildSideGeom(rx2l, ax4l, rx1l, axshl)
    end
    if (not sideGeom.R) and rx2r and ax4r and rx1r and axshr then
      sideGeom.R = buildSideGeom(rx2r, ax4r, rx1r, axshr)
    end
  end
  if side and Uc and Ua and Lc and La and (not sideGeom[side]) then
    sideGeom[side] = {
      Uc = Uc,
      Ua = Ua,
      Lc = Lc,
      La = La,
      upperLenIn = upperLenIn,
      lowerLenIn = lowerLenIn,
      upperDeg = upperDeg,
      lowerDeg = lowerDeg,
      ic = ic,
    }
  end
  if (not sideGeom.L) and (not sideGeom.R) then
    sideGeom = nil
  end

  local useRLSides = useRLSidesPtr and useRLSidesPtr[0]
  local icForAntiSquat = ic
  local icCenter = nil
  if type(sideGeom) == "table" then
    local lIc = sideGeom.L and sideGeom.L.ic
    local rIc = sideGeom.R and sideGeom.R.ic
    if useRLSides then
      if lIc and rIc and type(lIc.y) == "number" and type(lIc.z) == "number" and type(rIc.y) == "number" and type(rIc.z) == "number" then
        icCenter = {
          y = (lIc.y + rIc.y) * 0.5,
          z = (lIc.z + rIc.z) * 0.5,
        }
        icForAntiSquat = icCenter
      elseif lIc then
        icForAntiSquat = lIc
      elseif rIc then
        icForAntiSquat = rIc
      end
    else
      if lIc then
        icForAntiSquat = lIc
      elseif rIc then
        icForAntiSquat = rIc
      end
    end
  end

  local antiSquatAtCogPct = nil
  if icForAntiSquat and cg0 and cg0.z and cg0.z > 1e-6 then
    local dy = icForAntiSquat.y
    if math.abs(dy) > 1e-6 then
      local slope = icForAntiSquat.z / dy

      if cg0.y and math.abs(cg0.y) > 1e-6 then
        local zAtCg = slope * cg0.y
        antiSquatAtCogPct = (zAtCg / cg0.z) * 100.0
      end
    end
  end

  -- Keep IC numeric outputs consistent with anti-squat reference:
  -- use center IC when both sides exist, otherwise single-side IC.
  local icForMetrics = icForAntiSquat or ic
  local icLengthIn = (type(icForMetrics) == "table" and type(icForMetrics.y) == "number") and icForMetrics.y or nil
  local icHeightIn = (type(icForMetrics) == "table" and type(icForMetrics.z) == "number") and icForMetrics.z or nil

  -- Separation (upper/lower at axle) and axle steer (rear axle yaw)
  local separationIn = (Ua and La) and math.abs(Ua.z - La.z) or nil
  local axleSteerDeg = nil
  if RL and RR then
    local dx = (RR.x - RL.x)
    local dy = (RR.y - RL.y)
    axleSteerDeg = math.deg(math.atan2(dy, dx)) -- 0 = straight
    if axleSteerDeg > 90 then axleSteerDeg = axleSteerDeg - 180 end
    if axleSteerDeg < -90 then axleSteerDeg = axleSteerDeg + 180 end
  end

  -- Weight info from collector (optional)
  local massKg = tonumber(packet.massKg)
  local driveshaftAngleDeg = tonumber(packet.driveshaftAngleDeg)
  local pinionAngleDeg = tonumber(packet.pinionAngleDeg)
  local displayPinionAngleDeg = pinionAngleDeg
  local frontWheelSpeedMS = tonumber(packet.frontWheelSpeedMS)
  local rearWheelSpeedMS = tonumber(packet.rearWheelSpeedMS)
  local pitchDeg = tonumber(packet.pitchDeg)
  local driveshaftRpm = tonumber(packet.driveshaftRpm)
  local boostKPa = tonumber(packet.boostKPa)
  local boostSource = packet.boostSource
  local brakeInput = tonumber(packet.brakeInput)
  local gLong = tonumber(packet.gLong)
  local engineRpm = tonumber(packet.engineRpm)
  local gearIndex = packet.gearIndex
  local converterSlipPct = tonumber(packet.converterSlipPct)
  local frontPct, rearPct = nil, nil
  if massKg and type(packet.weightFrontFrac) == "number" and type(packet.weightRearFrac) == "number" then
    frontPct = packet.weightFrontFrac * 100.0
    rearPct = packet.weightRearFrac * 100.0
  end

  -- Fallback weight split from CoG position (static)
  if (not frontPct or not rearPct) and cg0 and wheelbaseIn and wheelbaseIn > 1e-6 then
    local f = cg0.y / wheelbaseIn
    if f < 0 then f = 0 end
    if f > 1 then f = 1 end
    frontPct = f * 100.0
    rearPct = (1 - f) * 100.0
  end

  return {
    side = side,

    wheelbaseAutoIn = wheelbaseAutoIn,
    wheelbaseIn = wheelbaseIn,

    rearRadiusIn = rearRadiusIn,
    frontRadiusIn = frontRadiusIn,

    rearWheelCenter = rearWheelCenter,
    frontWheelCenter = frontWheelCenter,

    cg0 = cg0,
    dsFrom = dsFrom,
    dsTo = dsTo,

    Uc = Uc,
    Ua = Ua,
    Lc = Lc,
    La = La,
    sideGeom = sideGeom,

    ic = ic,
    icCenter = icCenter,
    icForAntiSquat = icForAntiSquat,
    icLengthIn = icLengthIn,
    icHeightIn = icHeightIn,

    antiSquatAtCogPct = antiSquatAtCogPct,

    upperLenIn = upperLenIn,
    lowerLenIn = lowerLenIn,
    upperDeg = upperDeg,
    lowerDeg = lowerDeg,

    separationIn = separationIn,
    axleSteerDeg = axleSteerDeg,
    driveshaftAngleDeg = displayPinionAngleDeg,
    frontWheelSpeedMS = frontWheelSpeedMS,
    rearWheelSpeedMS = rearWheelSpeedMS,
    pitchDeg = pitchDeg,
    driveshaftRpm = driveshaftRpm,
    boostKPa = boostKPa,
    boostSource = boostSource,
    brakeInput = brakeInput,
    engineRpm = engineRpm,
    gearIndex = gearIndex,
    converterSlipPct = converterSlipPct,
    gLong = gLong,

    massKg = massKg,
    frontPct = frontPct,
    rearPct = rearPct,
  }
end

function M.onAction(actionName, value)
  if type(actionName) ~= "string" then return end
  if type(value) ~= "number" then return end

  local nameLower = actionName:lower()
  if nameLower:find("transbrake", 1, true) then
    ACTION_LOG.lastTransbrake = value
  end

  if not ACTION_LOG.enabled then return end
  ACTION_LOG.lines[#ACTION_LOG.lines + 1] = string.format("%s | %s = %.3f", os.date("%H:%M:%S"), actionName, value)
  while #ACTION_LOG.lines > ACTION_LOG.max do
    table.remove(ACTION_LOG.lines, 1)
  end
end

function M.toggleWindow()
  windowOpenPtr[0] = not windowOpenPtr[0]
  log("I", "fourlinkProcessor", "toggleWindow -> " .. tostring(windowOpenPtr[0]))
end

local function clipLineToRect(xMin, yMin, xMax, yMax, pA, pB)
  local function outCode(x, y)
    local c = 0
    if x < xMin then c = bor(c, 1) end
    if x > xMax then c = bor(c, 2) end
    if y < yMin then c = bor(c, 4) end
    if y > yMax then c = bor(c, 8) end
    return c
  end

  local x1, y1 = pA.x, pA.y
  local x2, y2 = pB.x, pB.y
  local c1 = outCode(x1, y1)
  local c2 = outCode(x2, y2)

  while true do
    if bor(c1, c2) == 0 then
      return im.ImVec2(x1, y1), im.ImVec2(x2, y2)
    end
    if band(c1, c2) ~= 0 then
      return nil, nil
    end

    local cOut = (c1 ~= 0) and c1 or c2
    local x, y

    if band(cOut, 8) ~= 0 then
      x = x1 + (x2 - x1) * (yMax - y1) / (y2 - y1)
      y = yMax
    elseif band(cOut, 4) ~= 0 then
      x = x1 + (x2 - x1) * (yMin - y1) / (y2 - y1)
      y = yMin
    elseif band(cOut, 2) ~= 0 then
      y = y1 + (y2 - y1) * (xMax - x1) / (x2 - x1)
      x = xMax
    else
      y = y1 + (y2 - y1) * (xMin - x1) / (x2 - x1)
      x = xMin
    end

    if cOut == c1 then
      x1, y1 = x, y
      c1 = outCode(x1, y1)
    else
      x2, y2 = x, y
      c2 = outCode(x2, y2)
    end
  end
end

local function drawPlot(calc)
  if not calc then return end

  local dl = im.GetWindowDrawList()
  local p0 = im.GetCursorScreenPos()
  local avail = im.GetContentRegionAvail()

  local plotW = math.max(1, avail.x)
  local plotH = math.max(1, avail.y)

  local p1 = im.ImVec2(p0.x + plotW, p0.y + plotH)

  local function readMouseWheelDelta()
    if im and im.GetMouseWheel then
      local ok, w = pcall(im.GetMouseWheel)
      if ok and type(w) == "number" then return w end
    end
    if im and im.GetIO then
      local ok, io = pcall(im.GetIO)
      if ok and io then
        local w = io.MouseWheel
        if type(w) == "number" then return w end
      end
    end
    return 0
  end

  local function readMousePos()
    if im and im.GetMousePos then
      local ok, p = pcall(im.GetMousePos)
      if ok and p and type(p.x) == "number" and type(p.y) == "number" then return p end
    end
    return nil
  end

  local function readMouseDownLeft()
    if im and im.IsMouseDown then
      local ok, d = pcall(im.IsMouseDown, 0)
      if ok and type(d) == "boolean" then return d end
    end
    if im and im.GetIO then
      local ok, io = pcall(im.GetIO)
      if ok and io and type(io.MouseDown) == "table" then
        local d = io.MouseDown[0]
        if type(d) == "boolean" then return d end
      end
    end
    return false
  end

  local function pointInRect(mx, my, x0, y0, x1, y1)
    return mx >= x0 and mx <= x1 and my >= y0 and my <= y1
  end

  local allowRLSides = useRLSidesPtr and useRLSidesPtr[0]
  if not allowRLSides then
    plotSideView = "L"
  end

  local btnW, btnH, btnGap = 76, 22, 8
  local btnTotalW = btnW * 3 + btnGap * 2
  local btnX0 = p0.x + math.max(0, (plotW - btnTotalW) * 0.5)
  local btnY0 = p0.y + 8
  local leftRect = { x0 = btnX0, y0 = btnY0, x1 = btnX0 + btnW, y1 = btnY0 + btnH }
  local bothRect = { x0 = btnX0 + btnW + btnGap, y0 = btnY0, x1 = btnX0 + btnW + btnGap + btnW, y1 = btnY0 + btnH }
  local rightRect = { x0 = btnX0 + (btnW + btnGap) * 2, y0 = btnY0, x1 = btnX0 + (btnW + btnGap) * 2 + btnW, y1 = btnY0 + btnH }

  local mpNow = readMousePos()
  local mdNow = readMouseDownLeft()
  local hoverLeft, hoverBoth, hoverRight = false, false, false
  if allowRLSides and mpNow then
    hoverLeft = pointInRect(mpNow.x, mpNow.y, leftRect.x0, leftRect.y0, leftRect.x1, leftRect.y1)
    hoverBoth = pointInRect(mpNow.x, mpNow.y, bothRect.x0, bothRect.y0, bothRect.x1, bothRect.y1)
    hoverRight = pointInRect(mpNow.x, mpNow.y, rightRect.x0, rightRect.y0, rightRect.x1, rightRect.y1)
  end
  local sideBtnsHover = hoverLeft or hoverBoth or hoverRight
  local sideBtnClicked = allowRLSides and mdNow and (not plotSideBtnMouseWasDown)
  if sideBtnClicked then
    if hoverLeft then
      plotSideView = "L"
    elseif hoverBoth then
      plotSideView = "B"
    elseif hoverRight then
      plotSideView = "R"
    end
  end
  plotSideBtnMouseWasDown = mdNow

  local plotHovered = (im.IsMouseHoveringRect and im.IsMouseHoveringRect(p0, p1)) or false
  if plotHovered and (not sideBtnsHover) then
    local wheel = readMouseWheelDelta()
    if math.abs(wheel) > 1e-6 then
      local z = plotZoomPtr[0] or 1.0
      if wheel > 0 then
        z = z * (1.0 + 0.10 * math.min(4, wheel))
      else
        z = z / (1.0 + 0.10 * math.min(4, -wheel))
      end
      if z < MAIN_PLOT_MIN_ZOOM then z = MAIN_PLOT_MIN_ZOOM end
      if z > 3.50 then z = 3.50 end
      plotZoomPtr[0] = z
      if z <= 1.000001 then
        plotPanYPtr[0] = 0.00
        plotPanZPtr[0] = 0.00
        plotDragState.active = false
      end
    end
  end

  DL_AddRectFilled(dl, p0, p1, ColU32(0.075, 0.075, 0.085, 1), 12, 0)
  DL_AddRect(dl, p0, p1, ColU32(0.19, 0.19, 0.22, 0.95), 12, 0, 1)
  local clipA = im.ImVec2(p0.x + 1, p0.y + 1)
  local clipB = im.ImVec2(p1.x - 1, p1.y - 1)
  local clipPushed = DL_PushClipRect(dl, clipA, clipB, true)

  -- Very subtle panel grid (screen-space) to improve depth without visual noise.
  do
    local step = 24
    local majorEvery = 4
    local colMinor = ColU32(0.90, 0.92, 1.00, 0.035)
    local colMajor = ColU32(0.90, 0.92, 1.00, 0.06)
    local i = 1
    local x = p0.x + step
    while x < p1.x do
      local col = ((i % majorEvery) == 0) and colMajor or colMinor
      DL_AddLine(dl, im.ImVec2(x, p0.y + 1), im.ImVec2(x, p1.y - 1), col, 1)
      x = x + step
      i = i + 1
    end
    i = 1
    local y = p0.y + step
    while y < p1.y do
      local col = ((i % majorEvery) == 0) and colMajor or colMinor
      DL_AddLine(dl, im.ImVec2(p0.x + 1, y), im.ImVec2(p1.x - 1, y), col, 1)
      y = y + step
      i = i + 1
    end
  end

  local minY, maxY = -20, calc.wheelbaseIn + 20
  local minZ, maxZ = -10, (calc.cg0 and calc.cg0.z or 40) + 20

  local activeSideKey = "L"
  if plotSideView == "R" then activeSideKey = "R" end
  if type(calc.sideGeom) == "table" and not calc.sideGeom[activeSideKey] then
    if calc.sideGeom.L then
      activeSideKey = "L"
    elseif calc.sideGeom.R then
      activeSideKey = "R"
    end
  end
  local otherSideKey = (activeSideKey == "L") and "R" or "L"
  local plotSides = {}
  local function addPlotSide(key, src, primary)
    if type(src) ~= "table" then return end
    if not (src.Uc and src.Ua and src.Lc and src.La) then return end
    for i = 1, #plotSides do
      if plotSides[i].key == key then
        if primary then plotSides[i].primary = true end
        return
      end
    end
    plotSides[#plotSides + 1] = {
      key = key,
      primary = primary and true or false,
      Uc = src.Uc,
      Ua = src.Ua,
      Lc = src.Lc,
      La = src.La,
    }
  end
  if type(calc.sideGeom) == "table" then
    addPlotSide(activeSideKey, calc.sideGeom[activeSideKey], true)
    if plotSideView == "B" then
      addPlotSide(otherSideKey, calc.sideGeom[otherSideKey], false)
    end
  end
  if #plotSides == 0 then
    addPlotSide(activeSideKey, calc, true)
  end

  local plotUc, plotUa, plotLc, plotLa, plotIc = calc.Uc, calc.Ua, calc.Lc, calc.La, calc.ic
  if type(calc.sideGeom) == "table" and type(calc.sideGeom[activeSideKey]) == "table" then
    local sg = calc.sideGeom[activeSideKey]
    plotUc, plotUa, plotLc, plotLa, plotIc = sg.Uc, sg.Ua, sg.Lc, sg.La, sg.ic
  end
  if allowRLSides and plotSideView == "B" and type(calc.icForAntiSquat) == "table" then
    local icB = calc.icForAntiSquat
    if type(icB.y) == "number" and type(icB.z) == "number" then
      plotIc = { y = icB.y, z = icB.z }
    end
  end

  local function extPoint(p)
    if not p then return end
    if p.y < minY then minY = p.y end
    if p.y > maxY then maxY = p.y end
    if p.z < minZ then minZ = p.z end
    if p.z > maxZ then maxZ = p.z end
  end

  if plotShowWheelsPtr[0] then
    extPoint({ y = 0, z = 0 })
    extPoint({ y = 0, z = calc.rearRadiusIn })
    extPoint({ y = calc.wheelbaseIn, z = 0 })
    extPoint({ y = calc.wheelbaseIn, z = calc.frontRadiusIn })

    minZ = math.min(minZ, -calc.rearRadiusIn)
    maxZ = math.max(maxZ, calc.rearRadiusIn * 2)
  end

  if plotShowLinksPtr[0] then
    for i = 1, #plotSides do
      local sdat = plotSides[i]
      extPoint(sdat.Uc); extPoint(sdat.Ua); extPoint(sdat.Lc); extPoint(sdat.La)
    end
  end
  -- Intentionally do NOT include IC in auto-zoom bounds.
  -- This keeps plot scale stable even when IC is far outside view.
  if plotShowCogPtr[0] then extPoint(calc.cg0) end
  if plotShowDriveshaftPtr[0] then
    extPoint(calc.dsFrom)
    extPoint(calc.dsTo)
  end

  local padY, padZ = 12, 12
  minY, maxY = minY - padY, maxY + padY
  minZ, maxZ = minZ - padZ, maxZ + padZ

  local spanY = math.max(1e-6, maxY - minY)
  local spanZ = math.max(1e-6, maxZ - minZ)

  local sx = plotW / spanY
  -- Keep vertical resize from acting like implicit zoom when the window grows.
  local fitH = math.min(plotH, 320)
  local sy = fitH / spanZ
  local s = math.min(sx, sy) * (plotZoomPtr[0] or 1.0)

  local canPan = (plotZoomPtr[0] or 1.0) > 1.001
  if canPan and plotHovered and (not sideBtnsHover) and mdNow then
    local mp = readMousePos()
    if mp then
      if plotDragState.active then
        local dx = mp.x - plotDragState.x
        local dy = mp.y - plotDragState.y
        if math.abs(dx) > 1e-6 or math.abs(dy) > 1e-6 then
          plotPanYPtr[0] = plotPanYPtr[0] - (dx / math.max(1e-6, s))
          plotPanZPtr[0] = plotPanZPtr[0] + (dy / math.max(1e-6, s))
        end
      end
      plotDragState.active = true
      plotDragState.x = mp.x
      plotDragState.y = mp.y
    end
  else
    plotDragState.active = false
  end

  local cxPlot = p0.x + plotW * 0.5
  local cyPlot = p0.y + plotH * 0.5

  local cyWorld = (minY + maxY) * 0.5 + (plotPanYPtr[0] or 0)
  local czWorld = (minZ + maxZ) * 0.5 + (plotPanZPtr[0] or 0)

  local function toScreen(yIn, zIn)
    local x = cxPlot + (yIn - cyWorld) * s
    local y = cyPlot - (zIn - czWorld) * s
    return { x = x, y = y }
  end

  local xMin, yMin = p0.x, p0.y
  local xMax, yMax = p0.x + plotW, p0.y + plotH

  local function drawLineClipped(y1, z1, y2, z2, col, thick)
    local a = toScreen(y1, z1)
    local b = toScreen(y2, z2)
    local A, B = clipLineToRect(xMin, yMin, xMax, yMax, a, b)
    if A then DL_AddLine(dl, A, B, col, thick or 1) end
  end

  local function drawTire(y, z, r, colFill, colOutline)
    local c = toScreen(y, z)
    local rr = math.max(1, r * s)
    -- Adaptive circle tessellation: keeps tires smooth when zoomed in.
    local seg = math.max(32, math.min(120, math.floor(rr * 1.8)))
    if (seg % 2) ~= 0 then seg = seg + 1 end
    DL_AddCircleFilled(dl, im.ImVec2(c.x, c.y), rr, colFill, seg)
    DL_AddCircle(dl, im.ImVec2(c.x, c.y), rr, colOutline, seg, 2)
  end

  -- Grid / references
  local colGrid = ColU32(0.25, 0.25, 0.27, 0.45)
  drawLineClipped(minY, 0, maxY, 0, colGrid, 1)                                               -- ground line (z=0)
  drawLineClipped(0, minZ, 0, maxZ, colGrid, 1)                                               -- rear contact vertical
  drawLineClipped(calc.wheelbaseIn, minZ, calc.wheelbaseIn, maxZ, colGrid, 1)                -- front contact vertical

  -- Wheels
  if plotShowWheelsPtr[0] then
    local colFill = ColU32(0.25, 0.25, 0.28, 0.55)
    local colOut = ColU32(0.55, 0.55, 0.62, 0.95)
    drawTire(0, calc.rearRadiusIn, calc.rearRadiusIn, colFill, colOut)
    drawTire(calc.wheelbaseIn, calc.frontRadiusIn, calc.frontRadiusIn, colFill, colOut)

    local rp = toScreen(0, 0)
    DL_AddCircleFilled(dl, im.ImVec2(rp.x, rp.y), 3, ColU32(0.90, 0.90, 0.92, 0.85), 12)
    if plotShowLabelsPtr[0] then
      DL_AddText(dl, im.ImVec2(rp.x + 8, rp.y + 6), ColU32(0.85, 0.85, 0.85, 1), "Rear contact")
    end
  end

  -- Neutral (100%) line
  if plotShowNeutralPtr[0] and calc.cg0 and calc.cg0.z then
    local colNeutral = ColU32(0.70, 0.70, 0.70, 0.55)
    drawLineClipped(0, 0, calc.wheelbaseIn, calc.cg0.z, colNeutral, 2)
    if plotShowLabelsPtr[0] then
      local p = toScreen(calc.wheelbaseIn, calc.cg0.z)
      DL_AddText(dl, im.ImVec2(p.x + 6, p.y - 10), ColU32(0.85, 0.85, 0.85, 1), "Neutral (100%)")
    end
  end

  -- CoG marker
  if plotShowCogPtr[0] and calc.cg0 then
    local colCgFill = ColU32(0.95, 0.75, 0.35, 0.95)
    local colCgOut = ColU32(0.98, 0.88, 0.60, 0.95)

    local c = toScreen(calc.cg0.y, calc.cg0.z)
    DL_AddCircleFilled(dl, im.ImVec2(c.x, c.y), 5, colCgFill, 18)
    DL_AddCircle(dl, im.ImVec2(c.x, c.y), 5, colCgOut, 18, 2)

    drawLineClipped(calc.cg0.y, 0, calc.cg0.y, calc.cg0.z, ColU32(0.95, 0.75, 0.35, 0.35), 1)

    if plotShowLabelsPtr[0] then
      DL_AddText(dl, im.ImVec2(c.x + 8, c.y - 14), ColU32(0.95, 0.85, 0.65, 1), "CoG")
    end
  end

  -- Side points
  if plotShowSidePointsPtr[0] and #plotSides > 0 then
    local function pt(p, col)
      local spt = toScreen(p.y, p.z)
      DL_AddCircleFilled(dl, im.ImVec2(spt.x, spt.y), 3, col, 12)
    end
    for i = 1, #plotSides do
      local sdat = plotSides[i]
      local aMain = sdat.primary and 0.95 or 0.55
      local aAxle = sdat.primary and 0.60 or 0.38
      pt(sdat.Uc, ColU32(0.40, 0.75, 0.95, aMain))
      pt(sdat.Ua, ColU32(0.40, 0.75, 0.95, aAxle))
      pt(sdat.Lc, ColU32(0.55, 0.95, 0.55, aMain))
      pt(sdat.La, ColU32(0.55, 0.95, 0.55, aAxle))
    end
  end

  -- Links
  if plotShowLinksPtr[0] and #plotSides > 0 then
    local function drawLink(pA, pB, col, thick)
      local axle = pA
      local chassis = pB
      if chassis.y < axle.y then axle, chassis = chassis, axle end
      drawLineClipped(axle.y, axle.z, chassis.y, chassis.z, col, thick or 3)
      return axle, chassis
    end

    for i = 1, #plotSides do
      local sdat = plotSides[i]
      local a = sdat.primary and 0.90 or 0.45
      local thick = sdat.primary and 3 or 2
      local colUpper = ColU32(0.40, 0.75, 0.95, a)
      local colLower = ColU32(0.55, 0.95, 0.55, a)

      local _, Uch = drawLink(sdat.Uc, sdat.Ua, colUpper, thick)
      local _, Lch = drawLink(sdat.Lc, sdat.La, colLower, thick)

      if plotShowLabelsPtr[0] and sdat.primary then
        local pU = toScreen(Uch.y, Uch.z)
        local pL = toScreen(Lch.y, Lch.z)
        DL_AddText(dl, im.ImVec2(pU.x + 6, pU.y - 10), ColU32(0.80, 0.90, 1.0, 1), "Upper")
        DL_AddText(dl, im.ImVec2(pL.x + 6, pL.y - 10), ColU32(0.85, 1.0, 0.85, 1), "Lower")
      end
    end
  end

  -- Projections (link extensions)
  if plotShowProjectionsPtr[0] and plotUc and plotUa and plotLc and plotLa then
    local colProj = ColU32(0.65, 0.65, 0.70, 0.40)

    local function extendForward(pA, pB, yMaxExt)
      local axle = pA
      local chassis = pB
      if chassis.y < axle.y then axle, chassis = chassis, axle end

      local dy = chassis.y - axle.y
      if math.abs(dy) < 1e-6 then return end

      local dz = chassis.z - axle.z
      local slope = dz / dy

      local y2 = yMaxExt
      local z2 = axle.z + slope * (y2 - axle.y)
      drawLineClipped(axle.y, axle.z, y2, z2, colProj, 1)
    end

    -- If IC exists, stop projections at IC (instead of extending to plot edge).
    if plotIc then
      drawLineClipped(plotUa.y, plotUa.z, plotIc.y, plotIc.z, colProj, 1)
      drawLineClipped(plotLa.y, plotLa.z, plotIc.y, plotIc.z, colProj, 1)
    else
      local yExt = maxY + 100
      extendForward(plotUc, plotUa, yExt)
      extendForward(plotLc, plotLa, yExt)
    end
  end

  -- IC + AS line
  if plotShowICPtr[0] and plotIc then
    local colIC = ColU32(0.95, 0.45, 0.55, 0.90)
    local colAS = ColU32(0.95, 0.45, 0.55, 0.28)
    local colASThin = ColU32(0.95, 0.45, 0.55, 0.18)
    local colFrontY = ColU32(0.92, 0.92, 0.96, 0.20)

    local p = toScreen(plotIc.y, plotIc.z)
    if plotIc.y >= minY and plotIc.y <= maxY and plotIc.z >= minZ and plotIc.z <= maxZ then
      DL_AddCircleFilled(dl, im.ImVec2(p.x, p.y), 4, colIC, 18)
      if plotShowLabelsPtr[0] then
        DL_AddText(dl, im.ImVec2(p.x + 6, p.y - 12), ColU32(1, 0.70, 0.72, 1), "IC")
      end
    end

    -- Main line to IC (legacy reference)
    drawLineClipped(0, 0, plotIc.y, plotIc.z, colAS, 2)

    -- Thin line along IC slope, ending at front axle Y.
    if math.abs(plotIc.y) > 1e-6 then
      local zAtFront = (plotIc.z / plotIc.y) * calc.wheelbaseIn
      drawLineClipped(0, 0, calc.wheelbaseIn, zAtFront, colASThin, 1)
    end

    -- Vertical lines through rear and front references (kept subtle).
    drawLineClipped(0, minZ, 0, maxZ, colFrontY, 1)
    drawLineClipped(calc.wheelbaseIn, minZ, calc.wheelbaseIn, maxZ, colFrontY, 1)
  end

  -- Driveshaft (tra1 -> ax3)
  if plotShowDriveshaftPtr[0] and calc.dsFrom and calc.dsTo then
    local colBase = ColU32(0.05, 0.05, 0.06, 0.80)
    local colShaft = ColU32(1.00, 0.68, 0.22, 0.95)
    drawLineClipped(calc.dsFrom.y, calc.dsFrom.z, calc.dsTo.y, calc.dsTo.z, colBase, 6)
    drawLineClipped(calc.dsFrom.y, calc.dsFrom.z, calc.dsTo.y, calc.dsTo.z, colShaft, 3)
    local pA = toScreen(calc.dsFrom.y, calc.dsFrom.z)
    local pB = toScreen(calc.dsTo.y, calc.dsTo.z)
    DL_AddCircleFilled(dl, im.ImVec2(pA.x, pA.y), 3, colShaft, 12)
    DL_AddCircleFilled(dl, im.ImVec2(pB.x, pB.y), 3, colShaft, 12)
    if plotShowLabelsPtr[0] then
      local m = toScreen((calc.dsFrom.y + calc.dsTo.y) * 0.5, (calc.dsFrom.z + calc.dsTo.z) * 0.5)
      DL_AddText(dl, im.ImVec2(m.x + 8, m.y - 10), ColU32(1.00, 0.78, 0.40, 1.00), "Driveshaft")
    end
  end

  -- Simple silhouette reference (optional)
  if plotShowSilhouettePtr[0] and calc.wheelbaseIn then
    local colSil = ColU32(0.75, 0.75, 0.80, 0.12)
    drawLineClipped(0, calc.rearRadiusIn * 2.0, calc.wheelbaseIn, calc.frontRadiusIn * 2.0, colSil, 6)
  end

  local function drawOverlaySideBtn(rect, label, isActive, isHover)
    local colBtn, colText
    if isActive then
      colBtn = isHover and ColU32(0.39, 0.34, 0.24, 1.00) or ColU32(0.33, 0.29, 0.21, 0.98)
      colText = ColU32(0.86, 0.77, 0.54, 1.00)
    else
      colBtn = isHover and ColU32(0.14, 0.16, 0.19, 1.00) or ColU32(0.10, 0.11, 0.13, 0.95)
      colText = ColU32(0.70, 0.73, 0.78, 1.00)
    end
    local pA = im.ImVec2(rect.x0, rect.y0)
    local pB = im.ImVec2(rect.x1, rect.y1)
    DL_AddRectFilled(dl, pA, pB, colBtn, 6, 0)
    DL_AddRect(dl, pA, pB, ColU32(0.32, 0.34, 0.38, 0.95), 6, 0, 1)
    local tw, th = (#label * 7), 14
    if im.CalcTextSize then
      local sz = im.CalcTextSize(label)
      if sz and type(sz.x) == "number" then tw = sz.x end
      if sz and type(sz.y) == "number" then th = sz.y end
    end
    local tx = rect.x0 + (btnW - tw) * 0.5
    local ty = rect.y0 + (btnH - th) * 0.5
    DL_AddText(dl, im.ImVec2(tx, ty), colText, label)
  end
  if allowRLSides then
    drawOverlaySideBtn(leftRect, "Left", plotSideView == "L", hoverLeft)
    drawOverlaySideBtn(bothRect, "Both", plotSideView == "B", hoverBoth)
    drawOverlaySideBtn(rightRect, "Right", plotSideView == "R", hoverRight)
  end

  if clipPushed then DL_PopClipRect(dl) end

  -- Reserve space for the plot
  im.Dummy(im.ImVec2(plotW, plotH))
end

local function drawTopBar()
  local function drawStyledToggleButton(label, isActive, w, h)
    local accent = im.ImVec4(0.86, 0.77, 0.54, 1.00) -- same tone as anti-squat title
    local pushed = 0
    if isActive then
      im.PushStyleColor2(im.Col_Button, im.ImVec4(0.33, 0.29, 0.21, 0.98)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_ButtonHovered, im.ImVec4(0.39, 0.34, 0.24, 1.00)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_ButtonActive, im.ImVec4(0.44, 0.38, 0.27, 1.00)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_Text, accent); pushed = pushed + 1
    else
      im.PushStyleColor2(im.Col_Button, im.ImVec4(0.10, 0.11, 0.13, 0.95)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_ButtonHovered, im.ImVec4(0.14, 0.16, 0.19, 1.00)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_ButtonActive, im.ImVec4(0.18, 0.20, 0.24, 1.00)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_Text, im.ImVec4(0.70, 0.73, 0.78, 1.00)); pushed = pushed + 1
    end
    local clicked = im.Button(label, im.ImVec2(w or 86, h or 24))
    for _ = 1, pushed do im.PopStyleColor() end
    return clicked
  end

  syncUnitMirrors()
  if im.Button("Refresh") then
    if lockViewPtr[0] then lockedPacket = lastPacket end
    forceRefresh = true
    shockResetRequested = true
  end
  im.SameLine()
  if im.Button("Reset") then
    resetInputs()
    pendingLuaReload = "reset"
    dbg_add("Reset all settings to defaults")
  end
  im.SameLine()
  if im.Button("Reload Lua") then requestLuaReload() end
  im.SameLine()
  if im.Checkbox("Lock view", lockViewPtr) then
    if lockViewPtr[0] then
      lockedPacket = lastPacket
    else
      lockedPacket = nil
      forceRefresh = true
    end
  end
  im.SameLine()
  local unitPairW = 86 + 6 + 86
  if im.GetContentRegionAvail and im.GetCursorPosX and im.SetCursorPosX then
    local curX = im.GetCursorPosX()
    local av = im.GetContentRegionAvail()
    if av and type(av.x) == "number" then
      local fullW = curX + av.x
      local targetX = (fullW - unitPairW) * 0.5
      if targetX > curX then
        im.SetCursorPosX(targetX)
      end
    end
  end
  if drawStyledToggleButton("Metric", useMetricPtr[0], 86, 24) then useMetricPtr[0] = true end
  im.SameLine(0, 6)
  if drawStyledToggleButton("Imperial", not useMetricPtr[0], 86, 24) then useMetricPtr[0] = false end
  tooltipWrapped("Units + freeze display. Refresh recalculates current view; when locked it snapshots the latest packet.")
end

local function drawInputs(leftW)
  im.PushItemWidth(leftW - 20)

  if im.CollapsingHeader1("Tires & wheelbase", 0) then
    im.Checkbox("Manual rear tire", manualRearTirePtr)
    if manualRearTirePtr[0] then
      im.TextUnformatted("Rear tire diameter (" .. uiUnitStr() .. ")")
      if useMetricPtr[0] then
        im.InputFloat("##rearDia", rearTireDiameterMmPtr, 0, 0, "%.0f")
        rearTireDiameterInPtr[0] = rearTireDiameterMmPtr[0] / MM_PER_IN
      else
        im.InputFloat("##rearDia", rearTireDiameterInPtr, 0, 0, "%.2f")
        rearTireDiameterMmPtr[0] = rearTireDiameterInPtr[0] * MM_PER_IN
      end
    end

    im.Separator()
    im.Checkbox("Manual front tire", manualFrontTirePtr)
    if manualFrontTirePtr[0] then
      im.TextUnformatted("Front tire diameter (" .. uiUnitStr() .. ")")
      if useMetricPtr[0] then
        im.InputFloat("##frontDia", frontTireDiameterMmPtr, 0, 0, "%.0f")
        frontTireDiameterInPtr[0] = frontTireDiameterMmPtr[0] / MM_PER_IN
      else
        im.InputFloat("##frontDia", frontTireDiameterInPtr, 0, 0, "%.2f")
        frontTireDiameterMmPtr[0] = frontTireDiameterInPtr[0] * MM_PER_IN
      end
    end

    im.Separator()
    im.Checkbox("Manual wheelbase", manualWheelbasePtr)
    if manualWheelbasePtr[0] then
      im.TextUnformatted("Wheelbase (" .. uiUnitStr() .. ")")
      if useMetricPtr[0] then
        im.InputFloat("##wheelbase", wheelbaseManualMmPtr, 0, 0, "%.0f")
        wheelbaseManualInPtr[0] = wheelbaseManualMmPtr[0] / MM_PER_IN
      else
        im.InputFloat("##wheelbase", wheelbaseManualInPtr, 0, 0, "%.2f")
        wheelbaseManualMmPtr[0] = wheelbaseManualInPtr[0] * MM_PER_IN
      end
    end

    if lastCalc and lastCalc.wheelbaseAutoIn then
      im.TextUnformatted(string.format("Auto wheelbase: %.1f\"", lastCalc.wheelbaseAutoIn))
    end
  end

  if im.CollapsingHeader1("CoG", 0) then
    local autoOk = (lastPacket and lastPacket.autoCogOk == true)
    im.TextUnformatted(string.format("Auto-CoG: %s", (autoOk and "Yes" or "No")))
    if not autoOk then
      im.SameLine()
      im.TextUnformatted("[!]")
      tooltipWrapped(tostring(lastPacket and (lastPacket.autoCogWhy or "Auto-CoG unavailable") or "Auto-CoG unavailable"))
      useCogOverridePtr[0] = true
    end

    im.Checkbox("Use CoG override", useCogOverridePtr)
    if useCogOverridePtr[0] or (lastPacket and lastPacket.autoCogOk == false) then
      im.TextUnformatted("Override CoG-y (m)")
      im.InputFloat("##cgy", cgY_mPtr, 0, 0, "%.3f")
      im.TextUnformatted("Override CoG-z (m)")
      im.InputFloat("##cgz", cgZ_mPtr, 0, 0, "%.3f")
    end

    if lastCalc and lastCalc.cg0 then
      im.Separator()
      im.TextUnformatted(string.format("Current CoG (\"): y=%.1f z=%.1f", lastCalc.cg0.y or 0, lastCalc.cg0.z or 0))
      im.TextUnformatted(string.format("Current CoG (m):  y=%.3f z=%.3f", (lastCalc.cg0.y or 0) / IN_PER_M, (lastCalc.cg0.z or 0) / IN_PER_M))
    end
  end

  if im.CollapsingHeader1("Plot", 0) then
    if im.Button("Reset view") then
      plotZoomPtr[0] = DEFAULT_PLOT_ZOOM
      plotPanYPtr[0] = 0.00
      plotPanZPtr[0] = 0.00
      plotDragState.active = false
    end

    -- Clean layout: table if available, else two columns fallback
    if im.BeginTable and im.EndTable and im.TableNextRow then
      im.BeginTable("plotToggles", 3)
      im.TableNextRow()

      im.TableSetColumnIndex(0); im.Checkbox("Wheels", plotShowWheelsPtr)
      im.TableSetColumnIndex(1); im.Checkbox("Links", plotShowLinksPtr)
      im.TableSetColumnIndex(2); im.Checkbox("Projections", plotShowProjectionsPtr)

      im.TableNextRow()
      im.TableSetColumnIndex(0); im.Checkbox("IC + AS line", plotShowICPtr)
      im.TableSetColumnIndex(1); im.Checkbox("Neutral 100%", plotShowNeutralPtr)
      im.TableSetColumnIndex(2); im.Checkbox("CoG marker", plotShowCogPtr)

      im.TableNextRow()
      im.TableSetColumnIndex(0); im.Checkbox("Silhouette", plotShowSilhouettePtr)
      im.TableSetColumnIndex(1); im.Checkbox("Labels", plotShowLabelsPtr)
      im.TableSetColumnIndex(2); im.Checkbox("Side points", plotShowSidePointsPtr)

      im.TableNextRow()
      im.TableSetColumnIndex(0); im.Checkbox("Driveshaft", plotShowDriveshaftPtr)

      im.EndTable()
    else
      im.Columns(2, "plotCols", false)
      im.Checkbox("Wheels", plotShowWheelsPtr)
      im.Checkbox("Links", plotShowLinksPtr)
      im.Checkbox("Projections", plotShowProjectionsPtr)
      im.NextColumn()
      im.Checkbox("IC + AS line", plotShowICPtr)
      im.Checkbox("Neutral 100%", plotShowNeutralPtr)
      im.Checkbox("CoG marker", plotShowCogPtr)
      im.Columns(1)
      im.Checkbox("Silhouette", plotShowSilhouettePtr); im.SameLine()
      im.Checkbox("Labels", plotShowLabelsPtr)
      im.Checkbox("Side points", plotShowSidePointsPtr)
      im.Checkbox("Driveshaft", plotShowDriveshaftPtr)
    end
  end

  if im.CollapsingHeader1("4-Link sides", 0) then
    if im.Checkbox("Use R/L 4link sides", useRLSidesPtr) then
      if not useRLSidesPtr[0] then
        plotSideView = "L"
      end
    end
    tooltipWrapped("On: Left/Both/Right controls and split geometry. Off: fixed Left mode.")
  end

  im.PopItemWidth()
end

local function drawResults4Link(showHeader)
  if showHeader == nil then showHeader = true end
  if lastError then
    im.TextColored(im.ImVec4(1, 0.35, 0.35, 1), tostring(lastError))
    im.Separator()
  end

  if not lastCalc then
    im.TextUnformatted(lastPacket and "Waiting for compatible geometry..." or "Waiting for data...")
    return
  end

  if showHeader then
  im.PushStyleColor2(im.Col_Text, im.ImVec4(0.86, 0.77, 0.54, 1))
  im.SetWindowFontScale(1.15)
  
  -- Standard anti-squat (CoG-based)
  local antiSquatText = string.format("Anti-squat: %s", lastCalc.antiSquatAtCogPct and string.format("%.0f %%", clampNearZero(lastCalc.antiSquatAtCogPct, 0.5)) or "n/a")
  if im.GetContentRegionAvail and im.GetCursorPosX and im.SetCursorPosX and im.CalcTextSize then
    local avail = im.GetContentRegionAvail()
    local sz = im.CalcTextSize(antiSquatText)
    if avail and sz and avail.x and sz.x and avail.x > sz.x then
      im.SetCursorPosX(im.GetCursorPosX() + (avail.x - sz.x) * 0.5)
    end
  end
  im.TextUnformatted(antiSquatText)
  im.SetWindowFontScale(1.0)
  im.PopStyleColor()

  im.Separator()
  end

  local function bulletText(text)
    local indentPx = 8
    local bulletR = 2.0
    local bulletGap = 6
    local x = im.GetCursorPosX and im.GetCursorPosX() or 0

    if im.GetWindowDrawList and im.GetCursorScreenPos and im.GetTextLineHeight and im.SetCursorPosX then
      local p = im.GetCursorScreenPos()
      local lh = im.GetTextLineHeight() or 16
      local fs = (im.GetFontSize and im.GetFontSize()) or lh
      local cx = p.x + indentPx + bulletR
      -- Center on glyph height rather than full line box.
      local cy = p.y + (lh - fs) * 0.5 + fs * 0.5
      local dl = im.GetWindowDrawList()
      DL_AddCircleFilled(dl, im.ImVec2(cx, cy), bulletR, ColU32(0.86, 0.77, 0.54, 1.0), 12)
      im.SetCursorPosX(x + indentPx + bulletR * 2 + bulletGap)
      im.TextUnformatted(tostring(text))
    else
      if im.GetCursorPosX and im.SetCursorPosX then
        im.SetCursorPosX(im.GetCursorPosX() + indentPx)
      end
      if im.Bullet then
        local gold = im.ImVec4(0.86, 0.77, 0.54, 1.0)
        im.PushStyleColor2(im.Col_Text, gold)
        im.Bullet()
        im.PopStyleColor()
        im.SameLine(0, 6)
        im.TextUnformatted(tostring(text))
      else
        im.TextUnformatted("* " .. tostring(text))
      end
    end
  end

  bulletText("Wheelbase: " .. joinValueUnit(uiFmtFromIn(lastCalc.wheelbaseIn or 0, 1), uiUnitStr()))

  if type(lastCalc.frontPct) == "number" and type(lastCalc.rearPct) == "number" then
    if type(lastCalc.massKg) == "number" then
      local massVal = lastCalc.massKg
      local massUnit = "kg"
      if not useMetricPtr[0] then
        massVal = massVal * 2.20462262185
        massUnit = "lbs"
      end
      bulletText(string.format("Weight: %.0f %s (F %.0f%% / R %.0f%%)", massVal, massUnit, lastCalc.frontPct, lastCalc.rearPct))
    else
      bulletText(string.format("Weight split: F %.0f%% / R %.0f%%", lastCalc.frontPct, lastCalc.rearPct))
    end
  else
    bulletText("Weight: n/a")
  end

  im.Separator()
  im.TextUnformatted("4-Link Geometry")
  im.Separator()

  if lastCalc.icLengthIn and lastCalc.icHeightIn then
    bulletText("IC length: " .. joinValueUnit(uiFmtFromIn(lastCalc.icLengthIn, 1), uiUnitStr()))
    bulletText("IC height: " .. joinValueUnit(uiFmtFromIn(lastCalc.icHeightIn, 1), uiUnitStr()))
  else
    bulletText("IC: n/a")
  end

  if type(lastCalc.driveshaftAngleDeg) == "number" then
    bulletText(string.format("Pinion angle: %.2f%s", clampNearZero(lastCalc.driveshaftAngleDeg, 0.01), DEG))
  else
    bulletText("Pinion angle: n/a")
  end

  local showRLSides = useRLSidesPtr and useRLSidesPtr[0]
  local sideGeom = (type(lastCalc.sideGeom) == "table") and lastCalc.sideGeom or {}
  local activeSide = tostring(lastCalc.side or "L")
  local leftGeom = sideGeom.L
  local rightGeom = sideGeom.R
  if not leftGeom and activeSide == "L" then leftGeom = lastCalc end
  if not rightGeom and activeSide == "R" then rightGeom = lastCalc end

  local function fmtLen(vIn)
    if type(vIn) ~= "number" then return "n/a" end
    return joinValueUnit(uiFmtFromIn(vIn, 1), uiUnitStr())
  end
  local function fmtAng(vDeg)
    if type(vDeg) ~= "number" then return "n/a" end
    return fmtSignedDeg(vDeg)
  end

  local function textWidth(s)
    if im.CalcTextSize then
      local sz = im.CalcTextSize(tostring(s))
      if sz and type(sz.x) == "number" then return sz.x end
    end
    return #tostring(s) * 7
  end

  local LU_LABEL, LL_LABEL = "L-Upper: ", "L-Lower: "
  local RU_LABEL, RL_LABEL = "R-Upper: ", "R-Lower: "
  local atText = " @"

  local luLen = fmtLen(leftGeom and leftGeom.upperLenIn)
  local llLen = fmtLen(leftGeom and leftGeom.lowerLenIn)
  local ruLen = fmtLen(rightGeom and rightGeom.upperLenIn)
  local rlLen = fmtLen(rightGeom and rightGeom.lowerLenIn)

  local luAng = fmtAng(leftGeom and leftGeom.upperDeg)
  local llAng = fmtAng(leftGeom and leftGeom.lowerDeg)
  local ruAng = fmtAng(rightGeom and rightGeom.upperDeg)
  local rlAng = fmtAng(rightGeom and rightGeom.lowerDeg)

  if showRLSides then
    local lLabelW = math.max(textWidth(LU_LABEL), textWidth(LL_LABEL))
    local rLabelW = math.max(textWidth(RU_LABEL), textWidth(RL_LABEL))
    local lValW = math.max(textWidth(luLen), textWidth(llLen))
    local rValW = math.max(textWidth(ruLen), textWidth(rlLen))
    local lAngW = math.max(textWidth(luAng), textWidth(llAng))
    local rAngW = math.max(textWidth(ruAng), textWidth(rlAng))
    local atW = textWidth(atText)
    local pipeW = textWidth("|")

    local labelGap = 8
    local colGap = 4
    local centerGap = 8
    local leftBlockW = lLabelW + labelGap + lValW + colGap + atW + colGap + lAngW
    local rightBlockW = rLabelW + labelGap + rValW + colGap + atW + colGap + rAngW

    local startX = im.GetCursorPosX()
    local avail = im.GetContentRegionAvail()
    local centerX = startX + (avail.x * 0.5)
    local pipeX = centerX - (pipeW * 0.5)

    local leftStart = pipeX - centerGap - leftBlockW
    local rightStart = pipeX + pipeW + centerGap
    if leftStart < startX then leftStart = startX end

    local lXLabel = leftStart
    local lXVal = lXLabel + lLabelW + labelGap
    local lXAt = lXVal + lValW + colGap
    local lXAng = lXAt + atW + colGap

    local rXLabel = rightStart
    local rXVal = rXLabel + rLabelW + labelGap
    local rXAt = rXVal + rValW + colGap
    local rXAng = rXAt + atW + colGap

    local function drawAlignedSplitRow(lLabel, lVal, lAng, rLabel, rVal, rAng)
      im.SetCursorPosX(lXLabel)
      im.TextUnformatted(lLabel)
      im.SameLine(0, 0); im.SetCursorPosX(lXVal); im.TextUnformatted(lVal)
      im.SameLine(0, 0); im.SetCursorPosX(lXAt); im.TextUnformatted(atText)
      im.SameLine(0, 0); im.SetCursorPosX(lXAng); im.TextUnformatted(lAng)

      im.SameLine(0, 0); im.SetCursorPosX(pipeX); im.TextUnformatted("|")

      im.SameLine(0, 0); im.SetCursorPosX(rXLabel); im.TextUnformatted(rLabel)
      im.SameLine(0, 0); im.SetCursorPosX(rXVal); im.TextUnformatted(rVal)
      im.SameLine(0, 0); im.SetCursorPosX(rXAt); im.TextUnformatted(atText)
      im.SameLine(0, 0); im.SetCursorPosX(rXAng); im.TextUnformatted(rAng)
    end

    im.PushStyleColor2(im.Col_Text, im.ImVec4(0.86, 0.77, 0.54, 1))
    im.SetWindowFontScale(1.15)
    drawAlignedSplitRow(LU_LABEL, luLen, luAng, RU_LABEL, ruLen, ruAng)
    drawAlignedSplitRow(LL_LABEL, llLen, llAng, RL_LABEL, rlLen, rlAng)
    im.SetWindowFontScale(1.0)
    im.PopStyleColor()
  else
    local OFF_UPPER_LABEL = "Upper 4-link Arm: "
    local OFF_LOWER_LABEL = "Lower 4-link Arm: "
    local fontScale = 1.15
    local indentPx = 8
    local bulletR = 2.0
    local bulletGap = 6
    local labelGap = 0
    local colGap = 4
    local atW = (textWidth(atText) * fontScale) + 1
    local lLabelW = (math.max(textWidth(OFF_UPPER_LABEL), textWidth(OFF_LOWER_LABEL)) * fontScale) + 1
    local lValW = (math.max(textWidth(luLen), textWidth(llLen)) * fontScale) + 1

    local function drawLeftRowBullet(label, val, ang)
      local baseX = im.GetCursorPosX and im.GetCursorPosX() or 0
      if im.GetWindowDrawList and im.GetCursorScreenPos and im.GetTextLineHeight and im.SetCursorPosX then
        local p = im.GetCursorScreenPos()
        local lh = im.GetTextLineHeight() or 16
        local fs = (im.GetFontSize and im.GetFontSize()) or lh
        local cx = p.x + indentPx + bulletR
        local cy = p.y + (lh - fs) * 0.5 + fs * 0.5
        local dl = im.GetWindowDrawList()
        DL_AddCircleFilled(dl, im.ImVec2(cx, cy), bulletR, ColU32(0.86, 0.77, 0.54, 1.0), 12)
      end

      local xLabel = baseX + indentPx + bulletR * 2 + bulletGap
      local xVal = xLabel + lLabelW + labelGap
      local xAt = xVal + lValW + colGap
      local xAng = xAt + atW + colGap

      im.SetCursorPosX(xLabel); im.TextUnformatted(label)
      im.SameLine(0, 0); im.SetCursorPosX(xVal); im.TextUnformatted(val)
      im.SameLine(0, 0); im.SetCursorPosX(xAt); im.TextUnformatted(atText)
      im.SameLine(0, 0); im.SetCursorPosX(xAng); im.TextUnformatted(ang)
    end

    im.PushStyleColor2(im.Col_Text, im.ImVec4(0.86, 0.77, 0.54, 1))
    im.SetWindowFontScale(fontScale)
    drawLeftRowBullet(OFF_UPPER_LABEL, luLen, luAng)
    drawLeftRowBullet(OFF_LOWER_LABEL, llLen, llAng)
    im.SetWindowFontScale(1.0)
    im.PopStyleColor()
  end
end

local baselineShockLenM_L = nil
local baselineShockLenM_R = nil
local baselineFrontSuspLenM_L = nil
local baselineFrontSuspLenM_R = nil
local baselineShockVehId = nil

local function resetMainBaselinesForVehicle(vehId)
  baselineVehId = vehId
  baselineSepIn = nil
  baselineAxleSteerDeg = nil
end

local function resetShockBaselinesForVehicle(vehId)
  baselineShockVehId = vehId
  baselineShockLenM_L, baselineShockLenM_R = nil, nil
  baselineFrontSuspLenM_L, baselineFrontSuspLenM_R = nil, nil
end

local SHOCK_LOG = {
  enabled = false,
  paused = false,
  interval = 1 / 60, -- seconds (60 Hz)
  maxSamples = 900,  -- 15 s at 60 Hz; keep latest samples (ring-like FIFO)
  accum = 0.0,
  sampleIndex = 0,
  data = {},
  events = {},
  startT = 0.0,
  zeroOffset = 0.0,
  zeroSet = false,
  lastSavePath = nil,
  recentRuns = {},
  viewSlot = 0,
}

local SHOCK_LOG_DIR = "temp/4linkAnalyzer/logs/"
local LOG_CHANNELS

local function ensureShockLogDir()
  if FS and FS.directoryCreate then
    pcall(function() FS:directoryCreate(SHOCK_LOG_DIR) end)
  end
  return SHOCK_LOG_DIR
end

local APP_SETTINGS = {
  dir = "temp/4linkAnalyzer/",
  path = "temp/4linkAnalyzer/settings.json",
  version = 1,
  loaded = false,
  dirty = false,
  probeAccum = 0,
  saveAccum = 0,
  lastSig = nil,
}

function APP_SETTINGS.toBool(v, defaultValue)
  if type(v) == "boolean" then return v end
  if type(v) == "number" then return v ~= 0 end
  if type(v) == "string" then
    local s = string.lower(v)
    if s == "1" or s == "true" or s == "yes" or s == "on" then return true end
    if s == "0" or s == "false" or s == "no" or s == "off" then return false end
  end
  return defaultValue or false
end

function APP_SETTINGS.toNumber(v, defaultValue, minValue, maxValue)
  local n = tonumber(v)
  if n == nil then n = defaultValue end
  if minValue ~= nil and n < minValue then n = minValue end
  if maxValue ~= nil and n > maxValue then n = maxValue end
  return n
end

function APP_SETTINGS.baseLogSampleHz()
  local hz = 60
  if type(SHOCK_LOG.interval) == "number" and SHOCK_LOG.interval > 0 then
    hz = math.floor((1 / SHOCK_LOG.interval) + 0.5)
  end
  if hz < 1 then hz = 1 end
  if hz > 60 then hz = 60 end
  return hz
end

function APP_SETTINGS.ensureLogChannelPtrs()
  SHOCK_LOG.channelHzPtrs = SHOCK_LOG.channelHzPtrs or {}
  SHOCK_LOG.channelSmoothPtrs = SHOCK_LOG.channelSmoothPtrs or {}
  local hzPtrs = SHOCK_LOG.channelHzPtrs
  local smoothPtrs = SHOCK_LOG.channelSmoothPtrs
  local defHz = APP_SETTINGS.baseLogSampleHz()
  for i = 1, #LOG_CHANNELS do
    local cfg = LOG_CHANNELS[i]
    local key = cfg and cfg.key
    if key then
      if hzPtrs[key] == nil then hzPtrs[key] = im.IntPtr(defHz) end
      if smoothPtrs[key] == nil then smoothPtrs[key] = im.IntPtr(0) end
    end
  end
end

function APP_SETTINGS.collect()
  APP_SETTINGS.ensureLogChannelPtrs()
  local hzPtrs = SHOCK_LOG.channelHzPtrs or {}
  local smoothPtrs = SHOCK_LOG.channelSmoothPtrs or {}
  local channels = {}

  for i = 1, #LOG_CHANNELS do
    local cfg = LOG_CHANNELS[i]
    local key = cfg and cfg.key
    if key then
      local hzPtr = hzPtrs[key]
      local smPtr = smoothPtrs[key]
      channels[key] = {
        enabled = cfg.enabled and cfg.enabled[0] or false,
        hz = hzPtr and hzPtr[0] or APP_SETTINGS.baseLogSampleHz(),
        smooth = smPtr and smPtr[0] or 0,
      }
    end
  end

  return {
    version = APP_SETTINGS.version,
    units = {
      metric = useMetricPtr[0],
    },
    main = {
      useRLSides = useRLSidesPtr[0],
      plotSideView = plotSideView,
      plotZoom = plotZoomPtr[0],
      plotPanY = plotPanYPtr[0],
      plotPanZ = plotPanZPtr[0],
      manualRearTire = manualRearTirePtr[0],
      manualFrontTire = manualFrontTirePtr[0],
      manualWheelbase = manualWheelbasePtr[0],
      rearTireDiameterIn = rearTireDiameterInPtr[0],
      frontTireDiameterIn = frontTireDiameterInPtr[0],
      wheelbaseManualIn = wheelbaseManualInPtr[0],
      frontShockStrokeIn = frontShockStrokeInPtr[0],
      rearShockStrokeIn = rearShockStrokeInPtr[0],
      useCogOverride = useCogOverridePtr[0],
      cgY_m = cgY_mPtr[0],
      cgZ_m = cgZ_mPtr[0],
    },
    log = {
      autoStartOnTransbrake = logAutoStartTransbrakePtr[0],
      stopOnBrake = logStopOnBrakePtr[0],
      stopAtDistance = M._logStopAtDistancePtr[0],
      stopDistanceM = M._logStopDistanceMPtr[0],
      xAxisMode = logPlotXAxisModePtr[0],
      normalizePlot = logPlotNormalizePtr[0],
      globalSmooth = logPlotSmoothWindowPtr[0],
      globalSmoothMode = logPlotSmoothModePtr[0],
      channels = channels,
    },
  }
end

function APP_SETTINGS.signature()
  APP_SETTINGS.ensureLogChannelPtrs()
  local parts = {}
  local function push(v)
    parts[#parts + 1] = tostring(v)
  end
  local function pushBool(v)
    push(v and 1 or 0)
  end
  local function pushNum(v, scale)
    local n = tonumber(v) or 0
    local s = scale or 1000
    push(math.floor(n * s + 0.5))
  end

  push(APP_SETTINGS.version)
  pushBool(useMetricPtr[0])
  pushBool(useRLSidesPtr[0])
  push(plotSideView or "L")
  pushNum(plotZoomPtr[0], 1000)
  pushNum(plotPanYPtr[0], 1000)
  pushNum(plotPanZPtr[0], 1000)
  pushBool(manualRearTirePtr[0]); pushNum(rearTireDiameterInPtr[0], 1000)
  pushBool(manualFrontTirePtr[0]); pushNum(frontTireDiameterInPtr[0], 1000)
  pushBool(manualWheelbasePtr[0]); pushNum(wheelbaseManualInPtr[0], 1000)
  pushNum(frontShockStrokeInPtr[0], 1000)
  pushNum(rearShockStrokeInPtr[0], 1000)
  pushBool(useCogOverridePtr[0]); pushNum(cgY_mPtr[0], 10000); pushNum(cgZ_mPtr[0], 10000)
  pushBool(logAutoStartTransbrakePtr[0])
  pushBool(logStopOnBrakePtr[0])
  pushBool(M._logStopAtDistancePtr[0])
  pushNum(M._logStopDistanceMPtr[0], 1000)
  push(logPlotXAxisModePtr[0] or 0)
  pushBool(logPlotNormalizePtr[0])
  push(logPlotSmoothWindowPtr[0] or 0)
  push(logPlotSmoothModePtr[0] or 0)

  local hzPtrs = SHOCK_LOG.channelHzPtrs or {}
  local smoothPtrs = SHOCK_LOG.channelSmoothPtrs or {}
  for i = 1, #LOG_CHANNELS do
    local cfg = LOG_CHANNELS[i]
    local key = cfg and cfg.key
    if key then
      push(key)
      pushBool(cfg.enabled and cfg.enabled[0] or false)
      local hz = (hzPtrs[key] and hzPtrs[key][0]) or APP_SETTINGS.baseLogSampleHz()
      local sm = (smoothPtrs[key] and smoothPtrs[key][0]) or 0
      push(APP_SETTINGS.toNumber(hz, APP_SETTINGS.baseLogSampleHz(), 1, 60))
      push(APP_SETTINGS.toNumber(sm, 0, 0, 99))
    end
  end

  return table.concat(parts, "|")
end

function APP_SETTINGS.save()
  local payload = APP_SETTINGS.collect()
  if FS and FS.directoryCreate then
    pcall(function() FS:directoryCreate(APP_SETTINGS.dir) end)
  end

  local ok = false
  if type(jsonWriteFile) == "function" then
    ok = pcall(jsonWriteFile, APP_SETTINGS.path, payload, true)
  end

  if not ok and type(jsonEncode) == "function" then
    local f = io.open(APP_SETTINGS.path, "w")
    if f then
      f:write(jsonEncode(payload))
      f:close()
      ok = true
    end
  end

  if ok then
    APP_SETTINGS.dirty = false
    APP_SETTINGS.saveAccum = 0
    APP_SETTINGS.lastSig = APP_SETTINGS.signature()
  else
    dbg_add("Settings save failed: " .. tostring(APP_SETTINGS.path))
  end
end

function APP_SETTINGS.apply(data)
  if type(data) ~= "table" then return end
  APP_SETTINGS.ensureLogChannelPtrs()

  local units = type(data.units) == "table" and data.units or {}
  local main = type(data.main) == "table" and data.main or {}
  local logCfg = type(data.log) == "table" and data.log or {}

  useMetricPtr[0] = APP_SETTINGS.toBool(units.metric, useMetricPtr[0])
  _lastUseMetric = not useMetricPtr[0]
  syncUnitMirrors()

  useRLSidesPtr[0] = APP_SETTINGS.toBool(main.useRLSides, useRLSidesPtr[0])
  local side = tostring(main.plotSideView or plotSideView or "L")
  if side ~= "L" and side ~= "R" and side ~= "B" then side = "L" end
  if not useRLSidesPtr[0] then side = "L" end
  plotSideView = side
  plotZoomPtr[0] = APP_SETTINGS.toNumber(main.plotZoom, plotZoomPtr[0], MAIN_PLOT_MIN_ZOOM, 6.0)
  plotPanYPtr[0] = APP_SETTINGS.toNumber(main.plotPanY, plotPanYPtr[0], -5000, 5000)
  plotPanZPtr[0] = APP_SETTINGS.toNumber(main.plotPanZ, plotPanZPtr[0], -5000, 5000)

  manualRearTirePtr[0] = APP_SETTINGS.toBool(main.manualRearTire, manualRearTirePtr[0])
  manualFrontTirePtr[0] = APP_SETTINGS.toBool(main.manualFrontTire, manualFrontTirePtr[0])
  manualWheelbasePtr[0] = APP_SETTINGS.toBool(main.manualWheelbase, manualWheelbasePtr[0])
  rearTireDiameterInPtr[0] = APP_SETTINGS.toNumber(main.rearTireDiameterIn, rearTireDiameterInPtr[0], 1, 200)
  frontTireDiameterInPtr[0] = APP_SETTINGS.toNumber(main.frontTireDiameterIn, frontTireDiameterInPtr[0], 1, 200)
  wheelbaseManualInPtr[0] = APP_SETTINGS.toNumber(main.wheelbaseManualIn, wheelbaseManualInPtr[0], 30, 300)
  rearTireDiameterMmPtr[0] = rearTireDiameterInPtr[0] * MM_PER_IN
  frontTireDiameterMmPtr[0] = frontTireDiameterInPtr[0] * MM_PER_IN
  wheelbaseManualMmPtr[0] = wheelbaseManualInPtr[0] * MM_PER_IN

  frontShockStrokeInPtr[0] = APP_SETTINGS.toNumber(main.frontShockStrokeIn, frontShockStrokeInPtr[0], 0.1, 30)
  rearShockStrokeInPtr[0] = APP_SETTINGS.toNumber(main.rearShockStrokeIn, rearShockStrokeInPtr[0], 0.1, 30)
  useCogOverridePtr[0] = APP_SETTINGS.toBool(main.useCogOverride, useCogOverridePtr[0])
  cgY_mPtr[0] = APP_SETTINGS.toNumber(main.cgY_m, cgY_mPtr[0], -10, 10)
  cgZ_mPtr[0] = APP_SETTINGS.toNumber(main.cgZ_m, cgZ_mPtr[0], -2, 5)

  logAutoStartTransbrakePtr[0] = APP_SETTINGS.toBool(logCfg.autoStartOnTransbrake, logAutoStartTransbrakePtr[0])
  logStopOnBrakePtr[0] = APP_SETTINGS.toBool(logCfg.stopOnBrake, logStopOnBrakePtr[0])
  M._logStopAtDistancePtr[0] = APP_SETTINGS.toBool(logCfg.stopAtDistance, M._logStopAtDistancePtr[0])
  M._logStopDistanceMPtr[0] = APP_SETTINGS.toNumber(logCfg.stopDistanceM, M._logStopDistanceMPtr[0], 1, 5000)
  logPlotXAxisModePtr[0] = APP_SETTINGS.toNumber(logCfg.xAxisMode, logPlotXAxisModePtr[0], 0, 3)
  logPlotNormalizePtr[0] = APP_SETTINGS.toBool(logCfg.normalizePlot, logPlotNormalizePtr[0])
  logPlotSmoothWindowPtr[0] = APP_SETTINGS.toNumber(logCfg.globalSmooth, logPlotSmoothWindowPtr[0], 0, 200)
  logPlotSmoothModePtr[0] = APP_SETTINGS.toNumber(logCfg.globalSmoothMode, logPlotSmoothModePtr[0], 0, 1)

  local channels = type(logCfg.channels) == "table" and logCfg.channels or {}
  local hzPtrs = SHOCK_LOG.channelHzPtrs or {}
  local smoothPtrs = SHOCK_LOG.channelSmoothPtrs or {}
  for i = 1, #LOG_CHANNELS do
    local cfg = LOG_CHANNELS[i]
    local key = cfg and cfg.key
    if key then
      local ch = type(channels[key]) == "table" and channels[key] or nil
      if ch then
        if cfg.enabled then
          cfg.enabled[0] = APP_SETTINGS.toBool(ch.enabled, cfg.enabled[0])
        end
        if hzPtrs[key] then
          hzPtrs[key][0] = APP_SETTINGS.toNumber(ch.hz, hzPtrs[key][0], 1, 60)
        end
        if smoothPtrs[key] then
          smoothPtrs[key][0] = APP_SETTINGS.toNumber(ch.smooth, smoothPtrs[key][0], 0, 99)
        end
      end
    end
  end
end

function APP_SETTINGS.load()
  APP_SETTINGS.ensureLogChannelPtrs()
  local data = nil
  if type(jsonReadFile) == "function" then
    local ok, res = pcall(jsonReadFile, APP_SETTINGS.path)
    if ok and type(res) == "table" then
      data = res
    end
  end
  if type(data) == "table" then
    APP_SETTINGS.apply(data)
  end
  APP_SETTINGS.loaded = true
  APP_SETTINGS.dirty = false
  APP_SETTINGS.probeAccum = 0
  APP_SETTINGS.saveAccum = 0
  APP_SETTINGS.lastSig = APP_SETTINGS.signature()
end

function APP_SETTINGS.update(dt)
  if not APP_SETTINGS.loaded then
    APP_SETTINGS.load()
    return
  end

  APP_SETTINGS.probeAccum = APP_SETTINGS.probeAccum + (dt or 0)
  if APP_SETTINGS.probeAccum >= 0.50 then
    APP_SETTINGS.probeAccum = 0
    local sig = APP_SETTINGS.signature()
    if APP_SETTINGS.lastSig ~= sig then
      APP_SETTINGS.lastSig = sig
      APP_SETTINGS.dirty = true
      APP_SETTINGS.saveAccum = 0
    end
  end

  if APP_SETTINGS.dirty then
    APP_SETTINGS.saveAccum = APP_SETTINGS.saveAccum + (dt or 0)
    if APP_SETTINGS.saveAccum >= 1.0 then
      APP_SETTINGS.save()
    end
  end
end

local function saveShockLogFile()
  if not SHOCK_LOG.data or #SHOCK_LOG.data == 0 then
    dbg_add("Shock log empty; nothing to save")
    return
  end

  local dir = ensureShockLogDir()
  local fname = string.format("shocklog_%s.json", os.date("%Y%m%d_%H%M%S"))
  local path = dir .. fname

  local exportData = M._buildShockLogExportData(SHOCK_LOG.data, SHOCK_LOG.interval)
  local splitTimes = M._buildShockLogSplitTimes and M._buildShockLogSplitTimes(SHOCK_LOG.data, SHOCK_LOG.interval) or {}
  local tuningSnapshot = M._buildLiveTuningSnapshot and M._buildLiveTuningSnapshot() or {}
  local mainWindowSnapshot = M._buildMainWindowSnapshot and M._buildMainWindowSnapshot() or {}
  if next(tuningSnapshot) == nil and type(M._tuningSnapshot) == "table" then
    local src = type(M._tuningSnapshot.vars) == "table" and M._tuningSnapshot.vars or M._tuningSnapshot
    local titles = type(M._tuningSnapshot.titles) == "table" and M._tuningSnapshot.titles or nil
    local categories = type(M._tuningSnapshot.categories) == "table" and M._tuningSnapshot.categories or nil
    local entries = {}
    for key, value in pairs(src) do
      if type(key) == "string" and key ~= "" and type(value) ~= "table" and value ~= nil then
        local displayName = (titles and titles[key]) or tostring(key):gsub("^%$", ""):gsub("_", " ")
        local resolvedCategory = M._resolveTuningSnapshotCategory(categories and categories[key], nil, displayName, key)
        entries[#entries + 1] = {
          name = displayName,
          value = value,
          category = resolvedCategory,
          key = key,
          min = nil,
          max = nil,
          step = nil,
        }
      end
    end
    tuningSnapshot = M._groupTuningSnapshotEntries(entries)
  end
  local payload = {
    splitTimes = splitTimes,
    tuningSnapshot = tuningSnapshot,
    ["4linkResults"] = mainWindowSnapshot,
    data = exportData,
  }

  local ok = false
  local tuningJson = M._encodeTuningSnapshotPretty and M._encodeTuningSnapshotPretty(tuningSnapshot) or nil
  local mainJson = M._encodeMainWindowSnapshotPretty and M._encodeMainWindowSnapshotPretty(mainWindowSnapshot) or nil
  local splitJson = nil
  if type(jsonEncodePretty) == "function" then
    splitJson = jsonEncodePretty(splitTimes or {}, 1)
  elseif type(jsonEncode) == "function" then
    splitJson = jsonEncode(splitTimes or {})
  end
  local dataJson = nil
  if type(jsonEncodePretty) == "function" then
    dataJson = jsonEncodePretty(exportData or {}, 1)
  elseif type(jsonEncode) == "function" then
    dataJson = jsonEncode(exportData or {})
  end

  if tuningJson and mainJson and splitJson and dataJson then
    local f = io.open(path, "w")
    if f then
      f:write("{\n")
      f:write("  \"splitTimes\": ")
      f:write(splitJson)
      f:write(",\n")
      f:write("  \"tuningSnapshot\": ")
      f:write(tuningJson)
      f:write(",\n")
      f:write("  \"4linkResults\": ")
      f:write(mainJson)
      f:write(",\n")
      f:write("  \"data\": ")
      f:write(dataJson)
      f:write("\n}\n")
      f:close()
      ok = true
    end
  elseif type(jsonWriteFile) == "function" then
    ok = pcall(jsonWriteFile, path, payload, true)
  end

  if ok then
    SHOCK_LOG.lastSavePath = path
    dbg_add("Shock log saved: " .. tostring(path))
  else
    dbg_add("Shock log save failed: " .. tostring(path))
  end
end

function M._exportMergeRow(dst, src)
  if type(src) ~= "table" then return dst end
  dst = dst or {}
  for k, v in pairs(src) do
    if type(v) == "table" then
      local child = dst[k]
      if type(child) ~= "table" then child = {} end
      dst[k] = M._exportMergeRow(child, v)
    elseif v ~= nil then
      dst[k] = v
    end
  end
  return dst
end

function M._groupTuningSnapshotEntries(entries)
  if type(entries) ~= "table" then return {} end

  local grouped = {}
  local groupedNames = {}
  for i = 1, #entries do
    local row = entries[i]
    if type(row) == "table" then
      local category = tostring(row.category or "Other")
      local bucket = grouped[category]
      local bucketNames = groupedNames[category]
      if not bucket then
        bucket = {}
        grouped[category] = bucket
        bucketNames = {}
        groupedNames[category] = bucketNames
      end

      local displayName = tostring(row.name or "")
      if displayName == "" then
        displayName = "Unnamed"
      end

      if bucketNames[displayName] then
        local keyLower = tostring(row.key or ""):lower()
        if keyLower:find("left", 1, true) or keyLower:find("_l", 1, true) or keyLower:find("lf", 1, true) or keyLower:find("lr", 1, true) then
          displayName = displayName .. " Left"
        elseif keyLower:find("right", 1, true) or keyLower:find("_r", 1, true) or keyLower:find("rf", 1, true) or keyLower:find("rr", 1, true) then
          displayName = displayName .. " Right"
        end
      end

      if bucketNames[displayName] then
        local baseName = displayName
        local idx = 2
        while bucketNames[displayName] do
          displayName = string.format("%s #%d", baseName, idx)
          idx = idx + 1
        end
      end

      bucketNames[displayName] = true
      local item = {
        name = displayName,
        value = row.value,
      }
      if row.min ~= nil then item.min = row.min end
      if row.max ~= nil then item.max = row.max end
      if row.step ~= nil then item.step = row.step end
      bucket[#bucket + 1] = item
    end
  end

  local categoryNames = {}
  for category in pairs(grouped) do
    categoryNames[#categoryNames + 1] = category
  end
  table.sort(categoryNames, function(a, b)
    return tostring(a):lower() < tostring(b):lower()
  end)

  local out = {}
  for i = 1, #categoryNames do
    local category = categoryNames[i]
    local items = grouped[category]
    table.sort(items, function(a, b)
      return tostring(a.name or ""):lower() < tostring(b.name or ""):lower()
    end)
    out[#out + 1] = {
      category = category,
      items = items,
    }
  end

  return out
end

function M._extractTuningStep(def)
  if type(def) ~= "table" then return nil end
  local candidates = { def.stepDis, def.step, def.increment, def.stepSize, def.step_value }
  for i = 1, #candidates do
    local n = tonumber(candidates[i])
    if n ~= nil then return n end
  end
  return nil
end

function M._toTuningDisplayValue(def, rawValue)
  local raw = tonumber(rawValue)
  if raw == nil or type(def) ~= "table" then
    return rawValue
  end

  local minRaw = tonumber(def.min)
  local maxRaw = tonumber(def.max)
  local minDis = tonumber(def.minDis)
  local maxDis = tonumber(def.maxDis)

  if minRaw ~= nil and maxRaw ~= nil and minDis ~= nil and maxDis ~= nil and math.abs(maxRaw - minRaw) > 1e-12 then
    return minDis + (raw - minRaw) * (maxDis - minDis) / (maxRaw - minRaw)
  end

  return raw
end

function M._resolveTuningSnapshotCategory(baseCategory, subCategory, name, key)
  local category = tostring(baseCategory or "Other")
  local categoryLower = category:lower()
  local subCategoryLower = tostring(subCategory or ""):lower()
  local nameLower = tostring(name or ""):lower()
  local keyLower = tostring(key or ""):lower()

  if categoryLower:find("suspension", 1, true) or categoryLower:find("shock", 1, true) then
    if subCategoryLower == "front" then
      return "Front Suspension"
    end
    if subCategoryLower == "rear" then
      return "Rear Suspension"
    end

    local frontHint = nameLower:find("front", 1, true)
      or keyLower:find("front", 1, true)
      or keyLower:match("_[fl]f?$")
      or keyLower:match("_front$")
      or keyLower:match("^f_")
    local rearHint = nameLower:find("rear", 1, true)
      or keyLower:find("rear", 1, true)
      or keyLower:match("_[lr]r?$")
      or keyLower:match("_rear$")
      or keyLower:match("^r_")

    if frontHint and not rearHint then
      return "Front Suspension"
    end
    if rearHint and not frontHint then
      return "Rear Suspension"
    end

    if nameLower:find("4-link", 1, true)
      or nameLower:find("anti-roll", 1, true)
      or nameLower:find("rebound", 1, true)
      or keyLower:find("4link", 1, true)
      or keyLower:find("rebound", 1, true)
    then
      return "Rear Suspension"
    end

    if nameLower:find("travel limiter", 1, true)
      or nameLower:find("compression limiter", 1, true)
      or keyLower:find("travel", 1, true)
      or keyLower:find("compression", 1, true)
    then
      return "Front Suspension"
    end

    return "Rear Suspension"
  end

  return category
end

function M._encodeTuningSnapshotPretty(snapshot)
  if type(snapshot) ~= "table" then return "{}" end
  local enc = (type(jsonEncode) == "function") and jsonEncode or nil
  if not enc then return "{}" end

  local lines = { "{\n" }
  for i = 1, #snapshot do
    local group = snapshot[i]
    if type(group) == "table" then
      local category = group.category or "Other"
      local items = type(group.items) == "table" and group.items or {}
      lines[#lines + 1] = "    " .. enc(category) .. ": {\n"
      for j = 1, #items do
        local item = items[j]
        if type(item) == "table" then
          lines[#lines + 1] = "      " .. enc(item.name or "") .. ": {\n"
          lines[#lines + 1] = "        \"value\": " .. enc(item.value)
          if item.min ~= nil then
            lines[#lines + 1] = ",\n        \"min\": " .. enc(item.min)
          end
          if item.max ~= nil then
            lines[#lines + 1] = ",\n        \"max\": " .. enc(item.max)
          end
          if item.step ~= nil then
            lines[#lines + 1] = ",\n        \"step\": " .. enc(item.step)
          end
          lines[#lines + 1] = "\n      }"
          if j < #items then
            lines[#lines + 1] = ","
          end
          lines[#lines + 1] = "\n"
        end
      end
      lines[#lines + 1] = "    }"
      if i < #snapshot then
        lines[#lines + 1] = ","
      end
      lines[#lines + 1] = "\n"
    end
  end
  lines[#lines + 1] = "  }"
  return table.concat(lines)
end

function M._buildMainWindowSnapshot()
  if type(lastCalc) ~= "table" then
    return {}
  end

  local sections = {}
  local function addSection(title, rows)
    if type(rows) ~= "table" or #rows == 0 then return end
    sections[#sections + 1] = {
      title = title,
      items = rows,
    }
  end
  local function addRow(rows, name, value)
    if value == nil or value == "" then return end
    rows[#rows + 1] = {
      name = name,
      value = value,
    }
  end
  local function fmtLen(vIn)
    if type(vIn) ~= "number" then return nil end
    return joinValueUnit(uiFmtFromIn(vIn, 1), uiUnitStr())
  end
  local function fmtPercent(v, decimals)
    if type(v) ~= "number" then return nil end
    decimals = decimals or 0
    local fmt = "%." .. tostring(decimals) .. "f %%"
    return string.format(fmt, clampNearZero(v, 0.5))
  end
  local function fmtDegValue(vDeg, decimals)
    if type(vDeg) ~= "number" then return nil end
    decimals = decimals or 2
    local fmt = "%." .. tostring(decimals) .. "f deg"
    return string.format(fmt, clampNearZero(vDeg, 0.01))
  end

  local overview = {}
  addRow(overview, "Anti-squat", fmtPercent(lastCalc.antiSquatAtCogPct, 0))
  addRow(overview, "Wheelbase", fmtLen(lastCalc.wheelbaseIn))
  if type(lastCalc.frontPct) == "number" and type(lastCalc.rearPct) == "number" then
    if type(lastCalc.massKg) == "number" then
      local massVal = lastCalc.massKg
      local massUnit = "kg"
      if not useMetricPtr[0] then
        massVal = massVal * 2.20462262185
        massUnit = "lbs"
      end
      addRow(overview, "Weight", string.format("%.0f %s", massVal, massUnit))
    end
    addRow(overview, "Weight Split", string.format("F %.0f%% / R %.0f%%", lastCalc.frontPct, lastCalc.rearPct))
  end
  addSection("Overview", overview)

  local geom = {}
  addRow(geom, "IC Length", fmtLen(lastCalc.icLengthIn))
  addRow(geom, "IC Height", fmtLen(lastCalc.icHeightIn))
  addRow(geom, "Pinion Angle", fmtDegValue(lastCalc.driveshaftAngleDeg, 2))
  addSection("4-Link Geometry", geom)

  local showRLSides = useRLSidesPtr and useRLSidesPtr[0]
  local sideGeom = (type(lastCalc.sideGeom) == "table") and lastCalc.sideGeom or {}
  local activeSide = tostring(lastCalc.side or "L")
  local leftGeom = sideGeom.L
  local rightGeom = sideGeom.R
  if not leftGeom and activeSide == "L" then leftGeom = lastCalc end
  if not rightGeom and activeSide == "R" then rightGeom = lastCalc end

  local function buildArmRows(geomData)
    local rows = {}
    if type(geomData) ~= "table" then return rows end
    addRow(rows, "Upper Arm Length", fmtLen(geomData.upperLenIn))
    addRow(rows, "Upper Arm Angle", fmtDegValue(geomData.upperDeg, 0))
    addRow(rows, "Lower Arm Length", fmtLen(geomData.lowerLenIn))
    addRow(rows, "Lower Arm Angle", fmtDegValue(geomData.lowerDeg, 0))
    return rows
  end

  if showRLSides then
    addSection("Left 4-Link", buildArmRows(leftGeom))
    addSection("Right 4-Link", buildArmRows(rightGeom))
  else
    addSection("4-Link Arms", buildArmRows(activeSide == "R" and rightGeom or leftGeom or lastCalc))
  end

  return sections
end

function M._encodeMainWindowSnapshotPretty(snapshot)
  if type(snapshot) ~= "table" then return "{}" end
  local enc = (type(jsonEncode) == "function") and jsonEncode or nil
  if not enc then return "{}" end

  local lines = { "{\n" }
  for i = 1, #snapshot do
    local section = snapshot[i]
    if type(section) == "table" then
      local title = section.title or "Other"
      local items = type(section.items) == "table" and section.items or {}
      lines[#lines + 1] = "    " .. enc(title) .. ": {\n"
      for j = 1, #items do
        local item = items[j]
        if type(item) == "table" then
          lines[#lines + 1] = "      "
            .. enc(item.name or "")
            .. ": "
            .. enc(item.value)
          if j < #items then
            lines[#lines + 1] = ","
          end
          lines[#lines + 1] = "\n"
        end
      end
      lines[#lines + 1] = "    }"
      if i < #snapshot then
        lines[#lines + 1] = ","
      end
      lines[#lines + 1] = "\n"
    end
  end
  lines[#lines + 1] = "  }"
  return table.concat(lines)
end

function M._buildLiveTuningSnapshot()
  local values = {}
  if not (core_vehicle_manager and core_vehicle_manager.getPlayerVehicleData) then
    return {}
  end

  local ok, vehData = pcall(core_vehicle_manager.getPlayerVehicleData)
  if not ok or type(vehData) ~= "table" then
    return {}
  end

  local configVars = (((vehData or {}).config or {}).vars)
  local variableDefs = (((vehData or {}).vdata or {}).variables)

  if type(variableDefs) == "table" then
    for key, def in pairs(variableDefs) do
      if type(key) == "string" and key ~= "" then
        local value = nil
        if type(def) == "table" and def.val ~= nil then
          value = def.val
        elseif type(configVars) == "table" and configVars[key] ~= nil then
          value = configVars[key]
        end
        if type(value) ~= "table" and value ~= nil then
          values[key] = value
        end
      end
    end
  end

  if type(configVars) == "table" then
    for key, value in pairs(configVars) do
      if type(key) == "string" and key ~= "" and type(value) ~= "table" and value ~= nil then
        values[key] = value
      end
    end
  end

  local entries = {}
  for key, value in pairs(values) do
    local def = type(variableDefs) == "table" and variableDefs[key] or nil
    local name = nil
    local category = nil
    local subCategory = nil
    if type(def) == "table" then
      if type(def.title) == "string" and def.title ~= "" then
        name = def.title
      elseif type(def.name) == "string" and def.name ~= "" then
        name = def.name
      end
      if type(def.category) == "string" and def.category ~= "" then
        category = def.category
      end
      if type(def.subCategory) == "string" and def.subCategory ~= "" then
        subCategory = def.subCategory
      end
    end
    if not name or name == "" then
      name = tostring(key):gsub("^%$", ""):gsub("_", " ")
    end

    local row = {
      name = name,
      value = M._toTuningDisplayValue(def, value),
      key = key,
      min = (type(def) == "table" and tonumber(def.minDis)) or ((type(def) == "table" and tonumber(def.min)) or nil),
      max = (type(def) == "table" and tonumber(def.maxDis)) or ((type(def) == "table" and tonumber(def.max)) or nil),
      step = M._extractTuningStep(def),
    }
    row.category = M._resolveTuningSnapshotCategory(category, subCategory, name, key)
    entries[#entries + 1] = row
  end

  table.sort(entries, function(a, b)
    local ca = tostring(a.category or "zzz"):lower()
    local cb = tostring(b.category or "zzz"):lower()
    if ca ~= cb then
      return ca < cb
    end
    local na = tostring(a.name or ""):lower()
    local nb = tostring(b.name or ""):lower()
    if na ~= nb then
      return na < nb
    end
    return tostring(a.name or "") < tostring(b.name or "")
  end)

  return M._groupTuningSnapshotEntries(entries)
end

function M._finalizeShockExportRow(row)
  if type(row) ~= "table" then return row end
  if type(row.t) == "number" then
    row.timeS = row.t
    row.t = nil
  end
  return row
end

function M._findShockLogTimingStart(rawData, rawInterval)
  if type(rawData) ~= "table" or #rawData < 1 then return 0.0, 0.0 end

  local thresholdMS = (tonumber(M._logTimingStartSpeedMph) or 0.7) / 2.23693629
  local prevT = 0.0
  local prevD = 0.0
  local prevSpeed = 0.0

  for i = 1, #rawData do
    local row = rawData[i]
    if type(row) == "table" then
      local t = tonumber(row.t)
      if t == nil and type(rawInterval) == "number" and rawInterval > 0 then
        t = (i - 1) * rawInterval
      end
      local d = tonumber(row.distanceM)
      local speed = tonumber(row.speedMS)
      if speed ~= nil and speed < 0 then speed = -speed end

      if t ~= nil and d ~= nil and speed ~= nil then
        if prevSpeed <= thresholdMS and speed >= thresholdMS then
          local hitT = t
          local hitD = d
          local speedSpan = speed - prevSpeed
          local timeSpan = t - prevT
          if math.abs(speedSpan) > 1e-9 and math.abs(timeSpan) > 1e-9 then
            local alpha = (thresholdMS - prevSpeed) / speedSpan
            if alpha < 0 then alpha = 0 end
            if alpha > 1 then alpha = 1 end
            hitT = prevT + (timeSpan * alpha)
            hitD = prevD + ((d - prevD) * alpha)
          elseif prevSpeed == thresholdMS then
            hitT = prevT
            hitD = prevD
          end
          return hitT, hitD
        end

        prevT = t
        prevD = d
        prevSpeed = speed
      end
    end
  end

  return 0.0, 0.0
end

function M._buildShockLogSplitSummary(rawData, rawInterval)
  if type(rawData) ~= "table" or #rawData < 2 then return {} end

  local targets = {
    { key = "60ft", distM = 60.0 * 0.3048 },
    { key = "330ft", distM = 330.0 * 0.3048 },
    { key = "1/8 mile", distM = 660.0 * 0.3048 },
    { key = "1000ft", distM = 1000.0 * 0.3048 },
    { key = "1/4 mile", distM = 1320.0 * 0.3048 },
  }

  local startT, startD = M._findShockLogTimingStart(rawData, rawInterval)
  if type(startT) ~= "number" then startT = 0.0 end
  if type(startD) ~= "number" then startD = 0.0 end

  local out = {}
  local targetIndex = 1
  local prevT = nil
  local prevD = nil
  local prevSpeed = nil

  for i = 1, #rawData do
    local row = rawData[i]
    if type(row) == "table" then
      local t = tonumber(row.t)
      if t == nil and type(rawInterval) == "number" and rawInterval > 0 then
        t = (i - 1) * rawInterval
      end
      local d = tonumber(row.distanceM)
      local speed = tonumber(row.speedMS)
      if speed ~= nil and speed < 0 then speed = -speed end

      if t ~= nil and d ~= nil then
        if prevT ~= nil and prevD ~= nil then
          while targetIndex <= #targets do
            local target = targets[targetIndex]
            if not target then break end
            local targetDist = startD + target.distM
            if prevD <= targetDist and d >= targetDist then
              local hitT = t
              local hitSpeed = speed
              local distSpan = d - prevD
              local timeSpan = t - prevT
              if math.abs(distSpan) > 1e-9 and math.abs(timeSpan) > 1e-9 then
                local alpha = (targetDist - prevD) / distSpan
                if alpha < 0 then alpha = 0 end
                if alpha > 1 then alpha = 1 end
                hitT = prevT + (timeSpan * alpha)
                if type(prevSpeed) == "number" and type(speed) == "number" then
                  hitSpeed = prevSpeed + ((speed - prevSpeed) * alpha)
                end
              elseif prevD == targetDist then
                hitT = prevT
                hitSpeed = prevSpeed
              end
              out[target.key] = {
                time = math.max(0, hitT - startT),
                speedMS = hitSpeed,
                speedMph = (type(hitSpeed) == "number") and (hitSpeed * 2.23693629) or nil,
              }
              targetIndex = targetIndex + 1
            else
              break
            end
          end
          if targetIndex > #targets then break end
        end
        prevT = t
        prevD = d
        prevSpeed = speed
      end
    end
  end

  return out
end

function M._buildShockLogSplitTimes(rawData, rawInterval)
  local summary = M._buildShockLogSplitSummary(rawData, rawInterval)
  local out = {}
  for key, info in pairs(summary or {}) do
    if type(info) == "table" and type(info.time) == "number" then
      out[key] = info.time
    end
  end
  return out
end

function M._cloneShockLogValue(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for k, v in pairs(value) do
    out[k] = M._cloneShockLogValue(v)
  end
  return out
end

function M._buildShockRunSnapshot(data, events, interval, zeroOffset)
  if type(data) ~= "table" or #data < 2 then return nil end
  local rows = {}
  for i = 1, #data do
    rows[i] = M._cloneShockLogValue(data[i])
  end
  local evs = {}
  if type(events) == "table" then
    for i = 1, #events do
      evs[i] = M._cloneShockLogValue(events[i])
    end
  end
  return {
    data = rows,
    events = evs,
    interval = interval,
    zeroOffset = zeroOffset or 0,
    splitSummary = M._buildShockLogSplitSummary(rows, interval),
  }
end

function M._captureCurrentShockRunSnapshot()
  local snapshot = M._buildShockRunSnapshot(SHOCK_LOG.data, SHOCK_LOG.events, SHOCK_LOG.interval, SHOCK_LOG.zeroOffset)
  if not snapshot then return end
  local runs = SHOCK_LOG.recentRuns or {}
  table.insert(runs, 1, snapshot)
  while #runs > 3 do
    table.remove(runs)
  end
  SHOCK_LOG.recentRuns = runs
  SHOCK_LOG.viewSlot = 0
end

function M._clearShockRunSnapshots()
  SHOCK_LOG.recentRuns = {}
  SHOCK_LOG.viewSlot = 0
end

function M._getSelectedShockRunSnapshot()
  local slot = tonumber(SHOCK_LOG.viewSlot) or 0
  local runs = SHOCK_LOG.recentRuns or {}
  local currentIsLive = SHOCK_LOG.enabled and type(SHOCK_LOG.data) == "table" and #SHOCK_LOG.data > 0
  local historyIndex = slot + (currentIsLive and 0 or 1)
  if slot > 0 and runs[historyIndex] == nil then
    SHOCK_LOG.viewSlot = 0
    slot = 0
  end
  if slot <= 0 then
    if currentIsLive then
      return {
        data = SHOCK_LOG.data,
        events = SHOCK_LOG.events or {},
        interval = SHOCK_LOG.interval,
        zeroOffset = SHOCK_LOG.zeroOffset or 0,
        splitSummary = M._buildShockLogSplitSummary(SHOCK_LOG.data, SHOCK_LOG.interval),
        isLive = true,
      }
    end
    return runs[1]
  end
  return runs[slot + (currentIsLive and 0 or 1)]
end

function M._buildShockLogExportData(rawData, rawInterval)
  local rawCount = (type(rawData) == "table") and #rawData or 0
  local targetHz = tonumber(M._jsonExportTargetHz) or 10.0
  if targetHz < 1 then targetHz = 1 end
  local targetInterval = 1.0 / targetHz
  local rawHz = (type(rawInterval) == "number" and rawInterval > 0) and (1.0 / rawInterval) or nil

  if rawCount <= 1 or rawHz == nil or rawHz <= (targetHz + 1e-9) then
    local passthrough = {}
    for i = 1, rawCount do
      passthrough[#passthrough + 1] = M._finalizeShockExportRow(M._exportMergeRow({}, rawData[i]))
    end
    return passthrough
  end

  local out = {}
  local bucketIndex = nil
  local bucketRow = nil

  for i = 1, rawCount do
    local row = rawData[i]
    if type(row) == "table" then
      local t = tonumber(row.t)
      if t == nil then
        t = (i - 1) * rawInterval
      end
      local idx = math.floor((t / targetInterval) + 1e-9)
      if bucketIndex == nil or idx ~= bucketIndex then
        if bucketRow ~= nil then
          out[#out + 1] = M._finalizeShockExportRow(bucketRow)
        end
        bucketIndex = idx
        bucketRow = M._exportMergeRow({}, row)
      else
        bucketRow = M._exportMergeRow(bucketRow, row)
      end
    end
  end

  if bucketRow ~= nil then
    out[#out + 1] = M._finalizeShockExportRow(bucketRow)
  end
  return out
end

local function resetShockLogRuntime()
  SHOCK_LOG.startT = os.clock() or 0
  SHOCK_LOG.accum = 0
  SHOCK_LOG.sampleIndex = 0
  SHOCK_LOG.distanceM = 0
  SHOCK_LOG.zeroOffset = 0
  SHOCK_LOG.zeroSet = false
  SHOCK_LOG.paused = false
  logTransbrakeArmed = false
  SHOCK_LOG.channelLastSampleTSec = {}
  SHOCK_LOG.prevFrontTravelM = nil
  SHOCK_LOG.prevRearTravelM = nil
end

local function appendShockSample(entry)
  if type(entry) ~= "table" then return end
  local data = SHOCK_LOG.data
  data[#data + 1] = entry
  local maxN = tonumber(SHOCK_LOG.maxSamples) or 900
  if maxN < 1 then maxN = 1 end
  while #data > maxN do
    table.remove(data, 1)
  end
end

local function startShockLogging(reason)
  SHOCK_LOG.enabled = true
  SHOCK_LOG.data = {}
  SHOCK_LOG.events = {}
  resetShockLogRuntime()
  if reason == "transbrake_release" then
    SHOCK_LOG.events[#SHOCK_LOG.events + 1] = { t = 0, label = "TB Release" }
  end
end

local function stopShockLogging()
  if SHOCK_LOG.enabled then
    M._captureCurrentShockRunSnapshot()
  end
  SHOCK_LOG.enabled = false
  SHOCK_LOG.paused = false
end

local function resetShockLogging()
  SHOCK_LOG.data = {}
  SHOCK_LOG.events = {}
  M._clearShockRunSnapshots()
  resetShockLogRuntime()
end

local function getShockLengths(packet)
  local nodes = packetNodes(packet)
  local function nodePos(key)
    local p = nodes[key]
    if type(p) ~= "table" then return nil end
    if type(p.x) ~= "number" or type(p.y) ~= "number" or type(p.z) ~= "number" then return nil end
    return p
  end
  local function distM(a, b)
    local dx, dy, dz = (a.x - b.x), (a.y - b.y), (a.z - b.z)
    return math.sqrt(dx*dx + dy*dy + dz*dz)
  end

  local axsl = nodePos("axsl")
  local rs1l = nodePos("rs1l")
  local axsr = nodePos("axsr")
  local rs1r = nodePos("rs1r")
  local fs4l = nodePos("fs4l")
  local lowerL = firstNodePos(nodes, FRONT_LOWER_KEYS_L)
  local fs4r = nodePos("fs4r")
  local lowerR = firstNodePos(nodes, FRONT_LOWER_KEYS_R)

  local beamLen = (type(packet) == "table" and type(packet.suspBeamLen) == "table") and packet.suspBeamLen or nil

  local hasRearL = (type(beamLen and beamLen.rearL) == "number") or (axsl and rs1l)
  local hasRearR = (type(beamLen and beamLen.rearR) == "number") or (axsr and rs1r)
  local hasFrontL = (type(beamLen and beamLen.frontL) == "number") or (fs4l and lowerL)
  local hasFrontR = (type(beamLen and beamLen.frontR) == "number") or (fs4r and lowerR)

  return {
    rearL = type(beamLen and beamLen.rearL) == "number" and beamLen.rearL or (hasRearL and distM(axsl, rs1l) or nil),
    rearR = type(beamLen and beamLen.rearR) == "number" and beamLen.rearR or (hasRearR and distM(axsr, rs1r) or nil),
    frontL = type(beamLen and beamLen.frontL) == "number" and beamLen.frontL or (hasFrontL and distM(fs4l, lowerL) or nil),
    frontR = type(beamLen and beamLen.frontR) == "number" and beamLen.frontR or (hasFrontR and distM(fs4r, lowerR) or nil),
    hasAny = (hasRearL or hasRearR or hasFrontL or hasFrontR),
  }
end

local function updateShockBaselines(vehId, lens)
  if shockResetRequested or vehId ~= baselineShockVehId then
    resetShockBaselinesForVehicle(vehId)
    shockResetRequested = false
  end
  if type(lens.rearL) == "number" and baselineShockLenM_L == nil then baselineShockLenM_L = lens.rearL end
  if type(lens.rearR) == "number" and baselineShockLenM_R == nil then baselineShockLenM_R = lens.rearR end
  if type(lens.frontL) == "number" and baselineFrontSuspLenM_L == nil then baselineFrontSuspLenM_L = lens.frontL end
  if type(lens.frontR) == "number" and baselineFrontSuspLenM_R == nil then baselineFrontSuspLenM_R = lens.frontR end
end

local function buildShockLogEntry(tSec, lens, speedMS, packet, distanceM)
  local function pack(lenM, baseM, strokeIn)
    if type(lenM) ~= "number" then return nil end
    local travelM = (type(baseM) == "number") and (baseM - lenM) or nil
    local strokeM = (type(strokeIn) == "number" and strokeIn > 0) and (strokeIn / IN_PER_M) or nil
    local pct = (travelM and strokeM and strokeM > 0) and (travelM / strokeM * 100.0) or nil
    return {
      lenM = lenM,
      lenIn = lenM * IN_PER_M,
      lenMm = lenM * 1000.0,
      travelM = travelM,
      travelIn = travelM and (travelM * IN_PER_M) or nil,
      travelMm = travelM and (travelM * 1000.0) or nil,
      pct = pct,
    }
  end

  local l = lens or {}
  local c = lastCalc or {}
  local frontL = pack(l.frontL, baselineFrontSuspLenM_L, frontShockStrokeInPtr[0])
  local frontR = pack(l.frontR, baselineFrontSuspLenM_R, frontShockStrokeInPtr[0])
  local rearL = pack(l.rearL, baselineShockLenM_L, rearShockStrokeInPtr[0])
  local rearR = pack(l.rearR, baselineShockLenM_R, rearShockStrokeInPtr[0])
  local function avg(a, b)
    if type(a) == "number" and type(b) == "number" then return (a + b) * 0.5 end
    if type(a) == "number" then return a end
    if type(b) == "number" then return b end
    return nil
  end
  local frontDeltaM = avg(
    (type(l.frontL) == "number" and type(baselineFrontSuspLenM_L) == "number") and (l.frontL - baselineFrontSuspLenM_L) or nil,
    (type(l.frontR) == "number" and type(baselineFrontSuspLenM_R) == "number") and (l.frontR - baselineFrontSuspLenM_R) or nil
  )
  local rearDeltaM = avg(
    (type(l.rearL) == "number" and type(baselineShockLenM_L) == "number") and (l.rearL - baselineShockLenM_L) or nil,
    (type(l.rearR) == "number" and type(baselineShockLenM_R) == "number") and (l.rearR - baselineShockLenM_R) or nil
  )
  local rhFrontIn = (type(packet) == "table" and type(packet.rideHeightFrontM) == "number") and (packet.rideHeightFrontM * IN_PER_M) or nil
  local rhRearIn = (type(packet) == "table" and type(packet.rideHeightRearM) == "number") and (packet.rideHeightRearM * IN_PER_M) or nil
  local function avgTravelM(a, b)
    local av = a and a.travelM
    local bv = b and b.travelM
    if type(av) == "number" and type(bv) == "number" then
      return (av + bv) * 0.5
    end
    if type(av) == "number" then return av end
    if type(bv) == "number" then return bv end
    return nil
  end
  local frontTravelM = avgTravelM(frontL, frontR)
  local rearTravelM = avgTravelM(rearL, rearR)
  local dt = (type(SHOCK_LOG.interval) == "number" and SHOCK_LOG.interval > 1e-6) and SHOCK_LOG.interval or nil
  local frontShockVelMS = nil
  local rearShockVelMS = nil
  if dt then
    if type(frontTravelM) == "number" and type(SHOCK_LOG.prevFrontTravelM) == "number" then
      frontShockVelMS = (frontTravelM - SHOCK_LOG.prevFrontTravelM) / dt
    end
    if type(rearTravelM) == "number" and type(SHOCK_LOG.prevRearTravelM) == "number" then
      rearShockVelMS = (rearTravelM - SHOCK_LOG.prevRearTravelM) / dt
    end
  end
  SHOCK_LOG.prevFrontTravelM = (type(frontTravelM) == "number") and frontTravelM or nil
  SHOCK_LOG.prevRearTravelM = (type(rearTravelM) == "number") and rearTravelM or nil

  return {
    t = tSec,
    speedMS = speedMS,
    distanceM = distanceM,
    pitchDeg = (type(packet) == "table" and type(packet.pitchDeg) == "number") and packet.pitchDeg or nil,
    frontDeltaIn = frontDeltaM and (frontDeltaM * IN_PER_M) or nil,
    rearDeltaIn = rearDeltaM and (rearDeltaM * IN_PER_M) or nil,
    frontShockVelMS = frontShockVelMS,
    rearShockVelMS = rearShockVelMS,
    frontRideHeightIn = rhFrontIn,
    rearRideHeightIn = rhRearIn,
    frontL = frontL,
    frontR = frontR,
    rearL = rearL,
    rearR = rearR,
    icHeightIn = c.icHeightIn,
    antiSquatAtCogPct = c.antiSquatAtCogPct,
    upperDeg = c.upperDeg,
    lowerDeg = c.lowerDeg,
    axleSteerDeg = c.axleSteerDeg,
    frontWheelSpeedMS = c.frontWheelSpeedMS,
    rearWheelSpeedMS = c.rearWheelSpeedMS,
    driveshaftRpm = c.driveshaftRpm,
    boostKPa = c.boostKPa,
    engineRpm = c.engineRpm,
    gearIndex = c.gearIndex,
    converterSlipPct = c.converterSlipPct,
    gLong = c.gLong,
  }
end

LOG_CHANNELS = {
  { key = "speedMS", field = "speed", enabled = M._logFourShowSpeedPtr, color = ColU32(0.75, 0.82, 0.98, 0.95), label = "Vehicle speed", unit = "speed", minSpan = 5 },
  { key = "pitchDeg", field = "scalar", enabled = M._logFourShowPitchPtr, color = ColU32(0.98, 0.82, 0.46, 0.95), label = "Pitch angle", unit = "deg", minSpan = 2, plotMin = -10, plotMax = 30 },
  { key = "frontDeltaIn", field = "lenIn", enabled = logShockShowFrontDeltaPtr, color = ColU32(0.35, 0.85, 1.00, 0.95), label = "Front travel", unit = "unitLabel", minSpan = 0.20, shockOnly = true },
  { key = "rearDeltaIn", field = "lenIn", enabled = logShockShowRearDeltaPtr, color = ColU32(1.00, 0.55, 0.30, 0.95), label = "Rear travel", unit = "unitLabel", minSpan = 0.20, shockOnly = true },
  { key = "frontShockVelMS", field = "shockVel", enabled = logShockShowFrontVelPtr, color = ColU32(0.30, 0.95, 0.85, 0.95), label = "Front shock velocity", unit = "velUnit", minSpan = 2.0, shockOnly = true },
  { key = "rearShockVelMS", field = "shockVel", enabled = logShockShowRearVelPtr, color = ColU32(1.00, 0.72, 0.28, 0.95), label = "Rear shock velocity", unit = "velUnit", minSpan = 2.0, shockOnly = true },
  { key = "antiSquatAtCogPct", field = "scalar", enabled = logFourShowASCogPtr, color = ColU32(0.90, 0.70, 0.15, 0.95), label = "Anti-squat", unit = "%", minSpan = 20, plotMin = -50, plotMax = 300 },
  { key = "icHeightIn", field = "icHeight", enabled = logFourShowICPtr, color = ColU32(0.75, 0.85, 1.00, 0.95), label = "IC height", unit = "unitLabel", minSpan = 1.0 },
  { key = "upperDeg", field = "scalar", enabled = logFourShowBarsPtr, color = ColU32(0.85, 0.55, 1.00, 0.95), label = "Upper bar angle", unit = "deg", minSpan = 4 },
  { key = "lowerDeg", field = "scalar", enabled = logFourShowBarsPtr, color = ColU32(0.70, 0.40, 0.90, 0.95), label = "Lower bar angle", unit = "deg", minSpan = 4 },
  { key = "axleSteerDeg", field = "scalar", enabled = logFourShowAxlePtr, color = ColU32(0.45, 0.95, 0.95, 0.95), label = "Axle steer", unit = "deg", minSpan = 4 },
  { key = "frontWheelSpeedMS", field = "speed", enabled = logFourShowFWSpeedPtr, color = ColU32(0.45, 0.85, 1.00, 0.95), label = "Front wheel speed", unit = "speed", minSpan = 5 },
  { key = "rearWheelSpeedMS", field = "speed", enabled = logFourShowRWSpeedPtr, color = ColU32(1.00, 0.55, 0.65, 0.95), label = "Rear wheel speed", unit = "speed", minSpan = 5 },
  { key = "driveshaftRpm", field = "rpm", enabled = logFourShowDSSpeedPtr, color = ColU32(0.95, 0.70, 0.30, 0.95), label = "Driveshaft RPM", unit = "rpm", minSpan = 200, plotMin = 0, plotMax = 12000 },
  { key = "boostKPa", field = "boost", enabled = logFourShowBoostPtr, color = ColU32(0.85, 0.65, 1.00, 0.95), label = "Boost", unit = "boost", minSpan = 5, plotMin = -20, plotMax = 250 },
  { key = "engineRpm", field = "rpm", enabled = logFourShowRpmPtr, color = ColU32(0.95, 0.35, 0.35, 0.95), label = "RPM", unit = "rpm", minSpan = 200, plotMin = 0, plotMax = 12000 },
  { key = "gearIndex", field = "gear", enabled = logFourShowGearPtr, color = ColU32(0.80, 0.80, 0.90, 0.95), label = "Gear", unit = "gear", minSpan = 1 },
  { key = "converterSlipPct", field = "scalar", enabled = logFourShowConvSlipPtr, color = ColU32(0.90, 0.55, 0.25, 0.95), label = "Converter slip", unit = "%", minSpan = 2, plotMin = 0, plotMax = 100 },
  { key = "gLong", field = "g", enabled = logFourShowGLongPtr, color = ColU32(0.30, 0.90, 0.45, 0.95), label = "Acceleration G", unit = "g", minSpan = 0.2, plotMin = -3, plotMax = 3 },
}

local function logUnitTravel(v)
  if not v then return nil end
  if useMetricPtr[0] then return v.travelMm end
  return v.travelIn
end

local function brakePressed(pkt)
  if not pkt then return false end
  local b = pkt.brakeInput
  if type(b) ~= "number" then return false end
  return b > 0.05
end

local function logRawValue(row, cfg)
  if cfg.field == "lenIn" then
    local v = row[cfg.key]
    if type(v) ~= "number" then return nil end
    return useMetricPtr[0] and (v * MM_PER_IN) or v
  end
  if cfg.field == "speed" then
    local v = row[cfg.key]
    if type(v) ~= "number" then return nil end
    local mph = v * 2.23693629
    local kmh = v * 3.6
    return useMetricPtr[0] and kmh or mph
  end
  if cfg.field == "shockVel" then
    local v = row[cfg.key]
    if type(v) ~= "number" then return nil end
    return useMetricPtr[0] and (v * 1000.0) or (v * IN_PER_M)
  end
  if cfg.field == "boost" then
    local kpa = row[cfg.key]
    if type(kpa) ~= "number" then return nil end
    return useMetricPtr[0] and (kpa / 100.0) or (kpa * 0.145037738)
  end
  if cfg.field == "g" then
    local v = row[cfg.key]
    if type(v) ~= "number" then return nil end
    return v
  end
  if cfg.field == "rpm" then
    local v = row[cfg.key]
    if type(v) ~= "number" then return nil end
    return v
  end
  if cfg.field == "gear" then
    local v = row[cfg.key]
    if type(v) == "number" then return v end
    if type(v) == "string" then
      local n = tonumber(v)
      if n then return n end
    end
    return nil
  end
  if cfg.field == "pct" or cfg.field == "travel" then
    local v = row[cfg.key]
    if not v then return nil end
    if cfg.field == "pct" then return v.pct end
    if cfg.field == "travel" then return logUnitTravel(v) end
    return nil
  end
  local v = row[cfg.key]
  if type(v) ~= "number" then return nil end
  if cfg.field == "icHeight" then
    v = useMetricPtr[0] and (v * MM_PER_IN) or v
  end
  if type(cfg.plotMin) == "number" and v < cfg.plotMin then
    v = cfg.plotMin
  end
  if type(cfg.plotMax) == "number" and v > cfg.plotMax then
    v = cfg.plotMax
  end
  return v
end

local function drawResultsShocks()
  if lastError then
    im.TextColored(im.ImVec4(1, 0.35, 0.35, 1), tostring(lastError))
    im.Separator()
  end

  if not lastPacket then
    im.TextUnformatted("Waiting for data...")
    return
  end

  local lens = getShockLengths(lastPacket)
  local vehId = lastPacket.vehicleId
  updateShockBaselines(vehId, lens)

  if not lens.hasAny then
    im.TextUnformatted("No shock/travel nodes found on this vehicle/config.")
    im.TextUnformatted("Rear expects: axsl/rs1l and axsr/rs1r")
    im.TextUnformatted("Front expects: fs4l/flfh4l (or fh4l) and fs4r/flfh4r (or fh4r)")
    return
  end

  local rearLenL = lens.rearL
  local rearLenR = lens.rearR
  local frontLenL = lens.frontL
  local frontLenR = lens.frontR

  local function fmtDeltaM(deltaM)
    if type(deltaM) ~= "number" then return "n/a" end
    local vIn = deltaM * IN_PER_M
    local v = uiFromIn(vIn)
    local decimals = (useMetricPtr[0] and 0 or 1)
    v = roundTo(v, decimals)
    v = clampNearZero(v, 10 ^ (-(decimals + 1)))
    local fmt = string.format("%%+.%df", decimals)
    return joinValueUnit(string.format(fmt, v), uiUnitStr())
  end

  local dFrontL = (type(frontLenL) == "number" and type(baselineFrontSuspLenM_L) == "number") and (frontLenL - baselineFrontSuspLenM_L) or nil
  local dFrontR = (type(frontLenR) == "number" and type(baselineFrontSuspLenM_R) == "number") and (frontLenR - baselineFrontSuspLenM_R) or nil
  local dRearL  = (type(rearLenL)  == "number" and type(baselineShockLenM_L)      == "number") and (rearLenL  - baselineShockLenM_L)      or nil
  local dRearR  = (type(rearLenR)  == "number" and type(baselineShockLenM_R)      == "number") and (rearLenR  - baselineShockLenM_R)      or nil

  local vFrontL = fmtDeltaM(dFrontL)
  local vFrontR = fmtDeltaM(dFrontR)
  local vRearL = fmtDeltaM(dRearL)
  local vRearR = fmtDeltaM(dRearR)

  local dl = im.GetWindowDrawList()
  local p0 = im.GetCursorScreenPos()
  local avail = im.GetContentRegionAvail()
  local w = math.max(1, avail.x)
  local h = math.max(48, avail.y)
  local p1 = im.ImVec2(p0.x + w, p0.y + h)

  local function readMouseWheelDelta()
    if im and im.GetMouseWheel then
      local ok, wheel = pcall(im.GetMouseWheel)
      if ok and type(wheel) == "number" then return wheel end
    end
    if im and im.GetIO then
      local ok, io = pcall(im.GetIO)
      if ok and io then
        local wheel = io.MouseWheel
        if type(wheel) == "number" then return wheel end
      end
    end
    return 0
  end
  local function readMousePos()
    if im and im.GetMousePos then
      local ok, p = pcall(im.GetMousePos)
      if ok and p and type(p.x) == "number" and type(p.y) == "number" then return p end
    end
    return nil
  end
  local function readMouseDownLeft()
    if im and im.IsMouseDown then
      local ok, d = pcall(im.IsMouseDown, 0)
      if ok and type(d) == "boolean" then return d end
    end
    if im and im.GetIO then
      local ok, io = pcall(im.GetIO)
      if ok and io and type(io.MouseDown) == "table" then
        local d = io.MouseDown[0]
        if type(d) == "boolean" then return d end
      end
    end
    return false
  end

  local spv = M._shockPlotView
  local spZoom = (spv and spv.zoom and spv.zoom[0]) or 1.0
  local spPanX = (spv and spv.panX and spv.panX[0]) or 0.0
  local spPanY = (spv and spv.panY and spv.panY[0]) or 0.0
  local spDrag = (spv and spv.drag) or { active = false, x = 0, y = 0 }

  local plotHovered = (im.IsMouseHoveringRect and im.IsMouseHoveringRect(p0, p1)) or false
  if plotHovered then
    local wheel = readMouseWheelDelta()
    if math.abs(wheel) > 1e-6 then
      local z = spZoom
      if wheel > 0 then
        z = z * (1.0 + 0.10 * math.min(4, wheel))
      else
        z = z / (1.0 + 0.10 * math.min(4, -wheel))
      end
      if z < MAIN_PLOT_MIN_ZOOM then z = MAIN_PLOT_MIN_ZOOM end
      if z > 3.50 then z = 3.50 end
      spZoom = z
      if z <= 1.000001 then
        spPanX, spPanY = 0.0, 0.0
        spDrag.active = false
      end
    end
  end

  DL_AddRectFilled(dl, p0, p1, ColU32(0.075, 0.075, 0.085, 1), 12, 0)
  DL_AddRect(dl, p0, p1, ColU32(0.19, 0.19, 0.22, 0.95), 12, 0, 1)
  local clipA = im.ImVec2(p0.x + 1, p0.y + 1)
  local clipB = im.ImVec2(p1.x - 1, p1.y - 1)
  local clipPushed = DL_PushClipRect(dl, clipA, clipB, true)

  -- Same subtle grid style as the main plot.
  do
    local step = 24
    local majorEvery = 4
    local colMinor = ColU32(0.90, 0.92, 1.00, 0.035)
    local colMajor = ColU32(0.90, 0.92, 1.00, 0.06)
    local i = 1
    local x = p0.x + step
    while x < p1.x do
      local col = ((i % majorEvery) == 0) and colMajor or colMinor
      DL_AddLine(dl, im.ImVec2(x, p0.y + 1), im.ImVec2(x, p1.y - 1), col, 1)
      x = x + step
      i = i + 1
    end
    i = 1
    local y = p0.y + step
    while y < p1.y do
      local col = ((i % majorEvery) == 0) and colMajor or colMinor
      DL_AddLine(dl, im.ImVec2(p0.x + 1, y), im.ImVec2(p1.x - 1, y), col, 1)
      y = y + step
      i = i + 1
    end
  end

  -- Compact 4WD symbol: rectangular (taller than wide), but smaller for readability.
  local hRef = math.min(h, 260)
  local iconW = math.max(70, math.min(w * 0.40, hRef * 0.34))
  local iconH = math.max(92, math.min(hRef * 0.60, iconW * 1.35))
  local cx = p0.x + w * 0.5
  local cy = p0.y + h * 0.52
  local halfW = iconW * 0.5
  local halfH = iconH * 0.5
  local xL = cx - halfW
  local xR = cx + halfW
  local yF = cy - halfH
  local yR = cy + halfH
  local wheelR = math.max(7, math.min(11, math.floor(iconW * 0.11)))
  local canPan = spZoom > 1.001
  if canPan and plotHovered and readMouseDownLeft() then
    local mp = readMousePos()
    if mp then
      if spDrag.active then
        spPanX = spPanX + (mp.x - spDrag.x)
        spPanY = spPanY + (mp.y - spDrag.y)
      end
      spDrag.active = true
      spDrag.x = mp.x
      spDrag.y = mp.y
    end
  else
    spDrag.active = false
  end

  if spv then
    if spv.zoom then spv.zoom[0] = spZoom end
    if spv.panX then spv.panX[0] = spPanX end
    if spv.panY then spv.panY[0] = spPanY end
    if spv.drag then
      spv.drag.active = spDrag.active
      spv.drag.x = spDrag.x
      spv.drag.y = spDrag.y
    end
  end

  local function txy(x, y)
    local tx = cx + (x - cx) * spZoom + spPanX
    local ty = cy + (y - cy) * spZoom + spPanY
    return tx, ty
  end
  local function tv(x, y)
    local tx, ty = txy(x, y)
    return im.ImVec2(tx, ty)
  end
  local function tr(r)
    return math.max(1.0, r * spZoom)
  end
  local function tt(thick)
    return math.max(1.0, thick * math.min(2.0, math.max(0.8, spZoom)))
  end

  -- 4-link bars (top view) overlay in the shock plot.
  do
    local nodesTop = packetNodes(lastPacket)
    local segs = {}

    local function addSeg(ch, ax, isUpper, sideKey)
      if type(ch) ~= "table" or type(ax) ~= "table" then return end
      if type(ch.x) ~= "number" or type(ch.y) ~= "number" then return end
      if type(ax.x) ~= "number" or type(ax.y) ~= "number" then return end
      segs[#segs + 1] = { ch = ch, ax = ax, upper = (isUpper == true), side = sideKey }
    end

    local barPts = (type(lastPacket.fourlinkBarPts) == "table") and lastPacket.fourlinkBarPts or nil
    if barPts then
      local ul, ur = barPts.upperL, barPts.upperR
      local ll, lr = barPts.lowerL, barPts.lowerR
      addSeg(ul and ul.chassis, ul and ul.axle, true, "L")
      addSeg(ur and ur.chassis, ur and ur.axle, true, "R")
      addSeg(ll and ll.chassis, ll and ll.axle, false, "L")
      addSeg(lr and lr.chassis, lr and lr.axle, false, "R")
    end

    if #segs == 0 and type(nodesTop) == "table" then
      local function pick(keys)
        for i = 1, #keys do
          local p = nodesTop[keys[i]]
          if type(p) == "table" and type(p.x) == "number" and type(p.y) == "number" then
            return p
          end
        end
        return nil
      end

      addSeg(pick({ "rx2l", "f6ll", "f6l", "f6L" }), pick({ "ax4l" }), true, "L")
      addSeg(pick({ "rx2r", "f6rr", "f6r", "f6R" }), pick({ "ax4r" }), true, "R")
      addSeg(pick({ "rx1l" }), pick({ "axshl" }), false, "L")
      addSeg(pick({ "rx1r" }), pick({ "axshr" }), false, "R")
    end

    if #segs > 0 then
      local rl = wheelCenter(nodesTop, "rw1ll", "rw1l")
      local rr = wheelCenter(nodesTop, "rw1rr", "rw1r")
      local fl = wheelCenter(nodesTop, "fw1ll", "fw1l")
      local fr = wheelCenter(nodesTop, "fw1rr", "fw1r")

      if rl and rr and fl and fr then
        local rearCx = (rl.x + rr.x) * 0.5
        local rearCy = (rl.y + rr.y) * 0.5
        local frontCx = (fl.x + fr.x) * 0.5
        local frontCy = (fl.y + fr.y) * 0.5

        local latX = rr.x - rl.x
        local latY = rr.y - rl.y
        local latLen = math.sqrt(latX * latX + latY * latY)
        if latLen < 1e-6 then latLen = 1e-6 end
        latX, latY = latX / latLen, latY / latLen

        -- Build orthonormal top-view basis from rear axle track.
        local longX, longY = -latY, latX
        local frX, frY = frontCx - rearCx, frontCy - rearCy
        if (frX * longX + frY * longY) < 0 then
          longX, longY = -longX, -longY
        end

        local function projU(p)
          local dx, dy = p.x - rearCx, p.y - rearCy
          return dx * latX + dy * latY
        end
        local function projV(p)
          local dx, dy = p.x - rearCx, p.y - rearCy
          return dx * longX + dy * longY
        end

        local uL = 0.5 * (projU(rl) + projU(fl))
        local uR = 0.5 * (projU(rr) + projU(fr))
        if uL > uR then uL, uR = uR, uL end
        local vRear = 0.5 * (projV(rl) + projV(rr))
        local vFront = 0.5 * (projV(fl) + projV(fr))

        local spanU = uR - uL
        local spanV = vFront - vRear
        if spanU < 1e-6 then spanU = 1e-6 end
        if spanV < 1e-6 then spanV = 1e-6 end

        local mapX0, mapX1 = xL, xR
        local mapYRear, mapYFront = yR, yF
        local function mapUV(u, v)
          local tx = (u - uL) / spanU
          local tv = (v - vRear) / spanV
          local sx = mapX0 + tx * (mapX1 - mapX0)
          local sy = mapYRear - tv * (mapYRear - mapYFront)
          return sx, sy
        end
        local function mapTop(p)
          local u = projU(p)
          local v = projV(p)
          return mapUV(u, v)
        end

        local uCenter = (uL + uR) * 0.5

        local colUpper = ColU32(0.44, 0.77, 0.98, 0.90)
        local colLower = ColU32(0.58, 0.94, 0.58, 0.90)
        local colMount = ColU32(0.86, 0.88, 0.93, 0.72)
        for i = 1, #segs do
          local s = segs[i]
          local x1b, y1b = mapTop(s.ch)
          local x2b, y2b = mapTop(s.ax)
          local col = s.upper and colUpper or colLower
          DL_AddLine(dl, tv(x1b, y1b), tv(x2b, y2b), col, tt(1.8))
          DL_AddCircleFilled(dl, tv(x1b, y1b), tr(1.6), colMount, 10)
          DL_AddCircleFilled(dl, tv(x2b, y2b), tr(1.6), colMount, 10)
        end

        -- IC + CoG markers (top-view): circles only, no guide lines.
        local function drawLongitudinalDot(yIn, col, r, uOverride)
          if type(yIn) ~= "number" then return end
          local v = vRear + (yIn / IN_PER_M)
          local uDot = type(uOverride) == "number" and uOverride or uCenter
          local sx, sy = mapUV(uDot, v)
          DL_AddCircleFilled(dl, tv(sx, sy), tr(r), col, 16)
        end
        local icRef = nil
        if lastCalc and type(lastCalc.icForAntiSquat) == "table" then
          icRef = lastCalc.icForAntiSquat
        elseif lastCalc and type(lastCalc.ic) == "table" then
          icRef = lastCalc.ic
        end
        if icRef and type(icRef.y) == "number" then
          drawLongitudinalDot(icRef.y, ColU32(0.95, 0.45, 0.55, 0.95), 3.6, uCenter)
        end

        local cog = (lastPacket and type(lastPacket.cog) == "table") and lastPacket.cog or nil
        if cog and type(cog.x) == "number" and type(cog.y) == "number" then
          local uCog = projU(cog)
          local vCog = projV(cog)
          local sx, sy = mapUV(uCog, vCog)
          DL_AddCircleFilled(dl, tv(sx, sy), tr(3.8), ColU32(0.95, 0.75, 0.35, 0.95), 16)
        elseif lastCalc and type(lastCalc.cg0) == "table" and type(lastCalc.cg0.y) == "number" then
          drawLongitudinalDot(lastCalc.cg0.y, ColU32(0.95, 0.75, 0.35, 0.95), 3.8, uCenter)
        end
      end
    end
  end

  local colAxle = ColU32(0.45, 0.48, 0.55, 0.75)
  local colShaft = ColU32(0.35, 0.38, 0.44, 0.60)
  local axPad = wheelR * 0.65
  DL_AddLine(dl, tv(xL + axPad, yF), tv(xR - axPad, yF), colAxle, tt(2.5))
  DL_AddLine(dl, tv(xL + axPad, yR), tv(xR - axPad, yR), colAxle, tt(2.5))
  DL_AddLine(dl, tv(cx, yF), tv(cx, yR), colShaft, tt(2.5))

  local function clamp01(x)
    if x < 0 then return 0 end
    if x > 1 then return 1 end
    return x
  end
  local function lerp(a, b, t)
    return a + (b - a) * t
  end
  local function wheelColorsFromDelta(deltaM, strokeIn)
    local base = { 0.26, 0.26, 0.30 } -- neutral
    local neg = { 1.00, 0.38, 0.30 }  -- minus direction (red)
    local pos = { 0.35, 0.92, 0.45 }  -- plus direction (green)
    if type(deltaM) ~= "number" then
      return ColU32(base[1], base[2], base[3], 0.95), ColU32(0.60, 0.62, 0.68, 0.95)
    end

    local strokeM = (type(strokeIn) == "number" and strokeIn > 0) and (strokeIn / IN_PER_M) or nil
    local refM = (strokeM and strokeM > 0) and (strokeM * 0.35) or 0.03
    if refM < 0.005 then refM = 0.005 end

    local ratio = deltaM / refM
    if ratio > 1 then ratio = 1 end
    if ratio < -1 then ratio = -1 end

    local r, g, b = base[1], base[2], base[3]
    if ratio >= 0 then
      local t = clamp01(ratio)
      r = lerp(base[1], pos[1], t)
      g = lerp(base[2], pos[2], t)
      b = lerp(base[3], pos[3], t)
    else
      local t = clamp01(-ratio)
      r = lerp(base[1], neg[1], t)
      g = lerp(base[2], neg[2], t)
      b = lerp(base[3], neg[3], t)
    end

    local outlineR = lerp(r, 0.92, 0.35)
    local outlineG = lerp(g, 0.93, 0.35)
    local outlineB = lerp(b, 0.96, 0.35)
    return ColU32(r, g, b, 0.96), ColU32(outlineR, outlineG, outlineB, 0.98)
  end

  local function drawWheel(cxW, cyW, deltaM, strokeIn)
    local fillCol, outCol = wheelColorsFromDelta(deltaM, strokeIn)
    DL_AddCircleFilled(dl, tv(cxW, cyW), tr(wheelR), fillCol, 20)
    DL_AddCircle(dl, tv(cxW, cyW), tr(wheelR), outCol, 20, tt(2.5))
  end
  drawWheel(xL, yF, dFrontL, frontShockStrokeInPtr[0])
  drawWheel(xR, yF, dFrontR, frontShockStrokeInPtr[0])
  drawWheel(xL, yR, dRearL, rearShockStrokeInPtr[0])
  drawWheel(xR, yR, dRearR, rearShockStrokeInPtr[0])

  local function textWidth(s)
    if im.CalcTextSize then
      local sz = im.CalcTextSize(tostring(s))
      if sz and type(sz.x) == "number" then return sz.x end
    end
    return #tostring(s) * 7
  end
  local function drawTextCenterClamped(x, y, s, col)
    local tw = textWidth(s)
    local tx = x - tw * 0.5
    local ty = y
    if tx < (p0.x + 3) then tx = p0.x + 3 end
    if tx > (p1.x - tw - 3) then tx = p1.x - tw - 3 end
    if ty < (p0.y + 3) then ty = p0.y + 3 end
    if ty > (p1.y - 14) then ty = p1.y - 14 end
    DL_AddText(dl, im.ImVec2(tx, ty), col, s)
  end

  do
    local tx, ty = txy(xL, yF - wheelR - 20); drawTextCenterClamped(tx, ty, vFrontL, ColU32(0.45, 0.85, 1.00, 0.95))
    tx, ty = txy(xR, yF - wheelR - 20); drawTextCenterClamped(tx, ty, vFrontR, ColU32(0.45, 0.85, 1.00, 0.95))
    tx, ty = txy(xL, yR + wheelR + 4); drawTextCenterClamped(tx, ty, vRearL, ColU32(1.00, 0.55, 0.30, 0.95))
    tx, ty = txy(xR, yR + wheelR + 4); drawTextCenterClamped(tx, ty, vRearR, ColU32(1.00, 0.55, 0.30, 0.95))
  end

  -- Roll steer indicator moved from Vehicle Data to Shock Plot.
  if lastCalc and type(lastCalc.axleSteerDeg) == "number" then
    if baselineAxleSteerDeg == nil then baselineAxleSteerDeg = lastCalc.axleSteerDeg end
    local rsDelta = clampNearZero(lastCalc.axleSteerDeg - baselineAxleSteerDeg, 0.01)
    local deadband = 0.03
    local dir = 0
    if rsDelta > deadband then dir = 1 end
    if rsDelta < -deadband then dir = -1 end

    local xCenter, yText = txy(cx, yR + wheelR + 24)
    local text = string.format("%.2f%s", rsDelta, DEG)
    local tw = textWidth(text)
    local textLeft = xCenter - tw * 0.5
    local textRight = xCenter + tw * 0.5
    local col = ColU32(0.86, 0.89, 0.95, 0.98)
    local arrowCol = ColU32(1.00, 0.36, 0.36, 0.98)
    local arrowGap = 7

    local function drawThickArrow(cxA, cyA, dirA, colA)
      local shaft = 10
      local head = 6
      local thick = tt(3.4)
      if dirA < 0 then
        local tipX = cxA - shaft * 0.5
        local tailX = cxA + shaft * 0.5
        DL_AddLine(dl, im.ImVec2(tailX, cyA), im.ImVec2(tipX, cyA), colA, thick)
        DL_AddLine(dl, im.ImVec2(tipX, cyA), im.ImVec2(tipX + head, cyA - head * 0.75), colA, thick)
        DL_AddLine(dl, im.ImVec2(tipX, cyA), im.ImVec2(tipX + head, cyA + head * 0.75), colA, thick)
      else
        local tipX = cxA + shaft * 0.5
        local tailX = cxA - shaft * 0.5
        DL_AddLine(dl, im.ImVec2(tailX, cyA), im.ImVec2(tipX, cyA), colA, thick)
        DL_AddLine(dl, im.ImVec2(tipX, cyA), im.ImVec2(tipX - head, cyA - head * 0.75), colA, thick)
        DL_AddLine(dl, im.ImVec2(tipX, cyA), im.ImVec2(tipX - head, cyA + head * 0.75), colA, thick)
      end
    end

    drawTextCenterClamped(xCenter, yText, text, col)
    local textH = nil
    if im.CalcTextSize then
      local sz = im.CalcTextSize(text)
      if sz and type(sz.y) == "number" and sz.y > 0 then textH = sz.y end
    end
    if not textH and im.GetFontSize then textH = im.GetFontSize() end
    if not textH then textH = 14 end
    local yArrow = yText + textH * 0.5
    if dir < 0 then
      drawThickArrow(textLeft - arrowGap - 9, yArrow, -1, arrowCol)
    elseif dir > 0 then
      drawThickArrow(textRight + arrowGap + 9, yArrow, 1, arrowCol)
    end
  end

  if clipPushed then DL_PopClipRect(dl) end
  im.Dummy(im.ImVec2(w, h))
  -- Logging UI moved to Log tab

end

local function drawShockLogTab()
  local function drawShockChannelToggles(unitLabel)
    im.Checkbox("Front delta", logShockShowFrontDeltaPtr)
    im.Checkbox("Rear delta", logShockShowRearDeltaPtr)
    im.Checkbox("Front ride height", logShockShowFrontRHPtr)
    im.Checkbox("Rear ride height", logShockShowRearRHPtr)
  end

  local function drawStyledToggleButton(label, isActive, w, h)
    local accent = im.ImVec4(0.86, 0.77, 0.54, 1.00)
    local pushed = 0
    if isActive then
      im.PushStyleColor2(im.Col_Button, im.ImVec4(0.33, 0.29, 0.21, 0.98)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_ButtonHovered, im.ImVec4(0.39, 0.34, 0.24, 1.00)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_ButtonActive, im.ImVec4(0.44, 0.38, 0.27, 1.00)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_Text, accent); pushed = pushed + 1
    else
      im.PushStyleColor2(im.Col_Button, im.ImVec4(0.10, 0.11, 0.13, 0.95)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_ButtonHovered, im.ImVec4(0.14, 0.16, 0.19, 1.00)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_ButtonActive, im.ImVec4(0.18, 0.20, 0.24, 1.00)); pushed = pushed + 1
      im.PushStyleColor2(im.Col_Text, im.ImVec4(0.70, 0.73, 0.78, 1.00)); pushed = pushed + 1
    end
    local clicked = im.Button(label, im.ImVec2(w or 96, h or 28))
    for _ = 1, pushed do im.PopStyleColor() end
    return clicked
  end

  local function drawStyledActionButton(label, w, h)
    local pushed = 0
    im.PushStyleColor2(im.Col_Button, im.ImVec4(0.10, 0.11, 0.13, 0.95)); pushed = pushed + 1
    im.PushStyleColor2(im.Col_ButtonHovered, im.ImVec4(0.14, 0.16, 0.19, 1.00)); pushed = pushed + 1
    im.PushStyleColor2(im.Col_ButtonActive, im.ImVec4(0.18, 0.20, 0.24, 1.00)); pushed = pushed + 1
    im.PushStyleColor2(im.Col_Text, im.ImVec4(0.70, 0.73, 0.78, 1.00)); pushed = pushed + 1
    local clicked = im.Button(label, im.ImVec2(w or 96, h or 28))
    for _ = 1, pushed do im.PopStyleColor() end
    return clicked
  end

  local function drawStyledRepeatButton(label, w, h)
    local hasRepeat = (im.PushButtonRepeat ~= nil and im.PopButtonRepeat ~= nil)
    if hasRepeat then pcall(im.PushButtonRepeat, true) end
    local clicked = drawStyledActionButton(label, w, h)
    if hasRepeat then pcall(im.PopButtonRepeat) end
    return clicked
  end

  local function beginLogPanel(id, size, title, noHeader)
    local dl = im.GetWindowDrawList()
    local p = im.GetCursorScreenPos()
    local p2 = im.ImVec2(p.x + size.x, p.y + size.y)
    local r = 14

    DL_AddRectFilled(dl, p, p2, ColU32(THEME.panelBg[1], THEME.panelBg[2], THEME.panelBg[3], THEME.panelBg[4]), r, 0)
    DL_AddRect(dl, p, p2, ColU32(THEME.border[1], THEME.border[2], THEME.border[3], THEME.border[4]), r, 0, 1)

    if not noHeader then
      local hdrH = 30
      local pHdr2 = im.ImVec2(p.x + size.x, p.y + hdrH)
      DL_AddRectFilled(dl, p, pHdr2, ColU32(THEME.panelHdr[1], THEME.panelHdr[2], THEME.panelHdr[3], THEME.panelHdr[4]), r, 0)
    end

    BeginChildCompat(id, size, false)
    if not noHeader then
      im.PushStyleColor2(im.Col_Text, im.ImVec4(THEME.text[1], THEME.text[2], THEME.text[3], THEME.text[4]))
      im.SetWindowFontScale(1.05)
      im.TextUnformatted(title or "")
      im.SetWindowFontScale(1.0)
      im.PopStyleColor()
      im.Separator()
    end
  end

  local function endLogPanel()
    if im.EndChild then im.EndChild() end
  end

  local function drawShockLogGraph(viewState)
    local dl = im.GetWindowDrawList()
    local p0 = im.GetCursorScreenPos()
    local avail = im.GetContentRegionAvail()

    local unitLabel = useMetricPtr[0] and "mm" or "\""
    local style = im.GetStyle and im.GetStyle() or nil
    local itemSpacingY = (style and style.ItemSpacing and style.ItemSpacing.y) or 0
    -- Keep graph inside the child region to avoid right-side scrollbars/overflow.
    local w = math.max(1, (avail.x or 1) - 2)
    local h = math.max(120, (avail.y or 120) - itemSpacingY - 2)
    local p1 = im.ImVec2(p0.x + w, p0.y + h)

    local function readMouseWheelDelta()
      if im and im.GetMouseWheel then
        local ok, wheel = pcall(im.GetMouseWheel)
        if ok and type(wheel) == "number" then return wheel end
      end
      if im and im.GetIO then
        local ok, io = pcall(im.GetIO)
        if ok and io then
          local wheel = io.MouseWheel
          if type(wheel) == "number" then return wheel end
        end
      end
      return 0
    end

    local function readMousePos()
      if im and im.GetMousePos then
        local ok, p = pcall(im.GetMousePos)
        if ok and p and type(p.x) == "number" and type(p.y) == "number" then return p end
      end
      return nil
    end

    local function readMouseDownLeft()
      if im and im.IsMouseDown then
        local ok, d = pcall(im.IsMouseDown, 0)
        if ok and type(d) == "boolean" then return d end
      end
      if im and im.GetIO then
        local ok, io = pcall(im.GetIO)
        if ok and io and type(io.MouseDown) == "table" then
          local d = io.MouseDown[0]
          if type(d) == "boolean" then return d end
        end
      end
      return false
    end

    DL_AddRectFilled(dl, p0, p1, ColU32(THEME.panelBg[1], THEME.panelBg[2], THEME.panelBg[3], 1), 12, 0)
    DL_AddRect(dl, p0, p1, ColU32(THEME.border[1], THEME.border[2], THEME.border[3], 1), 12, 0, 1)

    local data = (type(viewState) == "table" and type(viewState.data) == "table") and viewState.data or (SHOCK_LOG.data or {})
    local events = (type(viewState) == "table" and type(viewState.events) == "table") and viewState.events or (SHOCK_LOG.events or {})
    local zeroOffset = (type(viewState) == "table" and type(viewState.zeroOffset) == "number") and viewState.zeroOffset or (SHOCK_LOG.zeroOffset or 0)
    local n = #data
    if n < 2 then
      DL_AddText(dl, im.ImVec2(p0.x + 10, p0.y + 10), ColU32(0.7, 0.7, 0.75, 1), "No samples yet")
      im.Dummy(im.ImVec2(w, h))
      return
    end

    local series = LOG_CHANNELS

    local enabledCount = 0
    for i = 1, #series do
      if series[i].enabled[0] then
        enabledCount = enabledCount + 1
      end
    end
    if enabledCount == 0 then
      DL_AddText(dl, im.ImVec2(p0.x + 10, p0.y + 10), ColU32(0.7, 0.7, 0.75, 1), "Select channels on the left")
      im.Dummy(im.ImVec2(w, h))
      return
    end

    local maxPoints = (type(viewState) == "table" and viewState.isLive) and 360 or 600
    local i0 = math.max(1, n - maxPoints + 1)

    local xMode = logPlotXAxisModePtr[0]
    local function xValue(row)
      if xMode == 1 then
        local ms = row.speedMS
        if type(ms) ~= "number" then return nil end
        return useMetricPtr[0] and (ms * 3.6) or (ms * 2.23693629)
      end
      if xMode == 2 then
        local rpm = row.engineRpm
        if type(rpm) ~= "number" then return nil end
        return rpm
      end
      if xMode == 3 then
        local d = row.distanceM
        if type(d) ~= "number" then return nil end
        return useMetricPtr[0] and d or (d * (IN_PER_M / 12.0))
      end
      local t = row.t
      if type(t) ~= "number" then return nil end
      return t - zeroOffset
    end

    local xMin, xMax = math.huge, -math.huge
    local vMin, vMax = math.huge, -math.huge
    local perSeriesMin, perSeriesMax = {}, {}
    for i = i0, n do
      local row = data[i]
      local xv = xValue(row)
      if type(xv) == "number" then
        if xv < xMin then xMin = xv end
        if xv > xMax then xMax = xv end
      end
      for s = 1, #series do
        local cfg = series[s]
        if cfg.enabled[0] then
          local val = logRawValue(row, cfg)
          if type(val) == "number" then
            if val < vMin then vMin = val end
            if val > vMax then vMax = val end
            local psMin = perSeriesMin[s] or math.huge
            local psMax = perSeriesMax[s] or -math.huge
            if val < psMin then psMin = val end
            if val > psMax then psMax = val end
            perSeriesMin[s] = psMin
            perSeriesMax[s] = psMax
          end
        end
      end
    end
    if vMin == math.huge or xMin == math.huge then
      DL_AddText(dl, im.ImVec2(p0.x + 10, p0.y + 10), ColU32(0.7, 0.7, 0.75, 1), "No data for selected channels")
      im.Dummy(im.ImVec2(w, h))
      return
    end
    local dataVMin, dataVMax = vMin, vMax
    if xMax <= xMin then xMax = xMin + 1 end

    local minSpan = 0
    for i = 1, #series do
      local cfg = series[i]
      if cfg.enabled[0] and type(cfg.minSpan) == "number" then
        local s = cfg.minSpan
        if cfg.unit == "unitLabel" and useMetricPtr[0] then
          s = s * MM_PER_IN
        end
        if s > minSpan then minSpan = s end
      end
    end
    local span = vMax - vMin
    if span < minSpan then
      local c = (vMax + vMin) * 0.5
      vMin = c - minSpan * 0.5
      vMax = c + minSpan * 0.5
      span = minSpan
    end

    local pad = (vMax - vMin) * 0.12
    if pad <= 0 then pad = 1 end
    vMin = vMin - pad
    vMax = vMax + pad

    local baseXMin, baseXMax = xMin, xMax
    local baseVMin, baseVMax = vMin, vMax
    local baseXSpan = math.max(1e-9, baseXMax - baseXMin)
    local baseVSpan = math.max(1e-9, baseVMax - baseVMin)
    local baseXCenter = (baseXMin + baseXMax) * 0.5
    local baseVCenter = (baseVMin + baseVMax) * 0.5

    local plotHovered = (im.IsMouseHoveringRect and im.IsMouseHoveringRect(p0, p1)) or false
    local mdNow = readMouseDownLeft()
    local mpNow = readMousePos()

    if plotHovered then
      local wheel = readMouseWheelDelta()
      if math.abs(wheel) > 1e-6 then
        local z = logGraphZoomPtr[0] or 1.0
        if wheel > 0 then
          z = z * (1.0 + 0.10 * math.min(4, wheel))
        else
          z = z / (1.0 + 0.10 * math.min(4, -wheel))
        end
        if z < LOG_PLOT_MIN_ZOOM then z = LOG_PLOT_MIN_ZOOM end
        if z > 5.00 then z = 5.00 end
        logGraphZoomPtr[0] = z
        if z <= 1.000001 then
          logGraphPanXPtr[0] = 0.0
          logGraphPanYPtr[0] = 0.0
          logGraphDragState.active = false
        end
      end
    end

    local zoom = logGraphZoomPtr[0] or 1.0
    if zoom < LOG_PLOT_MIN_ZOOM then zoom = LOG_PLOT_MIN_ZOOM end
    local viewXSpan = baseXSpan / zoom
    local viewVSpan = baseVSpan / zoom
    local maxPanX = math.max(0.0, (baseXSpan - viewXSpan) * 0.5)
    local maxPanY = math.max(0.0, (baseVSpan - viewVSpan) * 0.5)

    if zoom > 1.001 and plotHovered and mdNow and mpNow then
      if logGraphDragState.active then
        local dx = mpNow.x - logGraphDragState.x
        local dy = mpNow.y - logGraphDragState.y
        if math.abs(dx) > 1e-6 or math.abs(dy) > 1e-6 then
          local dxVal = -(dx / math.max(1e-6, w)) * viewXSpan
          local dyVal =  (dy / math.max(1e-6, h)) * viewVSpan
          logGraphPanXPtr[0] = (logGraphPanXPtr[0] or 0.0) + dxVal
          logGraphPanYPtr[0] = (logGraphPanYPtr[0] or 0.0) + dyVal
        end
      end
      logGraphDragState.active = true
      logGraphDragState.x = mpNow.x
      logGraphDragState.y = mpNow.y
    else
      logGraphDragState.active = false
    end

    if logGraphPanXPtr[0] > maxPanX then logGraphPanXPtr[0] = maxPanX end
    if logGraphPanXPtr[0] < -maxPanX then logGraphPanXPtr[0] = -maxPanX end
    if logGraphPanYPtr[0] > maxPanY then logGraphPanYPtr[0] = maxPanY end
    if logGraphPanYPtr[0] < -maxPanY then logGraphPanYPtr[0] = -maxPanY end

    local centerX = baseXCenter + (logGraphPanXPtr[0] or 0.0)
    local centerV = baseVCenter + (logGraphPanYPtr[0] or 0.0)
    xMin = centerX - viewXSpan * 0.5
    xMax = centerX + viewXSpan * 0.5
    vMin = centerV - viewVSpan * 0.5
    vMax = centerV + viewVSpan * 0.5

    local clipPushed = DL_PushClipRect(dl, p0, p1, true)

    local function toScreenXY(xv, v, sIdx)
      local x = p0.x + ((xv - xMin) / (xMax - xMin)) * w
      local yVal = v
      if logPlotNormalizePtr[0] and sIdx then
        local psMin = perSeriesMin[sIdx] or vMin
        local psMax = perSeriesMax[sIdx] or vMax
        local spanS = math.max(1e-9, psMax - psMin)
        yVal = 0 + ((v - psMin) / spanS) * 1
        return x, p0.y + h - (yVal * h)
      else
        local y = p0.y + h - ((v - vMin) / (vMax - vMin)) * h
        return x, y
      end
    end

    local function niceStep(raw, integerOnly)
      if type(raw) ~= "number" or raw <= 0 then
        return integerOnly and 1 or 0.1
      end
      local exp = math.floor(math.log(raw, 10))
      local mults = { 1, 2, 2.5, 5, 10 }
      local bestStep = nil
      local bestErr = math.huge
      -- Pick the nearest "nice" step (not only upward rounding) for denser, more consistent ticks.
      for e = exp - 1, exp + 1 do
        local base = 10 ^ e
        for i = 1, #mults do
          local cand = mults[i] * base
          if cand > 0 then
            local err = math.abs(cand - raw)
            if (err < bestErr - 1e-12) or (math.abs(err - bestErr) <= 1e-12 and (bestStep == nil or cand < bestStep)) then
              bestErr = err
              bestStep = cand
            end
          end
        end
      end
      local step = bestStep or raw
      if integerOnly and step < 1 then step = 1 end
      return step
    end

    local function buildTicks(minV, maxV, desiredCount, integerOnly)
      local vals = {}
      if type(minV) ~= "number" or type(maxV) ~= "number" then return vals, 1 end
      local span = maxV - minV
      if span <= 0 then span = 1 end
      local desired = desiredCount or 8
      if desired < 2 then desired = 2 end
      local raw = span / desired
      local step = niceStep(raw, integerOnly)
      local eps = step * 1e-6
      local first = math.ceil((minV - eps) / step) * step
      local v = first
      local guard = 0
      while v <= (maxV + eps) and guard < 512 do
        vals[#vals + 1] = v
        v = v + step
        guard = guard + 1
      end
      if #vals == 0 then vals[#vals + 1] = minV end
      return vals, step
    end

    local function decimalsForStep(step, integerOnly)
      if integerOnly then return 0 end
      if not step or step <= 0 then return 1 end
      if step >= 1 then return 0 end
      if step >= 0.1 then return 1 end
      if step >= 0.01 then return 2 end
      return 3
    end

    local activeSingleCfg = nil
    if enabledCount == 1 then
      for i = 1, #series do
        if series[i].enabled[0] then
          activeSingleCfg = series[i]
          break
        end
      end
    end

    local xDesiredTicks = math.max(6, math.floor(w / 110))
    local xIntegerOnly = (xMode == 0) -- seconds as whole numbers
    local xTicks, xTickStep
    if xMode == 0 then
      xTicks = {}
      local firstSec = math.ceil(xMin - 1e-9)
      local lastSec = math.floor(xMax + 1e-9)
      local guard = 0
      for s = firstSec, lastSec do
        xTicks[#xTicks + 1] = s
        guard = guard + 1
        if guard > 1200 then break end
      end
      xTickStep = 1
      if #xTicks == 0 then
        xTicks[1] = math.floor((xMin + xMax) * 0.5 + 0.5)
      end
    else
      xTicks, xTickStep = buildTicks(xMin, xMax, xDesiredTicks, xIntegerOnly)
    end

    local yTicks, yTickStep = {}, 1
    if not logPlotNormalizePtr[0] then
      local yDesiredTicks = math.max(8, math.floor(h / 40))
      local yIntegerOnly = false
      if activeSingleCfg and (activeSingleCfg.field == "rpm" or activeSingleCfg.field == "gear") then
        yIntegerOnly = true
      end
      yTicks, yTickStep = buildTicks(vMin, vMax, yDesiredTicks, yIntegerOnly)
    end

    local colGridX = ColU32(0.90, 0.92, 1.00, 0.06)
    local colGridY = ColU32(0.90, 0.92, 1.00, 0.05)
    for i = 1, #xTicks do
      local xv = xTicks[i]
      if xv >= xMin and xv <= xMax then
        local x = p0.x + ((xv - xMin) / (xMax - xMin)) * w
        DL_AddLine(dl, im.ImVec2(x, p0.y), im.ImVec2(x, p0.y + h), colGridX, 1)
      end
    end
    for i = 1, #yTicks do
      local yv = yTicks[i]
      if yv >= vMin and yv <= vMax then
        local y = p0.y + h - ((yv - vMin) / (vMax - vMin)) * h
        DL_AddLine(dl, im.ImVec2(p0.x, y), im.ImVec2(p0.x + w, y), colGridY, 1)
      end
    end

    -- Event markers (time mode only)
    if xMode == 0 and events and #events > 0 then
      local colEvt = ColU32(0.95, 0.70, 0.25, 0.75)
      for i = 1, #events do
        local ev = events[i]
        if ev and type(ev.t) == "number" then
          local xv = ev.t - zeroOffset
          if xv >= xMin and xv <= xMax then
            local x = p0.x + ((xv - xMin) / (xMax - xMin)) * w
            DL_AddLine(dl, im.ImVec2(x, p0.y), im.ImVec2(x, p0.y + h), colEvt, 1)
            if ev.label then
              DL_AddText(dl, im.ImVec2(x + 4, p0.y + 6), colEvt, tostring(ev.label))
            end
          end
        end
      end
    end

    local win = logPlotSmoothWindowPtr[0] or 0
    if win < 0 then win = 0 end
    if win > 200 then win = 200 end
    local smoothMode = logPlotSmoothModePtr[0] or 0
    if smoothMode ~= 1 then smoothMode = 0 end

    -- Precompute plotted values per enabled series with O(N) rolling average.
    local seriesValues = {}
    for s = 1, #series do
      local cfg = series[s]
      if cfg.enabled[0] then
        local vals = {}
        local extraWin = 0
        local sptrs = SHOCK_LOG.channelSmoothPtrs
        if sptrs and cfg and cfg.key and sptrs[cfg.key] then
          local v = sptrs[cfg.key][0]
          if type(v) == "number" then extraWin = v end
        end
        if extraWin < 0 then extraWin = 0 end
        if extraWin > 99 then extraWin = 99 end

        local baseWin = (win > 0) and win or 1
        if cfg.key == "gLong" and baseWin < 20 then
          baseWin = 20 -- keep G channel's hidden baseline smoothing behavior
        end
        local effWin = baseWin + extraWin
        if effWin < 1 then effWin = 1 end
        if effWin > 200 then effWin = 200 end
        local smoothOn = (effWin > 1) and (win > 0 or extraWin > 0 or cfg.key == "gLong")
        if smoothOn then
          local rawVals = {}
          if smoothMode == 1 then
            local medBuf = {}
            for i = i0, n do
              local rv = logRawValue(data[i], cfg)
              rawVals[i] = rv
              local fromIdx = i - effWin + 1
              if fromIdx < i0 then fromIdx = i0 end
              local mCount = 0
              for j = fromIdx, i do
                local vv = rawVals[j]
                if type(vv) == "number" then
                  mCount = mCount + 1
                  medBuf[mCount] = vv
                end
              end
              medBuf[mCount + 1] = nil
              if mCount > 0 then
                table.sort(medBuf)
                local mid = math.floor((mCount + 1) * 0.5)
                if (mCount % 2) == 1 then
                  vals[i] = medBuf[mid]
                else
                  vals[i] = (medBuf[mid] + medBuf[mid + 1]) * 0.5
                end
              else
                vals[i] = nil
              end
            end
          else
            local sum, count = 0.0, 0
            for i = i0, n do
              local rv = logRawValue(data[i], cfg)
              rawVals[i] = rv
              if type(rv) == "number" then
                sum = sum + rv
                count = count + 1
              end
              local oldIdx = i - effWin
              if oldIdx >= i0 then
                local old = rawVals[oldIdx]
                if type(old) == "number" then
                  sum = sum - old
                  count = count - 1
                end
              end
              vals[i] = (count > 0) and (sum / count) or nil
            end
          end
        else
          for i = i0, n do
            vals[i] = logRawValue(data[i], cfg)
          end
        end
        seriesValues[s] = vals
      end
    end

    for s = 1, #series do
      local cfg = series[s]
      if cfg.enabled[0] then
        local vals = seriesValues[s]
        local prevX, prevY = nil, nil
        for i = i0, n do
          local row = data[i]
          local val = vals and vals[i] or nil
          if type(val) == "number" then
            local xv = xValue(row)
            if type(xv) == "number" then
              local px, py = toScreenXY(xv, val, s)
              if prevX then
                DL_AddLine(dl, im.ImVec2(prevX, prevY), im.ImVec2(px, py), cfg.color, 2)
              end
              prevX, prevY = px, py
            end
          end
        end
      end
    end

    local function textSizePx(s)
      local t = tostring(s or "")
      if im.CalcTextSize then
        local sz = im.CalcTextSize(t)
        if sz and type(sz.x) == "number" and type(sz.y) == "number" then
          return sz.x, sz.y
        end
      end
      return #t * 7, 14
    end

    local function drawTickLabel(text, tx, ty, textColV)
      local tw, th = textSizePx(text)
      local pad = 2
      local bgA = im.ImVec2(tx - pad, ty - 1)
      local bgB = im.ImVec2(tx + tw + pad, ty + th - 1)
      DL_AddRectFilled(dl, bgA, bgB, ColU32(0.08, 0.09, 0.11, 0.55), 3, 0)
      local cur = im.GetCursorScreenPos and im.GetCursorScreenPos() or nil
      if im.SetCursorScreenPos then
        im.SetCursorScreenPos(im.ImVec2(tx, ty))
      end
      if textColV and im.PushStyleColor2 then
        im.PushStyleColor2(im.Col_Text, textColV)
      end
      im.TextUnformatted(tostring(text))
      if textColV and im.PopStyleColor then
        im.PopStyleColor()
      end
      if cur and im.SetCursorScreenPos then
        im.SetCursorScreenPos(cur)
      end
    end

    -- Y-axis labels (left side)
    if not logPlotNormalizePtr[0] then
      local yLabelCol = im.ImVec4(THEME.textDim[1], THEME.textDim[2], THEME.textDim[3], 1)
      local yMinMaxCol = im.ImVec4(0.86, 0.77, 0.54, 1.0)
      local yIsInteger = activeSingleCfg and (activeSingleCfg.field == "rpm" or activeSingleCfg.field == "gear") or false
      local yTickDecimals = decimalsForStep(yTickStep, yIsInteger)
      local yTickFmt = "%." .. tostring(yTickDecimals) .. "f"
      local yMinMaxFmt = "%.1f"
      local hasDataMaxTick = false
      local hasDataMinTick = false
      local xSide = p0.x + 6
      local eps = math.max(1e-9, math.abs(yTickStep or 1) * 1e-6)
      local dataMaxText = string.format(yMinMaxFmt, dataVMax)
      local dataMinText = string.format(yMinMaxFmt, dataVMin)
      local yEntries = {}
      local drawYValueLabel = function(v, text, col)
        local y = p0.y + h - ((v - vMin) / (vMax - vMin)) * h
        local _, th = textSizePx(text)
        drawTickLabel(text, xSide, y - th * 0.5, col)
      end
      for i = 1, #yTicks do
        local v = yTicks[i]
        if v <= (dataVMax + 1e-9) and v >= (dataVMin - 1e-9) then
          local txt = string.format(yTickFmt, v)
          yEntries[#yEntries + 1] = {
            v = v,
            txt = txt,
            isDataMax = (math.abs(v - dataVMax) <= eps),
            isDataMin = (math.abs(v - dataVMin) <= eps),
            skip = false,
          }
        end
      end

      -- If the top whole-number tick is too close to real max, hide it to avoid clutter.
      if #yEntries > 0 then
        local bot = yEntries[1]
        local top = yEntries[#yEntries]
        local step = math.max(1e-9, math.abs(yTickStep or 1))
        local dBot = math.abs(bot.v - dataVMin)
        local dTop = math.abs(dataVMax - top.v)
        if dataVMin < bot.v and dBot <= (0.25 * step) then
          bot.skip = true
        end
        if dataVMax > top.v and dTop <= (0.25 * step) then
          top.skip = true
        end
      end

      for i = 1, #yEntries do
        local e = yEntries[i]
        if not e.skip then
          if e.isDataMax then hasDataMaxTick = true end
          if e.isDataMin then hasDataMinTick = true end
          local txt = e.txt
          if e.isDataMax then txt = dataMaxText end
          if e.isDataMin then txt = dataMinText end
          drawYValueLabel(e.v, txt, (e.isDataMax or e.isDataMin) and yMinMaxCol or yLabelCol)
        end
      end
      if not hasDataMaxTick then
        local yMax = p0.y + h - ((dataVMax - vMin) / (vMax - vMin)) * h
        -- Draw thin helper line for real data max when it is off-grid.
        DL_AddLine(dl, im.ImVec2(p0.x, yMax), im.ImVec2(p0.x + w, yMax), colGridY, 1)
        drawYValueLabel(dataVMax, dataMaxText, yMinMaxCol)
      end
      if not hasDataMinTick then
        local yMinP = p0.y + h - ((dataVMin - vMin) / (vMax - vMin)) * h
        DL_AddLine(dl, im.ImVec2(p0.x, yMinP), im.ImVec2(p0.x + w, yMinP), colGridY, 1)
        drawYValueLabel(dataVMin, dataMinText, yMinMaxCol)
      end
    end

    -- X-axis labels (centered on vertical grid lines)
    local xLabelCol = im.ImVec4(THEME.textDim[1], THEME.textDim[2], THEME.textDim[3], 1)
    local xDecimals = decimalsForStep(xTickStep, xIntegerOnly)
    local xFmt = "%." .. tostring(xDecimals) .. "f"
    local yBottom = p0.y + h - 20
    for i = 1, #xTicks do
      local v = xTicks[i]
      if v >= xMin and v <= xMax then
        local x = p0.x + ((v - xMin) / (xMax - xMin)) * w
        local txt = string.format(xFmt, v)
        local tw, _ = textSizePx(txt)
        DL_AddLine(dl, im.ImVec2(x, p0.y + h - 10), im.ImVec2(x, p0.y + h), colGridX, 1)
        drawTickLabel(txt, x - tw * 0.5, yBottom, xLabelCol)
      end
    end

    -- Hover readout (nearest sample)
    if im.IsMouseHoveringRect and im.IsMouseHoveringRect(p0, p1) then
      local mp = im.GetMousePos()
      local t = 0
      if (xMax - xMin) > 1e-6 then
        t = (mp.x - p0.x) / w
        if t < 0 then t = 0 end
        if t > 1 then t = 1 end
      end
      local targetX = xMin + t * (xMax - xMin)
      local xPix = p0.x + t * w
      DL_AddLine(dl, im.ImVec2(xPix, p0.y), im.ImVec2(xPix, p0.y + h), ColU32(0.85, 0.85, 0.90, 0.35), 1)
      local bestI, bestDx = nil, math.huge
      for i = i0, n do
        local xv = xValue(data[i])
        if type(xv) == "number" then
          local dx = math.abs(xv - targetX)
          if dx < bestDx then
            bestDx = dx
            bestI = i
          end
        end
      end

      if bestI and im.BeginTooltip then
        im.BeginTooltip()
        local row = data[bestI]
        local xv = xValue(row)
        if type(xv) == "number" then
          if xMode == 1 then
            local xl = useMetricPtr[0] and "Speed (km/h)" or "Speed (mph)"
            im.TextUnformatted(string.format("%s: %.2f", xl, xv))
          elseif xMode == 2 then
            im.TextUnformatted(string.format("RPM: %.0f", xv))
          elseif xMode == 3 then
            local xl = useMetricPtr[0] and "Distance (m)" or "Distance (ft)"
            im.TextUnformatted(string.format("%s: %.2f", xl, xv))
          else
            im.TextUnformatted(string.format("Time: %.2f", xv))
          end
        end
        for s = 1, #series do
          local cfg = series[s]
          if cfg.enabled[0] then
            local vals = seriesValues[s]
            local val = vals and vals[bestI] or nil
            if type(val) == "number" then
              local unit = cfg.unit
              if unit == "unitLabel" then unit = unitLabel end
              if unit == "velUnit" then unit = useMetricPtr[0] and "mm/s" or "in/s" end
              if unit == "speed" then unit = useMetricPtr[0] and "km/h" or "mph" end
              if unit == "boost" then unit = useMetricPtr[0] and "bar" or "psi" end
              local decimals = 2
              if cfg.field == "rpm" or cfg.field == "gear" then decimals = 0 end
              if cfg.field == "speed" then decimals = 1 end
              if cfg.field == "boost" then decimals = useMetricPtr[0] and 2 or 1 end
              if cfg.field == "g" then decimals = 2 end
              if cfg.field == "shockVel" then decimals = useMetricPtr[0] and 1 or 2 end
              if cfg.unit == "unitLabel" then decimals = useMetricPtr[0] and 1 or 2 end
              local signed = (cfg.key == "frontDeltaIn" or cfg.key == "rearDeltaIn" or cfg.key == "frontShockVelMS" or cfg.key == "rearShockVelMS" or cfg.key == "pitchDeg")
              local vfmt = string.format(signed and "%%+.%df" or "%%.%df", decimals)
              if unit and unit ~= "" then
                local valueText = string.format(vfmt, val)
                im.TextUnformatted(string.format("%s: %s", cfg.label, joinValueUnit(valueText, unit)))
              else
                im.TextUnformatted(string.format("%s: " .. vfmt, cfg.label, val))
              end
            end
          end
        end
        im.EndTooltip()
      end
    end

    if clipPushed then DL_PopClipRect(dl) end
    im.Dummy(im.ImVec2(w, h))
  end

  local function drawLogPlotOptions(panelW)
    local innerW = math.max(120, (panelW or 240) - 28)
    local btnW = math.min(150, innerW)
    local secCol = im.ImVec4(0.86, 0.77, 0.54, 1.0)

    im.PushStyleColor2(im.Col_Text, secCol)
    im.TextUnformatted("Logging")
    im.PopStyleColor()
    if im.Checkbox("Start on Transbrake release", logAutoStartTransbrakePtr) then
      if not logAutoStartTransbrakePtr[0] then logTransbrakeArmed = false end
    end
    im.Checkbox("Stop logging on brake", logStopOnBrakePtr)
    im.Checkbox("Stop at distance", M._logStopAtDistancePtr)
    do
      local displayVal = useMetricPtr[0] and M._logStopDistanceMPtr[0] or (M._logStopDistanceMPtr[0] * (IN_PER_M / 12.0))
      local displayPtr = im.FloatPtr(displayVal or 0)
      local fmt = useMetricPtr[0] and "%.1f" or "%.0f"
      if im.InputFloat("Stop distance##log_stop_dist", displayPtr, 0, 0, fmt) then
        local vM = useMetricPtr[0] and displayPtr[0] or (displayPtr[0] / (IN_PER_M / 12.0))
        if type(vM) ~= "number" then vM = M._logStopDistanceDefaultM end
        if vM < 1 then vM = 1 end
        if vM > 5000 then vM = 5000 end
        M._logStopDistanceMPtr[0] = vM
      end
      im.SameLine(0, 6)
      im.TextUnformatted(useMetricPtr[0] and "m" or "ft")
    end

    im.Separator()
    im.PushStyleColor2(im.Col_Text, secCol)
    im.TextUnformatted("Plot")
    im.PopStyleColor()
    im.Checkbox("Normalize plot (per channel)", logPlotNormalizePtr)

    if drawStyledActionButton("X-axis", btnW, 24) then
      logPlotAxisOpenPtr[0] = not logPlotAxisOpenPtr[0]
    end
    if logPlotAxisOpenPtr[0] then
      if im.Checkbox then
        local timePtr = im.BoolPtr(logPlotXAxisModePtr[0] == 0)
        if im.Checkbox("Time##x_axis_time", timePtr) and timePtr[0] then
          logPlotXAxisModePtr[0] = 0
        end
        local speedPtr = im.BoolPtr(logPlotXAxisModePtr[0] == 1)
        if im.Checkbox("Speed##x_axis_speed", speedPtr) and speedPtr[0] then
          logPlotXAxisModePtr[0] = 1
        end
        local rpmPtr = im.BoolPtr(logPlotXAxisModePtr[0] == 2)
        if im.Checkbox("RPM##x_axis_rpm", rpmPtr) and rpmPtr[0] then
          logPlotXAxisModePtr[0] = 2
        end
        local distPtr = im.BoolPtr(logPlotXAxisModePtr[0] == 3)
        if im.Checkbox("Distance##x_axis_dist", distPtr) and distPtr[0] then
          logPlotXAxisModePtr[0] = 3
        end
      else
        if drawStyledActionButton("Time", 96, 22) then logPlotXAxisModePtr[0] = 0 end
        if drawStyledActionButton("Speed", 96, 22) then logPlotXAxisModePtr[0] = 1 end
        if drawStyledActionButton("RPM", 96, 22) then logPlotXAxisModePtr[0] = 2 end
        if drawStyledActionButton("Distance", 96, 22) then logPlotXAxisModePtr[0] = 3 end
      end
    end

    if drawStyledActionButton("Signal rates", btnW, 24) then
      logPlotFourlinkOpenPtr[0] = not logPlotFourlinkOpenPtr[0]
    end
    if logPlotFourlinkOpenPtr[0] then
      SHOCK_LOG.channelHzPtrs = SHOCK_LOG.channelHzPtrs or {}
      local ptrs = SHOCK_LOG.channelHzPtrs
      local baseHz = 60
      if type(SHOCK_LOG.interval) == "number" and SHOCK_LOG.interval > 0 then
        baseHz = math.floor((1 / SHOCK_LOG.interval) + 0.5)
      end
      if baseHz < 1 then baseHz = 1 end
      if baseHz > 60 then baseHz = 60 end
      im.PushStyleColor2(im.Col_Text, im.ImVec4(0.68, 0.71, 0.76, 1.0))
      im.TextUnformatted("Per-signal rate (1-60 Hz)")
      im.PopStyleColor()
      for i = 1, #LOG_CHANNELS do
        local cfg = LOG_CHANNELS[i]
        local key = cfg and cfg.key
        if key and ptrs[key] == nil then
          ptrs[key] = im.IntPtr(baseHz)
        end
        local ptr = key and ptrs[key] or nil
        if key and ptr then
          local lbl = string.format("%s (Hz)##hz_%s", tostring(cfg.label or key), tostring(key))
          if im.PushItemWidth then im.PushItemWidth(36) end
          if im.InputInt(lbl, ptr, 0, 0) then
            if ptr[0] < 1 then ptr[0] = 1 end
            if ptr[0] > 60 then ptr[0] = 60 end
          end
          if im.PopItemWidth then im.PopItemWidth() end
        end
      end
    end

    if drawStyledActionButton("Smoothing", btnW, 24) then
      logPlotSmoothOpenPtr[0] = not logPlotSmoothOpenPtr[0]
    end
    if logPlotSmoothOpenPtr[0] then
      im.PushStyleColor2(im.Col_Text, secCol)
      im.TextUnformatted("Global smoothing")
      im.PopStyleColor()
      if im.PushItemWidth then im.PushItemWidth(36) end
      im.InputInt("##global_smooth", logPlotSmoothWindowPtr, 0, 0)
      if im.PopItemWidth then im.PopItemWidth() end
      im.SameLine(0, 4)
      if drawStyledRepeatButton("-##global_smooth_dec", 18, 18) then
        logPlotSmoothWindowPtr[0] = (logPlotSmoothWindowPtr[0] or 0) - 1
      end
      im.SameLine(0, 2)
      if drawStyledRepeatButton("+##global_smooth_inc", 18, 18) then
        logPlotSmoothWindowPtr[0] = (logPlotSmoothWindowPtr[0] or 0) + 1
      end
      im.SameLine(0, 6)
      im.TextUnformatted("Global")
      if logPlotSmoothWindowPtr[0] < 0 then logPlotSmoothWindowPtr[0] = 0 end
      if logPlotSmoothWindowPtr[0] > 200 then logPlotSmoothWindowPtr[0] = 200 end

      im.PushStyleColor2(im.Col_Text, im.ImVec4(0.68, 0.71, 0.76, 1.0))
      im.TextUnformatted("Method")
      im.PopStyleColor()
      if drawStyledToggleButton("Average", (logPlotSmoothModePtr[0] or 0) == 0, 86, 22) then
        logPlotSmoothModePtr[0] = 0
      end
      im.SameLine(0, 6)
      if drawStyledToggleButton("Median", (logPlotSmoothModePtr[0] or 0) == 1, 86, 22) then
        logPlotSmoothModePtr[0] = 1
      end

      im.Separator()
      im.PushStyleColor2(im.Col_Text, secCol)
      im.TextUnformatted("Individual smoothing")
      im.PopStyleColor()
      SHOCK_LOG.channelSmoothPtrs = SHOCK_LOG.channelSmoothPtrs or {}
      local sptrs = SHOCK_LOG.channelSmoothPtrs
      im.PushStyleColor2(im.Col_Text, im.ImVec4(0.68, 0.71, 0.76, 1.0))
      im.TextUnformatted("Extra smooth per signal (0-99)")
      im.PopStyleColor()
      for i = 1, #LOG_CHANNELS do
        local cfg = LOG_CHANNELS[i]
        local key = cfg and cfg.key
        if key and sptrs[key] == nil then
          sptrs[key] = im.IntPtr(0) -- default: no extra smoothing
        end
        local ptr = key and sptrs[key] or nil
        if key and ptr then
          if im.PushItemWidth then im.PushItemWidth(36) end
          if im.InputInt("##sm_" .. tostring(key), ptr, 0, 0) then
            if ptr[0] < 0 then ptr[0] = 0 end
            if ptr[0] > 99 then ptr[0] = 99 end
          end
          if im.PopItemWidth then im.PopItemWidth() end
          im.SameLine(0, 4)
          if drawStyledRepeatButton("-##smdec_" .. tostring(key), 18, 18) then
            ptr[0] = ptr[0] - 1
          end
          im.SameLine(0, 2)
          if drawStyledRepeatButton("+##sminc_" .. tostring(key), 18, 18) then
            ptr[0] = ptr[0] + 1
          end
          im.SameLine(0, 6)
          im.TextUnformatted(tostring(cfg.label or key))
          if ptr[0] < 0 then ptr[0] = 0 end
          if ptr[0] > 99 then ptr[0] = 99 end
        end
      end
    end

    im.Separator()
    im.PushStyleColor2(im.Col_Text, secCol)
    im.TextUnformatted("Export")
    im.PopStyleColor()
    if drawStyledActionButton("Save to JSON", btnW, 24) then
      saveShockLogFile()
    end
    if SHOCK_LOG.lastSavePath then
      im.PushStyleColor2(im.Col_Text, im.ImVec4(0.68, 0.71, 0.76, 1.0))
      im.TextWrapped("Last save: " .. tostring(SHOCK_LOG.lastSavePath))
      im.PopStyleColor()
    end
  end

  local function drawStatusDot(color)
    local dl = im.GetWindowDrawList()
    local p = im.GetCursorScreenPos()
    local r = 4
    DL_AddCircleFilled(dl, im.ImVec2(p.x + r, p.y + r + 2), r, color, 12)
    im.Dummy(im.ImVec2(r * 2 + 4, r * 2))
  end

  local function formatShockSplitTime(v)
    if type(v) ~= "number" then return "--" end
    return string.format("%.3f", v)
  end

  local function formatShockTrapSpeed(v)
    if type(v) ~= "number" then return nil end
    if useMetricPtr[0] then
      return string.format("%.1f", v * 1.609344)
    end
    return string.format("%.0f", v)
  end

  local function formatShockSplitAt(info, withSpeed)
    if type(info) ~= "table" then return "--" end
    local timeText = formatShockSplitTime(info.time)
    if not withSpeed then return timeText end
    local speedText = formatShockTrapSpeed(info.speedMph)
    if not speedText then return timeText end
    return string.format("%s @ %s", timeText, speedText)
  end

  local function drawShockRunSelector(panelW)
    local runs = SHOCK_LOG.recentRuns or {}
    local currentIsLive = SHOCK_LOG.enabled and type(SHOCK_LOG.data) == "table" and #SHOCK_LOG.data > 0
    local currentAvailable = currentIsLive or (runs[1] ~= nil)
    local prev1Available = runs[currentIsLive and 1 or 2] ~= nil
    local prev2Available = runs[currentIsLive and 2 or 3] ~= nil
    local selected = M._getSelectedShockRunSnapshot()
    local summary = selected and selected.splitSummary or nil

    local btnH = 22
    local btnWCurrent = 74
    local btnWSmall = 42
    local btnGap = 6
    local rowW = btnWCurrent + btnGap + btnWSmall + btnGap + btnWSmall
    if im.GetCursorPosX and im.SetCursorPosX then
      local x = im.GetCursorPosX()
      local av = im.GetContentRegionAvail()
      local w = (av and type(av.x) == "number") and av.x or panelW or rowW
      local dx = math.max(0, (w - rowW) * 0.5)
      im.SetCursorPosX(x + dx)
    end

    if currentAvailable then
      if drawStyledToggleButton("Current", (SHOCK_LOG.viewSlot or 0) == 0, btnWCurrent, btnH) then
        SHOCK_LOG.viewSlot = 0
      end
    else
      drawStyledActionButton("Current", btnWCurrent, btnH)
    end
    im.SameLine(0, btnGap)
    if prev1Available then
      if drawStyledToggleButton("1", (SHOCK_LOG.viewSlot or 0) == 1, btnWSmall, btnH) then
        SHOCK_LOG.viewSlot = 1
      end
    else
      drawStyledActionButton("1", btnWSmall, btnH)
    end
    im.SameLine(0, btnGap)
    if prev2Available then
      if drawStyledToggleButton("2", (SHOCK_LOG.viewSlot or 0) == 2, btnWSmall, btnH) then
        SHOCK_LOG.viewSlot = 2
      end
    else
      drawStyledActionButton("2", btnWSmall, btnH)
    end

    im.Dummy(im.ImVec2(0, 4))
    if summary then
      im.TextUnformatted(string.format("60ft %s   330ft %s", formatShockSplitTime(summary["60ft"] and summary["60ft"].time), formatShockSplitTime(summary["330ft"] and summary["330ft"].time)))
      im.TextUnformatted(string.format("1/8 %s   1000ft %s", formatShockSplitAt(summary["1/8 mile"], true), formatShockSplitTime(summary["1000ft"] and summary["1000ft"].time)))
      im.TextUnformatted(string.format("1/4 %s", formatShockSplitAt(summary["1/4 mile"], true)))
    else
      im.TextUnformatted("No completed run yet")
      im.TextUnformatted(" ")
      im.TextUnformatted(" ")
    end
  end

  if not logMasterEnabledPtr[0] then
    local avail = im.GetContentRegionAvail()
    local btnW, btnH = 170, 32

    if im.GetCursorPosY and im.SetCursorPosY and avail and type(avail.y) == "number" then
      local y = im.GetCursorPosY()
      local dy = math.max(0, (avail.y - btnH) * 0.5)
      im.SetCursorPosY(y + dy)
    end

    if im.GetCursorPosX and im.SetCursorPosX then
      local x = im.GetCursorPosX()
      local av = im.GetContentRegionAvail()
      local w = (av and type(av.x) == "number") and av.x or ((avail and avail.x) or btnW)
      local dx = math.max(0, (w - btnW) * 0.5)
      im.SetCursorPosX(x + dx)
    end

    if drawStyledToggleButton("Logging: OFF", false, btnW, btnH) then
      logMasterEnabledPtr[0] = true
    end
    return
  end

  im.PushStyleColor2(im.Col_Text, im.ImVec4(0.86, 0.77, 0.54, 1.0))
  im.SetWindowFontScale(1.12)
  im.TextUnformatted("Shock Logging")
  im.SetWindowFontScale(1.0)
  im.PopStyleColor()
  im.SameLine()
  drawStatusDot(logMasterEnabledPtr[0] and ColU32(0.20, 0.85, 0.30, 1) or ColU32(0.90, 0.25, 0.25, 1))
  im.SameLine()
  if drawStyledToggleButton(logMasterEnabledPtr[0] and "Logging: ON" or "Logging: OFF", logMasterEnabledPtr[0], 128, 26) then
    logMasterEnabledPtr[0] = not logMasterEnabledPtr[0]
    if not logMasterEnabledPtr[0] and SHOCK_LOG.enabled then
      stopShockLogging()
    end
  end
  im.Separator()

  local fullAvail = im.GetContentRegionAvail()
  local topPanelH = 64
  beginLogPanel("logTopBar", im.ImVec2(fullAvail.x, topPanelH), nil, true)
  local btnW, btnH = 100, 30
  local btnGap = 8
  local rowTotalW = btnW * 4 + btnGap * 3
  local rowY = im.GetCursorPosY and im.GetCursorPosY() or nil
  if im.GetCursorPosX and im.SetCursorPosX then
    local x = im.GetCursorPosX()
    local av = im.GetContentRegionAvail()
    local w = (av and type(av.x) == "number") and av.x or rowTotalW
    local dx = math.max(0, (w - rowTotalW) * 0.5)
    im.SetCursorPosX(x + dx)
  end
  if drawStyledActionButton("Start", btnW, btnH) then startShockLogging() end
  im.SameLine(0, btnGap)
  if drawStyledActionButton(SHOCK_LOG.paused and "Resume" or "Pause", btnW, btnH) then
    SHOCK_LOG.paused = not SHOCK_LOG.paused
  end
  im.SameLine(0, btnGap)
  if drawStyledActionButton("Stop", btnW, btnH) then stopShockLogging() end
  im.SameLine(0, btnGap)
  if drawStyledActionButton("Reset", btnW, btnH) then resetShockLogging() end

  local autoPrefix = "Auto start on Transbrake "
  local autoState = logAutoStartTransbrakePtr[0] and "Active" or "Inactive"
  local tbState = logTransbrakeArmed and "Armed" or "Waiting"
  local autoMid = " : "
  if rowY and im.SetCursorPosY then
    im.SetCursorPosY(rowY + btnH + 3)
  else
    im.NewLine()
  end
  local function textWidth(s)
    if im.CalcTextSize then
      local sz = im.CalcTextSize(s or "")
      if sz and type(sz.x) == "number" then return sz.x end
    end
    return #(s or "") * 7
  end
  local totalW = textWidth(autoPrefix) + textWidth(autoState) + textWidth(autoMid) + textWidth(tbState)
  if im.GetCursorPosX and im.SetCursorPosX then
    local x = im.GetCursorPosX()
    local av = im.GetContentRegionAvail()
    local w = (av and type(av.x) == "number") and av.x or 0
    local dx = math.max(0, (w - totalW) * 0.5)
    im.SetCursorPosX(x + dx)
  end
  im.PushStyleColor2(im.Col_Text, im.ImVec4(0.86, 0.77, 0.54, 1.0))
  im.TextUnformatted(autoPrefix)
  im.PopStyleColor()
  im.SameLine(0, 0)
  if logAutoStartTransbrakePtr[0] then
    im.PushStyleColor2(im.Col_Text, im.ImVec4(0.20, 0.85, 0.30, 1.0))
  else
    im.PushStyleColor2(im.Col_Text, im.ImVec4(0.90, 0.25, 0.25, 1.0))
  end
  im.TextUnformatted(autoState)
  im.PopStyleColor()
  im.SameLine(0, 0)
  im.PushStyleColor2(im.Col_Text, im.ImVec4(0.86, 0.77, 0.54, 1.0))
  im.TextUnformatted(autoMid)
  im.PopStyleColor()
  im.SameLine(0, 0)
  im.PushStyleColor2(im.Col_Text, im.ImVec4(0.86, 0.77, 0.54, 1.0))
  im.TextUnformatted(tbState)
  im.PopStyleColor()
  endLogPanel()

  local avail = im.GetContentRegionAvail()
  local panelH = avail.y
  local leftW = 240
  local rightW = math.max(320, avail.x - leftW - 10)

  beginLogPanel("logLeftPanel", im.ImVec2(leftW, panelH), nil, true)
  local tabW = math.floor((leftW - 24) * 0.5)
  if tabW < 90 then tabW = 90 end
  if drawStyledToggleButton("Signals", not logControlsOptionsOpenPtr[0], tabW, 24) then
    logControlsOptionsOpenPtr[0] = false
  end
  im.SameLine()
  if drawStyledToggleButton("Options", logControlsOptionsOpenPtr[0], tabW, 24) then
    logControlsOptionsOpenPtr[0] = true
  end
  im.Separator()

  if logControlsOptionsOpenPtr[0] then
    drawLogPlotOptions(leftW)
  else
    local toggleGroups = {
      {
        title = "General",
        items = {
          { "Vehicle speed",     M._logFourShowSpeedPtr, 0.75, 0.82, 0.98, 0.95 },
          { "Pitch angle",       M._logFourShowPitchPtr, 0.98, 0.82, 0.46, 0.95 },
          { "Front wheel speed", logFourShowFWSpeedPtr, 0.45, 0.85, 1.00, 0.95 },
          { "Rear wheel speed",  logFourShowRWSpeedPtr, 1.00, 0.55, 0.65, 0.95 },
          { "Driveshaft RPM",    logFourShowDSSpeedPtr, 0.95, 0.70, 0.30, 0.95 },
          { "Boost",             logFourShowBoostPtr,   0.85, 0.65, 1.00, 0.95 },
          { "RPM",               logFourShowRpmPtr,     0.95, 0.35, 0.35, 0.95 },
          { "Gear",              logFourShowGearPtr,    0.80, 0.80, 0.90, 0.95 },
          { "Converter slip",    logFourShowConvSlipPtr,0.90, 0.55, 0.25, 0.95 },
          { "Acceleration G",    logFourShowGLongPtr,   0.30, 0.90, 0.45, 0.95 },
        },
      },
      {
        title = "4-Link",
        items = {
          { "IC height",   logFourShowICPtr,     0.75, 0.85, 1.00, 0.95 },
          { "Anti-squat",  logFourShowASCogPtr,  0.90, 0.70, 0.15, 0.95 },
          { "Bar angles",  logFourShowBarsPtr,   0.85, 0.55, 1.00, 0.95 },
          { "Axle steer",  logFourShowAxlePtr,   0.45, 0.95, 0.95, 0.95 },
        },
      },
      {
        title = "Shocks",
        items = {
          { "Front travel", logShockShowFrontDeltaPtr, 0.35, 0.85, 1.00, 0.95 },
          { "Rear travel",  logShockShowRearDeltaPtr,  1.00, 0.55, 0.30, 0.95 },
          { "Front shock velocity", logShockShowFrontVelPtr, 0.30, 0.95, 0.85, 0.95 },
          { "Rear shock velocity",  logShockShowRearVelPtr,  1.00, 0.72, 0.28, 0.95 },
        },
      },
    }

    local maxLabelW = 0
    for g = 1, #toggleGroups do
      local items = toggleGroups[g].items
      for i = 1, #items do
        local label = tostring(items[i][1] or "")
        local w = nil
        if im.CalcTextSize then
          local sz = im.CalcTextSize(label)
          if sz and type(sz.x) == "number" then w = sz.x end
        end
        if not w then w = #label * 7 end
        if w > maxLabelW then maxLabelW = w end
      end
    end

    local rowStartX = im.GetCursorPosX and im.GetCursorPosX() or 0
    local checkboxW = 18
    local labelGap = 6
    local swatchGap = 14
    local swatchColX = rowStartX + checkboxW + labelGap + maxLabelW + swatchGap

    local function toggleWithSwatch(label, ptr, r, g, b, a)
      im.Checkbox(label, ptr)
      im.SameLine(0, 0)
      if im.SetCursorPosX then
        im.SetCursorPosX(swatchColX)
      end
      local col = im.ImVec4(r, g, b, a or 1)
      if im.ColorButton then
        im.ColorButton("##"..label, col, 0, im.ImVec2(16, 16))
      else
        im.TextColored(col, "*")
      end
    end

    local function drawGroupTitle(text)
      im.PushStyleColor2(im.Col_Text, im.ImVec4(0.86, 0.77, 0.54, 1.0))
      im.SetWindowFontScale(1.04)
      im.TextUnformatted(text)
      im.SetWindowFontScale(1.0)
      im.PopStyleColor()
    end

    for g = 1, #toggleGroups do
      if g > 1 then
        im.Dummy(im.ImVec2(0, 4))
      end
      drawGroupTitle(toggleGroups[g].title)
      local items = toggleGroups[g].items
      for i = 1, #items do
        local t = items[i]
        toggleWithSwatch(t[1], t[2], t[3], t[4], t[5], t[6])
      end
    end

  end

  endLogPanel()

  im.SameLine()
  beginLogPanel("logRightPanel", im.ImVec2(rightW, panelH), nil, true)
  local rightAvail = im.GetContentRegionAvail()
  local compareH = 82
  beginLogPanel("logComparePanel", im.ImVec2(rightAvail.x, compareH), nil, true)
  drawShockRunSelector(rightAvail.x)
  endLogPanel()
  im.Dummy(im.ImVec2(0, 8))
  drawShockLogGraph(M._getSelectedShockRunSnapshot())
  endLogPanel()
end

local function drawNodeData()
  if not lastPacket then
    im.TextUnformatted("No packet.")
    return
  end

  local nodesW = (type(lastPacket.nodesWorld) == "table") and lastPacket.nodesWorld or {}
  local nodesL = (type(lastPacket.nodes) == "table") and lastPacket.nodes or {}

  local side = (lastCalc and lastCalc.side) or ((lastPacket.fourlinkSel and lastPacket.fourlinkSel.side) or "L")
  local method = (lastPacket.fourlinkSel and lastPacket.fourlinkSel.method) or "names"

  local function isActive(key)
    local p = nodesW[key]
    if (type(p) == "table") and (p.x ~= nil or p.y ~= nil) then return true end
    local q = nodesL[key]
    return (type(q) == "table") and (q.x ~= nil or q.y ~= nil)
  end

  local function pickSideFromData(defaultSide)
    local hasLeft = isActive("ax4l") and isActive("rx1l") and isActive("axshl")
    local hasRight = isActive("ax4r") and isActive("rx1r") and isActive("axshr")
    if hasLeft and not hasRight then return "L" end
    if hasRight and not hasLeft then return "R" end
    return defaultSide
  end
  side = pickSideFromData(side)
  local isLeft = tostring(side) == "L"

  local function statusText(key)
    return isActive(key) and "FOUND (Node)" or "MISSING"
  end

  local function statusColor(key)
    if isActive(key) then
      return im.ImVec4(0.20, 0.85, 0.30, 1.00)
    end
    return im.ImVec4(0.90, 0.25, 0.25, 1.00)
  end

  local function prettyLabel(key)
    local k = tostring(key)
    local fixed = {
      rx2l = "Upper Chassis Mount (Left)",  rx2r = "Upper Chassis Mount (Right)",
      ax4l = "Upper Axle Mount (Left)",     ax4r = "Upper Axle Mount (Right)",
      rx1l = "Lower Chassis Mount (Left)",  rx1r = "Lower Chassis Mount (Right)",
      axshl = "Lower Axle Mount (Left)",    axshr = "Lower Axle Mount (Right)",
      f6l = "Upper Chassis Mount (Left)", f6r = "Upper Chassis Mount (Right)",

      fw1ll = "Front Wheel Node (Left Inner)", fw1l = "Front Wheel Node (Left)",
      fw1rr = "Front Wheel Node (Right Inner)", fw1r = "Front Wheel Node (Right)",
      rw1ll = "Rear Wheel Node (Left Inner)",  rw1l = "Rear Wheel Node (Left)",
      rw1rr = "Rear Wheel Node (Right Inner)", rw1r = "Rear Wheel Node (Right)",
      axsl = "Lower Rear Coilover Mount (Left)", axsr = "Lower Rear Coilover Mount (Right)",
      rs1l = "Upper Rear Coilover Mount (Left)", rs1r = "Upper Rear Coilover Mount (Right)",

      -- Front suspension mounts (user-provided)
      fs4l = "Upper Front Mount (Left)", fs4r = "Upper Front Mount (Right)",
      fs1l = "Upper Front Mount (Left)", fs1r = "Upper Front Mount (Right)",
      flfh4l = "Lower Front Mount (Left)", flfh4r = "Lower Front Mount (Right)",
      fh4l = "Lower Front Mount (Left)", fh4r = "Lower Front Mount (Right)",
    }
    if fixed[k] then return fixed[k] end
    if k:sub(1,2) == "fw" then return "Front Wheel Node (" .. k .. ")" end
    if k:sub(1,2) == "rw" then return "Rear Wheel Node (" .. k .. ")" end
    if k:sub(1,2) == "rx" then return "Chassis Mount (" .. k .. ")" end
    if k:sub(1,2) == "ax" then return "Axle Mount (" .. k .. ")" end
    return "Node (" .. k .. ")"
  end

  local function fmtNodeKey(key) return tostring(key) end

  local copyBtnW = 80
  if im.CalcTextSize then
    local sz = im.CalcTextSize("Copy all")
    if sz and sz.x then copyBtnW = sz.x + 20 end
  end
  im.Columns(2, "nodesTopRow", false)
  im.TextUnformatted(string.format("Active side: %s (%s)", tostring(side), tostring(method)))
  im.NextColumn()
  if im.GetContentRegionAvail and im.GetCursorPosX and im.SetCursorPosX then
    local avail = im.GetContentRegionAvail()
    if avail and avail.x and avail.x > copyBtnW then
      im.SetCursorPosX(im.GetCursorPosX() + avail.x - copyBtnW)
    end
  end
  local copyNow = im.Button("Copy all")
  im.Columns(1)
  if type(lastPacket.foundNodes) == "number" then
    local missN = (type(lastPacket.missing) == "table") and #lastPacket.missing or 0
    im.TextUnformatted(string.format("Found: %d   Missing: %d", lastPacket.foundNodes, missN))
  end

  -- Selection helpers
  local function activeKeys()
    local sel = (lastPacket and type(lastPacket.fourlinkSel) == "table") and lastPacket.fourlinkSel or nil
    if sel and sel.rx2 and sel.ax4 and sel.rx1 and sel.axsh then
      return sel.rx2, sel.ax4, sel.rx1, sel.axsh
    end

    local rx2 = isLeft and "rx2l" or "rx2r"
    if not (nodesW[rx2] or nodesL[rx2]) then
      local list = isLeft and { "f6ll", "f6l", "f6L" } or { "f6rr", "f6r", "f6R" }
      for i = 1, #list do
        local k = list[i]
        if (nodesW[k] or nodesL[k]) then
          rx2 = k
          break
        end
      end
    end

    return rx2,
      isLeft and "ax4l" or "ax4r",
      isLeft and "rx1l" or "rx1r",
      isLeft and "axshl" or "axshr"
  end

  im.Separator()

  local sectionCount = 0
  local copyRows = {}
  local function appendCopySection(title, items)
    copyRows[#copyRows + 1] = "[" .. tostring(title) .. "]"
    for i = 1, #items do
      local it = items[i]
      local lbl = tostring(it.label or "")
      local key = it.key
      local used = tostring(it.nodeText or fmtNodeKey(key))
      local st = tostring(it.statusText or statusText(key))
      copyRows[#copyRows + 1] = string.format("%s | %s | %s", lbl, used, st)
    end
    copyRows[#copyRows + 1] = ""
  end
  local function drawSection(title, items)
    appendCopySection(title, items)
    if sectionCount > 0 then
      im.Dummy(im.ImVec2(0, 10))
    end
    sectionCount = sectionCount + 1
    local open = true
    local needsTreePop = false

    if im.CollapsingHeader ~= nil then
      open = im.CollapsingHeader(title, 0)
    elseif im.TreeNodeEx ~= nil then
      open = im.TreeNodeEx(title, 0)
      needsTreePop = open
    elseif im.TreeNode ~= nil then
      open = im.TreeNode(title)
      needsTreePop = open
    else
      im.TextColored(im.ImVec4(0.85, 0.85, 0.85, 1.0), string.upper(title))
      open = true
    end

    if not open then return end
    im.Columns(3, title .. "_cols", false)
    im.TextUnformatted("Point"); im.NextColumn()
    im.TextUnformatted("Used"); im.NextColumn()
    im.TextUnformatted("Status"); im.NextColumn()
    im.Separator()

    for i = 1, #items do
      local it = items[i]
      local lbl = it.label
      local key = it.key
      local nodeText = it.nodeText
      local rowStatusText = it.statusText
      local rowStatusColor = it.statusColor
      local inactive = (type(lbl) == "string") and (lbl:find("(Inactive)", 1, true) ~= nil or lbl:find("INACTIVE", 1, true) ~= nil)

      if inactive then
        im.TextColored(im.ImVec4(0.30, 0.30, 0.30, 1.0), tostring(lbl or ""))
      else
        im.TextUnformatted(tostring(lbl or ""))
      end
      im.NextColumn()

      local nodeCell = nodeText or fmtNodeKey(key)
      if inactive then
        im.TextColored(im.ImVec4(0.30, 0.30, 0.30, 1.0), nodeCell)
      else
        im.TextUnformatted(nodeCell)
      end
      im.NextColumn()

      local stText = rowStatusText or statusText(key)
      local stColor = rowStatusColor or statusColor(key)
      im.TextColored(stColor, stText)
      im.NextColumn()
    end

    im.Columns(1)

    if needsTreePop and im.TreePop ~= nil then
      im.TreePop()
    end
  end

  local rx2, ax4, rx1, axsh = activeKeys()
  local barBeams = (type(lastPacket.fourlinkBarBeams) == "table") and lastPacket.fourlinkBarBeams or nil
  local barPts = (type(lastPacket.fourlinkBarPts) == "table") and lastPacket.fourlinkBarPts or nil

  local function fourLinkRow(label, barKey, fallbackKeyA, fallbackKeyB)
    local bb = barBeams and barBeams[barKey] or nil
    if type(bb) == "table" and type(bb.n1) == "string" and type(bb.n2) == "string" then
      return {
        label = label,
        nodeText = string.format("%s <-> %s", bb.n1, bb.n2),
        statusText = "FOUND (Beam)",
        statusColor = im.ImVec4(0.20, 0.85, 0.30, 1.00),
      }
    end
    local b = barPts and barPts[barKey] or nil
    if type(b) == "table" and type(b.n1) == "string" and type(b.n2) == "string" then
      return {
        label = label,
        nodeText = string.format("%s <-> %s", b.n1, b.n2),
        statusText = "FOUND (Beam)",
        statusColor = im.ImVec4(0.20, 0.85, 0.30, 1.00),
      }
    end
    local ok = isActive(fallbackKeyA) and isActive(fallbackKeyB)
    return {
      label = label,
      nodeText = string.format("%s <-> %s", tostring(fallbackKeyA), tostring(fallbackKeyB)),
      statusText = ok and "FOUND (Node)" or "MISSING",
      statusColor = ok and im.ImVec4(0.20, 0.85, 0.30, 1.00) or im.ImVec4(0.90, 0.25, 0.25, 1.00),
    }
  end

  local function hasBar(key)
    local bb = barBeams and barBeams[key] or nil
    if type(bb) == "table" and type(bb.n1) == "string" and type(bb.n2) == "string" then
      return true
    end
    local b = barPts and barPts[key] or nil
    return type(b) == "table" and type(b.n1) == "string" and type(b.n2) == "string"
  end

  local function pickBarKey(leftKey, rightKey)
    if hasBar(leftKey) and not hasBar(rightKey) then return leftKey end
    if hasBar(rightKey) and not hasBar(leftKey) then return rightKey end
    return isLeft and leftKey or rightKey
  end

  drawSection("4-Link", {
    fourLinkRow("Upper Bar", pickBarKey("upperL", "upperR"), rx2, ax4),
    fourLinkRow("Lower Bar", pickBarKey("lowerL", "lowerR"), rx1, axsh),
  })

  local function wheelMergedRow(label, a, b)
    local ok = isActive(a) or isActive(b)
    return {
      label = label,
      nodeText = string.format("%s/%s", tostring(a), tostring(b)),
      statusText = ok and "FOUND (Node)" or "MISSING",
      statusColor = ok and im.ImVec4(0.20, 0.85, 0.30, 1.00) or im.ImVec4(0.90, 0.25, 0.25, 1.00),
    }
  end
  drawSection("Wheels", {
    wheelMergedRow("Front Left", "fw1l", "fw1ll"),
    wheelMergedRow("Front Right", "fw1r", "fw1rr"),
    wheelMergedRow("Rear Left", "rw1l", "rw1ll"),
    wheelMergedRow("Rear Right", "rw1r", "rw1rr"),
  })

  local beamCorners = (type(lastBeamDetect) == "table" and type(lastBeamDetect.corners) == "table") and lastBeamDetect.corners or nil
  local suspBeamPair = (type(lastPacket.suspBeamPair) == "table") and lastPacket.suspBeamPair or nil
  local function coiloverRow(sideKey, label, upperKey, lowerKeys)
    local p = suspBeamPair and suspBeamPair[sideKey] or nil
    if type(p) == "table" and type(p.n1) == "string" and type(p.n2) == "string" then
      return {
        label = label,
        nodeText = string.format("%s <-> %s", tostring(p.n1), tostring(p.n2)),
        statusText = "FOUND (Beam)",
        statusColor = im.ImVec4(0.20, 0.85, 0.30, 1.00),
      }
    end
    local c = beamCorners and beamCorners[sideKey] or nil
    if type(c) == "table" and c.found and c.n1 and c.n2 then
      return {
        label = label,
        nodeText = string.format("%s <-> %s", tostring(c.n1), tostring(c.n2)),
        statusText = "FOUND (Beam)",
        statusColor = im.ImVec4(0.20, 0.85, 0.30, 1.00),
      }
    end

    local lowerKey = firstActiveKey(nodesW, nodesL, lowerKeys)
    local ok = isActive(upperKey) and isActive(lowerKey)
    return {
      label = label,
      nodeText = string.format("%s <-> %s", upperKey, lowerKey),
      statusText = ok and "FOUND (Node)" or "MISSING",
      statusColor = ok and im.ImVec4(0.20, 0.85, 0.30, 1.00) or im.ImVec4(0.90, 0.25, 0.25, 1.00),
    }
  end

  drawSection("REAR COILOVERS", {
    coiloverRow("rearL", "Rear Coilover (Left)", "rs1l", { "axsl" }),
    coiloverRow("rearR", "Rear Coilover (Right)", "rs1r", { "axsr" }),
  })

  drawSection("FRONT COILOVERS", {
    coiloverRow("frontL", "Front Coilover (Left)", "fs4l", FRONT_LOWER_KEYS_L),
    coiloverRow("frontR", "Front Coilover (Right)", "fs4r", FRONT_LOWER_KEYS_R),
  })

  local ds = (type(lastPacket.driveshaftNodes) == "table") and lastPacket.driveshaftNodes or nil
  local pn = (type(lastPacket.pinionNodes) == "table") and lastPacket.pinionNodes or nil
  local dsFrom = (ds and type(ds.from) == "string" and ds.from) or "tra1"
  local dsTo = (ds and type(ds.to) == "string" and ds.to) or "ax3"
  local pnFrom = (pn and type(pn.from) == "string" and pn.from) or "n/a"
  local pnTo = (pn and type(pn.to) == "string" and pn.to) or "n/a"
  local dsOk = isActive(dsFrom) and isActive(dsTo)
  local pnOk = (pnFrom ~= "n/a") and isActive(pnFrom) and isActive(pnTo)
  drawSection("DRIVELINE", {
    {
      label = "Driveshaft Ref",
      nodeText = string.format("%s -> %s", dsFrom, dsTo),
      statusText = dsOk and "FOUND (Node)" or "MISSING",
      statusColor = dsOk and im.ImVec4(0.20, 0.85, 0.30, 1.00) or im.ImVec4(0.90, 0.25, 0.25, 1.00),
    },
    {
      label = "Pinion Ref",
      nodeText = string.format("%s -> %s", pnFrom, pnTo),
      statusText = pnOk and "FOUND (Node)" or "MISSING",
      statusColor = pnOk and im.ImVec4(0.20, 0.85, 0.30, 1.00) or im.ImVec4(0.90, 0.25, 0.25, 1.00),
    },
  })

  local rhFrontNode = (type(lastPacket.rideHeightFrontNode) == "string" and lastPacket.rideHeightFrontNode) or nil
  local rhRearNode = (type(lastPacket.rideHeightRearNode) == "string" and lastPacket.rideHeightRearNode) or nil
  local rhFrontOk = (type(lastPacket.rideHeightFrontM) == "number") and (rhFrontNode ~= nil)
  local rhRearOk = (type(lastPacket.rideHeightRearM) == "number") and (rhRearNode ~= nil)
  drawSection("RIDE HEIGHT", {
    {
      label = "Front",
      nodeText = rhFrontNode or "n/a",
      statusText = rhFrontOk and "FOUND (Node)" or "MISSING",
      statusColor = rhFrontOk and im.ImVec4(0.20, 0.85, 0.30, 1.00) or im.ImVec4(0.90, 0.25, 0.25, 1.00),
    },
    {
      label = "Rear",
      nodeText = rhRearNode or "n/a",
      statusText = rhRearOk and "FOUND (Node)" or "MISSING",
      statusColor = rhRearOk and im.ImVec4(0.20, 0.85, 0.30, 1.00) or im.ImVec4(0.90, 0.25, 0.25, 1.00),
    },
  })

  -- Other tracked nodes (future-proof: extends with NODE_NAMES list)
  local shown = { [rx2]=true, [ax4]=true, [rx1]=true, [axsh]=true,
    rx2l=true, rx2r=true, ax4l=true, ax4r=true, rx1l=true, rx1r=true, axshl=true, axshr=true,
    fw1ll=true, fw1l=true, fw1r=true, fw1rr=true, rw1ll=true, rw1l=true, rw1r=true, rw1rr=true
    , axsl=true, axsr=true, rs1l=true, rs1r=true, fs4l=true, fs4r=true, fs1l=true, fs1r=true, flfh4l=true, flfh4r=true, fh4l=true, fh4r=true
  }
  local others = {}
  for _, key in ipairs({ "rx2l", "rx2r", "rx1l", "rx1r", "ax4l", "ax4r", "axshl", "axshr", "fw1ll", "fw1l", "fw1rr", "fw1r", "rw1ll", "rw1l", "rw1rr", "rw1r" }) do
    if not shown[key] then
      others[#others + 1] = { label = prettyLabel(key), key = key }
      shown[key] = true
    end
  end
  if #others > 0 then
    drawSection("Other", others)
  end

  if copyNow then
    im.SetClipboardText(table.concat(copyRows, "\\n"))
  end

  im.Separator()
  im.Checkbox("Show full node list", showNodeListPtr)
  if showNodeListPtr[0] then
    local shownN, maxShow = 0, 25
    for name, p in pairs(nodesW) do
      if shownN >= maxShow then
        im.TextUnformatted("... (truncated)")
        break
      end
      im.TextUnformatted(string.format("%s: x=%.3f y=%.3f z=%.3f", tostring(name), p.x or 0, p.y or 0, p.z or 0))
      shownN = shownN + 1
    end
  end
end

local function drawDebug()
  local now = os.clock() or 0
  local age = lastPacket and (now - lastPacketTime) or nil

  local status = "Waiting"
  if lastPacket then
    status = "Receiving"
  elseif lastStatus and lastStatus.reason then
    status = tostring(lastStatus.reason)
  end

  local function sectionHeader(title)
    im.Spacing()
    im.PushStyleColor2(im.Col_Text, im.ImVec4(0.86, 0.77, 0.54, 1.0))
    im.TextUnformatted(title)
    im.PopStyleColor()
    im.Separator()
  end

  local function fmtMS(v)
    if type(v) ~= "number" then return "n/a" end
    return string.format("%.3f m/s (%.1f mph)", v, v * 2.23693629)
  end
  local function fmtM(v)
    if type(v) ~= "number" then return "n/a" end
    return string.format("%.4f m (%.2f\")", v, v * IN_PER_M)
  end
  local function srcLabel(s)
    if s == "groundSpeed" then return "groundSpeed" end
    if s == "avTimesRadius" then return "angularVelocity * radius" end
    if s == "hubVelocity" then return "hub node velocity" end
    if s == "legacyWheelSpeed" then return "legacy wheelSpeed/speed" end
    return tostring(s or "n/a")
  end

  local function detect4LinkBars()
    if be and be.getPlayerVehicle then
      local veh = be:getPlayerVehicle(0)
      if veh then
        veh:queueLuaCommand([[
          if extensions and extensions.fourlinkDataCollector and extensions.fourlinkDataCollector.detect4LinkBarBeams then
            extensions.fourlinkDataCollector.detect4LinkBarBeams()
          end
        ]])
      else
        dbg_add("Detect 4-link bars: no player vehicle")
      end
    else
      dbg_add("Detect 4-link bars: vehicle API unavailable")
    end
  end

  sectionHeader("Status")
  im.TextUnformatted("State: " .. status)
  if age then im.TextUnformatted(string.format("Last RX: %.2fs", age)) end
  if lastCollectorErrorMsg then
    im.TextColored(im.ImVec4(0.95, 0.35, 0.35, 1.0), "Collector error:")
    im.TextWrapped(lastCollectorErrorMsg)
  end

  sectionHeader("Quick Actions")
  if im.BeginTable and im.EndTable and im.TableNextRow then
    im.BeginTable("dbgActions", 3)
    im.TableNextRow()
    im.TableSetColumnIndex(0)
    if im.Button("Force recalc") then forceRefresh = true end
    im.TableSetColumnIndex(1)
    if im.Button("Detect suspension beams") then requestSuspensionBeamDetect(true) end
    im.TableSetColumnIndex(2)
    if im.Button("Detect 4-link bar beams") then detect4LinkBars() end

    im.TableNextRow()
    im.TableSetColumnIndex(0)
    if im.Button("Zero baselines") then
      resetMainBaselinesForVehicle(lastPacket and lastPacket.vehicleId or baselineVehId)
      forceRefresh = true
    end
    im.TableSetColumnIndex(1)
    if im.Button("Copy debug log") then
      im.SetClipboardText(table.concat(DBG.lines, "\n"))
    end
    im.EndTable()
  else
    if im.Button("Force recalc") then forceRefresh = true end
    im.SameLine()
    if im.Button("Detect suspension beams") then requestSuspensionBeamDetect(true) end
    im.SameLine()
    if im.Button("Detect 4-link bar beams") then detect4LinkBars() end
    if im.Button("Zero baselines") then
      resetMainBaselinesForVehicle(lastPacket and lastPacket.vehicleId or baselineVehId)
      forceRefresh = true
    end
    im.SameLine()
    if im.Button("Copy debug log") then
      im.SetClipboardText(table.concat(DBG.lines, "\n"))
    end
  end

  sectionHeader("Wheel Speed Diagnostics")
  if lastPacket then
    local f = tonumber(lastPacket.frontWheelSpeedMS)
    local r = tonumber(lastPacket.rearWheelSpeedMS)
    local v = tonumber(lastPacket.speedMS)
    local rf = tonumber(lastPacket.frontWheelRadiusM)
    local rr = tonumber(lastPacket.rearWheelRadiusM)
    local src = lastPacket.wheelSpeedSource
    im.TextUnformatted("Source: " .. srcLabel(src))
    im.TextUnformatted("Vehicle speed: " .. fmtMS(v))
    im.TextUnformatted("Front wheel speed: " .. fmtMS(f))
    im.TextUnformatted("Rear wheel speed: " .. fmtMS(r))
    if type(f) == "number" and type(r) == "number" then
      im.TextUnformatted(string.format("Front-Rear delta: %.3f m/s (%.1f mph)", f - r, (f - r) * 2.23693629))
    end
    im.TextUnformatted("Front radius: " .. fmtM(rf))
    im.TextUnformatted("Rear radius: " .. fmtM(rr))

    local wd = lastPacket.wheelSpeedDebug
    if type(wd) == "table" then
      local tw = tonumber(wd.totalWheels)
      local uw = tonumber(wd.usedWheels)
      if tw and uw then
        im.TextUnformatted(string.format("Wheel filter: using %d/%d wheels", uw, tw))
      end
      if type(wd.sources) == "table" then
        for _, k in ipairs({ "groundSpeed", "avTimesRadius", "hubVelocity", "legacyWheelSpeed" }) do
          local row = wd.sources[k]
          if type(row) == "table" then
            local ff = row.front
            local rrw = row.rear
            local txt = string.format("  %s -> F: %s / R: %s", srcLabel(k), fmtMS(ff), fmtMS(rrw))
            if type(row.rejected) == "string" then
              txt = txt .. " [rejected: " .. tostring(row.rejected) .. "]"
            end
            im.TextUnformatted(txt)
          end
        end
      end
    else
      im.TextUnformatted("Enable \"Verbose packet\" for per-source wheel debug")
    end
  else
    im.TextUnformatted("No packet yet")
  end

  sectionHeader("Data Pipeline")

  local rxPtr = im.BoolPtr(DBG.rxLogEnabled)
  if im.Checkbox("RX logging", rxPtr) then
    DBG.rxLogEnabled = rxPtr[0]
    dbg_add("RX logging: " .. (DBG.rxLogEnabled and "ON" or "OFF"))
  end

  if im.Checkbox("GE drives sampling (poll vehicle)", geDrivesSamplingPtr) then
    dbg_add("GE-driven sampling: " .. (geDrivesSamplingPtr[0] and "ON" or "OFF"))
  end
  tooltipWrapped("Normally the vehicle extension pushes packets from updateGFX. Enabling this makes GE poll the vehicle at a fixed rate. Use only if you need it.")

  if im.Checkbox("Verbose packet (send heavy debug fields)", verbosePacketPtr) then
    -- Injector will sync this within 0.5s, but we also push immediately.
    if be and be.getPlayerVehicle then
      local veh = be:getPlayerVehicle(0)
      if veh then
        local wantVerbose = verbosePacketPtr[0] and "true" or "false"
        veh:queueLuaCommand(string.format([[ if extensions and extensions.fourlinkDataCollector and extensions.fourlinkDataCollector.setVerbosePacket then extensions.fourlinkDataCollector.setVerbosePacket(%s) end ]], wantVerbose))
      end
    end
  end
  tooltipWrapped("OFF = lighter packets (recommended for smooth UI). ON = includes nodesWorld/cogProbe/etc for debugging.")
  if verbosePacketPtr[0] then
    im.TextUnformatted("Debug: keyDump available in packet (Nodes tab)")
  end

  if im.InputFloat("Vehicle collect interval (sec)", collectorIntervalSecPtr, 0.005, 0.01, "%.3f") then
    -- Apply immediately (clamped in vehicle extension)
    if be and be.getPlayerVehicle then
      local veh = be:getPlayerVehicle(0)
      if veh then
        veh:queueLuaCommand(string.format([[ if extensions and extensions.fourlinkDataCollector and extensions.fourlinkDataCollector.setCollectInterval then extensions.fourlinkDataCollector.setCollectInterval(%f) end ]], collectorIntervalSecPtr[0]))
      end
    end
  end
  tooltipWrapped("Lower value = higher Hz. Typical: 0.033 (30 Hz), 0.05 (20 Hz).")

  sectionHeader("Smoothing (GE-side)")
  im.Checkbox("Enable smoothing", smoothingEnabledPtr)
  tooltipWrapped("Smooths incoming node positions in GE so drawings/text look fluid even if packets arrive at 20-30 Hz.")

  if smoothingEnabledPtr[0] then
    im.SliderFloat("Smooth tau (positions, sec)", smoothTauPosPtr, 0.02, 0.30, "%.3f")
    tooltipWrapped("Smaller = snappier, larger = smoother. Start around 0.08.")
  end

  sectionHeader("Action Capture (GE input)")
  local actPtr = im.BoolPtr(ACTION_LOG.enabled)
  if im.Checkbox("Capture actions", actPtr) then
    ACTION_LOG.enabled = actPtr[0]
  end
  if ACTION_LOG.enabled then
    im.TextUnformatted(string.format("Recent actions (%d)", #ACTION_LOG.lines))
    local maxShow = math.min(#ACTION_LOG.lines, 25)
    BeginChildCompat("dbgActionsScroll", im.ImVec2(0, 110), true)
    for i = #ACTION_LOG.lines - maxShow + 1, #ACTION_LOG.lines do
      if i >= 1 then im.TextUnformatted(ACTION_LOG.lines[i]) end
    end
    if im.EndChild then im.EndChild() end
  end

  sectionHeader("Input/Electrics Key Dump (Verbose)")
  if verbosePacketPtr and verbosePacketPtr[0] and lastPacket and type(lastPacket.keyDump) == "table" then
    im.Checkbox("Show all keys", keyDumpShowAllPtr)
    im.SameLine()
    im.InputInt("Max rows", keyDumpMaxRowsPtr)
    if keyDumpMaxRowsPtr[0] < 5 then keyDumpMaxRowsPtr[0] = 5 end
    if keyDumpMaxRowsPtr[0] > 300 then keyDumpMaxRowsPtr[0] = 300 end

    local function wantKey(k)
      if keyDumpShowAllPtr[0] then return true end
      local s = tostring(k):lower()
      return (s:find("trans", 1, true) or s:find("brake", 1, true))
    end

    local function showDump(title, list)
      im.TextUnformatted(title)
      local shown, maxShow = 0, keyDumpMaxRowsPtr[0]
      for i = 1, #list do
        local it = list[i]
        if not wantKey(it.k) then goto continue end
        if shown >= maxShow then
          im.TextUnformatted("... (truncated)")
          break
        end
        im.TextUnformatted(string.format("  %s (%s) = %s", tostring(it.k), tostring(it.t), tostring(it.v)))
        shown = shown + 1
        ::continue::
      end
    end

    showDump("electrics:", lastPacket.keyDump.electrics or {})
    showDump("input:", lastPacket.keyDump.input or {})
  else
    im.TextUnformatted("Enable Verbose packet to see key dump")
  end

  sectionHeader("Internal Debug Log")
  BeginChildCompat("dbgScroll", im.ImVec2(0, 0), true)
  for i = 1, #DBG.lines do
    im.TextUnformatted(DBG.lines[i])
  end
  if im.EndChild then im.EndChild() end

  sectionHeader("Nodes")
  local showNodes = true
  if im.CollapsingHeader ~= nil then
    showNodes = im.CollapsingHeader("Node Inspector", 0)
  end
  if showNodes then
    local okNodes, errNodes = pcall(drawNodeData)
    if not okNodes then
      im.TextColored(im.ImVec4(0.95, 0.35, 0.35, 1.0), "Nodes UI error:")
      im.TextWrapped(tostring(errNodes))
    end
  end
end

function M.onUpdate(dt)
  sideTabsLastDrawn = false
  local ok, err = pcall(function()
    APP_SETTINGS.update(dt)
    ensureCollectorLoaded(dt)
    requestCollectorTick(dt)
    smoothStep(dt)

    local tb = lastPacket and lastPacket.transbrake
    if tb == nil and type(ACTION_LOG.lastTransbrake) == "number" then
      tb = ACTION_LOG.lastTransbrake
    end
    if tb == nil and lastPacket and lastPacket.transbrakeEngaged ~= nil then
      tb = lastPacket.transbrakeEngaged and 1 or 0
    end
    local tbHeld = (type(tb) == "number" and tb > 0.5) or (tb == true)
    if logMasterEnabledPtr[0] and logAutoStartTransbrakePtr[0] and (not SHOCK_LOG.enabled) then
      if tbHeld then
        logTransbrakeArmed = true
      elseif logTransbrakeArmed then
        startShockLogging("transbrake_release")
      end
    end
    if not logAutoStartTransbrakePtr[0] then
      logTransbrakeArmed = false
    end

    if logMasterEnabledPtr[0] and SHOCK_LOG.enabled and (not SHOCK_LOG.paused) then
      if logStopOnBrakePtr[0] and brakePressed(lastPacket) then
        stopShockLogging()
      end
      if SHOCK_LOG.enabled then
        SHOCK_LOG.accum = SHOCK_LOG.accum + (dt or 0)
        while SHOCK_LOG.accum >= SHOCK_LOG.interval do
          SHOCK_LOG.accum = SHOCK_LOG.accum - SHOCK_LOG.interval
          if lastPacket then
            local lens = getShockLengths(lastPacket)
            if lens and lens.hasAny then
              updateShockBaselines(lastPacket.vehicleId, lens)
            end
          local t = (SHOCK_LOG.sampleIndex or 0) * SHOCK_LOG.interval
          if not SHOCK_LOG.zeroSet then
            SHOCK_LOG.zeroOffset = t
            SHOCK_LOG.zeroSet = true
          end
          local spd = type(lastPacket.speedMS) == "number" and lastPacket.speedMS or 0
          if spd < 0 then spd = -spd end
          SHOCK_LOG.distanceM = (SHOCK_LOG.distanceM or 0) + (spd * SHOCK_LOG.interval)
          local row = buildShockLogEntry(
            t,
            lens,
            lastPacket.speedMS,
            lastPacket,
            SHOCK_LOG.distanceM
          )
          local ptrs = SHOCK_LOG.channelHzPtrs or {}
          SHOCK_LOG.channelLastSampleTSec = SHOCK_LOG.channelLastSampleTSec or {}
          local lastTs = SHOCK_LOG.channelLastSampleTSec
          local baseHz = 60
          if type(SHOCK_LOG.interval) == "number" and SHOCK_LOG.interval > 0 then
            baseHz = math.floor((1 / SHOCK_LOG.interval) + 0.5)
          end
          if baseHz < 1 then baseHz = 1 end
          if baseHz > 60 then baseHz = 60 end
          for i = 1, #LOG_CHANNELS do
            local cfg = LOG_CHANNELS[i]
            local key = cfg and cfg.key
            if key and row[key] ~= nil then
              local p = ptrs[key]
              local hz = (p and p[0]) or baseHz
              if hz < 1 then hz = 1 end
              if hz > 60 then hz = 60 end
              local step = 1.0 / hz
              local lastT = lastTs[key]
              if (lastT == nil) or ((t - lastT) >= (step - 1e-9)) then
                lastTs[key] = t
              else
                row[key] = nil
              end
            end
          end
          appendShockSample(row)
          if M._logStopAtDistancePtr[0] then
            local stopDistM = tonumber(M._logStopDistanceMPtr[0]) or M._logStopDistanceDefaultM
            if stopDistM < 1 then stopDistM = 1 end
            if (SHOCK_LOG.distanceM or 0) >= stopDistM then
              stopShockLogging()
            end
          end
            SHOCK_LOG.sampleIndex = (SHOCK_LOG.sampleIndex or 0) + 1
          end
        end
      else
        SHOCK_LOG.accum = 0
      end
    end

    if pendingLuaReload then
      if pendingLuaReload == "reset" then
        pendingLuaReload = false
        local defHz = APP_SETTINGS.baseLogSampleHz()
        local hzPtrs = SHOCK_LOG.channelHzPtrs or {}
        local smoothPtrs = SHOCK_LOG.channelSmoothPtrs or {}
        for i = 1, #LOG_CHANNELS do
          local cfg = LOG_CHANNELS[i]
          local key = cfg and cfg.key
          if key then
            if hzPtrs[key] then hzPtrs[key][0] = defHz end
            if smoothPtrs[key] then smoothPtrs[key][0] = 0 end
          end
        end
        resetShockLogging()
        SHOCK_LOG.enabled = false
        SHOCK_LOG.paused = false
        SHOCK_LOG.lastSavePath = nil
        DBG.rxLogEnabled = false
        APP_SETTINGS.dirty = true
        APP_SETTINGS.save()
        return
      end

      pendingLuaReload = false

      local ok1, err1 = pcall(function()
        if extensions and type(extensions.reload) == "function" then
          extensions.reload("fourlinkProcessor")
        elseif extensions and type(extensions.unload) == "function" and type(extensions.load) == "function" then
          extensions.unload("fourlinkProcessor")
          extensions.load("fourlinkProcessor")
        else
          error("No extensions.reload/unload+load available")
        end
      end)
      if not ok1 then dbg_add("GE reload failed: " .. tostring(err1)) end

      if obj and type(obj.queueGameEngineLua) == "function" then
        obj:queueGameEngineLua([[
          if extensions and type(extensions.reload) == "function" then
            extensions.reload("fourlinkDataCollector")
          elseif extensions and type(extensions.unload) == "function" and type(extensions.load) == "function" then
            extensions.unload("fourlinkDataCollector")
            extensions.load("fourlinkDataCollector")
          end
        ]])
        dbg_add("Vehicle reload queued")
      end
      return
    end

    local pkt = (lockViewPtr[0] and lockedPacket) or lastPacket
    local wantLiveSmoothRecalc = (smoothingEnabledPtr[0] and not lockViewPtr[0] and _smooth.has)
    if (forceRefresh or wantLiveSmoothRecalc) and pkt then
      local okCalc, res = pcall(calculate, pkt)
      if okCalc then
        lastCalc = res
        if lastPacket and lastPacket.vehicleId ~= baselineVehId then
          resetMainBaselinesForVehicle(lastPacket.vehicleId)
        end
      else
        lastError = tostring(res)
        lastCalc = nil
      end
      forceRefresh = false
    end

    if not windowOpenPtr[0] then return end

    local began = im.Begin("DankeQT's 4linkAnalyzer", windowOpenPtr)
    applyThemeOnce()
    if not began then im.End(); return end
    local mainPos = im.GetWindowPos and im.GetWindowPos() or nil
    local mainSize = im.GetWindowSize and im.GetWindowSize() or nil

    local function drawTabButton(label, isActive, w, h)
      local accent = im.ImVec4(0.86, 0.77, 0.54, 1.00) -- same tone as anti-squat title
      local pushed = 0
      if isActive then
        im.PushStyleColor2(im.Col_Button, im.ImVec4(0.33, 0.29, 0.21, 0.98)); pushed = pushed + 1
        im.PushStyleColor2(im.Col_ButtonHovered, im.ImVec4(0.39, 0.34, 0.24, 1.00)); pushed = pushed + 1
        im.PushStyleColor2(im.Col_ButtonActive, im.ImVec4(0.44, 0.38, 0.27, 1.00)); pushed = pushed + 1
        im.PushStyleColor2(im.Col_Text, accent); pushed = pushed + 1
      else
        im.PushStyleColor2(im.Col_Button, im.ImVec4(0.10, 0.11, 0.13, 0.95)); pushed = pushed + 1
        im.PushStyleColor2(im.Col_ButtonHovered, im.ImVec4(0.14, 0.16, 0.19, 1.00)); pushed = pushed + 1
        im.PushStyleColor2(im.Col_ButtonActive, im.ImVec4(0.18, 0.20, 0.24, 1.00)); pushed = pushed + 1
        im.PushStyleColor2(im.Col_Text, im.ImVec4(0.70, 0.73, 0.78, 1.00)); pushed = pushed + 1
      end
      local clicked = im.Button(label .. "##tab_" .. tostring(label), im.ImVec2(w or 86, h or 24))
      for _ = 1, pushed do im.PopStyleColor() end
      return clicked
    end

    local function drawAnchoredSideTabs()
      if not (mainPos and mainSize) then return false end
      if not (im.SetNextWindowPos and im.Begin and im.End) then return false end

      local btnW, btnH = 74, 28
      local sidePad, sideGap = 8, 8
      local boxW = btnW + sidePad * 2
      local boxH = btnH + sidePad * 2
      local baseX = mainPos.x - boxW - 8
      local baseY = mainPos.y + 58
      local mainBottom = mainPos.y + mainSize.y

      local function beginSideBox(id, x, y)
        im.SetNextWindowPos(im.ImVec2(x, y))
        if im.SetNextWindowSize then
          im.SetNextWindowSize(im.ImVec2(boxW, boxH))
        end
        local flags = 0
        flags = bor(flags, im.WindowFlags_NoTitleBar or 0)
        flags = bor(flags, im.WindowFlags_NoResize or 0)
        flags = bor(flags, im.WindowFlags_NoMove or 0)
        flags = bor(flags, im.WindowFlags_NoScrollbar or 0)
        flags = bor(flags, im.WindowFlags_NoScrollWithMouse or 0)
        flags = bor(flags, im.WindowFlags_NoSavedSettings or 0)
        local okBegin, ret = pcall(im.Begin, id, nil, flags)
        if okBegin then return ret end
        local okFallback, retFallback = pcall(im.Begin, id)
        if not okFallback then return nil end
        return retFallback
      end

      if baseX < 2 then baseX = 2 end
      local maxStackBottom = baseY + (boxH * 3) + (sideGap * 2)
      if maxStackBottom > (mainBottom - 8) then
        baseY = math.max(mainPos.y + 8, mainBottom - 8 - (boxH * 3) - (sideGap * 2))
      end

      local tabs = {
        { label = "Main", id = "##fourlink_side_tab_main", key = "Main" },
        { label = "Logging", id = "##fourlink_side_tab_log", key = "Log" },
        { label = "Debug", id = "##fourlink_side_tab_debug", key = "Debug" },
      }

      local drewAny = false
      for i = 1, #tabs do
        local ty = baseY + (i - 1) * (boxH + sideGap)
        local beganBox = beginSideBox(tabs[i].id, baseX, ty)
        if beganBox ~= nil then
          if beganBox then
            if im.SetCursorPosX then im.SetCursorPosX(sidePad) end
            if im.SetCursorPosY then im.SetCursorPosY(sidePad) end
            if drawTabButton(tabs[i].label, activeMainTab == tabs[i].key, btnW, btnH) then
              activeMainTab = tabs[i].key
            end
            drewAny = true
          end
          im.End()
        end
      end

      return drewAny
    end

    local okSide, drewSide = pcall(drawAnchoredSideTabs)
    sideTabsLastDrawn = (okSide and drewSide == true) or false

    local function endMainWindow()
      im.End()
    end

    drawTopBar()
    im.Separator()
    if not sideTabsLastDrawn then
      if drawTabButton("Main", activeMainTab == "Main", 86, 24) then activeMainTab = "Main" end
      im.SameLine(0, 6)
      if drawTabButton("Logging", activeMainTab == "Log", 86, 24) then activeMainTab = "Log" end
      im.SameLine(0, 6)
      if drawTabButton("Debug", activeMainTab == "Debug", 86, 24) then activeMainTab = "Debug" end
      im.Separator()
    end

    if activeMainTab == "Nodes" then
      activeMainTab = "Debug"
    end

    if activeMainTab == "Debug" then
      drawDebug()
      endMainWindow()
      return
    end

    if activeMainTab == "Log" then
      local ok, err = pcall(drawShockLogTab)
      if not ok then
        im.Separator()
        im.TextUnformatted("Log UI error:")
        im.TextUnformatted(tostring(err))
      end
      endMainWindow()
      return
    end

    local dl = im.GetWindowDrawList()
    local avail = im.GetContentRegionAvail()
    local gutter = 10
    if im.GetStyle then
      local style = im.GetStyle()
      if style and style.WindowPadding and type(style.WindowPadding.x) == "number" then
        gutter = math.floor(style.WindowPadding.x + 0.5)
      end
    end
    if gutter < 6 then gutter = 6 end
    local function beginPanel(id, size, title)
      local p = im.GetCursorScreenPos()
      local p2 = im.ImVec2(p.x + size.x, p.y + size.y)
      local r = 14

      DL_AddRectFilled(dl, p, p2, ColU32(THEME.panelBg[1], THEME.panelBg[2], THEME.panelBg[3], THEME.panelBg[4]), r, 0)
      DL_AddRect(dl, p, p2, ColU32(THEME.border[1], THEME.border[2], THEME.border[3], THEME.border[4]), r, 0, 1)

      local hdrH = 30
      local pHdr2 = im.ImVec2(p.x + size.x, p.y + hdrH)
      DL_AddRectFilled(dl, p, pHdr2, ColU32(THEME.panelHdr[1], THEME.panelHdr[2], THEME.panelHdr[3], THEME.panelHdr[4]), r, 0)

      BeginChildCompat(id, size, false)
      im.PushStyleColor2(im.Col_Text, im.ImVec4(THEME.text[1], THEME.text[2], THEME.text[3], THEME.text[4]))
      im.SetWindowFontScale(1.05)
      im.TextUnformatted(title)
      im.SetWindowFontScale(1.0)
      im.PopStyleColor()
      im.Separator()
    end

    local function endPanel()
      if im.EndChild then im.EndChild() end
    end

    -- Dynamic plot height - use 50% of available height or minimum 350px
    local plotH = math.max(350, math.floor(avail.y * 0.5))
    local topH = math.max(250, math.floor(avail.y - plotH - gutter))

    -- Column sizing:
    -- col1 (Inputs) is slightly narrower, col3 (Shocks) stays at legacy width,
    -- and the freed width is given to col2 (Vehicle Data).
    local leftWLegacy = math.floor(avail.x * 0.34)
    local rightWLegacy = avail.x - leftWLegacy - gutter
    local resWidthLegacy = math.floor((rightWLegacy - gutter) * 0.68)
    local shockWidthLegacy = rightWLegacy - resWidthLegacy - gutter

    local shiftPx = math.floor(avail.x * 0.03 + 0.5)
    local leftW = leftWLegacy - shiftPx
    if leftW < 220 then leftW = 220 end
    if leftW > leftWLegacy then leftW = leftWLegacy end

    local rightW = avail.x - leftW - gutter

    -- Top row: Inputs (left) + Results (right)
    beginPanel("##inputs", im.ImVec2(leftW, topH), "Inputs")
    drawInputs(leftW)
    endPanel()

    im.SameLine(0, gutter)

    -- Two results panels side by side
    local shockWidth = shockWidthLegacy
    local resWidth = rightW - shockWidth - gutter
    if resWidth < 260 then
      resWidth = 260
      shockWidth = rightW - resWidth - gutter
    end
    if shockWidth < 180 then
      shockWidth = 180
      resWidth = rightW - shockWidth - gutter
    end
    
    beginPanel("##res4link", im.ImVec2(resWidth, topH), "Vehicle Data")
    if drawResults4Link then
      drawResults4Link(true)
    else
      drawResults(true)
    end
    endPanel()

    im.SameLine(0, gutter)

    BeginChildCompat("##resShock", im.ImVec2(shockWidth, topH), false)
    im.PushStyleColor2(im.Col_Text, im.ImVec4(THEME.text[1], THEME.text[2], THEME.text[3], THEME.text[4]))
    im.SetWindowFontScale(1.05)
    im.TextUnformatted("Shocks")
    im.SetWindowFontScale(1.0)
    im.PopStyleColor()
    im.Separator()
    if drawResultsShocks then
      drawResultsShocks()
    else
      im.TextUnformatted("Shock data not available.")
    end
    if im.EndChild then im.EndChild() end

    -- Bottom: Plot (full width, no card background)
    drawPlot(lastCalc)

    endMainWindow()
  end)

  if not ok then
    dbg_add("UI ERROR: " .. tostring(err))
  end
end

function M.onExtensionLoaded()
  local ok, err = pcall(APP_SETTINGS.load)
  if not ok then
    dbg_add("Settings load failed: " .. tostring(err))
  end
end

function M.onExtensionUnloaded()
  local ok, err = pcall(APP_SETTINGS.save)
  if not ok then
    dbg_add("Settings save failed on unload: " .. tostring(err))
  end
end

return M
