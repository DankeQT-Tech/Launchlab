-- Author: DankeQT

local worldToLocal

-- Normalise a node/beam name to a canonical lowercase-no-whitespace-no-punct form
-- used consistently for all dictionary lookups throughout this module.
local function normName(s)
  return string.lower(tostring(s or "")):gsub("%s+", ""):gsub("[^%w_]", "")
end

-- Node-map cache: v.data.nodes/beams are static per vehicle load; no need to rebuild every frame.
local _nodeMapCache = { vehId = nil, compatMap = nil, cidMap = nil, idxMap = nil, beamCatalog = nil }

local function _nodeMapCacheVehId()
  return (obj and obj.getId and obj:getId()) or -1
end

local function buildNodeNameToIdCompat()
  local vehId = _nodeMapCacheVehId()
  if _nodeMapCache.vehId ~= vehId then
    _nodeMapCache.vehId = vehId
    _nodeMapCache.compatMap = nil
    _nodeMapCache.cidMap = nil
    _nodeMapCache.idxMap = nil
    _nodeMapCache.beamCatalog = nil
  end
  if _nodeMapCache.compatMap then return _nodeMapCache.compatMap end
  if not (v and v.data and type(v.data.nodes) == "table") then return nil end
  local out = {}
  for id, n in pairs(v.data.nodes) do
    if type(n) == "table" and type(n.name) == "string" and n.name ~= "" then
      out[n.name] = id
    end
  end
  _nodeMapCache.compatMap = out
  return out
end

local function nodeNameById(id)
  if not (v and v.data and type(v.data.nodes) == "table") then return nil end
  local n = v.data.nodes[id]
  return (type(n) == "table") and n.name or nil
end

local function neighborsOf(nodeId)
  local out = {}
  if not (v and v.data and type(v.data.beams) == "table") then return out end
  for _, b in pairs(v.data.beams) do
    if type(b) == "table" then
      local a, c = b.id1, b.id2
      if a == nodeId and c ~= nil then out[c] = true end
      if c == nodeId and a ~= nil then out[a] = true end
    end
  end
  return out
end

local M = {}
local launchlabSel = nil
local _cachedMc = nil               -- cached result of tryGetMassAndCog (static per vehicle load)
local _launchlabSelReady = false    -- true once detectLaunchlabSelSimple ran for current vehicle
local _nosDeviceName = nil          -- cached NOS powertrain device name after first scan
local _nosUseFallback = false       -- true if NOS is not in powertrain (use electrics)
local _driveshaftDeviceName = nil   -- cached driveshaft device name after first scan
local _driveshaftDeviceAvKey = nil  -- cached AV field key for driveshaft device
local _gearboxDeviceName = nil      -- cached gearbox device name after first scan
local _nodeFallbackCache = {}       -- module-level node ID fallback cache (keyed by node name)
local tuningSnapshotRuntime = { hash = nil, data = nil }

local IN_TO_M = 1 / 39.37007874015748

local NODE_NAMES = {
  "rx2l", "rx2r", "rx1l", "rx1r",
  "ax4l", "ax4r", "axshl", "axshr",
  "fw1ll", "fw1l", "fw1rr", "fw1r",
  "rw1ll", "rw1l", "rw1rr", "rw1r",

  "f6l",
  "f6r",
  "f6L",
  "f6R",
  "f6",

  "axsl",
  "axsr",
  "ax1l",
  "ax1r",
  "ax1",
  "ax3l",
  "ax3r",
  "rs1l",
  "rs1r",
  "rs2l",
  "rs2r",

  -- Safuez F150 4-link / slammed 4-link
  "axsr1",   -- upper link axle end (AFM / slammed right)
  "axsr12",  -- 2nd upper link axle end (slammed left)
  "axsr2",   -- trackbar axle end
  "rx12r",   -- 2nd upper link chassis end (slammed left)

  -- Pro Drag 4-Link (Meo drag parts mod) upper link axle ends
  "axsr1r", "axsr1l",

  -- Safuez F150 Race Truck adjustable 4-link (Back Half Frame)
  "4LinkUpperRight", "4LinkUpperLeft",
  "4LinkLowerRight", "4LinkLowerLeft",
  "flax1r", "flax1l",
  "flax2r", "flax2l",
  "flax3r", "flax3l",
  "flax3",
  "flax4r", "flax4l",
  "flaxshr", "flaxshl",
  "flaxsr",  "flaxsl",

  -- Adjustable4Link external mod (fills pickup_suspension_R)
  "flrx1l",  "flrx1r",
  "flrx2l",  "flrx2r",

  -- Front suspension (user-provided node names)
  -- Upper mounts
  "fs1l",
  "fs1r",
  -- Lower mounts
  "flfh4l",
  "flfh4r",
  -- Fallback lower mounts (some configs use fh4*)
  "fh4l",
  "fh4r",
  "ax3",
  "tra1",
  "fc11l",
  "q9l",
}

local RIDE_HEIGHT_HINTS = {
  -- Primary hardcoded nodes requested for current car:
  frontPrimary = "fc11l",
  rearPrimary = "q9l",
  -- Optional per-car fallback node names (set via M.setRideHeightNodeHints):
  frontFallback = nil,
  rearFallback = nil,
}

-- Approx accel state
local _prevVel = nil
local _prevT = nil
local AV_TO_RPM = 9.549296596425384

-- Keep this modest; GE can still auto-refresh faster than the wire rate.
local COLLECT_INTERVAL = 1 / 60

-- If false, send a minimal packet (lighter). If true, include heavy debug fields
-- like nodesWorld and cogProbe.
local VERBOSE_PACKET = false

local collectTimer = 0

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

local function sendToGE(eventName, payload)
  if not (obj and obj.queueGameEngineLua) then return end
  obj:queueGameEngineLua(string.format("extensions.hook(%q, %s)", eventName, toLua(payload)))
end

local function vsub(a, b) return { x = a.x - b.x, y = a.y - b.y, z = a.z - b.z } end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function cross(a, b) return { x = a.y * b.z - a.z * b.y, y = a.z * b.x - a.x * b.z, z = a.x * b.y - a.y * b.x } end

local function norm(v)
  local l = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
  if l < 1e-9 then return { x = 0, y = 0, z = 0 }, 0 end
  return { x = v.x / l, y = v.y / l, z = v.z / l }, l
end

local function buildNameToCidMap()
  local vehId = _nodeMapCacheVehId()
  if _nodeMapCache.vehId ~= vehId then
    _nodeMapCache.vehId = vehId
    _nodeMapCache.compatMap = nil
    _nodeMapCache.cidMap = nil
    _nodeMapCache.idxMap = nil
    _nodeMapCache.beamCatalog = nil
  end
  if _nodeMapCache.cidMap then return _nodeMapCache.cidMap end
  local map = {}
  if not (v and v.data and v.data.nodes) then
    _nodeMapCache.cidMap = map
    return map
  end
  for cid, n in pairs(v.data.nodes) do
    if n and type(n.name) == "string" and n.name ~= "" then
      local id = (n.cid ~= nil) and n.cid or cid
      map[n.name] = id
      local lower = string.lower(n.name)
      if map[lower] == nil then map[lower] = id end
      local norm = normName(n.name)
      if map[norm] == nil then map[norm] = id end
    end
  end
  _nodeMapCache.cidMap = map
  return map
end

local function buildNameToNodeIndexMap()
  local vehId = _nodeMapCacheVehId()
  if _nodeMapCache.vehId ~= vehId then
    _nodeMapCache.vehId = vehId
    _nodeMapCache.compatMap = nil
    _nodeMapCache.cidMap = nil
    _nodeMapCache.idxMap = nil
    _nodeMapCache.beamCatalog = nil
  end
  if _nodeMapCache.idxMap then return _nodeMapCache.idxMap end
  local map = {}
  if not (v and v.data and v.data.nodes) then
    _nodeMapCache.idxMap = map
    return map
  end
  for idx, n in pairs(v.data.nodes) do
    if n and type(n.name) == "string" and n.name ~= "" then
      map[n.name] = idx
      local lower = string.lower(n.name)
      if map[lower] == nil then map[lower] = idx end
      local norm = normName(n.name)
      if map[norm] == nil then map[norm] = idx end
    end
  end
  _nodeMapCache.idxMap = map
  return map
end

local function beamEnds(beam)
  if type(beam) ~= "table" then return nil, nil end
  local id1 = beam.id1 or beam.idA or beam[1] or beam.n1 or beam.i1
  local id2 = beam.id2 or beam.idB or beam[2] or beam.n2 or beam.i2
  return id1, id2
end

local function beamLooksShockLike(beam, n1, n2)
  if type(beam) ~= "table" then return false, "invalid" end
  if beam.beamSpring ~= nil or beam.beamDamp ~= nil or beam.beamPrecompression ~= nil
    or beam.spring ~= nil or beam.damp ~= nil or beam.precompression ~= nil then
    return true, "spring_damp_fields"
  end
  local tag = (tostring(beam.beamType or "") .. " " .. tostring(beam.type or "")
    .. " " .. tostring(beam.name or "") .. " " .. tostring(beam.beamName or "")
    .. " " .. tostring(n1 or "") .. " " .. tostring(n2 or "")):lower()
  if tag:find("shock", 1, true) or tag:find("damper", 1, true)
    or tag:find("strut", 1, true) or tag:find("coilover", 1, true)
    or tag:find("susp", 1, true) then
    return true, "name_tag"
  end
  return false, "none"
end

local function buildBeamCatalog()
  local vehId = _nodeMapCacheVehId()
  if _nodeMapCache.vehId ~= vehId then
    _nodeMapCache.vehId = vehId
    _nodeMapCache.compatMap = nil
    _nodeMapCache.cidMap = nil
    _nodeMapCache.idxMap = nil
    _nodeMapCache.beamCatalog = nil
  end
  if _nodeMapCache.beamCatalog then return _nodeMapCache.beamCatalog end
  local out = {}
  if not (v and v.data and type(v.data.beams) == "table") then
    _nodeMapCache.beamCatalog = out
    return out
  end
  for _, beam in pairs(v.data.beams) do
    local id1, id2 = beamEnds(beam)
    if id1 ~= nil and id2 ~= nil then
      local n1 = nodeNameById(id1) or tostring(id1)
      local n2 = nodeNameById(id2) or tostring(id2)
      local shockLike, reason = beamLooksShockLike(beam, n1, n2)
      out[#out + 1] = {
        id1 = id1, id2 = id2,
        n1 = n1, n2 = n2,
        shockLike = shockLike,
        shockReason = reason,
      }
    end
  end
  _nodeMapCache.beamCatalog = out
  return out
end

local function namesToIdSet(nameToCid, names)
  local out = {}
  for i = 1, #names do
    local k = names[i]
    local id = nameToCid[k] or nameToCid[string.lower(k)]
    if id ~= nil then out[id] = k end
  end
  return out
end

local function namesToNameSet(names)
  local out = {}
  for i = 1, #names do
    local k = names[i]
    if type(k) == "string" then
      out[normName(k)] = true
    end
  end
  return out
end

