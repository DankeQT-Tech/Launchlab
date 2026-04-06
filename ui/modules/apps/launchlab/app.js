// Author: DankeQT
'use strict';

(function() {
  var APP_KEY = 'launchlab';
  var RUNTIME_URL = '/ui/modules/apps/launchlab/app.runtime.js?v=' + Date.now();

  window._launchlabDevReloadAll = function() {
    try {
      if (window.angular && angular.element) {
        var body = document.body ? angular.element(document.body) : null;
        var injector = body && typeof body.injector === 'function' ? body.injector() : null;
        if (injector) {
          var templateCache = injector.get('$templateCache');
          if (templateCache && typeof templateCache.removeAll === 'function') {
            templateCache.removeAll();
          }
        }
      }
    } catch (e) {}

    try {
      if (window.localStorage) {
        window.localStorage.setItem(APP_KEY + '.lastReloadAt', String(Date.now()));
      }
    } catch (e) {}

    bngApi.engineLua(
      // Reload GE extension
      'if extensions and extensions.reload then extensions.reload("launchlab") elseif extensions and extensions.load then extensions.load("launchlab") end ' +
      'if extensions and extensions.launchlab and extensions.launchlab.refresh then extensions.launchlab.refresh() end ' +
      'if extensions and extensions.launchlab and extensions.launchlab.setLogMaster then extensions.launchlab.setLogMaster(true) end ' +
      // Reload vehicle extension on the player vehicle
      'local _rv = be and be.getPlayerVehicle and be:getPlayerVehicle(0) ' +
      'if _rv then _rv:queueLuaCommand("if extensions and extensions.reload then extensions.reload(\\"launchlabCollector\\") elseif extensions and extensions.load then extensions.load(\\"launchlabCollector\\") end") end ' +
      'if type(reloadUI) == "function" then reloadUI() end'
    );
    return false;
  };

  try {
    var xhr = new XMLHttpRequest();
    xhr.open('GET', RUNTIME_URL, false);
    xhr.send(null);

    if ((xhr.status >= 200 && xhr.status < 300) || xhr.status === 0) {
      (0, eval)(xhr.responseText + '\n//# sourceURL=' + RUNTIME_URL);
    } else {
      throw new Error('HTTP ' + xhr.status + ' while loading ' + RUNTIME_URL);
    }
  } catch (err) {
    console.error('[launchlab] runtime load failed:', err);
  }
})();
