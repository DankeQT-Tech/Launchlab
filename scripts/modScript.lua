local function setManualUnload()
  if type(setExtensionUnloadMode) ~= "function" then return end
  pcall(setExtensionUnloadMode, "fourlinkWebApp", "manual")
end

local function loadExtensions()
  if not (extensions and type(extensions.load) == "function") then return end
  pcall(extensions.load, "fourlinkWebApp")
end

setManualUnload()
loadExtensions()
