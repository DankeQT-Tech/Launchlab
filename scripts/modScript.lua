local function setManualUnload()
  if type(setExtensionUnloadMode) ~= "function" then
    return
  end
  pcall(setExtensionUnloadMode, "fourlinkProcessor", "manual")
end

local function loadProcessor()
  if not (extensions and type(extensions.load) == "function") then
    return
  end
  pcall(extensions.load, "fourlinkProcessor")
end

setManualUnload()
loadProcessor()
