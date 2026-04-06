local function setManualUnload()
  if type(setExtensionUnloadMode) ~= "function" then return end
  pcall(setExtensionUnloadMode, "launchlab", "manual")
end

local function loadExtensions()
  if not (extensions and type(extensions.load) == "function") then return end
  pcall(extensions.load, "launchlab")
end

setManualUnload()
loadExtensions()