local function detectCornerBeam(catalog, upperSet, lowerSet, upperNames, lowerNames)
  local best = nil
  local bestScore = -1
  local nearby = {}

  local function pushNearby(b)
    if #nearby < 3 then
      nearby[#nearby + 1] = b
    end
  end

  for i = 1, #catalog do
    local b = catalog[i]
    local u1 = upperSet[b.id1] ~= nil
    local u2 = upperSet[b.id2] ~= nil
    local l1 = lowerSet[b.id1] ~= nil
    local l2 = lowerSet[b.id2] ~= nil
    local direct = (u1 and l2) or (u2 and l1)
    local n1, n2 = normName(b.n1), normName(b.n2)
    local upLoByName = (upperNames[n1] and lowerNames[n2]) or (upperNames[n2] and lowerNames[n1])
    local hasUpper = (u1 or u2 or upperNames[n1] or upperNames[n2]) and true or false
    local hasLower = (l1 or l2 or lowerNames[n1] or lowerNames[n2]) and true or false
    local strongFallback = hasUpper and hasLower and b.shockLike

    if direct or upLoByName or strongFallback then
      local score = (direct and 100 or (upLoByName and 80 or 70)) + (b.shockLike and 20 or 0)
      if score > bestScore then
        bestScore = score
        best = b
      end
    elseif (u1 or u2 or l1 or l2 or upperNames[n1] or upperNames[n2] or lowerNames[n1] or lowerNames[n2]) and b.shockLike then
      pushNearby(b)
    end
  end

  return best, nearby
end

local function detectBetweenSets(catalog, setA, setB, namesA, namesB)
  local best = nil
  local bestScore = -1
  local nearby = {}

  local function pushNearby(b)
    if #nearby < 3 then nearby[#nearby + 1] = b end
  end

  for i = 1, #catalog do
    local b = catalog[i]
    local a1 = setA[b.id1] ~= nil
    local a2 = setA[b.id2] ~= nil
    local c1 = setB[b.id1] ~= nil
    local c2 = setB[b.id2] ~= nil
    local direct = (a1 and c2) or (a2 and c1)

    local n1, n2 = normName(b.n1), normName(b.n2)
    local byName = (namesA[n1] and namesB[n2]) or (namesA[n2] and namesB[n1])

    if direct or byName then
      local score = (direct and 100 or 80) + (b.shockLike and 10 or 0)
      if score > bestScore then
        bestScore = score
        best = b
      end
    elseif (a1 or a2 or c1 or c2 or namesA[n1] or namesA[n2] or namesB[n1] or namesB[n2]) then
      pushNearby(b)
    end
  end

  return best, nearby
end

local function detectSuspensionBeams()
  local nameToCid = buildNameToNodeIndexMap()
  local catalog = buildBeamCatalog()
  local corners = {
    frontL = { upper = { "fs4l" }, lower = { "flfh4l", "fh4l" } },
    frontR = { upper = { "fs4r" }, lower = { "flfh4r", "fh4r" } },
    rearL  = { upper = { "rs1l" }, lower = { "axsl" } },
    rearR  = { upper = { "rs1r" }, lower = { "axsr" } },
  }

  local out = {
    beamCount = #catalog,
    shockLikeCount = 0,
    corners = {},
  }

  for i = 1, #catalog do
    if catalog[i].shockLike then out.shockLikeCount = out.shockLikeCount + 1 end
  end

  for key, cfg in pairs(corners) do
    local upperSet = namesToIdSet(nameToCid, cfg.upper)
    local lowerSet = namesToIdSet(nameToCid, cfg.lower)
    local upperNames = namesToNameSet(cfg.upper)
    local lowerNames = namesToNameSet(cfg.lower)
    local mountsOk = (next(upperSet) ~= nil and next(lowerSet) ~= nil)
    local entry = {
      found = false,
      mountUpper = cfg.upper,
      mountLower = cfg.lower,
      nearby = {},
      mountsOk = mountsOk,
    }
    local best, nearby = detectCornerBeam(catalog, upperSet, lowerSet, upperNames, lowerNames)
    if best then
      entry.found = true
      entry.id1, entry.id2 = best.id1, best.id2
      entry.n1, entry.n2 = best.n1, best.n2
      entry.shockLike = best.shockLike
      entry.shockReason = best.shockReason
    end
    for i = 1, #nearby do
      local b = nearby[i]
      entry.nearby[#entry.nearby + 1] = {
        id1 = b.id1, id2 = b.id2, n1 = b.n1, n2 = b.n2,
        shockReason = b.shockReason,
      }
    end
    out.corners[key] = entry
  end
  return out
end

local function detectLaunchlabBarBeams()
  local nameToCid = buildNameToNodeIndexMap()
  local catalog = buildBeamCatalog()
  local bars = {
    upperL = { from = { "rx2l", "f6ll", "f6l", "f6L" }, to = { "ax4l" } },
    upperR = { from = { "rx2r", "f6rr", "f6r", "f6R" }, to = { "ax4r" } },
    lowerL = { from = { "rx1l" }, to = { "axshl" } },
    lowerR = { from = { "rx1r" }, to = { "axshr" } },
  }

  local out = {
    beamCount = #catalog,
    bars = {},
  }

  for key, cfg in pairs(bars) do
    local setA = namesToIdSet(nameToCid, cfg.from)
    local setB = namesToIdSet(nameToCid, cfg.to)
    local namesA = namesToNameSet(cfg.from)
    local namesB = namesToNameSet(cfg.to)

    local entry = {
      found = false,
      from = cfg.from,
      to = cfg.to,
      nearby = {},
    }

    local best, nearby = detectBetweenSets(catalog, setA, setB, namesA, namesB)
    if best then
      entry.found = true
      entry.id1, entry.id2 = best.id1, best.id2
      entry.n1, entry.n2 = best.n1, best.n2
      entry.shockLike = best.shockLike
      entry.reason = best.shockReason
    end
    for i = 1, #nearby do
      local b = nearby[i]
      entry.nearby[#entry.nearby + 1] = {
        id1 = b.id1, id2 = b.id2, n1 = b.n1, n2 = b.n2,
        reason = b.shockReason,
      }
    end
    out.bars[key] = entry
  end

  return out
end

local barBeamRuntime = { vehId = nil, bars = nil }

local function resolveLaunchlabBarBeamPairs()
  if not (obj and v and v.data and type(v.data.beams) == "table") then return nil end
  local vehId = (obj.getId and obj:getId()) or -1
  if barBeamRuntime.vehId == vehId and type(barBeamRuntime.bars) == "table" then
    return barBeamRuntime.bars
  end

  local nameToCid = buildNameToNodeIndexMap()
  local catalog = buildBeamCatalog()
  local bars = {
    upperL = { from = { "rx2l", "f6ll", "f6l", "f6L" }, to = { "ax4l" } },
    upperR = { from = { "rx2r", "f6rr", "f6r", "f6R" }, to = { "ax4r" } },
    lowerL = { from = { "rx1l" }, to = { "axshl" } },
    lowerR = { from = { "rx1r" }, to = { "axshr" } },
  }

  local out = {}
  for key, cfg in pairs(bars) do
    local setA = namesToIdSet(nameToCid, cfg.from)
    local setB = namesToIdSet(nameToCid, cfg.to)
    local namesA = namesToNameSet(cfg.from)
    local namesB = namesToNameSet(cfg.to)
    local best = select(1, detectBetweenSets(catalog, setA, setB, namesA, namesB))
    if best then
      out[key] = { id1 = best.id1, id2 = best.id2, n1 = best.n1, n2 = best.n2 }
    end
  end

  barBeamRuntime.vehId = vehId
  barBeamRuntime.bars = out
  return out
end

local function getResolvedLaunchlabBarPointsLocal(basis, origin)
  if not (basis and origin and obj and obj.getNodePosition) then return nil end
  local bars = resolveLaunchlabBarBeamPairs()
  if type(bars) ~= "table" then return nil end
  local function toLocal(pWorld)
    if not (pWorld and origin and basis) then return nil end
    local dv = vsub(pWorld, origin)
    return { x = dot(dv, basis.right), y = dot(dv, basis.fwd), z = dot(dv, basis.up) }
  end

  local chassisSets = {
    upperL = namesToNameSet({ "rx2l", "f6ll", "f6l", "f6L" }),
    upperR = namesToNameSet({ "rx2r", "f6rr", "f6r", "f6R" }),
    lowerL = namesToNameSet({ "rx1l" }),
    lowerR = namesToNameSet({ "rx1r" }),
  }
  local axleSets = {
    upperL = namesToNameSet({ "ax4l" }),
    upperR = namesToNameSet({ "ax4r" }),
    lowerL = namesToNameSet({ "axshl" }),
    lowerR = namesToNameSet({ "axshr" }),
  }

  local function mk(barKey, pair)
    if not pair then return nil end
    local p1w = obj:getNodePosition(pair.id1)
    local p2w = obj:getNodePosition(pair.id2)
    if not (p1w and p2w) then return nil end
    local p1 = toLocal(p1w)
    local p2 = toLocal(p2w)
    if not (p1 and p2) then return nil end

    local n1 = normName(pair.n1)
    local n2 = normName(pair.n2)
    local chassis = chassisSets[barKey] or {}
    local axle = axleSets[barKey] or {}
    if chassis[n1] and axle[n2] then
      return { chassis = p1, axle = p2, n1 = pair.n1, n2 = pair.n2 }
    end
    if chassis[n2] and axle[n1] then
      return { chassis = p2, axle = p1, n1 = pair.n2, n2 = pair.n1 }
    end
    return { chassis = p1, axle = p2, n1 = pair.n1, n2 = pair.n2 }
  end

  return {
    upperL = mk("upperL", bars.upperL),
    upperR = mk("upperR", bars.upperR),
    lowerL = mk("lowerL", bars.lowerL),
    lowerR = mk("lowerR", bars.lowerR),
  }
end

local shockBeamRuntime = { vehId = nil, corners = nil }

local function resolveShockBeamCorners()
  if not (obj and v and v.data and type(v.data.beams) == "table") then return nil end
  local vehId = (obj.getId and obj:getId()) or -1
  if shockBeamRuntime.vehId == vehId and type(shockBeamRuntime.corners) == "table" then
    return shockBeamRuntime.corners
  end

  local nameToCid = buildNameToNodeIndexMap()
  local catalog = buildBeamCatalog()
  local corners = {
    frontL = { upper = { "fs4l" }, lower = { "flfh4l", "fh4l" } },
    frontR = { upper = { "fs4r" }, lower = { "flfh4r", "fh4r" } },
    rearL  = { upper = { "rs1l" }, lower = { "axsl" } },
    rearR  = { upper = { "rs1r" }, lower = { "axsr" } },
  }

  local out = {}
  for key, cfg in pairs(corners) do
    local upperSet   = namesToIdSet(nameToCid, cfg.upper)
    local lowerSet   = namesToIdSet(nameToCid, cfg.lower)
    local upperNames = namesToNameSet(cfg.upper)
    local lowerNames = namesToNameSet(cfg.lower)
    -- Reuse the shared detectCornerBeam scorer (same logic, avoids duplicate code).
    local best = select(1, detectCornerBeam(catalog, upperSet, lowerSet, upperNames, lowerNames))
    if best then
      out[key] = { id1 = best.id1, id2 = best.id2, n1 = best.n1, n2 = best.n2 }
    end
  end

  shockBeamRuntime.vehId = vehId
  shockBeamRuntime.corners = out
  return out
end

local function getResolvedShockBeamLengths()
  local c = resolveShockBeamCorners()
  if type(c) ~= "table" then return nil end
  local function lenM(pair)
    if not (pair and obj and obj.getNodePosition) then return nil end
    local p1 = obj:getNodePosition(pair.id1)
    local p2 = obj:getNodePosition(pair.id2)
    if not (p1 and p2) then return nil end
    local dx, dy, dz = (p1.x - p2.x), (p1.y - p2.y), (p1.z - p2.z)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
  end
  return {
    frontL = lenM(c.frontL),
    frontR = lenM(c.frontR),
    rearL = lenM(c.rearL),
    rearR = lenM(c.rearR),
  }
end

local function getResolvedShockBeamPairs()
  local c = resolveShockBeamCorners()
  if type(c) ~= "table" then return nil end
  local function pair(p)
    if type(p) ~= "table" then return nil end
    local n1 = p.n1 or nodeNameById(p.id1)
    local n2 = p.n2 or nodeNameById(p.id2)
    if type(n1) ~= "string" or type(n2) ~= "string" then return nil end
    return { n1 = n1, n2 = n2, id1 = p.id1, id2 = p.id2 }
  end
  return {
    frontL = pair(c.frontL),
    frontR = pair(c.frontR),
    rearL = pair(c.rearL),
    rearR = pair(c.rearR),
  }
end

local function getVehicleBasis()
  if not obj then return nil end

  local fwd = (obj.getDirectionVector and obj:getDirectionVector()) or nil
  local up = (obj.getDirectionVectorUp and obj:getDirectionVectorUp()) or nil
  local right = (obj.getDirectionVectorRight and obj:getDirectionVectorRight()) or nil

  if not fwd or not up then return nil end

  fwd = select(1, norm(fwd))
  up = select(1, norm(up))
  if not right then right = cross(fwd, up) end
  right = select(1, norm(right))
  up = cross(right, fwd)
  up = select(1, norm(up))

  return { fwd = fwd, right = right, up = up }
end

local function getPitchAngleDeg(basis)
  if not (basis and basis.fwd and type(basis.fwd.z) == "number") then return nil end
  local z = basis.fwd.z
  if z > 1 then z = 1 end
  if z < -1 then z = -1 end
  return math.deg(math.asin(z))
end

worldToLocal = function(pWorld, origin, basis)
  if not pWorld or not origin or not basis then return nil end
  local dv = vsub(pWorld, origin)
  return { x = dot(dv, basis.right), y = dot(dv, basis.fwd), z = dot(dv, basis.up) }
end

local function getDriveshaftAngleDeg(nodesWorld, basis, origin)
  if type(nodesWorld) ~= "table" or not basis or not origin then return nil end
  local function validWorldPoint(p)
    return type(p) == "table"
      and type(p.x) == "number"
      and type(p.y) == "number"
      and type(p.z) == "number"
  end
  local function firstNode(names)
    for i = 1, #names do
      local n = names[i]
      local p = nodesWorld[n]
      if validWorldPoint(p) then
        return p, n
      end
    end
    return nil, nil
  end
  local transOutW, transName = firstNode({ "tra1" })
  local pinionW, pinionName = firstNode({ "ax3" })
  if type(pinionW) ~= "table" or type(transOutW) ~= "table" then return nil end
  local pinionL = worldToLocal(pinionW, origin, basis)
  local transOutL = worldToLocal(transOutW, origin, basis)
  if type(pinionL) ~= "table" or type(transOutL) ~= "table" then return nil end
  local dy = (pinionL.y or 0) - (transOutL.y or 0)
  local dz = (pinionL.z or 0) - (transOutL.z or 0)
  if math.abs(dy) < 1e-9 and math.abs(dz) < 1e-9 then return nil end
  local ang = math.deg(math.atan2(dz, dy))
  -- Treat 180-deg direction flips as the same shaft line for readable setup angle.
  if ang > 90 then ang = ang - 180 end
  if ang < -90 then ang = ang + 180 end
  return ang, transName, pinionName
end

local function getPinionAngleDeg(nodesWorld, basis, origin)
  if type(nodesWorld) ~= "table" or not basis or not origin then return nil end

  local function validWorldPoint(p)
    return type(p) == "table"
      and type(p.x) == "number"
      and type(p.y) == "number"
      and type(p.z) == "number"
  end

  local fromName, toName = "ax1l", "ax3l"
  local fromW = nodesWorld[fromName]
  local toW = nodesWorld[toName]
  if not (validWorldPoint(fromW) and validWorldPoint(toW)) then return nil end

  local fromL = worldToLocal(fromW, origin, basis)
  local toL = worldToLocal(toW, origin, basis)
  if type(fromL) ~= "table" or type(toL) ~= "table" then return nil end

  local dy = (toL.y or 0) - (fromL.y or 0)
  local dz = (toL.z or 0) - (fromL.z or 0)
  if math.abs(dy) < 1e-9 and math.abs(dz) < 1e-9 then return nil end

  local ang = math.deg(math.atan2(dz, dy))
  if ang > 90 then ang = ang - 180 end
  if ang < -90 then ang = ang + 180 end
  return ang, fromName, toName, "named_ax1l_ax3l"
end

local function getAxleCentersFromWheels(basis)
  if not (basis and basis.fwd) then return nil end
  if not (wheels and type(wheels.wheels) == "table") then return nil end

  local wheelList = wheels.wheels
  if #wheelList < 2 then return nil end

  local refId = (obj and obj.getRefNodeId) and obj:getRefNodeId() or nil
  local refW = (refId and obj and obj.getNodePosition) and obj:getNodePosition(refId) or nil
  if not refW then refW = { x = 0, y = 0, z = 0 } end

  local function hubNodeId(w)
    for _, k in ipairs({ "hubNode", "hubNodeId", "node1", "node", "node2" }) do
      local v0 = w[k]
      if type(v0) == "number" then return v0 end
    end
    return nil
  end

  local entries = {}
  for _, w in ipairs(wheelList) do
    local nid = hubNodeId(w)
    if nid and obj and obj.getNodePosition then
      local p = obj:getNodePosition(nid)
      if p then
        local dv = { x = p.x - refW.x, y = p.y - refW.y, z = p.z - refW.z }
        local yProj = dv.x * basis.fwd.x + dv.y * basis.fwd.y + dv.z * basis.fwd.z
        entries[#entries + 1] = { y = yProj, p = p }
      end
    end
  end

  if #entries < 2 then return nil end
  table.sort(entries, function(a, b) return a.y < b.y end)

  local mid = math.floor(#entries / 2)
  if mid < 1 then return nil end

  local function avg(i1, i2)
    local sx, sy, sz, n = 0, 0, 0, 0
    for i = i1, i2 do
      local p = entries[i].p
      sx, sy, sz = sx + p.x, sy + p.y, sz + p.z
      n = n + 1
    end
    if n == 0 then return nil end
    return { x = sx / n, y = sy / n, z = sz / n }
  end

  return avg(1, mid), avg(mid + 1, #entries)
end

local function _pickWheelRadiusM(w)
  if type(w) ~= "table" then return nil end
  -- Prefer stable "radius"; fall back to dynamicRadius if radius is missing on some vehicles.
  local r = w.radius or w.wheelRadius or w.tireRadius or w.dynamicRadius
  if type(r) == "number" and r > 0 then return r end
  return nil
end

local function _wheelName(w)
  return tostring(w.name or w.wheelName or w.id or "")
end

local function _inferAxleFromName(name)
  local n = tostring(name or ""):lower()
  if n:find("rr") or n:find("rl") or n:find("rear") then return "rear" end
  if n:find("fr") or n:find("fl") or n:find("front") then return "front" end
  return nil
end

local function _avg(t)
  local n = #t
  if n == 0 then return nil end
  local s = 0
  for i = 1, n do s = s + t[i] end
  return s / n
end

local function _primaryWheelList(ww)
  if type(ww) ~= "table" or #ww < 2 then return ww, 0, 0 end
  local maxR = 0
  for i = 1, #ww do
    local r = _pickWheelRadiusM(ww[i])
    if type(r) == "number" and r > maxR then
      maxR = r
    end
  end
  if maxR <= 0 then return ww, #ww, #ww end

  -- Keep normal front skinnies, but reject tiny support wheels.
  local minKeepR = maxR * 0.65
  local out = {}
  for i = 1, #ww do
    local r = _pickWheelRadiusM(ww[i])
    if type(r) == "number" and r >= minKeepR then
      out[#out + 1] = ww[i]
    end
  end
  if #out >= 2 then
    return out, #ww, #out
  end
  return ww, #ww, #ww
end

local function _hubNodeId(w)
  for _, k in ipairs({ "hubNode", "hubNodeId", "node1", "node", "node2" }) do
    local v = w[k]
    if type(v) == "number" then return v end
  end
  return nil
end

local function getFrontRearWheelRadiusM(basis)
  if not (wheels and type(wheels.wheels) == "table") then return nil, nil end
  local ww = select(1, _primaryWheelList(wheels.wheels))
  if #ww < 2 then return nil, nil end

  local front, rear = {}, {}
  local named = false

  -- 1) Prefer name-based bucketing (FR/FL/RR/RL, front/rear).
  for _, w in ipairs(ww) do
    local axle = _inferAxleFromName(_wheelName(w))
    if axle then
      named = true
      local r = _pickWheelRadiusM(w)
      if r then
        if axle == "front" then front[#front + 1] = r else rear[#rear + 1] = r end
      end
    end
  end

  if named and (#front > 0 or #rear > 0) then
    return _avg(front), _avg(rear)
  end

  -- 2) Fallback: split by hub-node position projected onto forward axis.
  if not (basis and basis.fwd and obj and obj.getNodePosition) then return nil, nil end
  local refId = (obj.getRefNodeId and obj:getRefNodeId()) or nil
  local refW = (refId and obj.getNodePosition) and obj:getNodePosition(refId) or { x = 0, y = 0, z = 0 }

  local entries = {}
  for _, w in ipairs(ww) do
    local nid = _hubNodeId(w)
    if nid then
      local p = obj:getNodePosition(nid)
      if p then
        local dv = { x = p.x - refW.x, y = p.y - refW.y, z = p.z - refW.z }
        local yProj = dv.x * basis.fwd.x + dv.y * basis.fwd.y + dv.z * basis.fwd.z
        entries[#entries + 1] = { y = yProj, w = w }
      end
    end
  end

  if #entries < 2 then return nil, nil end
  table.sort(entries, function(a, b) return a.y < b.y end)
  local mid = math.floor(#entries / 2)

  for i = 1, #entries do
    local r = _pickWheelRadiusM(entries[i].w)
    if r then
      if i <= mid then
        rear[#rear + 1] = r
      else
        front[#front + 1] = r
      end
    end
  end

  return _avg(front), _avg(rear)
end

local function _wheelSpeedBySource(w, basis, source)
  if type(w) ~= "table" then return nil end
  if source == "groundSpeed" then
    local gs = w.groundSpeed
    return (type(gs) == "number") and math.abs(gs) or nil
  end
  if source == "avTimesRadius" then
    local av = w.angularVelocity or w.omega or w.angularVel or w.wheelAV or w.av
    local r = w.dynamicRadius or w.tireRadius or w.radius or w.wheelRadius
    if type(av) == "number" and type(r) == "number" and r > 0 then
      return math.abs(av) * r
    end
    return nil
  end
  if source == "hubVelocity" then
    local nid = _hubNodeId(w)
    if nid and obj and type(obj.getNodeVelocity) == "function" then
      local ok, vv = pcall(obj.getNodeVelocity, obj, nid)
      if ok and type(vv) == "table" and type(vv.x) == "number" and type(vv.y) == "number" and type(vv.z) == "number" then
        if basis and basis.fwd then
          local v = vv.x * basis.fwd.x + vv.y * basis.fwd.y + vv.z * basis.fwd.z
          return math.abs(v)
        end
        return math.sqrt(vv.x * vv.x + vv.y * vv.y + vv.z * vv.z)
      end
    end
    return nil
  end
  if source == "legacyWheelSpeed" then
    local ws = w.wheelSpeed or w.speed
    return (type(ws) == "number") and math.abs(ws) or nil
  end
  return nil
end

local function _wheelAngularAV(w)
  if type(w) ~= "table" then return nil end
  local av = w.angularVelocity or w.omega or w.angularVel or w.wheelAV or w.av
  if type(av) == "number" then return math.abs(av) end
  return nil
end

local function _wheelRadiusForSpeed(w)
  if type(w) ~= "table" then return nil end
  local r = w.dynamicRadius or w.tireRadius or w.radius or w.wheelRadius
  if type(r) == "number" and r > 0 then return r end
  return nil
end

local function getFrontRearWheelSpeedMS(basis)
  if not (wheels and type(wheels.wheels) == "table") then return nil, nil end
  local ww, totalWheels, usedWheels = _primaryWheelList(wheels.wheels)
  if #ww < 2 then return nil, nil end

  local dbg = {
    totalWheels = totalWheels,
    usedWheels = usedWheels,
    filtered = (type(totalWheels) == "number" and type(usedWheels) == "number" and usedWheels < totalWheels) or false,
    sources = {},
  }

  local entries = {}
  local named = false
  for _, w in ipairs(ww) do
    local axle = _inferAxleFromName(_wheelName(w))
    if axle then named = true end
    entries[#entries + 1] = {
      w = w,
      axle = axle,
      nid = _hubNodeId(w),
    }
  end

  -- Name-based classification fallback from position if names are missing.
  if not named and basis and basis.fwd and obj and obj.getNodePosition then
    local refId = (obj.getRefNodeId and obj:getRefNodeId()) or nil
    local refW = (refId and obj.getNodePosition) and obj:getNodePosition(refId) or { x = 0, y = 0, z = 0 }
    local proj = {}
    for i = 1, #entries do
      local e = entries[i]
      if e.nid then
        local p = obj:getNodePosition(e.nid)
        if p then
          local dv = { x = p.x - refW.x, y = p.y - refW.y, z = p.z - refW.z }
          local yProj = dv.x * basis.fwd.x + dv.y * basis.fwd.y + dv.z * basis.fwd.z
          proj[#proj + 1] = { idx = i, y = yProj }
        end
      end
    end
    if #proj >= 2 then
      table.sort(proj, function(a, b) return a.y < b.y end)
      local mid = math.floor(#proj / 2)
      for i = 1, #proj do
        local e = entries[proj[i].idx]
        e.axle = (i <= mid) and "rear" or "front"
      end
    end
  end

  local function avgBySource(source)
    local front, rear = {}, {}
    for i = 1, #entries do
      local e = entries[i]
      if e.axle == "front" or e.axle == "rear" then
        local s = _wheelSpeedBySource(e.w, basis, source)
        if type(s) == "number" then
          if e.axle == "front" then
            front[#front + 1] = s
          else
            rear[#rear + 1] = s
          end
        end
      end
    end
    if #front > 0 and #rear > 0 then
      return _avg(front), _avg(rear)
    end
    return nil, nil
  end

  local speedSources = { "groundSpeed", "avTimesRadius", "hubVelocity", "legacyWheelSpeed" }
  for i = 1, #speedSources do
    local src = speedSources[i]
    local f, r = avgBySource(src)
    local row = { front = f, rear = r }

    if src == "avTimesRadius" then
      local fav, rav, frad, rrad = {}, {}, {}, {}
      for j = 1, #entries do
        local e = entries[j]
        if e.axle == "front" or e.axle == "rear" then
          local av = _wheelAngularAV(e.w)
          local rr = _wheelRadiusForSpeed(e.w)
          if e.axle == "front" then
            if av then fav[#fav + 1] = av end
            if rr then frad[#frad + 1] = rr end
          else
            if av then rav[#rav + 1] = av end
            if rr then rrad[#rrad + 1] = rr end
          end
        end
      end
      local favg, ravg = _avg(fav), _avg(rav)
      local fravg, rravg = _avg(frad), _avg(rrad)
      if favg and ravg and fravg and rravg then
        local avDen = math.max(favg, ravg, 1e-6)
        local rDen = math.max(fravg, rravg, 1e-6)
        local avRel = math.abs(favg - ravg) / avDen
        local rRel = math.abs(fravg - rravg) / rDen
        row.avRelDiff = avRel
        row.radiusRelDiff = rRel
        -- If AV is almost identical between axles while radius differs a lot,
        -- this AV is likely not per-wheel. Skip this source.
        if avRel < 0.03 and rRel > 0.08 then
          row.rejected = "suspect_shared_angular_velocity"
          dbg.sources[src] = row
          goto continue_source
        end
      end
    end

    dbg.sources[src] = row
    if type(f) == "number" and type(r) == "number" then
      return f, r, src, dbg
    end
    ::continue_source::
  end

  return nil, nil, nil, dbg
end

local function midpoint3(a, b)
  if a and b then
    return { x = (a.x + b.x) * 0.5, y = (a.y + b.y) * 0.5, z = (a.z + b.z) * 0.5 }
  end
  return a or b
end

local function sanitizeNodeName(v)
  if type(v) ~= "string" then return nil end
  v = v:gsub("^%s+", ""):gsub("%s+$", "")
  if v == "" then return nil end
  return v
end

local function resolveNamedNodeWorld(name, nodesWorld, idByName)
  name = sanitizeNodeName(name)
  if not name then return nil, nil end
  local pW = nodesWorld and nodesWorld[name] or nil
  if pW and type(pW.x) == "number" and type(pW.y) == "number" and type(pW.z) == "number" then
    return name, pW
  end
  if idByName and obj and obj.getNodePosition then
    local nid = idByName[name]
    if nid ~= nil then
      pW = obj:getNodePosition(nid)
      if pW and type(pW.x) == "number" and type(pW.y) == "number" and type(pW.z) == "number" then
        return name, pW
      end
    end
  end
  return nil, nil
end

local function zDeltaM(upperW, lowerW, basis, origin)
  if not (upperW and lowerW) then return nil end
  local useLocal = (type(worldToLocal) == "function" and basis and origin)
  if useLocal then
    local upL = worldToLocal(upperW, origin, basis)
    local loL = worldToLocal(lowerW, origin, basis)
    if upL and loL and type(upL.z) == "number" and type(loL.z) == "number" then
      return upL.z - loL.z
    end
  end
  return upperW.z - lowerW.z
end

local function getWheelCenterForSide(nodesWorld, side, front)
  local left = (tostring(side or "L") == "L")
  local keys
  if front then
    keys = left and { "fw1l", "fw1ll" } or { "fw1r", "fw1rr" }
  else
    keys = left and { "rw1l", "rw1ll" } or { "rw1r", "rw1rr" }
  end
  local a = nodesWorld and nodesWorld[keys[1]] or nil
  local b = nodesWorld and nodesWorld[keys[2]] or nil
  if type(a) ~= "table" then a = nil end
  if type(b) ~= "table" then b = nil end
  return midpoint3(a, b)
end

local function getWheelArchHeightFrontRearM(basis, origin, nodesWorld, side)
  if not nodesWorld then return nil, nil end

  local frontCenter = getWheelCenterForSide(nodesWorld, side, true)
  local rearCenter = getWheelCenterForSide(nodesWorld, side, false)
  if not (frontCenter and rearCenter) then return nil, nil end

  local idByName = buildNodeNameToIdCompat()

  -- 1) Named priority nodes (hardcoded + optional fallback); delta uses Z only.
  local frontName, frontPos = resolveNamedNodeWorld(RIDE_HEIGHT_HINTS.frontPrimary, nodesWorld, idByName)
  if not frontPos then
    frontName, frontPos = resolveNamedNodeWorld(RIDE_HEIGHT_HINTS.frontFallback, nodesWorld, idByName)
  end
  local rearName, rearPos = resolveNamedNodeWorld(RIDE_HEIGHT_HINTS.rearPrimary, nodesWorld, idByName)
  if not rearPos then
    rearName, rearPos = resolveNamedNodeWorld(RIDE_HEIGHT_HINTS.rearFallback, nodesWorld, idByName)
  end

  local frontRH = zDeltaM(frontPos, frontCenter, basis, origin)
  local rearRH = zDeltaM(rearPos, rearCenter, basis, origin)
  return frontRH, rearRH, frontName, rearName
end

local function getVehicleSpeedMS()
  -- Body velocity is the ground-truth reference for slip ratio (NOT wheel-derived speed).
  -- Using wheel speed here would corrupt ATC slip detection on RWD vehicles (rear > front = false slip).
  if obj and obj.getVelocity then
    local v = obj:getVelocity()
    if v ~= nil and type(v.x) == "number" then
      return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    end
  end
  if obj and obj.getVelocityVector then
    local v = obj:getVelocityVector()
    if v ~= nil and type(v.x) == "number" then
      return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    end
  end
  return 0
end

-- Boost key cache: the active electrics key for boost rarely changes during a session.
local _boostKey = nil   -- the key name that returned a value last time
local _boostCat = nil   -- "psi" | "bar" | "kpa" | "map"
local _boostPsiKeys    = { "boost", "turboboost", "turboBoost", "boostPressure", "boostpsi", "boostPsi",
                           "boost_pressure", "boostpressure", "boostPSI", "boost_psi",
                           "turbochargerBoost", "wastegateBoost", "intakeBoost" }
local _boostBarKeys    = { "boostBar", "boost_bar", "boostBAR" }
local _boostKpaRelKeys = { "boostKpa", "boost_kpa", "boostkpa", "boostkPa" }
local _boostMapKeys    = { "manifoldAbsolutePressure", "intakeAirPressure",
                           "intakeManifoldAbsolutePressure", "intakeManifoldPressure",
                           "intakeAirPressureAbsolute", "map", "MAP",
                           "manifoldpressure", "manifoldPressure" }

local function getBoostKPa()
  if not (electrics and electrics.values) then return nil, nil end
  local e = electrics.values

  -- Fast path: try the key that worked last time before doing a full scan.
  if _boostKey then
    local cv = e[_boostKey]
    if type(cv) == "number" then
      local cat = _boostCat
      if cat == "psi" then
        return cv * 6.89475729, _boostKey
      elseif cat == "bar" then
        return cv * 100.0, _boostKey
      elseif cat == "kpa" then
        return cv, _boostKey
      elseif cat == "map" then
        local baro = e.barometricPressure or e.barometer or e.ambientPressure or 101325
        local relPa = cv - (type(baro) == "number" and baro or 101325)
        return relPa / 1000.0, "MAP-baro"
      end
    end
    _boostKey = nil
    _boostCat = nil
  end

  -- Full scan (runs once per session until a key is found).
  for _, k in ipairs(_boostPsiKeys) do
    local cv = e[k]
    if type(cv) == "number" then
      _boostKey, _boostCat = k, "psi"
      return cv * 6.89475729, k
    end
  end

  for _, k in ipairs(_boostBarKeys) do
    local cv = e[k]
    if type(cv) == "number" then
      _boostKey, _boostCat = k, "bar"
      return cv * 100.0, k
    end
  end

  for _, k in ipairs(_boostKpaRelKeys) do
    local cv = e[k]
    if type(cv) == "number" then
      _boostKey, _boostCat = k, "kpa"
      return cv, k
    end
  end

  -- Absolute MAP minus baro (last resort).
  for _, mk in ipairs(_boostMapKeys) do
    local mapV = e[mk]
    if type(mapV) == "number" then
      local baro = e.barometricPressure or e.barometer or e.ambientPressure or 101325
      local relPa = mapV - (type(baro) == "number" and baro or 101325)
      _boostKey, _boostCat = mk, "map"
      return relPa / 1000.0, "MAP-baro"
    end
  end

  return nil, nil
end

local function getNosInfo()
  -- Fast path: use electrics if powertrain NOS was not found on this vehicle
  if _nosUseFallback then
    if electrics and electrics.values then
      local va = electrics.values.nitrousOxideActive
      return (va == true) and 1 or ((tonumber(va) or 0) >= 1 and 1 or 0)
    end
    return 0
  end
  -- Fast path: use cached device name to skip full getDevices() scan
  if _nosDeviceName and powertrain and powertrain.getDevice then
    local d = powertrain.getDevice(_nosDeviceName)
    if d and type(d.isArmed) == "boolean" then
      return d.isActive and 1 or 0
    end
    _nosDeviceName = nil  -- stale, fall through to full scan
  end
  -- Full scan: only runs once per vehicle load until a device is found
  if powertrain and powertrain.getDevices then
    local devs = powertrain.getDevices()
    if devs then
      for k, d in pairs(devs) do
        if d and type(d.isArmed) == "boolean" then
          _nosDeviceName = tostring(d.name or k or "")
          return d.isActive and 1 or 0
        end
      end
    end
  end
  -- No powertrain NOS device — mark so we skip getDevices() next time
  _nosUseFallback = true
  if electrics and electrics.values then
    local va = electrics.values.nitrousOxideActive
    return (va == true) and 1 or ((tonumber(va) or 0) >= 1 and 1 or 0)
  end
  return 0
end

local function getGearboxLockCoef()
  -- Fast path: use cached device name
  if _gearboxDeviceName and powertrain and powertrain.getDevice then
    local gb = powertrain.getDevice(_gearboxDeviceName)
    if gb and gb.lockCoef ~= nil then return gb.lockCoef end
    _gearboxDeviceName = nil  -- stale, re-detect below
  end
  -- Try common names
  if powertrain and powertrain.getDevice then
    for _, name in ipairs({ "gearbox", "mainGearbox", "gearbox_1" }) do
      local gb = powertrain.getDevice(name)
      if gb and gb.lockCoef ~= nil then
        _gearboxDeviceName = name
        return gb.lockCoef
      end
    end
  end
  -- Fallback: scan all devices for a lockCoef field (runs once, result cached)
  if powertrain and powertrain.getDevices then
    local devs = powertrain.getDevices()
    if devs then
      for k, d in pairs(devs) do
        if d and d.lockCoef ~= nil then
          _gearboxDeviceName = tostring(d.name or k or "")
          return d.lockCoef
        end
      end
    end
  end
  return nil
end

local function getTransbrakeValue()
  local function pickFromTable(t)
    if type(t) ~= "table" then return nil end
    for k, val in pairs(t) do
      if type(k) == "string" and k:lower():find("transbrake", 1, true) then
        if type(val) == "boolean" then return val and 1 or 0 end
        if type(val) == "number" then return val end
      end
    end
    return nil
  end

  local v = nil
  if electrics and electrics.values then
    v = electrics.values.transbrake or electrics.values.transBrake or electrics.values.transbrakeInput or electrics.values.transBrakeInput
    if v == nil then v = pickFromTable(electrics.values) end
  end
  if v == nil and input and input.state then
    v = input.state.transbrake or input.state.transBrake or input.state.transbrakeInput or input.state.transBrakeInput
    if v == nil then v = pickFromTable(input.state) end
  end
  if type(v) == "boolean" then return v and 1 or 0 end
  if type(v) == "number" then return v end
  return nil
end

local function getBrakeValue()
  -- Prefer electrics brake input (0..1)
  if electrics and electrics.values then
    local b = electrics.values.brake or electrics.values.brakeInput or electrics.values.servicebrake
    if type(b) == "number" then return b end
  end
  -- Fallback to input state if present
  if input and input.state then
    local b = input.state.brake or input.state.brakeInput
    if type(b) == "number" then return b end
  end
  return nil
end

local function getThrottleValue()
  local function normalize(v)
    if type(v) == "boolean" then return v and 1 or 0 end
    if type(v) ~= "number" or v ~= v then return nil end
    if v > 1.001 and v <= 100 then v = v / 100 end
    if v < 0 then v = 0 end
    if v > 1 then v = 1 end
    return v
  end

  local keys = { "throttle", "throttleInput", "accelerator", "acceleratorInput", "accel", "accelInput" }

  if electrics and electrics.values then
    for i = 1, #keys do
      local k = keys[i]
      local v = normalize(electrics.values[k])
      if v ~= nil then return v, "electrics.values." .. k end
    end
  end

  if input and input.state then
    for i = 1, #keys do
      local k = keys[i]
      local v = normalize(input.state[k])
      if v ~= nil then return v, "input.state." .. k end
    end
  end

  return nil, nil
end

local function getEngineRpm()
  if electrics and electrics.values and type(electrics.values.rpm) == "number" then
    return electrics.values.rpm
  end
  if powertrain and powertrain.getDevice then
    local eng = powertrain.getDevice("mainEngine") or powertrain.getDevice("engine")
    if eng and eng.outputRPM then return eng.outputRPM end
  end
  return nil
end

local function getGearIndex()
  if electrics and electrics.values then
    local g = electrics.values.gear or electrics.values.gearIndex or electrics.values.gear_a
    if type(g) == "number" then return g end
    if type(g) == "string" then
      local n = tonumber(g)
      if n then return n end
    end
  end
  if powertrain and powertrain.getDevice then
    for _, name in ipairs({ "gearbox", "mainGearbox", "gearbox_1" }) do
      local gb = powertrain.getDevice(name)
      if gb and gb.gearIndex then return gb.gearIndex end
    end
  end
  return nil
end

local function getDriveshaftRpm()
  -- Inner helpers hoisted to avoid re-creating closures every 60 Hz tick
  local function readAV(device)
    if type(device) ~= "table" then return nil, nil end
    local keys = { "inputAV", "outputAV1", "outputAV", "inAV", "outAV" }
    for i = 1, #keys do
      local k = keys[i]
      local v = device[k]
      if type(v) == "number" and v == v then
        return v, k
      end
    end
    return nil, nil
  end
  local function rpmFromAv(av)
    if type(av) ~= "number" then return nil end
    return math.abs(av) * AV_TO_RPM
  end
  local function nameScore(nameLower, electricsLower)
    local score = 0
    if electricsLower == "driveshaft" then score = score + 120 end
    if electricsLower:find("driveshaft", 1, true) then score = score + 100 end
    if nameLower:find("driveshaft", 1, true) then score = score + 85 end
    if nameLower:find("propshaft", 1, true) or nameLower:find("prop_shaft", 1, true) then score = score + 75 end
    if nameLower:find("rear", 1, true) then score = score + 20 end
    if nameLower:find("front", 1, true) then score = score - 5 end
    if nameLower:find("wheelaxle", 1, true) then score = score - 100 end
    return score
  end

  -- Fast path: use cached device name (avoids getDevices() scan every tick)
  if _driveshaftDeviceName and powertrain and powertrain.getDevice then
    local dev = powertrain.getDevice(_driveshaftDeviceName)
    if dev then
      local av = _driveshaftDeviceAvKey and dev[_driveshaftDeviceAvKey] or nil
      if type(av) == "number" and av == av then
        return math.abs(av) * AV_TO_RPM, "cached:" .. _driveshaftDeviceName
      end
      -- AV key changed (unlikely but safe) — try readAV
      local av2, avKey2 = readAV(dev)
      if av2 then
        _driveshaftDeviceAvKey = avKey2
        return rpmFromAv(av2), "cached:" .. _driveshaftDeviceName .. "." .. avKey2
      end
    end
    -- Cache stale — fall through to full detection
    _driveshaftDeviceName = nil
    _driveshaftDeviceAvKey = nil
  end

  if powertrain and powertrain.getDevice then
    local directNames = {
      "driveshaft", "rearDriveshaft", "rear_driveshaft", "propshaft", "propShaft",
      "differential_R", "rearDifferential", "rear_differential",
    }
    for i = 1, #directNames do
      local name = directNames[i]
      local dev = powertrain.getDevice(name)
      if dev then
        local av, avKey = readAV(dev)
        local rpm = rpmFromAv(av)
        if rpm then
          _driveshaftDeviceName = name
          _driveshaftDeviceAvKey = avKey
          return rpm, "device:" .. tostring(name) .. "." .. tostring(avKey)
        end
      end
    end
  end

  if powertrain and powertrain.getDevices then
    local devs = powertrain.getDevices()
    if type(devs) == "table" then
      local bestScore, bestRpm, bestSrc, bestName, bestAvKey = -1e9, nil, nil, nil, nil
      for k, dev in pairs(devs) do
        if type(dev) == "table" then
          local av, avKey = readAV(dev)
          if av ~= nil then
            local devName = tostring(dev.name or k or "")
            local nameLower = devName:lower()
            local electricsLower = tostring(dev.electricsName or ""):lower()
            local isShaft = (dev.type == "shaft") or (type(dev.deviceCategories) == "table" and dev.deviceCategories.shaft)
            local isWheelAxle = (dev.connectedWheel ~= nil) or nameLower:find("wheelaxle", 1, true)
            if isShaft and not isWheelAxle then
              local score = nameScore(nameLower, electricsLower) + 10
              if score > bestScore then
                bestScore = score
                bestRpm = rpmFromAv(av)
                bestSrc = "scan:" .. devName .. "." .. tostring(avKey)
                bestName = devName
                bestAvKey = avKey
              end
            end
          end
        end
      end
      if bestRpm ~= nil then
        _driveshaftDeviceName = bestName
        _driveshaftDeviceAvKey = bestAvKey
        return bestRpm, bestSrc
      end

      bestScore, bestRpm, bestSrc, bestName, bestAvKey = -1e9, nil, nil, nil, nil
      for k, dev in pairs(devs) do
        if type(dev) == "table" then
          local isDiff = (dev.type == "differential") or (type(dev.deviceCategories) == "table" and dev.deviceCategories.differential)
          if isDiff then
            local av = dev.inputAV or dev.inAV
            local rpm = rpmFromAv(av)
            if rpm then
              local devName = tostring(dev.name or k or "")
              local n = devName:lower()
              local score = 0
              if n:find("differential_r", 1, true) then score = score + 120 end
              if n:find("rear", 1, true) then score = score + 60 end
              if n:find("_r", 1, true) then score = score + 40 end
              if score > bestScore then
                bestScore = score
                bestRpm = rpm
                bestSrc = "diff:" .. devName .. ".inputAV"
                bestName = devName
                bestAvKey = "inputAV"
              end
            end
          end
        end
      end
      if bestRpm ~= nil then
        _driveshaftDeviceName = bestName
        _driveshaftDeviceAvKey = bestAvKey
        return bestRpm, bestSrc
      end
    end
  end

  if powertrain and powertrain.getDevice then
    for _, name in ipairs({ "gearbox", "mainGearbox", "gearbox_1" }) do
      local gb = powertrain.getDevice(name)
      if gb then
        local av = gb.outputAV1 or gb.outAV or gb.outputAV
        local rpm = rpmFromAv(av)
        if rpm then return rpm, "gearbox:" .. tostring(name) .. ".outputAV1" end
      end
    end
  end

  return nil, nil
end

local function getConverterSlipPct()
  local function clampPct(x)
    if x == nil then return nil end
    if x < 0 then return 0 end
    if x > 100 then return 100 end
    return x
  end

  local function pumpTurbSlip(pump, turb)
    if type(pump) ~= "number" or math.abs(pump) < 1e-4 then return nil end
    if type(turb) ~= "number" then return nil end
    local slip = (pump - turb) / math.abs(pump) * 100
    if slip < 0 then slip = 0 end
    return clampPct(slip)
  end

  -- Preferred: actual pump/turbine slip if we can get AVs from torque converter
  local function slipFromAV(tc)
    if not tc then return nil end
    local pump = tc.pumpAV or tc.pumpAVel or tc.inputAV or tc.inAV or tc.impellerAV
    local turb = tc.turbineAV or tc.turbineAVel or tc.outputAV or tc.outAV
    return pumpTurbSlip(pump, turb)
  end

  local function slipFromRatio(r)
    if type(r) ~= "number" or r < 0 then return nil end
    if r > 1 then r = 1 end
    return clampPct((1 - r) * 100)
  end

  -- Try torque converter device(s)
  if powertrain and powertrain.getDevice then
    for _, name in ipairs({ "torqueConverter", "torqueConverter_1", "torque_converter" }) do
      local tc = powertrain.getDevice(name)
      if tc then
        local s = slipFromAV(tc)
        if s ~= nil then return s end
        local r = tc.slipRatio or tc.slip or tc.converterSlip
        local s2 = slipFromRatio(r)
        if s2 ~= nil then return s2 end
      end
    end
  end

  -- Fallback: derive using gearbox input speed vs engine speed
  local engineRpm = getEngineRpm()
  if powertrain and powertrain.getDevice and engineRpm then
    local pumpAV = engineRpm * 2 * math.pi / 60
    for _, name in ipairs({ "gearbox", "mainGearbox", "gearbox_1" }) do
      local gb = powertrain.getDevice(name)
      if gb then
        local turb = gb.inputAV or gb.inAV or gb.gearInputAV
        local s = pumpTurbSlip(pumpAV, turb)
        if s ~= nil then return s end
      end
    end
  end

  -- Electrically published lockup clutch ratio as last resort
  if electrics and electrics.values then
    local r = electrics.values.lockupclutchratio or electrics.values.lockupClutchRatio
    local s = slipFromRatio(r)
    if s ~= nil then return s end
  end

  return nil
end

local function _isScalarTuningValue(v)
  local tv = type(v)
  return tv == "number" or tv == "string" or tv == "boolean"
end

local function _copyTuningVars(tbl)
  if type(tbl) ~= "table" then return nil end
  local out = {}
  for k, v in pairs(tbl) do
    if type(k) == "string" and k:sub(1, 1) == "$" and _isScalarTuningValue(v) then
      out[k] = v
    end
  end
  return next(out) and out or nil
end

local function _hasTuningVars(tbl)
  return _copyTuningVars(tbl) ~= nil
end

local function _findNestedTuningVars(root, path, depth, seen)
  if type(root) ~= "table" or depth < 0 then return nil, nil end
  seen = seen or {}
  if seen[root] then return nil, nil end
  seen[root] = true

  local copied = _copyTuningVars(root)
  if copied then return copied, path end

  for k, v in pairs(root) do
    if type(v) == "table" then
      local childPath = path .. "." .. tostring(k)
      local res, resPath = _findNestedTuningVars(v, childPath, depth - 1, seen)
      if res then return res, resPath end
    end
  end

  return nil, nil
end

local function _getActiveTuningVars()
  local candidates = {
    { path = "v.userData.config.vars", tbl = v and v.userData and v.userData.config and v.userData.config.vars },
    { path = "v.userData.partConfig.vars", tbl = v and v.userData and v.userData.partConfig and v.userData.partConfig.vars },
    { path = "v.userData.vehicleConfig.vars", tbl = v and v.userData and v.userData.vehicleConfig and v.userData.vehicleConfig.vars },
    { path = "v.userData.vars", tbl = v and v.userData and v.userData.vars },
    { path = "v.config.vars", tbl = v and v.config and v.config.vars },
  }

  for i = 1, #candidates do
    local c = candidates[i]
    if _hasTuningVars(c.tbl) then
      return _copyTuningVars(c.tbl), c.path
    end
  end

  if v and type(v.userData) == "table" then
    return _findNestedTuningVars(v.userData, "v.userData", 4, {})
  end

  return nil, nil
end

local function _getVariableDefMap()
  local src = v and v.data and v.data.variables
  if type(src) ~= "table" then return {} end

  local out = {}

  if type(src[1]) == "table" then
    local header = src[1]
    local idx = {}
    for i = 1, #header do
      if type(header[i]) == "string" then
        idx[header[i]:lower()] = i
      end
    end
    local nameIdx = idx.name
    if nameIdx then
      for rowI = 2, #src do
        local row = src[rowI]
        if type(row) == "table" then
          local name = row[nameIdx]
          if type(name) == "string" and name ~= "" then
            out[name] = {
              type = row[idx.type],
              unit = row[idx.unit],
              category = row[idx.category],
              default = row[idx.default],
              min = row[idx.min],
              max = row[idx.max],
              title = row[idx.title],
              description = row[idx.description],
            }
          end
        end
      end
      return out
    end
  end

  for k, row in pairs(src) do
    if type(row) == "table" then
      local name = row.name or row.varName or k
      if type(name) == "string" and name ~= "" then
        out[name] = {
          type = row.type,
          unit = row.unit,
          category = row.category,
          default = row.default,
          min = row.min,
          max = row.max,
          title = row.title,
          description = row.description,
        }
      end
    end
  end

  return out
end

local function _tuningHash(values)
  if type(values) ~= "table" then return nil end
  local keys = {}
  for k in pairs(values) do
    keys[#keys + 1] = k
  end
  table.sort(keys)
  local parts = {}
  for i = 1, #keys do
    local k = keys[i]
    local v = values[k]
    local sv
    if type(v) == "number" then
      sv = string.format("%.12g", v)
    else
      sv = tostring(v)
    end
    parts[#parts + 1] = k .. "=" .. sv
  end
  return table.concat(parts, "|")
end

local function _buildTuningSnapshot(values, source)
  if type(values) ~= "table" then return nil end
  local keys = {}
  for k in pairs(values) do
    keys[#keys + 1] = k
  end
  if #keys == 0 then return nil end
  table.sort(keys)

  local defs = _getVariableDefMap()
  local vars = {}
  local titles = {}
  local categories = {}
  for i = 1, #keys do
    local key = keys[i]
    local meta = defs[key] or defs[key:gsub("^%$", "")]
    vars[key] = values[key]
    if type(meta) == "table" then
      if type(meta.title) == "string" and meta.title ~= "" then titles[key] = meta.title end
      if type(meta.category) == "string" and meta.category ~= "" then categories[key] = meta.category end
    end
  end

  local out = {
    capturedAt = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    source = source or "unknown",
    vars = vars,
  }
  if next(titles) then out.titles = titles end
  if next(categories) then out.categories = categories end
  return out
end

local function getTuningSnapshot(reason)
  local values, source = _getActiveTuningVars()
  if type(values) ~= "table" then return nil end

  local hash = _tuningHash(values)
  if hash ~= tuningSnapshotRuntime.hash or tuningSnapshotRuntime.data == nil or reason == "init" then
    tuningSnapshotRuntime.hash = hash
    tuningSnapshotRuntime.data = _buildTuningSnapshot(values, source)
    return tuningSnapshotRuntime.data
  end

  return nil
end

local function getGForces(basisHint)
  local gx = nil

  if electrics and electrics.values then
    local e = electrics.values
    local function pick(...)
      local t = { ... }
      for i = 1, #t do
        local v = e[t[i]]
        if type(v) == "number" then return v end
      end
      return nil
    end
    gx = pick("gx", "longitudinalG", "g_long", "gLong", "gX", "longG")
  end

  -- Fallback: derive longitudinal g from velocity delta projected on vehicle forward
  local now = os.clock()
  local vel = obj and obj.getVelocity and obj:getVelocity() or nil
  if vel and type(vel.x) == "number" and now then
    if _prevVel and _prevT then
      local dt = now - _prevT
      if dt > 1e-4 then
        local ax = (vel.x - _prevVel.x) / dt
        local ay = (vel.y - _prevVel.y) / dt
        local az = (vel.z - _prevVel.z) / dt
        local basis = basisHint or getVehicleBasis()
        if basis and basis.fwd and not gx then
          gx = (ax * basis.fwd.x + ay * basis.fwd.y + az * basis.fwd.z) / 9.81
        end
      end
    end
    _prevVel = { x = vel.x, y = vel.y, z = vel.z }
    _prevT = now
  end

  return gx
end

local function tryGetMassAndCog()
  local out = { ok = false, massKg = nil, cogWorld = nil, why = nil, method = nil, probe = nil }

  local function hasFn(t, name) return t and type(t[name]) == "function" end

  out.probe = {
    has_v = v ~= nil,
    has_vdata_nodes = v and v.data and v.data.nodes ~= nil,
    has_obj = obj ~= nil,
    has_getNodePosition = hasFn(obj, "getNodePosition"),
    has_getNodeMass = hasFn(obj, "getNodeMass"),
    has_getMass = hasFn(obj, "getMass"),
    has_getCenterOfGravity = hasFn(obj, "getCenterOfGravity"),
    has_getCenterOfMass = hasFn(obj, "getCenterOfMass"),
    has_getCOM = hasFn(obj, "getCOM"),
  }

  -- Best-effort: nodeMass + nodePos
  if out.probe.has_vdata_nodes and out.probe.has_getNodePosition and out.probe.has_getNodeMass then
    local total, sx, sy, sz = 0, 0, 0, 0
    for _, n in pairs(v.data.nodes) do
      if n and n.cid ~= nil then
        local okM, m = pcall(obj.getNodeMass, obj, n.cid)
        if okM and type(m) == "number" and m > 0 then
          local p = obj:getNodePosition(n.cid)
          if p and type(p.x) == "number" then
            total = total + m
            sx, sy, sz = sx + p.x * m, sy + p.y * m, sz + p.z * m
          end
        end
      end
    end
    if total > 0 then
      out.ok = true
      out.massKg = total
      out.cogWorld = { x = sx / total, y = sy / total, z = sz / total }
      out.method = "nodeMass+nodePos"
      return out
    end
  end

  if out.probe.has_getMass then
    local ok, m = pcall(obj.getMass, obj)
    if ok and type(m) == "number" and m > 0 then
      out.massKg = m
      out.method = "obj:getMass"
    end
  end

  local function normCog(p)
    if type(p) == "table" and type(p.x) == "number" and type(p.y) == "number" and type(p.z) == "number" then
      return { x = p.x, y = p.y, z = p.z }
    end
    return nil
  end

  for _, c in ipairs({
    { "getCenterOfGravity", obj and obj.getCenterOfGravity },
    { "getCenterOfMass", obj and obj.getCenterOfMass },
    { "getCOM", obj and obj.getCOM },
  }) do
    local name, fn = c[1], c[2]
    if fn then
      local ok, p = pcall(fn, obj)
      local n = ok and normCog(p) or nil
      if n then
        out.cogWorld = n
        out.method = (out.method or "") .. "+" .. name
        out.ok = (out.massKg ~= nil)
        break
      end
    end
  end

  out.why = "Auto mass/CoG not available (missing getNodeMass or v.data.nodes)"
  return out
end

local function getLiveNodePositions()
  local nodes, missing = {}, {}
  local found = 0

  local nameToCid = buildNameToCidMap()
  local nameToIdx = buildNameToNodeIndexMap()
  local allNodes = (v and v.data and type(v.data.nodes) == "table") and v.data.nodes or nil
  -- _nodeFallbackCache is module-level so it persists between 60 Hz calls;
  -- it is cleared on extension reload / vehicle change.
  local function addUnique(list, v, seen)
    if v == nil then return end
    local k = tostring(v)
    if seen[k] then return end
    seen[k] = true
    list[#list + 1] = v
  end
  local function fallbackCandidatesFor(name)
    local key = tostring(name)
    if _nodeFallbackCache[key] then return _nodeFallbackCache[key] end
    local out, seen = {}, {}
    if allNodes then
      local wantLower = string.lower(key)
      local wantNorm = normName(key)
      for idx, n in pairs(allNodes) do
        if type(n) == "table" and type(n.name) == "string" and n.name ~= "" then
          local nLower = string.lower(n.name)
          local nNorm = normName(n.name)
          if n.name == key or nLower == wantLower or nNorm == wantNorm then
            addUnique(out, n.cid, seen)
            addUnique(out, idx, seen)
          end
        end
      end
    end
    _nodeFallbackCache[key] = out
    return out
  end

  for _, name in ipairs(NODE_NAMES) do
    if obj and obj.getNodePosition then
      local lower = string.lower(name)
      local candidates, seen = {}, {}
      addUnique(candidates, nameToCid[name], seen)
      addUnique(candidates, nameToCid[lower], seen)
      addUnique(candidates, nameToIdx[name], seen)
      addUnique(candidates, nameToIdx[lower], seen)
      if #candidates == 0 then
        local fb = fallbackCandidatesFor(name)
        for i = 1, #fb do addUnique(candidates, fb[i], seen) end
      end

      local p = nil
      for i = 1, #candidates do
        local tryId = candidates[i]
        p = obj:getNodePosition(tryId)
        if p then break end
      end

      if p then
        nodes[name] = { x = p.x, y = p.y, z = p.z }
        found = found + 1
      else
        missing[#missing + 1] = name
      end
    else
      missing[#missing + 1] = name
    end
  end

  return nodes, found, missing
end

local function isLaunchlabCandidate(nodes)
  return (nodes["rx2l"] or nodes["rx2r"])
    and (nodes["rx1l"] or nodes["rx1r"])
    and (nodes["ax4l"] or nodes["ax4r"])
    and (nodes["axshl"] or nodes["axshr"])
end

-- Error handling
local lastCollectorError = nil

local function reportCollectorError(where, err)
  lastCollectorError = string.format("%s: %s", tostring(where), tostring(err))

  -- Send a minimal packet so GE UI can show the error without "no packet".
  sendToGE("onLaunchlabDataCollected", {
    reason = "collector_error",
    collectorError = lastCollectorError,
    vehicleId = (obj and obj.getId and obj:getId()) or -1,

    nodes = {},
    nodesWorld = {},
    missing = {},
    foundNodes = 0,
    isLaunchlabCandidate = false,
    launchlabSel = launchlabSel,

    autoCogOk = false,
    autoCogWhy = "collector_error",
    cogMethod = "collector_error",
    cogProbe = "",
    massKg = nil,
    cogWorld = nil,
    cog = nil,

    localFrameOk = false,
    wheelbase = nil,
    frontWheelRadiusM = nil,
    rearWheelRadiusM = nil,
    frontWheelSpeedMS = nil,
    rearWheelSpeedMS = nil,
    pitchDeg = nil,
    wheelSpeedSource = nil,
    wheelSpeedDebug = nil,
    boostKPa = nil,
    boostSource = nil,
    driveshaftRpm = nil,
    driveshaftRpmSource = nil,
    brakeInput = nil,
    gLong = nil,
    engineRpm = nil,
    gearIndex = nil,
  })
end

local function detectLaunchlabSelSimple(nodesWorld)
  local function have(k) return nodesWorld and nodesWorld[k] ~= nil end
  local function haveAny(list)
    for i = 1, #list do
      if have(list[i]) then return list[i] end
    end
    return nil
  end

  -- Debug: log which key nodes are present
  local dbg = {}
  for _, k in ipairs({"flrx2l","flrx2r","flax4l","flax4r","flrx1l","flrx1r","flaxshl","flaxshr",
    "4LinkUpperLeft","4LinkUpperRight","4LinkLowerLeft","4LinkLowerRight",
    "rx2l","rx2r","axsr1l","axsr1r","rx1l","rx1r","axshl","axshr",
    "axsr1","axsr12","rx12r","ax4l","ax4r","ax3l","ax3r","f6l","f6r"}) do
    if have(k) then dbg[#dbg+1] = k end
  end
  log("I", "launchlab.detect", "nodes present: " .. table.concat(dbg, ", "))

  -- 1. Adjustable4Link external mod (flrx* chassis + flax4*/flaxsh* axle)
  local rtL = have("flrx2l") and have("flax4l") and have("flrx1l") and have("flaxshl")
  local rtR = have("flrx2r") and have("flax4r") and have("flrx1r") and have("flaxshr")
  if rtL or rtR then
    log("I", "launchlab.detect", "MATCH prio1: Adjustable4Link ext (L=" .. tostring(rtL) .. " R=" .. tostring(rtR) .. ")")
    local primary = rtL
      and { method="alias", side="L", rx2="flrx2l", ax4="flax4l", rx1="flrx1l", axsh="flaxshl" }
      or  { method="alias", side="R", rx2="flrx2r", ax4="flax4r", rx1="flrx1r", axsh="flaxshr" }
    if rtL and rtR then
      primary.otherSide = (primary.side == "L")
        and { side="R", rx2="flrx2r", ax4="flax4r", rx1="flrx1r", axsh="flaxshr" }
        or  { side="L", rx2="flrx2l", ax4="flax4l", rx1="flrx1l", axsh="flaxshl" }
    end
    return primary
  end

  -- 2. Race Truck on Back Half Frame (4LinkUpper* chassis + flax4*/flaxsh* axle)
  local bhL = have("4LinkUpperLeft") and have("flax4l") and have("4LinkLowerLeft") and have("flaxshl")
  local bhR = have("4LinkUpperRight") and have("flax4r") and have("4LinkLowerRight") and have("flaxshr")
  if bhL or bhR then
    log("I", "launchlab.detect", "MATCH prio2: BackHalf (L=" .. tostring(bhL) .. " R=" .. tostring(bhR) .. ")")
    local primary = bhL
      and { method="alias", side="L", rx2="4LinkUpperLeft", ax4="flax4l", rx1="4LinkLowerLeft", axsh="flaxshl" }
      or  { method="alias", side="R", rx2="4LinkUpperRight", ax4="flax4r", rx1="4LinkLowerRight", axsh="flaxshr" }
    if bhL and bhR then
      primary.otherSide = (primary.side == "L")
        and { side="R", rx2="4LinkUpperRight", ax4="flax4r", rx1="4LinkLowerRight", axsh="flaxshr" }
        or  { side="L", rx2="4LinkUpperLeft", ax4="flax4l", rx1="4LinkLowerLeft", axsh="flaxshl" }
    end
    return primary
  end

  -- 3. Pro Drag 4-Link: axsr1l/r (with L/R suffix) upper link axle ends
  local pdL = have("rx2l") and have("axsr1l") and have("rx1l") and have("axshl")
  local pdR = have("rx2r") and have("axsr1r") and have("rx1r") and have("axshr")
  if pdL or pdR then
    log("I", "launchlab.detect", "MATCH prio3: ProDrag (L=" .. tostring(pdL) .. " R=" .. tostring(pdR) .. ")")
    local primary = pdL
      and { method="alias", side="L", rx2="rx2l", ax4="axsr1l", rx1="rx1l", axsh="axshl" }
      or  { method="alias", side="R", rx2="rx2r", ax4="axsr1r", rx1="rx1r", axsh="axshr" }
    if pdL and pdR then
      primary.otherSide = (primary.side == "L")
        and { side="R", rx2="rx2r", ax4="axsr1r", rx1="rx1r", axsh="axshr" }
        or  { side="L", rx2="rx2l", ax4="axsr1l", rx1="rx1l", axsh="axshl" }
    end
    return primary
  end

  -- 4. Slammed 4-Link: two upper links (axsr1 right + axsr12 left)
  if have("axsr12") and have("rx12r") then
    local slR = have("rx2r") and have("axsr1") and have("rx1r") and have("axshr")
    local slL = have("rx12r") and have("axsr12") and have("rx1l") and have("axshl")
    if slR or slL then
      local primary = slR
        and { method="alias", side="R", rx2="rx2r", ax4="axsr1", rx1="rx1r", axsh="axshr" }
        or  { method="alias", side="L", rx2="rx12r", ax4="axsr12", rx1="rx1l", axsh="axshl" }
      if slR and slL then
        primary.otherSide = (primary.side == "R")
          and { side="L", rx2="rx12r", ax4="axsr12", rx1="rx1l", axsh="axshl" }
          or  { side="R", rx2="rx2r", ax4="axsr1", rx1="rx1r", axsh="axshr" }
      end
      return primary
    end
  end

  -- 5. AFM 4-Link: single upper link (axsr1, no L/R suffix) on right side only
  if have("axsr1") and have("rx2r") and have("rx1r") and have("axshr")
     and not have("axsr1r") and not have("axsr12") then
    log("I", "launchlab.detect", "MATCH prio5: AFM 4-Link")
    return { method="alias", side="R", rx2="rx2r", ax4="axsr1", rx1="rx1r", axsh="axshr" }
  end

  -- 6. Standard fallback (ax4 + rx2/f6 + rx1 + ax3/axsh)
  local rx2L = haveAny({ "rx2l", "f6ll", "f6l", "f6L" })
  local rx2R = haveAny({ "rx2r", "f6rr", "f6r", "f6R" })
  local axshL = haveAny({ "ax3l", "axshl" })
  local axshR = haveAny({ "ax3r", "axshr" })
  local leftOk = have("rx1l") and (axshL ~= nil) and have("ax4l") and (rx2L ~= nil)
  local rightOk = have("rx1r") and (axshR ~= nil) and have("ax4r") and (rx2R ~= nil)

  local function build(side)
    if side == "L" then
      return { method="alias", side="L", rx1="rx1l", axsh=axshL, ax4="ax4l", rx2=rx2L }
    end
    return { method="alias", side="R", rx1="rx1r", axsh=axshR, ax4="ax4r", rx2=rx2R }
  end

  if leftOk then
    log("I", "launchlab.detect", "MATCH prio6: Standard L (rx2=" .. tostring(rx2L) .. " ax4=ax4l axsh=" .. tostring(axshL) .. ")")
    return build("L")
  end
  if rightOk then
    log("I", "launchlab.detect", "MATCH prio6: Standard R (rx2=" .. tostring(rx2R) .. " ax4=ax4r axsh=" .. tostring(axshR) .. ")")
    return build("R")
  end
  log("W", "launchlab.detect", "NO MATCH - no 4-link detected")
  return nil
end

function M.tryCollectNow(reason)
  if not (v and v.data and obj) then return false end

  local ok, err = pcall(function()
      local nodesWorld, found, missing = getLiveNodePositions()
      local candidate = isLaunchlabCandidate(nodesWorld)

      if not _cachedMc then _cachedMc = tryGetMassAndCog() end
      local mc = _cachedMc
      local basis = getVehicleBasis()
      local pitchDeg = getPitchAngleDeg(basis)
      local rearAxW, frontAxW = getAxleCentersFromWheels(basis)

      local origin = rearAxW
      if not origin then
        local rid = (obj.getRefNodeId and obj:getRefNodeId()) or nil
        origin = (rid and obj.getNodePosition and obj:getNodePosition(rid))
          or (obj.getPosition and obj:getPosition())
          or nil
      end

      -- Ensure +Y is forward by comparing front axle projection
      if basis and origin and frontAxW then
        local vF = vsub(frontAxW, origin)
        local xF = dot(vF, basis.fwd)
        if xF < 0 then
          basis.fwd = { x = -basis.fwd.x, y = -basis.fwd.y, z = -basis.fwd.z }
          basis.right = { x = -basis.right.x, y = -basis.right.y, z = -basis.right.z }
        end
      end

      if not _launchlabSelReady then
        launchlabSel = detectLaunchlabSelSimple(nodesWorld)
        _launchlabSelReady = true
      end

      local nodesLocal = {}
      if basis and origin then
        for name, pW in pairs(nodesWorld) do
          nodesLocal[name] = worldToLocal(pW, origin, basis) or pW
        end
      else
        nodesLocal = nodesWorld
      end

      local cogLocal = nil
      if mc.cogWorld and basis and origin then
        cogLocal = worldToLocal(mc.cogWorld, origin, basis) or mc.cogWorld
      end

      local rearAxL = (rearAxW and basis and origin) and worldToLocal(rearAxW, origin, basis) or nil
      local frontAxL = (frontAxW and basis and origin) and worldToLocal(frontAxW, origin, basis) or nil
      local wb = (rearAxL and frontAxL) and math.abs(frontAxL.y - rearAxL.y) or nil

      local frontWheelRadiusM, rearWheelRadiusM = getFrontRearWheelRadiusM(basis)
      local frontWheelSpeedMS, rearWheelSpeedMS, wheelSpeedSource, wheelSpeedDebug = getFrontRearWheelSpeedMS(basis)
      local driveshaftAngleDeg, dsFromNode, dsToNode = getDriveshaftAngleDeg(nodesWorld, basis, origin)
      local pinionAngleDeg, pinFromNode, pinToNode, pinionSource = getPinionAngleDeg(nodesWorld, basis, origin)
      local boostKPa, boostSource = getBoostKPa()
      local engineRpm = getEngineRpm()
      local gearIndex = getGearIndex()
      local driveshaftRpm, driveshaftRpmSource = getDriveshaftRpm()
      local converterSlipPct = getConverterSlipPct()
      local gLong = getGForces(basis)
      local brakeInput = getBrakeValue()
      local throttleInput, throttleSource = getThrottleValue()
      local rideHeightFrontM, rideHeightRearM, rideHeightFrontNode, rideHeightRearNode = getWheelArchHeightFrontRearM(
        basis, origin, nodesWorld, (launchlabSel and launchlabSel.side) or "L"
      )

      local gbLock = getGearboxLockCoef()
      local suspBeamLen = getResolvedShockBeamLengths()
      local suspBeamPair = getResolvedShockBeamPairs()
      local launchlabBarBeams = resolveLaunchlabBarBeamPairs()
      local launchlabBarPts = getResolvedLaunchlabBarPointsLocal(basis, origin)
      local tuningSnapshot = getTuningSnapshot(reason)
      local nosActive = getNosInfo()
      local payload = {
        nodes = nodesLocal,
        foundNodes = found,
        missing = missing,
        isLaunchlabCandidate = candidate,
        launchlabSel = launchlabSel,

        reason = reason or "tick",
        vehicleId = obj:getId(),

        autoCogOk = mc.ok,
        cogMethod = mc.method,
        massKg = mc.massKg,
        cog = cogLocal,

        localFrameOk = (basis ~= nil and origin ~= nil),
        wheelbase = wb,
        frontWheelRadiusM = frontWheelRadiusM,
        rearWheelRadiusM = rearWheelRadiusM,
        frontWheelSpeedMS = frontWheelSpeedMS,
        rearWheelSpeedMS = rearWheelSpeedMS,
        pitchDeg = pitchDeg,
        wheelSpeedSource = wheelSpeedSource,
        speedMS = getVehicleSpeedMS(),
        driveshaftAngleDeg = driveshaftAngleDeg,
        driveshaftNodes = { from = dsFromNode, to = dsToNode },
        pinionAngleDeg = pinionAngleDeg,
        pinionNodes = { from = pinFromNode, to = pinToNode },
        pinionSource = pinionSource,
        boostKPa = boostKPa,
        boostSource = boostSource,
        driveshaftRpm = driveshaftRpm,
        driveshaftRpmSource = driveshaftRpmSource,
        engineRpm = engineRpm,
        gearIndex = gearIndex,
        converterSlipPct = converterSlipPct,
        gLong = gLong,
        brakeInput = brakeInput,
        throttleInput = throttleInput,
        throttleSource = throttleSource,
        nitrousActive = nosActive,
        rideHeightFrontM = rideHeightFrontM,
        rideHeightRearM = rideHeightRearM,
        rideHeightFrontNode = rideHeightFrontNode,
        rideHeightRearNode = rideHeightRearNode,
        suspBeamLen = suspBeamLen,
        suspBeamPair = suspBeamPair,
        launchlabBarBeams = launchlabBarBeams,
        launchlabBarPts = launchlabBarPts,
        tuningSnapshot = tuningSnapshot,
        transbrake = getTransbrakeValue(),
        transbrakeEngaged = (gbLock == 0),
        gearboxLockCoef = gbLock,
      }

      if VERBOSE_PACKET then
        payload.nodesWorld = nodesWorld
        payload.autoCogWhy = mc.why
        payload.cogProbe = mc.probe
        payload.cogWorld = mc.cogWorld
        payload.wheelSpeedDebug = wheelSpeedDebug
      end

      sendToGE("onLaunchlabDataCollected", payload)
  end)

  if not ok then
    reportCollectorError('tryCollectNow', err)
    return false
  end

  return true
end

function M.onExtensionLoaded()
  shockBeamRuntime.vehId = nil
  shockBeamRuntime.corners = nil
  barBeamRuntime.vehId = nil
  barBeamRuntime.bars = nil
  tuningSnapshotRuntime.hash = nil
  tuningSnapshotRuntime.data = nil
  -- Reset per-vehicle caches so they are rebuilt for the new vehicle
  _cachedMc            = nil
  _launchlabSelReady   = false
  _nosDeviceName       = nil
  _nosUseFallback      = false
  _driveshaftDeviceName = nil
  _driveshaftDeviceAvKey = nil
  _gearboxDeviceName   = nil
  _nodeFallbackCache   = {}
  local mc = tryGetMassAndCog()
  sendToGE("onLaunchlabDataCollected", {
    reason = "collector_loaded",
    foundNodes = 0,
    launchlabSel = nil,
    ax4NeighborhoodL = {},
    ax4NeighborhoodR = {},
    beamCount = 0,
    nodes = {},
    nodesWorld = {},
    missing = {},
    isLaunchlabCandidate = false,
    vehicleId = (obj and obj.getId and obj:getId()) or -1,
    autoCogOk = mc.ok,
    autoCogWhy = mc.why,
    cogMethod = mc.method,
    cogProbe = mc.probe,
    massKg = mc.massKg,
    cogWorld = mc.cogWorld,
    cog = nil,
    localFrameOk = false,
    frontWheelRadiusM = nil,
    rearWheelRadiusM = nil,
    frontWheelSpeedMS = nil,
    rearWheelSpeedMS = nil,
    pitchDeg = nil,
    wheelSpeedSource = nil,
    wheelSpeedDebug = nil,
    boostKPa = nil,
    boostSource = nil,
    driveshaftRpm = nil,
    driveshaftRpmSource = nil,
    brakeInput = nil,
    gLong = nil,
    engineRpm = nil,
    gearIndex = nil,
    converterSlipPct = nil,
    speedMS = getVehicleSpeedMS(),
    tuningSnapshot = getTuningSnapshot("init") or false,
    transbrake = getTransbrakeValue(),
    transbrakeEngaged = (getGearboxLockCoef() == 0),
    gearboxLockCoef = getGearboxLockCoef(),
  })

  M.tryCollectNow("init")
end

-- ═══════════════════════════════════════════════════════════════════════════
-- TRACTION CONTROL SYSTEM  (Anti-Spin + Anti-Wheelie)
-- ═══════════════════════════════════════════════════════════════════════════

-- Config — written by M.setTractionConfig() from GE/UI
local _tc = {
  cfg = {
    -- Anti-Spin
    atcEnabled      = false,
    atcTargetSlip   = 0.10,   -- target rear slip ratio (0.10 = 10%)
    atcAggression   = 0.7,    -- PID proportional gain multiplier 0–1
    atcMinSpeedMps  = 3.0,    -- don't engage below this speed
    atcCutStyle     = "pid",  -- "pid" | "stepped"

    -- Anti-Wheelie
    awlEnabled      = false,
    awlMethod       = "both", -- "pitch" | "wheeldown" | "both"
    awlTargetDeg    = 1.5,    -- pitch angle that triggers (degrees nose-up)
    awlAggression   = 0.8,
    awlMinSpeedMps  = 10.0,
    awlSensDelay    = 0.0,    -- seconds condition must be held before cut triggers (debounce)

    -- Recovery / response
    recoveryRate    = 3.0,    -- throttle recovery speed (units/s when releasing cut)
    attackRate      = 12.0,   -- cut attack speed (units/s when increasing cut)

    -- Output floor
    atcMinThrottle  = 0.25,   -- minimum throttle output during TC cut (0.0–0.90)
  },

  -- PID state
  pid = {
    integral        = 0,
    prevError       = 0,
    derivFiltered   = 0,  -- EMA-filtered derivative (reduces sensor noise)
    cutTarget       = 0,  -- desired cut 0..1
    cutActual       = 0,  -- smoothed actual cut applied
    awlTriggerTimer = 0,  -- debounce timer for AWL (seconds condition held)
  },

  -- Wheel classification cache (rebuilt when wheel count changes)
  wheelCache = {
    frontIdx    = {},
    rearIdx     = {},
    built       = false,
    count       = 0,
  },

  -- Live state sent to UI
  state = {
    atcActive      = false,
    awlActive      = false,
    slipPct        = 0,
    cutPct         = 0,
    pitchDeg       = 0,
    frontDown      = true,
    rearDown       = true,
    speedMps       = 0,
    error          = nil,
  },

  -- Telemetry timer
  sendTimer = 0,
  SEND_INTERVAL = 1 / 10,  -- 10 Hz to UI
  ticks = 0,  -- increments every frame to confirm _tcUpdate is running
}

-- Build front/rear wheel index lists from position relative to CoG
local function _tcBuildWheelCache()
  if not (wheels and type(wheels.wheels) == "table") then return end
  local ww = wheels.wheels
  -- Use pairs() to iterate all wheel entries regardless of indexing scheme.
  -- BeamNG vehicleController.lua uses the same pattern: for _, wi in pairs(wheels.wheels).
  -- Count actual entries for cache-invalidation guard.
  local wCount = (wheels.wheelCount or 0)
  if wCount == _tc.wheelCache.count and _tc.wheelCache.built then return end

  local refId = (obj and obj.getRefNodeId) and obj:getRefNodeId() or nil
  local refW  = (refId and obj and obj.getNodePosition) and obj:getNodePosition(refId) or nil

  local front, rear = {}, {}

  -- Try name-based bucketing first (FL/FR/RL/RR)
  local nameBased = false
  for k, w in pairs(ww) do
    if type(w) == "table" then
      local name = (_wheelName and _wheelName(w)) or ""
      local axle = (_inferAxleFromName and _inferAxleFromName(name)) or nil
      if axle then
        nameBased = true
        if axle == "front" then front[#front+1] = k else rear[#rear+1] = k end
      end
    end
  end

  -- Fallback: split by hub-node Y position (front = higher Y in BeamNG local coords)
  if not nameBased and refW then
    local fwd = nil
    if obj and obj.getDirectionVector then fwd = obj:getDirectionVector() end
    local entries = {}
    for k, w in pairs(ww) do
      if type(w) == "table" then
        local nid = _hubNodeId and _hubNodeId(w) or nil
        if nid and obj and obj.getNodePosition then
          local p = obj:getNodePosition(nid)
          if p and fwd then
            local proj = (p.x - refW.x) * fwd.x + (p.y - refW.y) * fwd.y + (p.z - refW.z) * fwd.z
            entries[#entries+1] = { idx = k, proj = proj }
          end
        end
      end
    end
    table.sort(entries, function(a, b) return a.proj > b.proj end)
    -- Top half = front, bottom half = rear
    local half = math.floor(#entries / 2)
    for i, e in ipairs(entries) do
      if i <= half then front[#front+1] = e.idx else rear[#rear+1] = e.idx end
    end
  end

  -- If still empty, treat all as rear (AWL wheel-lift will be disabled since frontIdx empty)
  if #front == 0 and #rear == 0 then
    for k, w in pairs(ww) do
      if type(w) == "table" then rear[#rear+1] = k end
    end
  elseif #front == 0 and #rear > 0 then
    -- Can't distinguish front/rear — leave frontIdx empty (AWL uses pitch-only)
  elseif #rear == 0 then
    rear = front; front = {}
  end

  _tc.wheelCache.frontIdx = front
  _tc.wheelCache.rearIdx  = rear
  _tc.wheelCache.built    = true
  _tc.wheelCache.count    = wCount
end

-- Check if any wheel in group is down (contact with ground)
local function _tcAnyWheelDown(indices)
  if not (wheels and wheels.wheels) then return true end
  -- Empty list = no data, assume grounded (safe default)
  if not indices or #indices == 0 then return true end
  local ww = wheels.wheels
  for _, i in ipairs(indices) do
    local w = ww[i]
    if w then
      -- BeamNG's own ground-contact check (vehicleController.lua line 339):
      -- contactMaterialID1 is -1 when in air, >= 0 when touching any surface.
      -- contactDepth is NOT reliable (often 0 even on ground on hard surfaces).
      -- downForce uses a smoother and stays > 0 briefly after leaving ground — don't use.
      if type(w.contactMaterialID1) == "number" and w.contactMaterialID1 >= 0 then return true end
    end
  end
  return false
end

-- Get vehicle pitch angle in degrees (positive = nose up)
local function _tcGetPitchDeg()
  -- Forward vector approach: fwd.z is sin(pitch) in BeamNG world space
  if obj and obj.getDirectionVector then
    local fwd = obj:getDirectionVector()
    if fwd and type(fwd.z) == "number" then
      local sinp = math.max(-1.0, math.min(1.0, fwd.z))
      return math.deg(math.asin(sinp))
    end
  end
  -- Quaternion fallback (guard against missing fields)
  if obj and obj.getRotation then
    local q = obj:getRotation()
    if q and type(q.w) == "number" and type(q.x) == "number" then
      local sinp = 2.0 * (q.w * q.y - q.z * q.x)
      sinp = math.max(-1.0, math.min(1.0, sinp))
      return math.deg(math.asin(sinp))
    end
  end
  return 0
end

-- CONFIRMED from BeamNG source (combustionEngine.lua line 733):
-- Engine reads: electrics.values[device.electricsThrottleName] (default = "throttle")
-- input.updateGFX sets electrics.values.throttle = driver_pedal every frame.
-- Our extension's updateGFX runs AFTER input.updateGFX — we can write
-- electrics.values.throttle directly and that is what the engine reads in the physics tick.
local _tcPhysTicks = 0
local _tcCutActual  = 0   -- cut fraction, set by _tcApplyCut
local _tcDriverPedal = 0  -- driver's pedal, sampled BEFORE cut in _tcUpdate

local function _tcApplyCut(cutFraction)
  _tcCutActual = cutFraction
  if cutFraction <= 0.002 then return end
  local maxCut = 1.0 - (_tc.cfg.atcMinThrottle or 0.25)
  local reduced = _tcDriverPedal * (1.0 - math.min(cutFraction, maxCut))
  -- Write to electrics.values.throttle — THIS is what combustionEngine reads.
  -- Done in updateGFX context, after input.updateGFX has set the driver's value.
  if electrics and electrics.values then
    electrics.values.throttle = math.min(electrics.values.throttle or _tcDriverPedal, reduced)
  end
end

-- Main TC update — called every frame from updateGFX
local function _tcUpdate(dt)
  -- Sample the driver's UNTOUCHED pedal from electrics.values.throttle_input.
  -- BeamNG writes throttle_input every frame in input.updateGFX (via inputNameCache).
  -- We never write to throttle_input — only to throttle — so this is always
  -- the driver's actual hw pedal regardless of whether our cut changed throttle or input.throttle.
  _tcDriverPedal = (electrics and electrics.values and electrics.values.throttle_input) or
                   (input and input.throttle) or 0

  local cfg   = _tc.cfg
  local pid   = _tc.pid
  local state = _tc.state

  _tc.ticks = (_tc.ticks or 0) + 1

  -- ── Always update sensor readings ─────────────────────────────────────────
  _tcBuildWheelCache()

  local speedMps = getVehicleSpeedMS() or 0
  state.speedMps = speedMps

  local frontDown = _tcAnyWheelDown(_tc.wheelCache.frontIdx)
  local rearDown  = _tcAnyWheelDown(_tc.wheelCache.rearIdx)
  state.frontDown = frontDown
  state.rearDown  = rearDown

  local pitchDeg = _tcGetPitchDeg()
  state.pitchDeg = pitchDeg

  -- ── Compute slip ratio regardless of enabled state (live sensor, always shown in UI) ─
  -- Use w.lastSlip: BeamNG's own longitudinal slip velocity (m/s) from the physics engine.
  -- This is set every GFX frame via getSlipVelEnergyDownPeakForceDepthMats() and has no
  -- radius calibration error. Dividing by vehicle speed gives a proper slip ratio.
  local rawSlipPct = 0
  if speedMps > 0.5 and wheels and wheels.wheels then
    local ww = wheels.wheels
    local sumSlip, n = 0, 0
    for _, i in ipairs(_tc.wheelCache.rearIdx) do
      local w = ww[i]
      if w and type(w.lastSlip) == "number" then
        -- lastSlip is already signed (positive = spinning faster than ground)
        local s = w.lastSlip
        if s > 0 then sumSlip = sumSlip + s end
        n = n + 1
      end
    end
    if n > 0 then
      local avgSlipMps = sumSlip / n
      local slipRaw = avgSlipMps / speedMps
      -- 1% dead-band for any residual sensor noise
      slipRaw = slipRaw - 0.01
      if slipRaw < 0 then slipRaw = 0 end
      rawSlipPct = slipRaw * 100
    end
  end
  state.slipPct = rawSlipPct

  -- ── Short-circuit when both systems off ───────────────────────────────────
  if not cfg.atcEnabled and not cfg.awlEnabled then
    if pid.cutActual > 0 then
      pid.cutActual = math.max(0, pid.cutActual - cfg.recoveryRate * dt)
    end
    -- Always call _tcApplyCut so override is explicitly released when decay reaches 0.
    _tcApplyCut(pid.cutActual)
    pid.cutTarget   = 0
    state.atcActive = false
    state.awlActive = false
    state.cutPct    = pid.cutActual * 100
    -- fall through to telemetry send (slipPct already set above)
  else

    -- ── Anti-Spin ────────────────────────────────────────────────────────────
    local atcCutWanted = 0
    if cfg.atcEnabled and speedMps >= cfg.atcMinSpeedMps then
      local slip = rawSlipPct / 100
      state.slipPct = rawSlipPct

      local slipError = slip - cfg.atcTargetSlip
      if slipError > 0 then
        if cfg.atcCutStyle == "stepped" then
          atcCutWanted = math.min(1.0, slipError * 5.0 * cfg.atcAggression)
        else
          local Kp = 1.5 * cfg.atcAggression
          local Ki = 0.3 * cfg.atcAggression
          local Kd = 0.05
          -- Clamp prevError to current error on first run to avoid derivative spike.
          if pid.prevError == 0 then pid.prevError = slipError end
          pid.integral = math.max(-0.5, math.min(0.5, pid.integral + slipError * dt))
          local rawDeriv = (slipError - pid.prevError) / (dt > 0 and dt or 0.016)
          -- EMA low-pass filter on derivative: dampens sensor noise without losing response.
          pid.derivFiltered = 0.3 * rawDeriv + 0.7 * pid.derivFiltered
          pid.prevError = slipError
          atcCutWanted  = math.max(0, math.min(1.0, Kp * slipError + Ki * pid.integral + Kd * pid.derivFiltered))
        end
        state.atcActive = true
      else
        pid.integral      = 0
        pid.prevError     = 0
        pid.derivFiltered = 0
        state.atcActive   = false
      end
    else
      state.atcActive = false
    end

    -- ── Anti-Wheelie ─────────────────────────────────────────────────────────
    local awlCutWanted = 0
    if cfg.awlEnabled and speedMps >= cfg.awlMinSpeedMps then
      local triggerPitch = pitchDeg > cfg.awlTargetDeg
      -- Wheel-lift trigger: bara om vi faktiskt har front-hjul indexerade
      local hasFrontWheels = #_tc.wheelCache.frontIdx > 0
      local triggerLift  = hasFrontWheels and
                           (cfg.awlMethod == "both" or cfg.awlMethod == "wheeldown") and
                           (not frontDown)
      local triggerAngle = (cfg.awlMethod == "both" or cfg.awlMethod == "pitch") and triggerPitch

      if triggerLift or triggerAngle then
        -- Debounce: condition must be held for awlSensDelay seconds before cut is allowed.
        pid.awlTriggerTimer = pid.awlTriggerTimer + dt
        if pid.awlTriggerTimer >= (cfg.awlSensDelay or 0) then
          local excess = 0
          if triggerLift then
            -- Base 0.6 + pitch-proportional increase, both scaled by aggression.
            -- Previously: 0.6 was outside the aggression multiply → 60% cut even at low aggression. Fixed.
            excess = (0.6 + (pitchDeg - cfg.awlTargetDeg) * 0.04) * cfg.awlAggression
          else
            excess = (pitchDeg - cfg.awlTargetDeg) * 0.06 * cfg.awlAggression
          end
          awlCutWanted = math.max(0, math.min(1.0, excess))
          state.awlActive = true
        end
        -- while timer is still accumulating: don't cut yet, don't clear awlActive either
      else
        pid.awlTriggerTimer = 0
        state.awlActive = false
      end
    else
      state.awlActive = false
    end

    -- ── Combine, slew, apply ──────────────────────────────────────────────────
    pid.cutTarget = math.max(atcCutWanted, awlCutWanted)
    if pid.cutTarget > pid.cutActual then
      pid.cutActual = math.min(pid.cutTarget, pid.cutActual + cfg.attackRate * dt)
    else
      pid.cutActual = math.max(pid.cutTarget, pid.cutActual - cfg.recoveryRate * dt)
    end
    state.cutPct = pid.cutActual * 100
    -- Always call _tcApplyCut so cut=0 explicitly releases the override.
    _tcApplyCut(pid.cutActual)

  end -- if disabled

  -- ── Send state to GE ~10 Hz (always, so UI gets live sensor data) ─────────
  _tc.sendTimer = (_tc.sendTimer or 0) + dt
  if _tc.sendTimer >= _tc.SEND_INTERVAL then
    _tc.sendTimer = 0
    sendToGE("onLaunchlabTCState", {
      atcActive  = state.atcActive,
      awlActive  = state.awlActive,
      slipPct    = math.floor(state.slipPct * 10 + 0.5) / 10,
      cutPct     = math.floor(state.cutPct * 10 + 0.5) / 10,
      cutTarget  = math.floor((_tc.pid.cutTarget or 0) * 100 + 0.5),
      pitchDeg   = math.floor(state.pitchDeg * 100 + 0.5) / 100,
      frontDown  = state.frontDown,
      rearDown   = state.rearDown,
      speedMps   = math.floor(state.speedMps * 10 + 0.5) / 10,
      snapPedal  = math.floor(((electrics and electrics.values and electrics.values.throttle_input) or 0) * 100 + 0.5),
      physTicks  = _tcPhysTicks,
      ticks      = _tc.ticks,
      err        = state.error,
    })
  end
end

-- Public API: receive config from GE
function M.setTractionConfig(jsonStr)
  if type(jsonStr) ~= "string" then return end
  local ok, data = pcall(jsonDecode, jsonStr)
  if not ok or type(data) ~= "table" then return end
  local c = _tc.cfg
  local wasAtcEnabled = c.atcEnabled
  if data.atcEnabled      ~= nil then c.atcEnabled     = not not data.atcEnabled end
  if data.atcTargetSlip   ~= nil then c.atcTargetSlip  = math.max(0.01, math.min(0.8, tonumber(data.atcTargetSlip) or c.atcTargetSlip)) end
  if data.atcAggression   ~= nil then c.atcAggression  = math.max(0.0,  math.min(1.0, tonumber(data.atcAggression) or c.atcAggression)) end
  if data.atcMinSpeedMps  ~= nil then c.atcMinSpeedMps = math.max(0.0,  tonumber(data.atcMinSpeedMps) or c.atcMinSpeedMps) end
  if data.atcCutStyle     ~= nil then c.atcCutStyle    = (data.atcCutStyle == "stepped") and "stepped" or "pid" end
  if data.awlEnabled      ~= nil then c.awlEnabled     = not not data.awlEnabled end
  if data.awlMethod       ~= nil then c.awlMethod      = (data.awlMethod == "pitch" or data.awlMethod == "wheeldown") and data.awlMethod or "both" end
  if data.awlTargetDeg    ~= nil then c.awlTargetDeg   = math.max(0.1,  math.min(30.0, tonumber(data.awlTargetDeg) or c.awlTargetDeg)) end
  if data.awlAggression   ~= nil then c.awlAggression  = math.max(0.0,  math.min(1.0, tonumber(data.awlAggression) or c.awlAggression)) end
  if data.awlMinSpeedMps  ~= nil then c.awlMinSpeedMps = math.max(0.0,  tonumber(data.awlMinSpeedMps) or c.awlMinSpeedMps) end
  if data.awlSensDelay    ~= nil then c.awlSensDelay   = math.max(0.0,  math.min(0.5, tonumber(data.awlSensDelay) or c.awlSensDelay)) end
  if data.recoveryRate    ~= nil then c.recoveryRate   = math.max(0.1,  math.min(20.0, tonumber(data.recoveryRate) or c.recoveryRate)) end
  if data.attackRate      ~= nil then c.attackRate     = math.max(1.0,  math.min(50.0, tonumber(data.attackRate)   or c.attackRate))   end
  if data.atcMinThrottle  ~= nil then c.atcMinThrottle = math.max(0.0,  math.min(0.90, tonumber(data.atcMinThrottle) or c.atcMinThrottle)) end
  -- Reset PID only when ATC transitions from disabled → enabled.
  -- Slider changes while TC is running must NOT touch PID state:
  -- resetting integral/derivFiltered mid-burn causes cut to drop to 0 if slip
  -- happens to be at or below target at that moment (TC deactivation path fires).
  -- Off → On naturally resets PID here, which is the correct clean-start behavior.
  if not wasAtcEnabled and c.atcEnabled then
    _tc.pid.integral      = 0
    _tc.pid.prevError     = 0
    _tc.pid.derivFiltered = 0
  end
end

-- ═══════ LAUNCHLAB TRANSBRAKE ════════════════════════════════════════════
local _llTB = {
  state     = { active = false },
  bump      = { time = 0.1, timer = 0 },  -- bump duration (s) and countdown
  sendTimer = 0, SEND_INTERVAL = 1 / 15,
  prevShouldLock = nil,  -- edge-trigger: only call setLock on change
}
-- onDown/onUp in launchlab.json (ctx:"vlua") calls setLLTBState directly in vehicle Lua
function M.setLLTBState(active)
  _llTB.state.active = active == true
  if not _llTB.state.active then _llTB.bump.timer = 0 end  -- cancel bump on release
end
-- Called by ll_bump onDown (ctx:"vlua")
function M.llBumpPress()
  if _llTB.state.active and _llTB.bump.timer <= 0 then
    _llTB.bump.timer = _llTB.bump.time
    _llTB.prevShouldLock = nil  -- force setLock(false) on next frame
  end
end
function M.setLLTBBumpTime(t)
  _llTB.bump.time = math.max(0.02, math.min(1.0, tonumber(t) or 0.1))
end
local function _llTBUpdate(dt)
  -- Bump timer countdown
  if _llTB.bump.timer > 0 then
    _llTB.bump.timer = math.max(0, _llTB.bump.timer - dt)
  end
  local bumping    = _llTB.bump.timer > 0
  local shouldLock = _llTB.state.active and not bumping

  -- Gearbox detection
  local gb = nil
  if _gearboxDeviceName and powertrain and powertrain.getDevice then
    gb = powertrain.getDevice(_gearboxDeviceName)
    if not (gb and gb.setLock) then _gearboxDeviceName = nil; gb = nil end
  end
  if not gb and powertrain and powertrain.getDevice then
    for _, name in ipairs({ "gearbox", "mainGearbox", "gearbox_1" }) do
      local d = powertrain.getDevice(name)
      if d and d.setLock then _gearboxDeviceName = name; gb = d; break end
    end
  end

  -- Edge-triggered setLock: only call when desired state changes.
  -- This lets vehicles with their own bump controllers (e.g. bumpbox) work
  -- without us fighting them every frame.
  if gb then
    if shouldLock ~= _llTB.prevShouldLock then
      _llTB.prevShouldLock = shouldLock
      gb:setLock(shouldLock)
    end
  elseif shouldLock and electrics and electrics.values then
    electrics.values.brake = 1.0
  end
  _llTB.sendTimer = (_llTB.sendTimer or 0) + (dt or 0)
  if _llTB.sendTimer >= _llTB.SEND_INTERVAL then
    _llTB.sendTimer = 0
    sendToGE("onLaunchlabLLTBState", { active = _llTB.state.active, bumping = bumping })
  end
end

-- ═══════════════════════════════════════════════════════════════════════════
-- TWO-STEP LAUNCH CONTROL
-- Uses engine:setTempRevLimiter (BeamNG:s inbyggda rev limiter, same as SGR mod)
-- to hold RPM at launchRPM while transbrake is engaged + WOT + stationary.
-- ═══════════════════════════════════════════════════════════════════════════
local _rpm2av = math.pi / 30  -- RPM → rad/s (angular velocity)
local _ts = {
  cfg = {
    enabled    = true,
    launchRPM  = 4500,   -- target RPM to hold (RPM)
  },
  state = {
    engaged  = false,  -- transbrake+WOT condition met
    active   = false,  -- rev limiter currently active
    rpmNow   = 0,
    cutPct   = 0,
  },
  engine       = nil,   -- cached engine powertrain device
  sendTimer    = 0,
  SEND_INTERVAL = 1 / 15,
}

local function _tsGetEngine()
  if _ts.engine then return _ts.engine end
  if not (powertrain and powertrain.getDevice) then return nil end
  for _, name in ipairs({ "mainEngine", "engine", "engine_1" }) do
    local d = powertrain.getDevice(name)
    if d and d.setTempRevLimiter then _ts.engine = d; return d end
  end
  if powertrain and powertrain.getDevices then
    for _, d in pairs(powertrain.getDevices() or {}) do
      if d and d.setTempRevLimiter then _ts.engine = d; return d end
    end
  end
  return nil
end

local function _tsResetLimiter()
  local eng = _tsGetEngine()
  if eng then eng:resetTempRevLimiter() end
end

local function _tsUpdate(dt)
  local cfg   = _ts.cfg
  local state = _ts.state

  if not cfg.enabled then
    if state.active then _tsResetLimiter() end
    state.engaged = false
    state.active  = false
    state.cutPct  = 0
    return
  end

  local rpmNow   = (electrics and electrics.values and electrics.values.rpm) or 0
  local pedal    = (electrics and electrics.values and electrics.values.throttle_input) or 0

  -- Transbrake detection
  local tbVal = 0
  if electrics and electrics.values then
    local ev = electrics.values
    tbVal = ev.transbrake or ev.transBrake or ev.transbrakeInput or ev.transBrakeInput or 0
    if type(tbVal) == "boolean" then tbVal = tbVal and 1 or 0 end
    tbVal = tonumber(tbVal) or 0
  end

  local tbActive = tbVal >= 0.5 or _llTB.state.active
  local wot      = pedal >= 0.95

  state.rpmNow = rpmNow

  if not (tbActive and wot) then
    if state.engaged then _tsResetLimiter() end
    state.engaged = false
    state.active  = false
    state.cutPct  = 0
    return
  end

  -- Conditions met: prime the limiter every frame (same as SGR).
  -- setTempRevLimiter is a cap — harmless below target, fires immediately when RPM hits it.
  state.engaged = true
  local eng = _tsGetEngine()
  if eng then
    eng:setTempRevLimiter(cfg.launchRPM * _rpm2av)
    state.active = rpmNow >= cfg.launchRPM
    state.cutPct = state.active and 100 or 0
  end
end

function M.setTwoStepConfig(jsonStr)
  if type(jsonStr) ~= "string" then return end
  local ok, data = pcall(jsonDecode, jsonStr)
  if not ok or type(data) ~= "table" then return end
  local c = _ts.cfg
  if data.enabled   ~= nil then c.enabled   = not not data.enabled end
  if data.launchRPM ~= nil then
    c.launchRPM = math.max(1000, math.min(12000, tonumber(data.launchRPM) or c.launchRPM))
  end
  -- Reset cached engine so it's re-looked up on next update (handles vehicle reload)
  _ts.engine = nil
end

-- ═══════════════════════════════════════════════════════════════════════════

function M.update(dt)
  -- electrics.values.throttle is set every GFX frame by input.updateGFX.
  -- That value persists for all physics sub-steps (read every updateTorque call).
  -- We don't need to repeat the write per physics tick — everything is done in updateGFX.
  _tcPhysTicks = _tcPhysTicks + 1
end

function M.updateGFX(dt)
  -- ── LaunchLab Transbrake — runs first: applies hold brake + sets active flag
  --    which _tsUpdate reads to detect transbrake engagement ──────────────
  if not pcall(_llTBUpdate, dt) then _llTB.state.active = false end

  -- ── Two-step launch control — runs before TC so RPM limiter cut is applied
  --    before the TC system reads electrics.values.throttle ──────────────
  local tsOk, tsErr = pcall(_tsUpdate, dt)
  if not tsOk then
    _ts.state.engaged = false
    _ts.state.active  = false
    _ts.state.cutPct  = 0
  end

  -- Send two-step telemetry to GE at 15 Hz
  _ts.sendTimer = (_ts.sendTimer or 0) + (dt or 0)
  if _ts.sendTimer >= _ts.SEND_INTERVAL then
    _ts.sendTimer = 0
    sendToGE("onLaunchlabTwoStepState", {
      engaged  = _ts.state.engaged,
      active   = _ts.state.active,
      rpmNow   = _ts.state.rpmNow,
      cutPct   = _ts.state.cutPct,
      launchRPM = _ts.cfg.launchRPM,
      enabled  = _ts.cfg.enabled,
    })
  end

  -- ── Traction Control System — runs AFTER two-step so TC sees already-reduced throttle ──
  local tcOk, tcErr = pcall(_tcUpdate, dt)
  if not tcOk then
    _tc.state.error = tostring(tcErr)
    -- On error, ensure no cut is held (input.throttle untouched = driver's pedal)
    sendToGE("onLaunchlabTCState", {
      ticks = _tc.ticks or 0,
      err   = _tc.state.error,
      speedMps = 0, slipPct = 0, cutPct = 0, pitchDeg = 0,
      frontDown = true, rearDown = true,
      atcActive = false, awlActive = false,
    })
  end

  local ok, err = pcall(function()
      local now = os.clock() or 0
      if (now - (collectTimer or 0)) < COLLECT_INTERVAL then return end
      collectTimer = now
      M.tryCollectNow("updateGFX")
  end)
  if not ok then
    reportCollectorError('updateGFX', err)
  end
end

-- Enable/disable heavy debug fields in the packet.
function M.setVerbosePacket(enabled)
  VERBOSE_PACKET = not not enabled
end

-- Set update interval in seconds (clamped). Lower = higher Hz.
function M.setCollectInterval(sec)
  if type(sec) ~= "number" then return end
  -- Clamp to sane bounds to avoid accidental spam
  if sec < 0.01 then sec = 0.01 end
  if sec > 1.0 then sec = 1.0 end
  COLLECT_INTERVAL = sec
end

-- Run-on-demand suspension beam detection and send result to GE debug.
function M.detectSuspensionBeams()
  local ok, resultOrErr = pcall(detectSuspensionBeams)
  if not ok then
    sendToGE("onLaunchlabBeamDetect", {
      ok = false,
      error = tostring(resultOrErr),
      vehicleId = (obj and obj.getId and obj:getId()) or -1,
    })
    return nil
  end
  local result = resultOrErr or {}
  sendToGE("onLaunchlabBeamDetect", {
    ok = true,
    vehicleId = (obj and obj.getId and obj:getId()) or -1,
    result = result,
  })
  return result
end

-- Run-on-demand 4-link bar beam detection and send result to GE debug.
function M.detectLaunchlabBarBeams()
  local ok, resultOrErr = pcall(detectLaunchlabBarBeams)
  if not ok then
    sendToGE("onLaunchlabBarBeamDetect", {
      ok = false,
      error = tostring(resultOrErr),
      vehicleId = (obj and obj.getId and obj:getId()) or -1,
    })
    return nil
  end
  local result = resultOrErr or {}
  sendToGE("onLaunchlabBarBeamDetect", {
    ok = true,
    vehicleId = (obj and obj.getId and obj:getId()) or -1,
    result = result,
  })
  return result
end

-- Set optional fallback node names for ride height.
-- Primary remains hardcoded to fc11l/q9l unless changed here.
function M.setRideHeightNodeHints(frontPrimary, rearPrimary, frontFallback, rearFallback)
  local fp = sanitizeNodeName(frontPrimary)
  local rp = sanitizeNodeName(rearPrimary)
  local ff = sanitizeNodeName(frontFallback)
  local rf = sanitizeNodeName(rearFallback)
  if fp then RIDE_HEIGHT_HINTS.frontPrimary = fp end
  if rp then RIDE_HEIGHT_HINTS.rearPrimary = rp end
  RIDE_HEIGHT_HINTS.frontFallback = ff
  RIDE_HEIGHT_HINTS.rearFallback = rf
end

return M
