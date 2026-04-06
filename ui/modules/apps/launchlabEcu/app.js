// Author: DankeQT
'use strict';

var _flEcuTplUrl = '/ui/modules/apps/launchlabEcu/app.html?v=' + Date.now();

(function () {
  var RUNTIME_URL = '/ui/modules/apps/launchlabEcu/app.runtime.js?v=' + Date.now();
  try {
    var xhr = new XMLHttpRequest();
    xhr.open('GET', RUNTIME_URL, false);
    xhr.send(null);
    if ((xhr.status >= 200 && xhr.status < 300) || xhr.status === 0) {
      (0, eval)(xhr.responseText + '\n//# sourceURL=' + RUNTIME_URL);
    } else {
      throw new Error('HTTP ' + xhr.status);
    }
  } catch (err) {
    console.error('[launchlabEcu] runtime load failed:', err);
  }
}());
