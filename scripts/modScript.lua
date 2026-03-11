log('I', '4linkAnalyzer', 'modScript loaded')

local ok, err = pcall(function()
  if type(setExtensionUnloadMode) == "function" then
    if m ~= nil then
      setExtensionUnloadMode(m, "manual")
      log('I', '4linkAnalyzer', 'setExtensionUnloadMode(m, "manual") OK')
    else
      setExtensionUnloadMode('fourlinkProcessor', "manual")
      log('W', '4linkAnalyzer', 'm was nil; used setExtensionUnloadMode("fourlinkProcessor","manual")')
    end
  else
    log('W', '4linkAnalyzer', 'setExtensionUnloadMode is not available in this context')
  end

  if extensions and type(extensions.load) == "function" then
    extensions.load('fourlinkProcessor')
    log('I', '4linkAnalyzer', 'extensions.load("fourlinkProcessor") OK')
  else
    log('E', '4linkAnalyzer', 'extensions.load not available (extensions is nil or no load function)')
  end
end)

if not ok then
  log('E', '4linkAnalyzer', 'modScript FAILED: ' .. tostring(err))
end
