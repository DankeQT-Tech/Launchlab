-- Author: DankeQT

local worldToLocal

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

local function buildAx4Neighborhood(ax4Name, basis, origin)
  -- Returns small array of strings: "d=<depth> <name> y=<in> z=<in>"
  local idByName = buildNodeNameToIdCompat()
  if not idByName then return {} end
  local startId = idByName[ax4Name]
  if not startId then return {} end

  local maxDepth = 2
  local maxOut = 25
  local out = {}

  local q = { { id = startId, d = 0 } }
  local seen = { [startId] = true }

  while #q > 0 and #out < maxOut do
    local cur = table.remove(q, 1)
    if cur.d > 0 then
      local name = nodeNameById(cur.id) or ("#" .. tostring(cur.id))
      local pW = obj:getNodePosition(cur.id)
      local pL = (pW and basis and origin) and worldToLocal(pW, origin, basis) or nil
      if pL then
        local yIn = pL.y / IN_TO_M
        local zIn = pL.z / IN_TO_M
        out[#out + 1] = string.format("d=%d %s  y=%.3f  z=%.3f", cur.d, tostring(name), yIn, zIn)
      else
        out[#out + 1] = string.format("d=%d %s", cur.d, tostring(name))
      end
    end

    if cur.d < maxDepth then
      for nid, _ in pairs(neighborsOf(cur.id)) do
        if not seen[nid] then
          seen[nid] = true
          q[#q + 1] = { id = nid, d = cur.d + 1 }
        end
      end
    end
  end

  return out
end

local M = {}
local fourlinkSel = nil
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

local function bfsCandidates(startId, maxDepth)
  local q = { { id = startId, d = 0 } }
  local seen = { [startId] = true }
  local out = {}
  while #q > 0 do
    local cur = table.remove(q, 1)
    out[#out + 1] = cur.id
    if cur.d < maxDepth then
      for nid, _ in pairs(neighborsOf(cur.id)) do
        if not seen[nid] then
          seen[nid] = true
          q[#q + 1] = { id = nid, d = cur.d + 1 }
        end
      end
    end
  end
  return out
end

local function bestUpperChassisFromAx4(ax4Name, rx1Name, basis, origin)
  if not (obj and obj.getNodePosition and basis and origin) then return nil end

  local idByName = buildNodeNameToIdCompat()
  if not idByName then return nil end
  local ax4Id = idByName[ax4Name]
  if not ax4Id then return nil end

  local rx1Id = rx1Name and idByName[rx1Name] or nil
  local rx1W = rx1Id and obj:getNodePosition(rx1Id) or nil
  local ax4W = obj:getNodePosition(ax4Id)
  if not (rx1W and ax4W) then return nil end

  local rx1L = worldToLocal(rx1W, origin, basis)
  local ax4L = worldToLocal(ax4W, origin, basis)
  if not (rx1L and ax4L) then return nil end

  local bestName, bestW, bestScore = nil, nil, math.huge
  local ids = bfsCandidates(ax4Id, 2) -- allow an intermediate node
  for i = 1, #ids do
    local nid = ids[i]
    if nid ~= ax4Id then
      local nName = nodeNameById(nid)
      if nName and nName ~= ax4Name then
        local pW = obj:getNodePosition(nid)
        local pL = pW and worldToLocal(pW, origin, basis) or nil
        if pL then
          -- Prefer chassis-side: local.y close to rx1 mount, not to axle mount; and above rx1
          local dyCh = math.abs(pL.y - rx1L.y)
          local dyAx = math.abs(pL.y - ax4L.y)
          local dzUp = pL.z - rx1L.z

          -- Also prefer nodes that are NOT on axle: dyAx should be larger than ~0.08
          local axlePenalty = (dyAx < 0.08) and (0.5 + (0.08 - dyAx) * 10) or 0

          local score = dyCh + axlePenalty + (dzUp < 0.03 and 1.0 or 0) + math.abs(pL.x) * 0.05
          if dyCh < 0.25 and dzUp > 0.01 and score < bestScore then
            bestScore = score
            bestName = nName
            bestW = pW
          end
        end
      end
    end
  end

  return bestName, bestW
end

local function pickRx2Alias(nodesWorld, side)
  -- quick alias list for upper chassis mount
  local aliasesL = { "rx2l", "f6ll", "f6l", "f6L" }
  local aliasesR = { "rx2r", "f6rr", "f6r", "f6R" }
  local list = (side == "L") and aliasesL or aliasesR
  for i = 1, #list do
    local k = list[i]
    if nodesWorld and nodesWorld[k] then return k end
  end
  return nil
end

local function detect4linkSel(nodesWorld, basis, origin)
  local function have(name) return nodesWorld and nodesWorld[name] ~= nil end
  local left = have("rx1l") and have("axshl") and have("ax4l")
  local right = have("rx1r") and have("axshr") and have("ax4r")

  local function build(side)
    if side == "L" then
      local rx2 = pickRx2Alias(nodesWorld, "L")
      if not rx2 then
        local candName, candW = bestUpperChassisFromAx4("ax4l", "rx1l", basis, origin)
        if candName and candW then
          nodesWorld[candName] = candW
          rx2 = candName
        else
          return nil
        end
      end
      return { method = "auto", side = "L", rx1 = "rx1l", axsh = "axshl", ax4 = "ax4l", rx2 = rx2 }
    end

    local rx2 = pickRx2Alias(nodesWorld, "R")
    if not rx2 then
      local candName, candW = bestUpperChassisFromAx4("ax4r", "rx1r", basis, origin)
      if candName and candW then
        nodesWorld[candName] = candW
        rx2 = candName
      else
        return nil
      end
    end
    return { method = "auto", side = "R", rx1 = "rx1r", axsh = "axshr", ax4 = "ax4r", rx2 = rx2 }
  end

  local sel = nil
  if left then sel = build("L") end
  if not sel and right then sel = build("R") end
  return sel
end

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
      local norm = string.lower(tostring(n.name)):gsub("%s+", ""):gsub("[^%w_]", "")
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
      local norm = string.lower(tostring(n.name)):gsub("%s+", ""):gsub("[^%w_]", "")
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
      local s = string.lower(k):gsub("%s+", ""):gsub("[^%w_]", "")
      out[s] = true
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
    local n1 = string.lower(tostring(b.n1 or "")):gsub("%s+", ""):gsub("[^%w_]", "")
    local n2 = string.lower(tostring(b.n2 or "")):gsub("%s+", ""):gsub("[^%w_]", "")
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

    local n1 = string.lower(tostring(b.n1 or "")):gsub("%s+", ""):gsub("[^%w_]", "")
    local n2 = string.lower(tostring(b.n2 or "")):gsub("%s+", ""):gsub("[^%w_]", "")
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

local function detect4LinkBarBeams()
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

local function resolve4LinkBarBeamPairs()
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

local function getResolved4LinkBarPointsLocal(basis, origin)
  if not (basis and origin and obj and obj.getNodePosition) then return nil end
  local bars = resolve4LinkBarBeamPairs()
  if type(bars) ~= "table" then return nil end
  local function toLocal(pWorld)
    if not (pWorld and origin and basis) then return nil end
    local dv = vsub(pWorld, origin)
    return { x = dot(dv, basis.right), y = dot(dv, basis.fwd), z = dot(dv, basis.up) }
  end

  local function normName(s)
    return string.lower(tostring(s or "")):gsub("%s+", ""):gsub("[^%w_]", "")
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
    local upperSet = namesToIdSet(nameToCid, cfg.upper)
    local lowerSet = namesToIdSet(nameToCid, cfg.lower)
    local upperNames = namesToNameSet(cfg.upper)
    local lowerNames = namesToNameSet(cfg.lower)
    local best = nil
    local bestScore = -1
    for i = 1, #catalog do
      local b = catalog[i]
      local u1 = upperSet[b.id1] ~= nil
      local u2 = upperSet[b.id2] ~= nil
      local l1 = lowerSet[b.id1] ~= nil
      local l2 = lowerSet[b.id2] ~= nil
      local direct = (u1 and l2) or (u2 and l1)
      local n1 = string.lower(tostring(b.n1 or "")):gsub("%s+", ""):gsub("[^%w_]", "")
      local n2 = string.lower(tostring(b.n2 or "")):gsub("%s+", ""):gsub("[^%w_]", "")
      local upLoByName = (upperNames[n1] and lowerNames[n2]) or (upperNames[n2] and lowerNames[n1])
      local hasUpper = (u1 or u2 or upperNames[n1] or upperNames[n2]) and true or false
      local hasLower = (l1 or l2 or lowerNames[n1] or lowerNames[n2]) and true or false
      local strongFallback = hasUpper and hasLower and b.shockLike
      if direct or upLoByName or strongFallback then
        local score = (direct and 5 or (upLoByName and 3 or 2)) + (b.shockLike and 2 or 0)
        if score > bestScore then
          bestScore = score
          best = b
        end
      end
    end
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
  if obj and obj.getVelocity then
    local v = obj:getVelocity()
    if v and v.x then
      return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    end
  end
  if obj and obj.getVelocityVector then
    local v = obj:getVelocityVector()
    if v and v.x then
      return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    end
  end
  return nil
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

local function getGearboxLockCoef()
  -- Try common names first
  if powertrain and powertrain.getDevice then
    for _, name in ipairs({ "gearbox", "mainGearbox", "gearbox_1" }) do
      local gb = powertrain.getDevice(name)
      if gb and gb.lockCoef ~= nil then return gb.lockCoef end
    end
  end

  -- Fallback: scan all devices for a lockCoef field
  if powertrain and powertrain.getDevices then
    local devs = powertrain.getDevices()
    if devs then
      for _, d in pairs(devs) do
        if d and d.lockCoef ~= nil then return d.lockCoef end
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
        if rpm then return rpm, "device:" .. tostring(name) .. "." .. tostring(avKey) end
      end
    end
  end

  if powertrain and powertrain.getDevices then
    local devs = powertrain.getDevices()
    if type(devs) == "table" then
      local bestScore, bestRpm, bestSrc = -1e9, nil, nil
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
              end
            end
          end
        end
      end
      if bestRpm ~= nil then return bestRpm, bestSrc end

      bestScore, bestRpm, bestSrc = -1e9, nil, nil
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
              end
            end
          end
        end
      end
      if bestRpm ~= nil then return bestRpm, bestSrc end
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

local function getGForces()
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
        local basis = getVehicleBasis()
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
  local fallbackCache = {}
  local function addUnique(list, v, seen)
    if v == nil then return end
    local k = tostring(v)
    if seen[k] then return end
    seen[k] = true
    list[#list + 1] = v
  end
  local function normName(s)
    return string.lower(tostring(s or "")):gsub("%s+", ""):gsub("[^%w_]", "")
  end
  local function fallbackCandidatesFor(name)
    local key = tostring(name)
    if fallbackCache[key] then return fallbackCache[key] end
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
    fallbackCache[key] = out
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
      local fb = fallbackCandidatesFor(name)
      for i = 1, #fb do addUnique(candidates, fb[i], seen) end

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

local function is4linkCandidate(nodes)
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
  sendToGE("on4linkDataCollected", {
    reason = "collector_error",
    collectorError = lastCollectorError,
    vehicleId = (obj and obj.getId and obj:getId()) or -1,

    nodes = {},
    nodesWorld = {},
    missing = {},
    foundNodes = 0,
    is4linkCandidate = false,
    fourlinkSel = fourlinkSel,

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

local function detect4linkSelSimple(nodesWorld)
  local function have(k) return nodesWorld and nodesWorld[k] ~= nil end
  local function haveAny(list)
    for i = 1, #list do
      if have(list[i]) then return list[i] end
    end
    return nil
  end

  local rx2L = haveAny({ "rx2l", "f6ll", "f6l", "f6L" })
  local rx2R = haveAny({ "rx2r", "f6rr", "f6r", "f6R" })
  local leftOk = have("rx1l") and have("axshl") and have("ax4l") and (rx2L ~= nil)
  local rightOk = have("rx1r") and have("axshr") and have("ax4r") and (rx2R ~= nil)

  local function build(side)
    if side == "L" then
      return { method="alias", side="L", rx1="rx1l", axsh="axshl", ax4="ax4l", rx2=rx2L }
    end
    return { method="alias", side="R", rx1="rx1r", axsh="axshr", ax4="ax4r", rx2=rx2R }
  end

  if leftOk then return build("L") end
  if rightOk then return build("R") end
  return nil
end

function M.tryCollectNow(reason)
  if not (v and v.data and obj) then return false end

  local ok, err = pcall(function()
      local nodesWorld, found, missing = getLiveNodePositions()
      local candidate = is4linkCandidate(nodesWorld)

      local mc = tryGetMassAndCog()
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

      fourlinkSel = detect4linkSelSimple(nodesWorld)

      -- Resolve 4-link selection (rx2 may be renamed to f6 on some mods)
      local function have(k) return nodesWorld[k] ~= nil end
      local function pickRx2(side)
        local list = (side == "L") and { "rx2l", "f6ll", "f6l", "f6L" } or { "rx2r", "f6rr", "f6r", "f6R" }
        for i = 1, #list do
          if have(list[i]) then return list[i] end
        end
        return nil
      end
      local rx2L = pickRx2("L")
      local rx2R = pickRx2("R")
      if have("rx1l") and have("axshl") and have("ax4l") and rx2L then
        fourlinkSel = { method="alias", side="L", rx1="rx1l", axsh="axshl", ax4="ax4l", rx2=rx2L }
      elseif have("rx1r") and have("axshr") and have("ax4r") and rx2R then
        fourlinkSel = { method="alias", side="R", rx1="rx1r", axsh="axshr", ax4="ax4r", rx2=rx2R }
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
      local gLong = getGForces()
      local brakeInput = getBrakeValue()
      local throttleInput, throttleSource = getThrottleValue()
      local rideHeightFrontM, rideHeightRearM, rideHeightFrontNode, rideHeightRearNode = getWheelArchHeightFrontRearM(
        basis, origin, nodesWorld, (fourlinkSel and fourlinkSel.side) or "L"
      )

      local gbLock = getGearboxLockCoef()
      local suspBeamLen = getResolvedShockBeamLengths()
      local suspBeamPair = getResolvedShockBeamPairs()
      local fourlinkBarBeams = resolve4LinkBarBeamPairs()
      local fourlinkBarPts = getResolved4LinkBarPointsLocal(basis, origin)
      local tuningSnapshot = getTuningSnapshot(reason)
      local payload = {
        nodes = nodesLocal,
        foundNodes = found,
        missing = missing,
        is4linkCandidate = candidate,
        fourlinkSel = fourlinkSel,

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
        rideHeightFrontM = rideHeightFrontM,
        rideHeightRearM = rideHeightRearM,
        rideHeightFrontNode = rideHeightFrontNode,
        rideHeightRearNode = rideHeightRearNode,
        suspBeamLen = suspBeamLen,
        suspBeamPair = suspBeamPair,
        fourlinkBarBeams = fourlinkBarBeams,
        fourlinkBarPts = fourlinkBarPts,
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

      sendToGE("on4linkDataCollected", payload)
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
  local mc = tryGetMassAndCog()
  sendToGE("on4linkDataCollected", {
    reason = "collector_loaded",
    foundNodes = 0,
    fourlinkSel = nil,
    ax4NeighborhoodL = {},
    ax4NeighborhoodR = {},
    beamCount = 0,
    nodes = {},
    nodesWorld = {},
    missing = {},
    is4linkCandidate = false,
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

function M.updateGFX(dt)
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
    sendToGE("on4linkBeamDetect", {
      ok = false,
      error = tostring(resultOrErr),
      vehicleId = (obj and obj.getId and obj:getId()) or -1,
    })
    return nil
  end
  local result = resultOrErr or {}
  sendToGE("on4linkBeamDetect", {
    ok = true,
    vehicleId = (obj and obj.getId and obj:getId()) or -1,
    result = result,
  })
  return result
end

-- Run-on-demand 4-link bar beam detection and send result to GE debug.
function M.detect4LinkBarBeams()
  local ok, resultOrErr = pcall(detect4LinkBarBeams)
  if not ok then
    sendToGE("on4linkBarBeamDetect", {
      ok = false,
      error = tostring(resultOrErr),
      vehicleId = (obj and obj.getId and obj:getId()) or -1,
    })
    return nil
  end
  local result = resultOrErr or {}
  sendToGE("on4linkBarBeamDetect", {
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
