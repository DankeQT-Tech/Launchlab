'use strict';

(function() {
  var APP_KEY = 'fourlinkWebAppCadV5';
  var RUNTIME_URL = '/ui/modules/apps/fourlinkWebAppCadV5/app.runtime.js?v=' + Date.now();

  window._fourlinkDevReloadAll = function() {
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
      'if extensions and extensions.reload then extensions.reload("fourlinkWebApp") elseif extensions and extensions.load then extensions.load("fourlinkWebApp") end ' +
      'if extensions and extensions.fourlinkWebApp and extensions.fourlinkWebApp.refresh then extensions.fourlinkWebApp.refresh() end ' +
      'if extensions and extensions.fourlinkWebApp and extensions.fourlinkWebApp.setLogMaster then extensions.fourlinkWebApp.setLogMaster(true) end ' +
      // Reload vehicle extension on the player vehicle
      'local _rv = be and be.getPlayerVehicle and be:getPlayerVehicle(0) ' +
      'if _rv then _rv:queueLuaCommand("if extensions and extensions.reload then extensions.reload(\\"fourlinkDataCollector\\") elseif extensions and extensions.load then extensions.load(\\"fourlinkDataCollector\\") end") end ' +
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
    console.error('[fourlinkWebAppCadV5] runtime load failed:', err);
  }
})();
