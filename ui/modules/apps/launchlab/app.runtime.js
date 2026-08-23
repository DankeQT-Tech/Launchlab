// Author: DankeQT
'use strict';

var _flAssetVersion = Date.now();
var _LL_VERSION = '0.3.11';
var _LL_RELEASE_API = 'https://api.github.com/repos/DankeQT-Tech/LaunchLab-release/releases/latest';
var _flTplUrl = '/ui/modules/apps/launchlab/app.html?v=' + _flAssetVersion;
var _flLinkArmSvgUrl = '/ui/modules/apps/launchlab/assets/linkarm.svg?v=' + _flAssetVersion;
var _flObjArmAsset = {
  leftHref: _flLinkArmSvgUrl + '#linkarm-left',
  midHref: _flLinkArmSvgUrl + '#linkarm-mid',
  rightHref: _flLinkArmSvgUrl + '#linkarm-right',
  srcHeight: 82,
  srcTotalHeight: 190,
  srcBodyCenterY: 96,
  srcLeftW: 260,
  srcMidW: 713,
  srcRightW: 260,
  srcLeftHoleX: 90,
  srcRightHoleX: 170,
  endCapScale: 0.75,
  bodyOdIn: 30 / 25.4,
  hasCandyOverlay: false,
  drawEdgeLines: false
};

function _llNormalizeVersion(raw) {
  var text = String(raw || '').trim();
  if (!text) return '';
  text = text.replace(/^v/i, '');
  text = text.replace(/[^0-9.].*$/, '');
  return text;
}

function _llCompareVersions(a, b) {
  var pa = _llNormalizeVersion(a).split('.');
  var pb = _llNormalizeVersion(b).split('.');
  var len = Math.max(pa.length, pb.length);
  var i;
  for (i = 0; i < len; i++) {
    var na = parseInt(pa[i] || '0', 10);
    var nb = parseInt(pb[i] || '0', 10);
    if (na > nb) return 1;
    if (na < nb) return -1;
  }
  return 0;
}

angular.module('beamng.apps').directive('launchlab', ['$timeout', '$templateCache', function($timeout, $templateCache) {

  return {
    restrict: 'EA',
    replace: true,
    templateUrl: function() { return _flTplUrl; },

    controller: ['$scope', '$element', function($scope, $element) {

      // ─────────────────────────────────────────────
      // STATE
      // ─────────────────────────────────────────────
      $scope.tab       = 'inputs';
      $scope.useMetric = true;
      $scope.minimized = false;
      $scope.appVersion = _LL_VERSION;
      $scope.updater = {
        currentVersion: _LL_VERSION,
        latestVersion: '',
        latestTag: '',
        releaseUrl: '',
        downloadUrl: '',
        checking: false,
        checkedOnce: false,
        status: 'idle',
        message: '',
        error: '',
        busy: false,
        updateAvailable: false,
        progressPct: 0,
        progressText: '',
        bytesNow: 0,
        bytesTotal: 0,
        canAutoUpdate: true,
        needsReload: false,
        visible: false
      };
      var _updateReloadQueued = false;
      var _updateReloadTimer = null;

      $scope.data = {
        hasData: false,
        vehicleId: null,
        antiSquatPct: null, icLengthIn: null, icHeightIn: null,
        pinionAngleDeg: null, upperLenIn: null, lowerLenIn: null,
        upperDeg: null, lowerDeg: null, separationIn: null, axleSteerDeg: null,
        wheelbaseIn: null, massKg: null, frontPct: null, rearPct: null,
        rearRadiusIn: null, frontRadiusIn: null,
        Uc: null, Ua: null, Lc: null, La: null,
        cg0: null, ic: null, dsFrom: null, dsTo: null,
        sideGeomL: null, sideGeomR: null, side: 'L',
        speedMS: null, engineRpm: null, gearIndex: null,
        throttleInput: null, throttleSource: null,
        boostKPa: null, boostSource: null,
        shockFL_m: null, shockFR_m: null, shockRL_m: null, shockRR_m: null,
        rideHeightFrontM: null, rideHeightRearM: null, pitchDeg: null,
      };

      $scope.logState = {
        active: false, paused: false, sampleCount: 0, distanceM: 0,
        transbrakeArmed: false,
        rows: [], cols: [],
      };
      $scope.logHasGhost         = false;
      $scope.logGhostSampleCount  = 0;
      $scope.logGhostDistanceM    = 0;
      $scope.logGhostDurationS    = 0;
      $scope.logViewRun           = 1;
      $scope.logOptions = {
        masterEnabled: true,
        autoStartOnTransbrake: true,
        stopOnBrake: true,
        stopOnMissionRestart: true,
        stopAtDistance: true,
        stopDistanceM: 402,
        stopDistanceDisplay: 402,
        xAxisMode: 'time'
      };
      $scope.logOptionsCardOpen = false;
      $scope.logAxisMenuOpen = false;
      $scope.logAxisModes = [
        { key: 'time',  label: 'Time' },
        { key: 'speed', label: 'Speed' }
      ];
      $scope.logTimelineMenuOpen = false;
      $scope.logTimelineMarkers = [
        { key: '60ft',   label: '60 ft',   distanceM: 18.288,  enabled: true },
        { key: '330ft',  label: '330 ft',  distanceM: 100.584, enabled: true },
        { key: '1_8',    label: '1/8',     distanceM: 201.168, enabled: true },
        { key: '1000ft', label: '1000 ft', distanceM: 304.8,   enabled: true },
        { key: '1_4',    label: '1/4',     distanceM: 402.336, enabled: true }
      ];

      $scope.plotChannels = [
        { key: 'antiSquat', label: 'Anti-Squat', color: 'rgba(245,247,250,0.92)', enabled: true },
        { key: 'icLen',     label: 'IC Length',  color: '#ffd6a7',                 enabled: true },
        { key: 'pinion',    label: 'Pinion °',   color: 'rgba(245,224,132,0.80)',  enabled: false },
        { key: 'pitch',     label: 'Pitch °',    color: 'rgba(192,198,208,0.68)',  enabled: false },
      ];
      $scope.logSignals = [
        { key: 'frontTravel_m',       label: 'Front Travel',      group: 'motion',       color: 'rgba(92,210,255,0.90)',  enabled: false, fmt: 'travelM' },
        { key: 'rearTravel_m',        label: 'Rear Travel',       group: 'motion',       color: 'rgba(255,208,96,0.88)',  enabled: false, fmt: 'travelM' },
        { key: 'frontShockVel_mps',   label: 'Front Shock Vel',   group: 'motion',       color: 'rgba(72,242,210,0.88)',  enabled: false, fmt: 'velMps' },
        { key: 'rearShockVel_mps',    label: 'Rear Shock Vel',    group: 'motion',       color: 'rgba(255,132,92,0.86)',  enabled: false, fmt: 'velMps' },
        { key: 'rideFront_m',         label: 'Front Ride Height', group: 'motion',       color: 'rgba(124,236,164,0.82)', enabled: false, fmt: 'lenM' },
        { key: 'rideRear_m',          label: 'Rear Ride Height',  group: 'motion',       color: 'rgba(198,164,255,0.80)', enabled: false, fmt: 'lenM' },
        { key: 'shockFL_m',           label: 'Front Left',        group: 'shockLengths', color: 'rgba(96,194,255,0.76)',  enabled: false, fmt: 'lenM' },
        { key: 'shockFR_m',           label: 'Front Right',       group: 'shockLengths', color: 'rgba(116,138,255,0.74)', enabled: false, fmt: 'lenM' },
        { key: 'shockRL_m',           label: 'Rear Left',         group: 'shockLengths', color: 'rgba(244,247,252,0.74)', enabled: false, fmt: 'lenM' },
        { key: 'shockRR_m',           label: 'Rear Right',        group: 'shockLengths', color: 'rgba(255,190,92,0.74)',  enabled: false, fmt: 'lenM' },
        { key: 'antiSquat_pct',       label: 'Anti-Squat',        group: 'geometry',     color: 'rgba(198,255,104,0.88)', enabled: false, fmt: 'pct' },
        { key: 'icHeight_in',         label: 'IC Height',         group: 'geometry',     color: 'rgba(132,232,255,0.86)', enabled: false, fmt: 'lenIn' },
        { key: 'upper_deg',           label: 'Upper Bar Angle',   group: 'geometry',     color: 'rgba(224,138,255,0.86)', enabled: false, fmt: 'deg' },
        { key: 'lower_deg',           label: 'Lower Bar Angle',   group: 'geometry',     color: 'rgba(150,108,255,0.84)', enabled: false, fmt: 'deg' },
        { key: 'axleSteer_deg',       label: 'Axle Steer',        group: 'geometry',     color: 'rgba(108,248,224,0.84)', enabled: false, fmt: 'deg' },
        { key: 'pinion_deg',          label: 'Pinion',            group: 'geometry',     color: 'rgba(255,176,84,0.84)',  enabled: false, fmt: 'deg' },
        { key: 'pitch_deg',           label: 'Pitch',             group: 'geometry',     color: 'rgba(170,186,204,0.78)', enabled: false, fmt: 'deg' },
        { key: 'speed_mps',           label: 'Vehicle Speed',     group: 'driveline',    color: 'rgba(255,104,124,0.84)', enabled: false, fmt: 'speed' },
        { key: 'frontWheelSpeed_mps', label: 'Front Wheel Speed', group: 'driveline',    color: 'rgba(82,188,255,0.78)',  enabled: false, fmt: 'speed' },
        { key: 'rearWheelSpeed_mps',  label: 'Rear Wheel Speed',  group: 'driveline',    color: 'rgba(255,126,182,0.78)', enabled: false, fmt: 'speed' },
        { key: 'driveshaft_rpm',      label: 'Driveshaft RPM',    group: 'driveline',    color: 'rgba(255,164,72,0.84)',  enabled: false, fmt: 'rpm' },
        { key: 'throttle_pct',        label: 'Throttle',          group: 'powertrain',   color: 'rgba(120,255,220,0.86)', enabled: false, fmt: 'pct' },
        { key: 'boost_kpa',           label: 'Boost',             group: 'powertrain',   color: 'rgba(198,118,255,0.82)', enabled: false, fmt: 'boost' },
        { key: 'engineRpm',           label: 'Engine RPM',        group: 'powertrain',   color: 'rgba(255,102,226,0.82)', enabled: false, fmt: 'rpm' },
        { key: 'gear',                label: 'Gear',              group: 'powertrain',   color: 'rgba(248,250,254,0.74)', enabled: false, fmt: 'gear' },
        { key: 'converterSlip_pct',   label: 'Converter Slip',    group: 'powertrain',   color: 'rgba(255,150,104,0.80)', enabled: false, fmt: 'pct' },
        { key: 'gLong',               label: 'Accel G',           group: 'powertrain',   color: 'rgba(110,255,146,0.82)', enabled: false, fmt: 'g' },
        { key: 'nitrous',             label: 'Nitrous Active',    group: 'powertrain',   color: 'rgba(180,255,90,0.86)',  enabled: false, fmt: 'onoff' }
      ];
      $scope.logSignalGroups = [
        { key: 'motion',       label: 'Suspension Motion', detail: 'travel / velocity / ride', signals: [] },
        { key: 'shockLengths', label: 'Shock Lengths',     detail: 'front / rear / left / right', signals: [] },
        { key: 'geometry',     label: 'Link Geometry',     detail: 'anti-squat / ic / angles', signals: [] },
        { key: 'driveline',    label: 'Vehicle & Shaft',   detail: 'speed / wheel / driveshaft', signals: [] },
        { key: 'powertrain',   label: 'Engine & Slip',     detail: 'throttle / boost / rpm / gear / g', signals: [] }
      ];
      $scope.logSignalGroupOpen = {
        motion: false,
        shockLengths: false,
        geometry: false,
        driveline: false,
        powertrain: false
      };
      (function _linkLogSignalGroups() {
        var groupIndex = {};
        var i;
        for (i = 0; i < $scope.logSignalGroups.length; i++) {
          $scope.logSignalGroups[i].signals = [];
          groupIndex[$scope.logSignalGroups[i].key] = $scope.logSignalGroups[i];
        }
        for (i = 0; i < $scope.logSignals.length; i++) {
          var sig = $scope.logSignals[i];
          if (sig.group && groupIndex[sig.group]) groupIndex[sig.group].signals.push(sig);
        }
      })();

      // ─── Persistent UI state via localStorage ────────────────────────────────
      var _LS_KEY = 'launchlab_ui_v1';
      function _lsSave() {
        try {
          var s = {
            tab:              $scope.tab,
            useMetric:        $scope.useMetric,
            tuneSuperCat:     $scope.tuneSuperCatActive,
            logOptions:       $scope.logOptions,
            logEnabledKeys: $scope.logSignals.filter(function(s) { return s.enabled; }).map(function(s) { return s.key; }),
            logGroupOpen:   Object.assign({}, $scope.logSignalGroupOpen)
          };
          localStorage.setItem(_LS_KEY, JSON.stringify(s));
        } catch(e) {}
      }
      function _lsRestore() {
        try {
          var raw = localStorage.getItem(_LS_KEY);
          if (!raw) return;
          var s = JSON.parse(raw);
          if (!s) return;
          if (s.tab)          $scope.tab              = s.tab;
          if (s.useMetric !== undefined) $scope.useMetric = !!s.useMetric;
          if (s.bumpTime  !== undefined) $scope.llTB.bumpTime = +s.bumpTime;
          if (s.tuneSuperCat) $scope.tuneSuperCatActive = s.tuneSuperCat;
          if (s.logOptions) {
            var lo = s.logOptions;
            if (lo.masterEnabled            !== undefined) $scope.logOptions.masterEnabled            = !!lo.masterEnabled;
            if (lo.autoStartOnTransbrake    !== undefined) $scope.logOptions.autoStartOnTransbrake    = !!lo.autoStartOnTransbrake;
            if (lo.stopOnBrake              !== undefined) $scope.logOptions.stopOnBrake              = !!lo.stopOnBrake;
            if (lo.stopOnMissionRestart     !== undefined) $scope.logOptions.stopOnMissionRestart     = !!lo.stopOnMissionRestart;
            if (lo.stopAtDistance           !== undefined) $scope.logOptions.stopAtDistance           = !!lo.stopAtDistance;
            if (lo.stopDistanceM            !== undefined) $scope.logOptions.stopDistanceM            = +lo.stopDistanceM;
            if (lo.xAxisMode                !== undefined) $scope.logOptions.xAxisMode               = lo.xAxisMode;
          }
          if (s.logEnabledKeys && s.logEnabledKeys.length) {
            var _enabledSet = {};
            for (var ei = 0; ei < s.logEnabledKeys.length; ei++) _enabledSet[s.logEnabledKeys[ei]] = true;
            for (var si = 0; si < $scope.logSignals.length; si++) {
              $scope.logSignals[si].enabled = !!_enabledSet[$scope.logSignals[si].key];
            }
          }
          if (s.logGroupOpen) {
            var _go = s.logGroupOpen;
            for (var gk in _go) { if (_go.hasOwnProperty(gk)) $scope.logSignalGroupOpen[gk] = !!_go[gk]; }
          }
        } catch(e) {}
      }
      _lsRestore();
      // Sync metric preference into Lua immediately after restore so settings.json stays consistent
      try { bngApi.engineLua('extensions.launchlab.setMetric(' + ($scope.useMetric ? 'true' : 'false') + ')'); } catch(e) {}

      function _formatUpdaterBytes(bytes) {
        var num = Number(bytes || 0);
        if (!isFinite(num) || num <= 0) return '';
        if (num >= 1024 * 1024) return (num / (1024 * 1024)).toFixed(1) + ' MB';
        if (num >= 1024) return Math.round(num / 1024) + ' KB';
        return Math.round(num) + ' B';
      }

      function _updateUpdaterView() {
        var u = $scope.updater;
        u.busy = u.status === 'downloading' || u.status === 'installing' || u.status === 'reloading';
        u.visible = !!(u.checkedOnce || u.updateAvailable || u.busy || u.error || u.checking || u.needsReload);
        if (u.status === 'downloading') {
          u.progressText = u.progressPct > 0 ? ('Downloading ' + u.progressPct + '%') : 'Downloading';
          return;
        }
        if (u.status === 'installing') {
          u.progressText = 'Installing';
          return;
        }
        if (u.status === 'reloading') {
          u.progressText = 'Reloading';
          return;
        }
        if (u.needsReload) {
          u.progressText = 'Update installed';
          return;
        }
        if (u.error) {
          u.progressText = u.error;
          return;
        }
        if (u.checkedOnce && !u.updateAvailable) {
          u.progressText = 'Up to date';
          return;
        }
        u.progressText = '';
      }

      function _fetchJson(url, timeoutMs) {
        timeoutMs = Math.max(1000, Number(timeoutMs || 8000));
        if (window.fetch) {
          return new Promise(function(resolve, reject) {
            var done = false;
            var controller = typeof AbortController !== 'undefined' ? new AbortController() : null;
            var timer = setTimeout(function() {
              if (done) return;
              done = true;
              try { if (controller) controller.abort(); } catch (e) {}
              reject(new Error('Timeout'));
            }, timeoutMs);
            var opts = {
              cache: 'no-store',
              headers: {
                'Accept': 'application/vnd.github+json'
              }
            };
            if (controller) opts.signal = controller.signal;
            window.fetch(url, opts).then(function(response) {
              if (!response.ok) throw new Error('HTTP ' + response.status);
              return response.json();
            }).then(function(data) {
              if (done) return;
              done = true;
              clearTimeout(timer);
              resolve(data);
            }).catch(function(err) {
              if (done) return;
              done = true;
              clearTimeout(timer);
              reject(err);
            });
          });
        }
        return new Promise(function(resolve, reject) {
          var xhr = new XMLHttpRequest();
          xhr.open('GET', url, true);
          xhr.timeout = timeoutMs;
          xhr.onreadystatechange = function() {
            if (xhr.readyState !== 4) return;
            if ((xhr.status >= 200 && xhr.status < 300) || xhr.status === 0) {
              try {
                resolve(JSON.parse(xhr.responseText));
              } catch (err) {
                reject(err);
              }
              return;
            }
            reject(new Error('HTTP ' + xhr.status));
          };
          xhr.onerror = function() { reject(new Error('Network error')); };
          xhr.ontimeout = function() { reject(new Error('Timeout')); };
          xhr.send();
        });
      }

      function _scheduleUpdaterReload() {
        if (_updateReloadQueued) return;
        _updateReloadQueued = true;
        _updateReloadTimer = $timeout(function() {
          $scope.updater.status = 'reloading';
          $scope.updater.needsReload = false;
          $scope.updater.message = 'Reloading';
          $scope.updater.error = '';
          $scope.updater.updateAvailable = false;
          _updateUpdaterView();
          bngApi.engineLua('if extensions and extensions.reload then extensions.reload("launchlab") elseif extensions and extensions.load then extensions.load("launchlab") end if extensions and extensions.launchlab and extensions.launchlab.refresh then extensions.launchlab.refresh() end if type(reloadUI) == "function" then reloadUI() end');
        }, 400, false);
      }

      function _checkForUpdates(force) {
        if ($scope.updater.checking || $scope.updater.busy) return;
        $scope.updater.checking = true;
        $scope.updater.error = '';
        $scope.updater.message = force ? 'Checking for updates' : '';
        _updateUpdaterView();
        _fetchJson(_LL_RELEASE_API, 8000).then(function(data) {
          var assets = Array.isArray(data && data.assets) ? data.assets : [];
          var latestTag = String(data && data.tag_name || '');
          var latestVersion = _llNormalizeVersion(latestTag || data && data.name);
          var releaseUrl = String(data && data.html_url || '');
          var downloadUrl = '';
          var i;
          for (i = 0; i < assets.length; i++) {
            if (assets[i] && assets[i].name === 'LaunchLab.zip' && assets[i].browser_download_url) {
              downloadUrl = assets[i].browser_download_url;
              break;
            }
          }
          _commitScope(function() {
            var hasUpdate = latestVersion && _llCompareVersions(latestVersion, _LL_VERSION) > 0;
            $scope.updater.checking = false;
            $scope.updater.checkedOnce = true;
            $scope.updater.latestVersion = latestVersion;
            $scope.updater.latestTag = latestTag;
            $scope.updater.releaseUrl = releaseUrl;
            $scope.updater.downloadUrl = downloadUrl;
            $scope.updater.updateAvailable = !!hasUpdate;
            $scope.updater.message = hasUpdate ? ('Update ' + latestVersion + ' available') : 'Up to date';
            $scope.updater.error = (!downloadUrl && hasUpdate) ? 'Missing download asset' : '';
            _updateUpdaterView();
          });
        }).catch(function(err) {
          _commitScope(function() {
            $scope.updater.checking = false;
            $scope.updater.checkedOnce = true;
            $scope.updater.error = 'Update check failed';
            $scope.updater.message = err && err.message ? err.message : 'Unknown error';
            _updateUpdaterView();
          });
        });
      }

      $scope.installUpdate = function() {
        if (!$scope.updater.updateAvailable || !$scope.updater.downloadUrl || $scope.updater.busy) return;
        var payload = {
          version: $scope.updater.latestVersion,
          tag: $scope.updater.latestTag,
          url: $scope.updater.downloadUrl
        };
        $scope.updater.status = 'downloading';
        $scope.updater.message = 'Downloading';
        $scope.updater.error = '';
        $scope.updater.progressPct = 0;
        $scope.updater.needsReload = false;
        _updateUpdaterView();
        bngApi.engineLua(
          'extensions.launchlab.installUpdate(\'' +
          JSON.stringify(payload).replace(/\\/g, '\\\\').replace(/'/g, "\\'") + '\')'
        );
      };
      $scope.checkForUpdates = function() { _checkForUpdates(true); };

      // ─── Per-vehicle TC + Shifter persistence ────────────────────────────
      var _LS_VEH_KEY = 'launchlab_vehicles_v2'; // v2: stable model+config key (was runtime id)
      var _activeVehicleKey = null;

      function _readVehicleStore() {
        try { return JSON.parse(localStorage.getItem(_LS_VEH_KEY)) || {}; } catch(e) { return {}; }
      }
      function _saveVehicleConfig() {
        if (!_activeVehicleKey) return;
        try {
          var store = _readVehicleStore();
          var t = $scope.tc, s = $scope.shifter, c = $scope.converter, e = $scope.ecu;
          store[_activeVehicleKey] = {
            tc: {
              atcEnabled: t.atcEnabled, atcTargetSlip: t.atcTargetSlip, atcAggression: t.atcAggression,
              atcMinSpeedKph: t.atcMinSpeedKph, atcCutStyle: t.atcCutStyle,
              awlEnabled: t.awlEnabled, awlMethod: t.awlMethod, awlTargetDeg: t.awlTargetDeg,
              awlAggression: t.awlAggression, awlMinSpeedKph: t.awlMinSpeedKph,
              awlSensDelayMs: t.awlSensDelayMs, recoveryRate: t.recoveryRate,
              attackRate: t.attackRate, atcMinThrottle: t.atcMinThrottle
            },
            shifter: {
              enabled: s.enabled, shift12RPM: s.shift12RPM, shift23RPM: s.shift23RPM,
              shift34RPM: s.shift34RPM, shift45RPM: s.shift45RPM, shift56RPM: s.shift56RPM,
              minThrottlePct: s.minThrottlePct, minShiftIntervalMs: s.minShiftIntervalMs
            },
            converter: {
              overrideEnabled: c.overrideEnabled, diameterIn: c.diameterIn,
              stallTorqueRatio: c.stallTorqueRatio, couplingAVRatio: c.couplingAVRatio,
              converterStiffness: c.converterStiffness, fluidType: c.fluidType,
              lockupClutchTorque: c.lockupClutchTorque, lockupClutchDampRatio: c.lockupClutchDampRatio,
              presetKey: c.presetKey, presetLabel: c.presetLabel
            },
            ecu: {
              overrideEnabled:  e.overrideEnabled,
              revLimiterRPM:    e.revLimiterRPM,
              boostEnabled:     e.boostEnabled,
              boostCurve:       e.boostCurve.slice(),
              gearLimits:       e.gearLimits.slice(),
              timingEnabled:    e.timingEnabled,
              timingCurve:      e.timingCurve.slice(),
              boostRetardCurve: e.boostRetardCurve.slice()
            },
            twoStep: {
              enabled: $scope.twoStep.enabled,
              launchRPM: $scope.twoStep.launchRPM,
            }
          };
          localStorage.setItem(_LS_VEH_KEY, JSON.stringify(store));
        } catch(e) {}
      }
      function _loadVehicleConfig(vehicleKey) {
        if (!vehicleKey) return;
        // Clear engine data so the stall calc shows nothing until new car's data arrives
        $scope.converter.engPeakNm  = 0;
        $scope.converter.engPeakRPM = 0;
        $scope.converter.engMaxRPM  = 0;
        $scope.converter.engCurve   = [];
        $scope.converter.dbgDiam         = null;
        $scope.converter.dbgStiffness    = null;
        $scope.converter.dbgFluidDensity = null;
        $scope.converter.dbgKFC          = null;
        $scope.converter.calc.currentStallRPM = null;
        var store = _readVehicleStore();
        if (!store[vehicleKey]) return; // unknown vehicle — keep defaults
        var v = store[vehicleKey];
        if (v.tc) {
          var tc = v.tc;
          if (tc.atcEnabled     !== undefined) $scope.tc.atcEnabled     = !!tc.atcEnabled;
          if (tc.atcTargetSlip  !== undefined) $scope.tc.atcTargetSlip  = +tc.atcTargetSlip;
          if (tc.atcAggression  !== undefined) $scope.tc.atcAggression  = +tc.atcAggression;
          if (tc.atcMinSpeedKph !== undefined) $scope.tc.atcMinSpeedKph = +tc.atcMinSpeedKph;
          if (tc.atcCutStyle    !== undefined) $scope.tc.atcCutStyle    = tc.atcCutStyle;
          if (tc.awlEnabled     !== undefined) $scope.tc.awlEnabled     = !!tc.awlEnabled;
          if (tc.awlMethod      !== undefined) $scope.tc.awlMethod      = tc.awlMethod;
          if (tc.awlTargetDeg   !== undefined) $scope.tc.awlTargetDeg   = +tc.awlTargetDeg;
          if (tc.awlAggression  !== undefined) $scope.tc.awlAggression  = +tc.awlAggression;
          if (tc.awlMinSpeedKph !== undefined) $scope.tc.awlMinSpeedKph = +tc.awlMinSpeedKph;
          if (tc.awlSensDelayMs !== undefined) $scope.tc.awlSensDelayMs = +tc.awlSensDelayMs;
          if (tc.recoveryRate   !== undefined) $scope.tc.recoveryRate   = +tc.recoveryRate;
          if (tc.attackRate     !== undefined) $scope.tc.attackRate     = +tc.attackRate;
          if (tc.atcMinThrottle !== undefined) $scope.tc.atcMinThrottle = +tc.atcMinThrottle;
        }
        if (v.twoStep) {
          var ts = v.twoStep;
          if (ts.enabled      !== undefined) $scope.twoStep.enabled      = !!ts.enabled;
          if (ts.launchRPM   !== undefined) $scope.twoStep.launchRPM   = +ts.launchRPM;
        }
        if (v.shifter) {
          var sh = v.shifter;
          if (sh.enabled            !== undefined) $scope.shifter.enabled            = !!sh.enabled;
          if (sh.shift12RPM         !== undefined) $scope.shifter.shift12RPM         = +sh.shift12RPM;
          if (sh.shift23RPM         !== undefined) $scope.shifter.shift23RPM         = +sh.shift23RPM;
          if (sh.shift34RPM         !== undefined) $scope.shifter.shift34RPM         = +sh.shift34RPM;
          if (sh.shift45RPM         !== undefined) $scope.shifter.shift45RPM         = +sh.shift45RPM;
          if (sh.shift56RPM         !== undefined) $scope.shifter.shift56RPM         = +sh.shift56RPM;
          if (sh.minThrottlePct     !== undefined) $scope.shifter.minThrottlePct     = +sh.minThrottlePct;
          if (sh.minShiftIntervalMs !== undefined) $scope.shifter.minShiftIntervalMs = +sh.minShiftIntervalMs;
        }
        if (v.converter) {
          var cv = v.converter;
          if (cv.overrideEnabled       !== undefined) $scope.converter.overrideEnabled       = !!cv.overrideEnabled;
          if (cv.diameterIn            !== undefined) $scope.converter.diameterIn            = +cv.diameterIn;
          if (cv.stallTorqueRatio      !== undefined) $scope.converter.stallTorqueRatio      = +cv.stallTorqueRatio;
          if (cv.couplingAVRatio       !== undefined) $scope.converter.couplingAVRatio       = +cv.couplingAVRatio;
          if (cv.converterStiffness    !== undefined) $scope.converter.converterStiffness    = +cv.converterStiffness;
          if (cv.fluidType             !== undefined) $scope.converter.fluidType             = cv.fluidType;
          if (cv.lockupClutchTorque    !== undefined) $scope.converter.lockupClutchTorque    = +cv.lockupClutchTorque;
          if (cv.lockupClutchDampRatio !== undefined) $scope.converter.lockupClutchDampRatio = +cv.lockupClutchDampRatio;
          if (cv.presetKey             !== undefined) $scope.converter.presetKey             = cv.presetKey;
          if (cv.presetLabel           !== undefined) $scope.converter.presetLabel           = cv.presetLabel;
          // Restore spec info card — merge _converterPresets (has diameter/brand/label) with _presetInfo (has stallRPM etc)
          if (cv.presetKey) {
            var _pi = (_presetInfo && _presetInfo[cv.presetKey]) || null;
            var _cp = null;
            if (_converterPresets) {
              for (var _ci = 0; _ci < _converterPresets.length; _ci++) {
                if (_converterPresets[_ci].key === cv.presetKey) { _cp = _converterPresets[_ci]; break; }
              }
            }
            if (_pi && _cp) {
              $scope.converter.presetInfo = Object.assign({}, _pi, { diameterIn: _cp.diameterIn, brand: _cp.brand, label: _cp.label });
            } else if (_pi) {
              $scope.converter.presetInfo = _pi;
            }
          }
        }
        if (v.ecu) {
          var ec = v.ecu;
          if (ec.overrideEnabled !== undefined) $scope.ecu.overrideEnabled = !!ec.overrideEnabled;
          if (ec.revLimiterRPM  !== undefined) $scope.ecu.revLimiterRPM  = +ec.revLimiterRPM;
          if (ec.boostEnabled   !== undefined) $scope.ecu.boostEnabled    = !!ec.boostEnabled;
          if (Array.isArray(ec.boostCurve) && ec.boostCurve.length === 6)
            $scope.ecu.boostCurve = ec.boostCurve.map(Number);
          if (Array.isArray(ec.gearLimits) && ec.gearLimits.length >= 2)
            $scope.ecu.gearLimits = ec.gearLimits.map(Number);
          if (ec.timingEnabled  !== undefined) $scope.ecu.timingEnabled   = !!ec.timingEnabled;
          if (Array.isArray(ec.timingCurve) && ec.timingCurve.length === 6)
            $scope.ecu.timingCurve = ec.timingCurve.map(Number);
          if (Array.isArray(ec.boostRetardCurve) && ec.boostRetardCurve.length === 5)
            $scope.ecu.boostRetardCurve = ec.boostRetardCurve.map(Number);
        }
      }

      // ─────────────────────────────────────────────
      // NAV / HELPERS
      // ─────────────────────────────────────────────
      $scope.setTab = function(t) {
        $scope.tab = t;
        _lsSave();
        if (t === 'tuning' && $scope.data && $scope.data.tuningVars) {
          if (!$scope.tuneGroups.length) {
            _buildTuneGroups($scope.data.tuningVars);
          } else {
            _refreshTuneValues($scope.data.tuningVars);
          }
        }
      };

      $scope.hasData = function() { return $scope.data && $scope.data.hasData; };
      $scope.hasNum  = function(v) { return v !== null && v !== undefined && !isNaN(v); };
      $scope.fmt0    = function(v) { return $scope.hasNum(v) ? parseFloat(v).toFixed(0) : 'n/a'; };

      // ─────────────────────────────────────────────
      // TUNING TAB
      // ─────────────────────────────────────────────
      $scope.tuneGroups    = [];

      var _tuneOriginals  = {};   // name → vehicle-default value (first load)
      var _presetOriginals = null;  // name → value from last loaded preset (reset target)
      var _tunePending    = {};   // name → true if slider moved but not yet applied
      var _tuneVarsFingerprint = null;  // detect parts changes (var set changes)

      // Detect front / rear from variable name
      var _tuneFR = function(name) {
        var n = (name || '').toUpperCase();
        if (/_F([_R0-9]|$)/.test(n)) return 'FRONT';  // _F_, _FR_, _F0-9, _F$
        if (/_R([LR_0-9]|$)/.test(n)) return 'REAR';
        return null;
      };

      // Decide decimal places from range span
      var _tuneDec = function(tv) {
        // Use jbeam step if present
        var s = (tv.step != null && tv.step > 0) ? tv.step : null;
        if (s !== null) {
          if (s < 0.005)  return 3;
          if (s < 0.05)   return 2;
          if (s < 0.5)    return 1;
          return 0;
        }
        // Fallback: infer from range span
        var span = Math.abs((tv.max || 0) - (tv.min || 0));
        var mag  = Math.max(Math.abs(tv.max || 0), Math.abs(tv.min || 0));
        if (span === 0)    return 2;
        if (span >= 100)   return 0;
        if (span >= 10)    return 1;
        if (span >= 2)     return mag >= 2 ? 1 : 2;
        if (span >= 0.5)   return 2;
        return 3;
      };

      // Step size: use jbeam step directly if available, else derive from dec
      var _tuneStep = function(dec, tv) {
        if (tv && tv.step != null && tv.step > 0) return tv.step;
        if (dec >= 3) return 0.001;
        if (dec === 2) return 0.01;
        if (dec === 1) return 0.1;
        return 1;
      };

      // Returns flat vars array for a group — handles paired layout
      var _tuneGroupVars = function(grp) {
        return grp.paired ? grp.left.vars.concat(grp.right.vars) : (grp.vars || []);
      };

      // Build grouped structure from raw tuningVars array
      var _buildTuneGroups = function(tvars) {
        if (!tvars || !tvars.length) { $scope.tuneGroups = []; return; }

        // Explicit category order — categories not listed here get appended alphabetically after
        var _catPriority = ['Suspension', 'Engine', 'Timing', 'Drivetrain', 'Slipper Clutch', 'Other', 'Wheels'];
        var _catPri = function(cat) {
          var idx = _catPriority.indexOf(cat);
          return idx === -1 ? _catPriority.length : idx;
        };

        var catOrder = [], catMap = {};
        for (var i = 0; i < tvars.length; i++) {
          var tv = tvars[i];
          var cat = (tv.category && tv.category !== '') ? tv.category : 'Other';
          cat = cat.charAt(0).toUpperCase() + cat.slice(1);
          var origCat = cat;  // save original jbeam category before any overrides
          // Name-based overrides: force certain vars into a specific category
          if (/scramble/i.test(tv.name)) { cat = 'Engine'; tv = Object.assign({}, tv, { unit: '' }); }
          // Force ballast, fuel, force-feedback and wheelie bar vars into Other (→ General) — check name AND title
          var _ffText = (tv.name || '') + '|' + (tv.title || '');
          if (/ballast|fuel|forcefeedback|force.feedback|wheelie/i.test(_ffText)) { cat = 'Other'; }
          // Merge "Wheel Alignment" into "Wheels" so they appear as one group at the bottom
          if (cat === 'Wheel Alignment') { cat = 'Wheels'; }
          // Re-apply Other override AFTER Wheel Alignment merge
          if (/ballast|fuel|forcefeedback|force.feedback|wheelie/i.test(_ffText)) { cat = 'Other'; }

          // 4-link axle mount variables (contain "LK_" e.g. $1UpperLK_Height, $5BLLowerLK_Height):
          // Force all into Suspension so they merge into the single "Chassis" subgroup,
          // and generate a readable display name from the raw jbeam variable name.
          // Also catch by title for mods that use a different variable naming convention
          // (e.g. "4-Link Upper Link Angle" title but no LK_ in the variable name).
          var _lkSide = (origCat === 'Suspension') ? 'axle' : 'chassi';  // used later in other[] classification
          if (/LK_/i.test(tv.name) ||
              ((origCat === 'Chassis' || origCat === 'Suspension') && /4[-. ]?link/i.test(tv.title || ''))) {
            cat = 'Suspension';
            tv = Object.assign({}, tv, { _lkSide: _lkSide });
            // Only generate a display name if jbeam didn't supply one
            if (!tv.title || tv.title === tv.name || tv.title === '') {
              var lkRaw = tv.name.replace(/^\$\d*/, '').replace(/^\d+/, '');
              lkRaw = lkRaw.replace(/^(TL|TR|BL|BR)/, '$1 ');       // e.g. TLUpperLK → "TL UpperLK"
              lkRaw = lkRaw.replace(/^Sus([A-Z])/, 'Axle $1');        // e.g. SusUpperLK → "Axle UpperLK"
              // No prefix + Height = chassis mount point: prepend "Chassi"
              if (/^(Upper|Lower)LK_Height/i.test(lkRaw)) lkRaw = 'Chassi ' + lkRaw;
              lkRaw = lkRaw.replace('UpperLK', 'Upper Link').replace('LowerLK', 'Lower Link');
              lkRaw = lkRaw.replace('_Height', ' Height').replace('_Length', ' Length').replace('_angle', ' Angle').replace('_Angle', ' Angle');
              lkRaw = lkRaw.replace(/^LK_/i, 'Link ');
              tv = Object.assign({}, tv, { title: lkRaw.trim() });
            }
          }

          if (!catMap[cat]) { catMap[cat] = []; catOrder.push(cat); }

          var label = (tv.title && tv.title !== '') ? tv.title : tv.name;
          if (label.charAt(0) === '$') label = label.slice(1);
          // Use display-scale variants when available (matches BeamNG's own garage tuning UI)
          var hasDis = (tv.minDis != null && tv.maxDis != null &&
                        (tv.minDis !== tv.min || tv.maxDis !== tv.max));
          var dispMin  = hasDis ? tv.minDis  : tv.min;
          var dispMax  = hasDis ? tv.maxDis  : tv.max;
          var dispStep = (hasDis && tv.stepDis != null) ? tv.stepDis : tv.step;
          var dispVal  = (hasDis && tv.valDis != null)  ? tv.valDis  : tv.val;
          var tvDis = Object.assign({}, tv, { min: dispMin, max: dispMax, step: dispStep });
          var dec  = _tuneDec(tvDis);
          var item = {
            name:        tv.name,
            displayName: label,
            description: tv.description || '',
            val:         dispVal,
            min:         dispMin,
            max:         dispMax,
            unit:        tv.unit || '',
            dec:         dec,
            step:        _tuneStep(dec, tvDis),
            // Keep raw range for reverse-conversion when applying
            _rawMin:     tv.min,
            _rawMax:     tv.max,
            _hasDis:     hasDis,
            _origCat:    origCat,
            _lkSide:     tv._lkSide || null,  // 'axle' or 'chassi' — only set on 4-link vars
          };
          catMap[cat].push(item);

          // Store original for reset (only first time) — store display value
          if (_tuneOriginals[tv.name] === undefined) {
            _tuneOriginals[tv.name] = dispVal;
          }
        }

        // Sort categories in the defined priority order; unknowns go alphabetically at the end
        catOrder.sort(function(a, b) {
          var pa = _catPri(a), pb = _catPri(b);
          if (pa !== pb) return pa - pb;
          return a < b ? -1 : a > b ? 1 : 0;
        });

        var groups = [];
        for (var ci = 0; ci < catOrder.length; ci++) {
          var cat     = catOrder[ci];
          var catVars = catMap[cat];
          var catU    = cat.toUpperCase();

          if (catU === 'SUSPENSION' || catU === 'WHEELS') {
            // Sort suspension vars in logical damping order so Front/Rear columns align row-by-row.
            // Order: Spring Height → Spring Rate → Bump → Fast Bump → Rebound → Fast Rebound → Anti-Roll → other
            var _suspPri = function(dn) {
              var d = (dn || '').toLowerCase();
              if (/velocity split/.test(d) && /rebound/.test(d)) return 8;
              if (/velocity split/.test(d))  return 7;
              if (/anti.?roll/.test(d))      return 6;
              if (/fast bump/.test(d))       return 1;
              if (/\bbump/.test(d))          return 0;
              if (/fast rebound/.test(d))    return 3;
              if (/rebound/.test(d))         return 2;
              if (/spring rate/.test(d))     return 4;
              if (/spring height/.test(d))   return 5;
              return 99;
            };
            var _suspSort = function(a, b) {
              var pa = _suspPri(a.displayName), pb = _suspPri(b.displayName);
              return pa !== pb ? pa - pb : (a.displayName < b.displayName ? -1 : 1);
            };
            var front = [], rear = [], other = [];
            for (var vi = 0; vi < catVars.length; vi++) {
              var fr = _tuneFR(catVars[vi].name);
              // Steering vars without explicit _F/_R suffix → treat as Front (e.g. $steer_angle)
              if (!fr && catU === 'WHEELS' && /steer/i.test(catVars[vi].name)) fr = 'FRONT';
              if (fr === 'FRONT') front.push(catVars[vi]);
              else if (fr === 'REAR') rear.push(catVars[vi]);
              // Suspension vars with no F/R suffix and not a 4-link mount → route to rear
              else if (!catVars[vi]._lkSide && catVars[vi]._origCat === 'Suspension') rear.push(catVars[vi]);
              else other.push(catVars[vi]);
            }
            front.sort(_suspSort);
            rear.sort(_suspSort);
            if (front.length && rear.length) {
              groups.push({ paired: true, _skipAlpha: true,
                left:  { heading: cat + ' \u2014 Front', vars: front },
                right: { heading: cat + ' \u2014 Rear',  vars: rear } });
            } else {
              if (front.length) groups.push({ heading: cat + ' \u2014 Front', vars: front, _skipAlpha: true });
              if (rear.length)  groups.push({ heading: cat + ' \u2014 Rear',  vars: rear,  _skipAlpha: true });
            }
            if (other.length) {
              // Split 4-link mount vars into Axle (left) and Chassi (right) columns.
              // Length vars (no Axle/Chassi prefix) belong to the chassi side — merged into right column.
              // Upper vars sort before Lower within each column.
              var lkAxle = [], lkChassi = [], lkOther = [];
              var _lkUpperLower = function(a, b) {
                var au = /upper|^top\b|\btop\s/i.test(a.displayName), bu = /upper|^top\b|\btop\s/i.test(b.displayName);
                return au === bu ? 0 : au ? -1 : 1;
              };
              var lkLength = [];
              for (var oi = 0; oi < other.length; oi++) {
                var rawName = other[oi].name || '';
                var dn      = other[oi].displayName || '';
                // Classify by raw jbeam variable name — reliable regardless of jbeam-supplied titles
                if      (/LK_Length/i.test(rawName))                             lkLength.push(other[oi]);
                // Sus anywhere in name = axle-side mount (covers $1SusUpperLK and $1TLSusUpperLK variants)
                else if (/Sus/i.test(rawName))                                   lkAxle.push(other[oi]);
                // No Sus + LK_ = chassis-side mount
                else if (/LK_/i.test(rawName))                                   lkChassi.push(other[oi]);
                // Vars flagged as 4-link via title match: _lkSide tells which column
                else if (other[oi]._lkSide === 'axle')                           lkAxle.push(other[oi]);
                else if (other[oi]._lkSide === 'chassi')                         lkChassi.push(other[oi]);
                // Fallback: display name keywords
                else if (/\blength\b/i.test(dn))                                 lkLength.push(other[oi]);
                else if (/\baxle\b/i.test(dn) || /chass|frame/i.test(dn))        ((/\baxle\b/i.test(dn)) ? lkAxle : lkChassi).push(other[oi]);
                else                                                              lkOther.push(other[oi]);
              }
              lkAxle.sort(_lkUpperLower);
              lkChassi.sort(_lkUpperLower);
              lkLength.sort(_lkUpperLower);
              var hasLkPair = lkAxle.length || lkChassi.length;
              if (hasLkPair) {
                groups.push({ paired: true, _skipAlpha: true,
                  left:  { heading: 'Axle Mounts',  vars: lkAxle },
                  right: { heading: 'Chassi Mounts', vars: lkChassi } });
                if (lkLength.length) groups.push({ heading: 'Chassi \u2014 Link Length', vars: lkLength, _skipAlpha: true });
                if (lkOther.length)  groups.push({ heading: 'Chassis', vars: lkOther });
              } else {
                groups.push({ heading: catU === 'SUSPENSION' ? 'Chassis' : cat + ' \u2014 Other', vars: other });
              }
            }
          } else if (catU === 'ENGINE') {
            var eMPH = [], ePSI = [], eOther = [];
            for (var vi = 0; vi < catVars.length; vi++) {
              var u = (catVars[vi].unit || '').toUpperCase();
              if (u === 'MPH') eMPH.push(catVars[vi]);
              else if (u === 'PSI') ePSI.push(catVars[vi]);
              else eOther.push(catVars[vi]);
            }
            var _numSort = function(a, b) {
              var na = parseInt((a.displayName || a.name).replace(/\D/g,''), 10) || 0;
              var nb = parseInt((b.displayName || b.name).replace(/\D/g,''), 10) || 0;
              return na - nb;
            };
            eMPH.sort(_numSort);
            ePSI.sort(_numSort);
            if (eMPH.length && ePSI.length) {
              groups.push({ paired: true,
                left:  { heading: 'Engine \u2014 Speed Targets', vars: eMPH },
                right: { heading: 'Engine \u2014 Boost Targets', vars: ePSI } });
            } else {
              if (eMPH.length) groups.push({ heading: 'Engine \u2014 Speed Targets', vars: eMPH });
              if (ePSI.length) groups.push({ heading: 'Engine \u2014 Boost Targets', vars: ePSI });
            }
            if (eOther.length) groups.push({ heading: 'Engine \u2014 Other', vars: eOther });
          } else if (catU === 'SLIPPER CLUTCH') {
            var scPct = [], scRpm = [], scOther = [];
            for (var vi = 0; vi < catVars.length; vi++) {
              var u = (catVars[vi].unit || '').toLowerCase();
              if (u === '%') scPct.push(catVars[vi]);
              else if (u === 'rpm') scRpm.push(catVars[vi]);
              else scOther.push(catVars[vi]);
            }
            var _numSortSC = function(a, b) {
              var na = parseInt((a.name || '').replace(/\D/g,''), 10);
              var nb = parseInt((b.name || '').replace(/\D/g,''), 10);
              if (isNaN(na)) na = Infinity;
              if (isNaN(nb)) nb = Infinity;
              return na - nb;
            };
            scPct.sort(_numSortSC);
            scRpm.sort(_numSortSC);
            if (scPct.length && scRpm.length) {
              groups.push({ paired: true,
                left:  { heading: 'Slipper Clutch \u2014 Lock %', vars: scPct },
                right: { heading: 'Slipper Clutch \u2014 RPM',    vars: scRpm } });
            } else {
              groups.push({ heading: 'Slipper Clutch', vars: catVars });
            }
            if (scOther.length) groups.push({ heading: 'Slipper Clutch \u2014 Other', vars: scOther });
          } else if (catU === 'TIMING') {
            // Sort by leading numeric prefix ($10…$29 → 500…10000 rpm)
            var _timingSort = function(a, b) {
              var na = parseInt((a.name || '').replace(/^\$/, ''), 10);
              var nb = parseInt((b.name || '').replace(/^\$/, ''), 10);
              return (isNaN(na) ? 9999 : na) - (isNaN(nb) ? 9999 : nb);
            };
            var sorted = catVars.slice().sort(_timingSort);
            var half   = Math.ceil(sorted.length / 2);
            var tLeft  = sorted.slice(0, half);
            var tRight = sorted.slice(half);
            if (tLeft.length && tRight.length) {
              groups.push({ paired: true, _skipAlpha: true,
                left:  { heading: 'Timing \u2014 Low RPM',  vars: tLeft  },
                right: { heading: 'Timing \u2014 High RPM', vars: tRight } });
            } else {
              groups.push({ heading: 'Timing', vars: sorted, _skipAlpha: true });
            }
          } else if (catU.indexOf('LAUNCHLAB') !== -1 || catU.indexOf('LAUNCHLAB_LEGACY') !== -1 || /4[-. ]?LINK/i.test(catU)) {
            // 4-link categories (e.g. Meo's 4-Link, Launchlab): split into Axle Mounts / Frame Mounts / Arm Length
            var _upper1st = function(a, b) {
              var au = /upper/i.test(a.displayName), bu = /upper/i.test(b.displayName);
              return au === bu ? 0 : au ? -1 : 1;
            };
            var m4Axle = [], m4Frame = [], m4Length = [], m4Other = [];
            for (var vi = 0; vi < catVars.length; vi++) {
              var dn4 = catVars[vi].displayName || '';
              if      (/link height/i.test(dn4))  m4Axle.push(catVars[vi]);
              else if (/mount height/i.test(dn4)) m4Frame.push(catVars[vi]);
              else if (/arm length/i.test(dn4))   m4Length.push(catVars[vi]);
              else                                m4Other.push(catVars[vi]);
            }
            m4Axle.sort(_upper1st);
            m4Frame.sort(_upper1st);
            m4Length.sort(_upper1st);
            if (m4Axle.length && m4Frame.length) {
              groups.push({ paired: true, _skipAlpha: true,
                left:  { heading: '4-Link \u2014 Axle Mounts',  vars: m4Axle  },
                right: { heading: '4-Link \u2014 Frame Mounts', vars: m4Frame } });
            } else {
              groups.push({ heading: cat, vars: catVars });
            }
            if (m4Length.length) groups.push({ heading: '4-Link \u2014 Arm Length', vars: m4Length, _skipAlpha: true });
            if (m4Other.length)  groups.push({ heading: cat, vars: m4Other });
          } else if (catU === 'OTHER') {
            // Split 'Other' into named sub-groups where we can identify them
            var oWheelieVars = [], oRestVars = [];
            for (var vi = 0; vi < catVars.length; vi++) {
              var _ot = (catVars[vi].name || '') + '|' + (catVars[vi].displayName || '');
              if (/wheelie/i.test(_ot)) oWheelieVars.push(catVars[vi]);
              else oRestVars.push(catVars[vi]);
            }
            if (oWheelieVars.length) groups.push({ heading: 'Wheelie Bar', vars: oWheelieVars });
            if (oRestVars.length)    groups.push({ heading: 'General',     vars: oRestVars });
          } else {
            groups.push({ heading: cat, vars: catVars });
          }
        }
        // Sort variables alphabetically within each group (handles paired too)
        var _alphaSort = function(a, b) {
          var an = (a.displayName || '').toLowerCase();
          var bn = (b.displayName || '').toLowerCase();
          return an < bn ? -1 : an > bn ? 1 : 0;
        };
        for (var gi = 0; gi < groups.length; gi++) {
          if (groups[gi]._skipAlpha) continue; // preserve explicit sort (e.g. Upper before Lower)
          var grpHeading = (groups[gi].heading || (groups[gi].paired && groups[gi].left && groups[gi].left.heading) || '').toLowerCase();
          if (grpHeading.indexOf('slipper') !== -1) continue; // preserve numeric order
          if (groups[gi].paired) {
            groups[gi].left.vars.sort(_alphaSort);
            groups[gi].right.vars.sort(_alphaSort);
          } else {
            groups[gi].vars.sort(_alphaSort);
          }
        }
        $scope.tuneGroups = groups;

        // ── Build super-category sections ──────────────────────────────────
        // Assign each group a superCat based on its heading text
        var _groupSuperCat = function(grp) {
          var h = ((grp.paired ? (grp.left && grp.left.heading) : grp.heading) || '').toUpperCase();
          if (/ENGINE|TIMING|NITROUS|NOS|PROCHARGER/.test(h))                return 'engine';
          if (/DRIVETRAIN|SLIPPER|TRANSMISSION|CONVERTER|DIFFERENTIAL|DIFF\b/.test(h))           return 'drivetrain';
          if (/SUSPENSION|WHEEL(?!IE)|CHASSI|AXLE|4.LINK/.test(h))                return 'suspension';
          return 'general';
        };
        var _scOrder = ['engine', 'drivetrain', 'suspension', 'general', 'tc', 'twostep'];
        var _scMeta  = {
          engine:     { label: 'Engine',     icon: '\u26A1' },  // ⚡
          drivetrain: { label: 'Drivetrain', icon: '\u25B2' },  // ▲
          suspension: { label: 'Suspension', icon: '\u25C6' },  // ◆
          general:    { label: 'General',    icon: '\u25C7' },  // ◇
          tc:         { label: 'Traction',   icon: '\u25CE' },  // ◎
          twostep:    { label: '2-Step',     icon: '\u25BC' }   // ▼
        };
        var scMap = { engine: [], drivetrain: [], suspension: [], general: [], tc: [], twostep: [] };
        for (var si = 0; si < groups.length; si++) {
          scMap[_groupSuperCat(groups[si])].push(groups[si]);
        }
        // Always put 4-link / axle-chassi groups first within Suspension
        scMap.suspension.sort(function(a, b) {
          var ah = ((a.paired ? (a.left && a.left.heading) : a.heading) || '').toUpperCase();
          var bh = ((b.paired ? (b.left && b.left.heading) : b.heading) || '').toUpperCase();
          var a4 = /4.LINK|AXLE|CHASSI/.test(ah) ? 0 : 1;
          var b4 = /4.LINK|AXLE|CHASSI/.test(bh) ? 0 : 1;
          return a4 - b4;
        });
        if (!$scope.tuneSuperCatCollapsed) $scope.tuneSuperCatCollapsed = {};
        var newSuperCats = [];
        for (var sci = 0; sci < _scOrder.length; sci++) {
          var scId = _scOrder[sci];
          newSuperCats.push({
            id:     scId,
            label:  _scMeta[scId].label,
            icon:   _scMeta[scId].icon,
            groups: scMap[scId]
          });
        }
        $scope.tuneSuperCats = newSuperCats;
        // Auto-select first non-empty super-cat tab — but only if the current
        // active one doesn't exist in the new list (preserves restored selection).
        var _firstSc = newSuperCats[0];
        for (var si = 0; si < newSuperCats.length; si++) { if (newSuperCats[si].groups.length) { _firstSc = newSuperCats[si]; break; } }
        var _activeExists = false;
        for (var si = 0; si < newSuperCats.length; si++) { if (newSuperCats[si].id === $scope.tuneSuperCatActive) { _activeExists = true; break; } }
        if (_firstSc && !_activeExists) $scope.tuneSuperCatActive = _firstSc.id;
        // ────────────────────────────────────────────────────────────────

        // Set slider min/max/value as JS properties after DOM renders
        // (attribute interpolation can race with browser clamping)
        setTimeout(function() {
          // Build a flat name→tv lookup covering paired and normal groups
          var lookup = {};
          for (var gi2 = 0; gi2 < groups.length; gi2++) {
            var gv = _tuneGroupVars(groups[gi2]);
            for (var vi2 = 0; vi2 < gv.length; vi2++) lookup[gv[vi2].name] = gv[vi2];
          }
          var sliders = document.querySelectorAll('.fl-tune-slider');
          for (var si = 0; si < sliders.length; si++) {
            var s  = sliders[si];
            var tv = lookup[s.getAttribute('data-tvname')];
            if (!tv) continue;
            s.min   = tv.min;
            s.max   = tv.max;
            s.step  = tv.step;
            s.value = tv.val;
            var pct = tv.max > tv.min ? ((tv.val - tv.min) / (tv.max - tv.min)) * 100 : 0;
            var fill = s.parentNode && s.parentNode.querySelector('.fl-tune-track-fill');
            if (fill) fill.style.width = pct + '%';
          }
        }, 80);
      };

      // Refresh tv.val in existing groups WITHOUT rebuilding Angular structure.
      // Skips vars with pending (unsaved) changes.
      var _refreshTuneValues = function(tvars) {
        if (!tvars || !$scope.tuneGroups.length) return;
        var lookup = {};
        for (var i = 0; i < tvars.length; i++) lookup[tvars[i].name] = tvars[i];
        var changed = false;
        for (var gi = 0; gi < $scope.tuneGroups.length; gi++) {
          var gvars = _tuneGroupVars($scope.tuneGroups[gi]);
          for (var vi = 0; vi < gvars.length; vi++) {
            var tv = gvars[vi];
            if (_tunePending[tv.name]) continue;
            var fresh = lookup[tv.name];
            if (!fresh) continue;
            // Convert fresh value to display scale if needed
            var freshDis = fresh.val;
            if (tv._hasDis && fresh.minDis != null && fresh.maxDis != null) {
              freshDis = tv.min + (fresh.val - (fresh.min || 0)) / ((fresh.max || 1) - (fresh.min || 0)) * (tv.max - tv.min);
            } else if (fresh.valDis != null) {
              freshDis = fresh.valDis;
            }
            var newVal = parseFloat(freshDis.toFixed(tv.dec + 1));
            if (Math.abs(newVal - tv.val) < 1e-9) continue;
            tv.val = newVal;
            // Keep baseline in sync with BeamNG's confirmed state so orange only shows for user-pending edits
            if (_tuneOriginals.hasOwnProperty(tv.name)) _tuneOriginals[tv.name] = newVal;
            changed = true;
          }
        }
        if (!changed) return;
        // Build name→tv lookup once, then query DOM by name attribute directly
        var refreshLookup = {};
        for (var rgi = 0; rgi < $scope.tuneGroups.length; rgi++) {
          var rgv = _tuneGroupVars($scope.tuneGroups[rgi]);
          for (var rvi = 0; rvi < rgv.length; rvi++) refreshLookup[rgv[rvi].name] = rgv[rvi];
        }
        setTimeout(function() {
          var sliders = document.querySelectorAll('.fl-tune-slider');
          for (var si = 0; si < sliders.length; si++) {
            var s    = sliders[si];
            var name = s.getAttribute('data-tvname');
            if (!name || _tunePending[name]) continue;
            var tv2 = refreshLookup[name];
            if (!tv2) continue;
            s.value = tv2.val;
            var mn  = parseFloat(s.min), mx = parseFloat(s.max);
            var pct = mx > mn ? ((tv2.val - mn) / (mx - mn)) * 100 : 0;
            var fill2 = s.parentNode && s.parentNode.querySelector('.fl-tune-track-fill');
            if (fill2) fill2.style.width = pct + '%';
            var row = s.parentNode && s.parentNode.parentNode;
            if (row) {
              var valSpan = row.querySelector('.fl-tune-val');
              if (valSpan) valSpan.textContent = tv2.val.toFixed(tv2.dec);
            }
          }
        }, 80);
      };

      // oninput: visual-only update while dragging (no Lua call, no respawn)
      window._launchlabTuneInput = function(el) {
        var name = el.getAttribute('data-tvname');
        var val  = parseFloat(el.value);
        if (name) _tunePending[name] = true;
        // Update fill gradient
        var pct = ((val - parseFloat(el.min)) / (parseFloat(el.max) - parseFloat(el.min))) * 100;
        var fill = el.parentNode && el.parentNode.querySelector('.fl-tune-track-fill');
        if (fill) fill.style.width = pct + '%';
        // Update displayed value text
        var row = el.parentNode && el.parentNode.parentNode;
        if (row) {
          var valSpan = row.querySelector('.fl-tune-val');
          var _dataDec = el.getAttribute('data-dec'); if (valSpan) valSpan.textContent = val.toFixed(parseInt(_dataDec != null ? _dataDec : '2', 10));
        }
        // Update tv.val in scope data
        if (!name) return;
        for (var gi = 0; gi < $scope.tuneGroups.length; gi++) {
          var vars = _tuneGroupVars($scope.tuneGroups[gi]);
          for (var vi = 0; vi < vars.length; vi++) {
            if (vars[vi].name === name) { vars[vi].val = val; break; }
          }
        }
      };

      // Click-to-edit inline number input on the value display
      window._launchlabValClick = function(span) {
        if (span._flEditing) return;
        var row = span.parentNode;
        if (!row) return;
        var slider = row.querySelector('.fl-tune-slider[data-tvname]');
        if (!slider) return;
        var min = parseFloat(slider.min), max = parseFloat(slider.max);
        var dec = parseInt(slider.getAttribute('data-dec') || '2', 10);
        var cur = parseFloat(span.textContent) || 0;
        span._flEditing = true;
        var inp = document.createElement('input');
        inp.type  = 'number';
        inp.className = 'fl-tune-val-input';
        inp.value = cur;
        inp.step  = dec === 0 ? 1 : dec === 1 ? 0.1 : dec === 2 ? 0.01 : 0.001;
        span.style.display = 'none';
        row.insertBefore(inp, span);
        inp.focus();
        inp.select();
        bngApi.engineLua('setCEFTyping(true)');
        var _stopKey = function(e) { e.stopPropagation(); };
        inp.addEventListener('keydown',  _stopKey);
        inp.addEventListener('keyup',    _stopKey);
        inp.addEventListener('keypress', _stopKey);
        var _done = false;
        var commit = function() {
          if (_done) return; _done = true;
          bngApi.engineLua('setCEFTyping(false)');
          var v = parseFloat(inp.value);
          if (isNaN(v)) v = cur;
          v = Math.min(max, Math.max(min, v));
          slider.value = v;
          if (window._launchlabTuneInput) window._launchlabTuneInput(slider);
          inp.remove();
          span.style.display = '';
          span._flEditing = false;
        };
        var cancel = function() {
          if (_done) return; _done = true;
          bngApi.engineLua('setCEFTyping(false)');
          inp.remove();
          span.style.display = '';
          span._flEditing = false;
        };
        inp.addEventListener('blur', commit);
        inp.addEventListener('keydown', function(e) {
          if (e.key === 'Enter')  { inp.removeEventListener('blur', commit); commit(); }
          if (e.key === 'Escape') { inp.removeEventListener('blur', commit); cancel(); }
        });
      };

      // Shifter slider: update fill on input; apply config once on release (mouseup/touchend)

      // ── Tune step buttons: ◄ / ► one step at a time ──
      window._launchlabTuneStep = function(btn, delta) {
        var row = btn;
        while (row && !row.classList.contains('fl-tune-row')) row = row.parentElement;
        if (!row) return;
        var input = row.querySelector('input[type="range"]');
        if (!input) return;
        var step = parseFloat(input.step) || 1;
        var min  = parseFloat(input.min);
        var max  = parseFloat(input.max);
        var val  = parseFloat(input.value);
        var newVal = Math.max(min, Math.min(max, val + delta * step));
        var dec = (step.toString().split('.')[1] || '').length;
        newVal = parseFloat(newVal.toFixed(dec));
        input.value = newVal;
        input.dispatchEvent(new Event('input',  { bubbles: true }));
        input.dispatchEvent(new Event('change', { bubbles: true }));
      };

      function _injectTuneStepBtns() {
        var root = $element[0];
        if (!root) return;
        var rows = root.querySelectorAll('.fl-tune-row');
        for (var i = 0; i < rows.length; i++) {
          var row = rows[i];
          var input = row.querySelector('input[type="range"]');
          if (!input) continue;
          var valSpan = row.querySelector('.fl-tune-val');
          if (!valSpan) continue;
          // Skip if already injected
          if (valSpan.previousElementSibling && valSpan.previousElementSibling.classList.contains('fl-tune-step-group')) continue;
          var grp = document.createElement('div');
          grp.className = 'fl-tune-step-group';
          var bPrev = document.createElement('button');
          bPrev.type = 'button';
          bPrev.className = 'fl-tune-step-btn no-drag';
          bPrev.setAttribute('onclick', 'window._launchlabTuneStep(this,-1)');
          bPrev.innerHTML = '&#9664;';
          var bNext = document.createElement('button');
          bNext.type = 'button';
          bNext.className = 'fl-tune-step-btn no-drag';
          bNext.setAttribute('onclick', 'window._launchlabTuneStep(this,+1)');
          bNext.innerHTML = '&#9654;';
          grp.appendChild(bPrev);
          grp.appendChild(bNext);
          valSpan.parentNode.insertBefore(grp, valSpan);
        }
      }

      // Re-inject whenever super-cat or tab changes, and when tune groups load
      $scope.$watch('tuneSuperCatActive', function() { $timeout(_injectTuneStepBtns, 0); });
      $scope.$watch('tab', function(t) { if (t === 'tuning') $timeout(_injectTuneStepBtns, 0); });
      $scope.$watch(function() { return $scope.tuneGroups && $scope.tuneGroups.length; }, function() { $timeout(_injectTuneStepBtns, 100); });

      window._launchlabShifterSlider = function(el) {        var pct = ((+el.value - +el.min) / (+el.max - +el.min)) * 100;
        var fill = el.parentNode && el.parentNode.querySelector('.fl-tune-track-fill');
        if (fill) fill.style.width = pct + '%';
        // Attach change handler once per element
        if (!el._flShifterBound) {
          el._flShifterBound = true;
          el.addEventListener('change', function() {
            $scope.$evalAsync(function() { _applyShifterConfig(); });
          });
        }
      };



      // Apply all current slider values in a single respawn
      $scope.applyTuningVars = function() {
        var out = {};
        for (var gi = 0; gi < $scope.tuneGroups.length; gi++) {
          var vars = _tuneGroupVars($scope.tuneGroups[gi]);
          for (var vi = 0; vi < vars.length; vi++) {
            var tv = vars[vi];
            var rawVal = tv.val;
            // Reverse display-scale conversion: valDis → val (matches BeamNG's valDisToVal)
            if (tv._hasDis && tv._rawMin != null && tv._rawMax != null) {
              var disSpan = tv.max - tv.min;
              if (disSpan !== 0) {
                rawVal = ((tv.val - tv.min) / disSpan) * (tv._rawMax - tv._rawMin) + tv._rawMin;
              }
            }
            out[tv.name] = rawVal;
          }
        }
        _tunePending = {};
        // Update baselines with display values (not raw) so modified-indicator clears after apply
        for (var bgi = 0; bgi < $scope.tuneGroups.length; bgi++) {
          var bvars = _tuneGroupVars($scope.tuneGroups[bgi]);
          for (var bvi = 0; bvi < bvars.length; bvi++) {
            var btv = bvars[bvi];
            if (_presetOriginals && _presetOriginals.hasOwnProperty(btv.name)) _presetOriginals[btv.name] = btv.val;
            if (_tuneOriginals.hasOwnProperty(btv.name)) _tuneOriginals[btv.name] = btv.val;
          }
        }
        // Spara alltid senaste TC-config i GE innan respawn så att timern kan skicka om den
        _sendTCConfig();
        _applyShifterConfig();
        _saveVehicleConfig();
        bngApi.engineLua(
          'extensions.launchlab.applyTuningVars(\'' +
          JSON.stringify(out).replace(/\\/g, '\\\\').replace(/'/g, "\\'") + '\')'
        );
      };

      // Reset to last loaded preset, or vehicle defaults if no preset has been loaded.
      // Only restores UI slider values — does NOT apply to vehicle (user must hit Apply).
      $scope.resetTuningVars = function() {
        var target = _presetOriginals || _tuneOriginals;
        if (!target) return;
        // Update all tv.val in tuneGroups to target values
        _tunePending = {};
        for (var gi = 0; gi < $scope.tuneGroups.length; gi++) {
          var vars = _tuneGroupVars($scope.tuneGroups[gi]);
          for (var vi = 0; vi < vars.length; vi++) {
            var tv = vars[vi];
            if (target[tv.name] !== undefined) tv.val = target[tv.name];
          }
        }
        // Update DOM sliders to reflect reset values
        var resetLookup = {};
        for (var rgi = 0; rgi < $scope.tuneGroups.length; rgi++) {
          var rgv = _tuneGroupVars($scope.tuneGroups[rgi]);
          for (var rvi = 0; rvi < rgv.length; rvi++) resetLookup[rgv[rvi].name] = rgv[rvi];
        }
        setTimeout(function() {
          var sliders = document.querySelectorAll('.fl-tune-slider');
          for (var si = 0; si < sliders.length; si++) {
            var s    = sliders[si];
            var name = s.getAttribute('data-tvname');
            if (!name) continue;
            var tv2 = resetLookup[name];
            if (!tv2) continue;
            s.value = tv2.val;
            var mn  = parseFloat(s.min), mx = parseFloat(s.max);
            var pct = mx > mn ? ((tv2.val - mn) / (mx - mn)) * 100 : 0;
            var fill2 = s.parentNode && s.parentNode.querySelector('.fl-tune-track-fill');
            if (fill2) fill2.style.width = pct + '%';
            var row = s.parentNode && s.parentNode.parentNode;
            if (row) {
              var valSpan = row.querySelector('.fl-tune-val');
              if (valSpan) valSpan.textContent = tv2.val.toFixed(tv2.dec);
            }
          }
        }, 80);
        // Also restore shifter scope values if resetting to a preset (no auto-apply)
        if (_presetOriginals && $scope._presetShifterOriginals) {
          var sc = $scope._presetShifterOriginals;
          if (sc.enabled !== undefined)            $scope.shifter.enabled = !!sc.enabled;
          if (sc.shift12RPM !== undefined)         $scope.shifter.shift12RPM = sc.shift12RPM;
          if (sc.shift23RPM !== undefined)         $scope.shifter.shift23RPM = sc.shift23RPM;
          if (sc.shift34RPM !== undefined)         $scope.shifter.shift34RPM = sc.shift34RPM;
          if (sc.shift45RPM !== undefined)         $scope.shifter.shift45RPM = sc.shift45RPM;
          if (sc.shift56RPM !== undefined)         $scope.shifter.shift56RPM = sc.shift56RPM;
          if (sc.minThrottlePct !== undefined)     $scope.shifter.minThrottlePct = sc.minThrottlePct;
          if (sc.minShiftIntervalMs !== undefined) $scope.shifter.minShiftIntervalMs = sc.minShiftIntervalMs;
          // _applyShifterConfig() intentionally omitted — user must hit Apply
        }
      };

      $scope.activePresetName = ''; // name of last loaded preset (shown on Reset button)
      if (!$scope.tuneSuperCatActive) $scope.tuneSuperCatActive = 'engine';
      $scope.setTuneSuperCat = function(id) { $scope.tuneSuperCatActive = id; _lsSave(); };
      $scope.tuneSuperCats = [
        { id: 'engine',     label: 'Engine',     icon: '\u26A1', groups: [] },
        { id: 'drivetrain', label: 'Drivetrain', icon: '\u25B2', groups: [] },
        { id: 'suspension', label: 'Suspension', icon: '\u25C6', groups: [] },
        { id: 'general',    label: 'General',    icon: '\u25C7', groups: [] },
        { id: 'tc',         label: 'Traction',   icon: '\u25CE', groups: [] },
        { id: 'twostep',    label: '2-Step',     icon: '\u25BC', groups: [] }
      ];

      // Returns true if tv.val differs from the last loaded preset (or default if no preset)
      $scope.tuneVarModified = function(tv) {
        var baseline = _presetOriginals || _tuneOriginals;
        if (!baseline || baseline[tv.name] === undefined) return false;
        return Math.abs(tv.val - baseline[tv.name]) > 1e-9;
      };

      // ─────────────────────────────────────────────
// PRESETS  (persisted via localStorage — no Lua dependency)
      // ─────────────────────────────────────────────────────────────
      var _LS_PRESETS_KEY = 'launchlab_user_presets_v1';

      $scope.presetSelected = null;
      $scope.presetName     = '';

      var _persistPresets = function() {
        try { localStorage.setItem(_LS_PRESETS_KEY, JSON.stringify($scope.presets)); } catch(e) {}
      };

      // Load from localStorage immediately — no async Lua round-trip needed
      (function() {
        try {
          var raw = localStorage.getItem(_LS_PRESETS_KEY);
          $scope.presets = raw ? JSON.parse(raw) : [];
          if (!Array.isArray($scope.presets)) $scope.presets = [];
        } catch(e) { $scope.presets = []; }
      })();

      $scope.savePreset = function() {
        var name = ($scope.presetName || '').trim();
        if (!name) return;
        var vals = {};
        if ($scope.tuneGroups && $scope.tuneGroups.length) {
          for (var gi = 0; gi < $scope.tuneGroups.length; gi++) {
            var vars = _tuneGroupVars($scope.tuneGroups[gi]);
            for (var vi = 0; vi < vars.length; vi++) vals[vars[vi].name] = vars[vi].val;
          }
        }
        var s = $scope.shifter;
        var shifterSnap = {
          enabled: s.enabled,
          shift12RPM: s.shift12RPM,
          shift23RPM: s.shift23RPM,
          shift34RPM: s.shift34RPM,
          shift45RPM: s.shift45RPM,
          shift56RPM: s.shift56RPM,
          minThrottlePct: s.minThrottlePct,
          minShiftIntervalMs: s.minShiftIntervalMs
        };
        var t = $scope.tc;
        var tcSnap = {
          atcEnabled:      t.atcEnabled,
          atcTargetSlip:   t.atcTargetSlip,
          atcAggression:   t.atcAggression,
          atcMinSpeedKph:  t.atcMinSpeedKph,
          atcCutStyle:     t.atcCutStyle,
          awlEnabled:      t.awlEnabled,
          awlMethod:       t.awlMethod,
          awlTargetDeg:    t.awlTargetDeg,
          awlAggression:   t.awlAggression,
          awlMinSpeedKph:  t.awlMinSpeedKph,
          recoveryRate:    t.recoveryRate,
          attackRate:      t.attackRate,
        };
        var cv = $scope.converter;
        var convSnap = {
          overrideEnabled:       cv.overrideEnabled,
          diameterIn:            cv.diameterIn,
          stallTorqueRatio:      cv.stallTorqueRatio,
          couplingAVRatio:       cv.couplingAVRatio,
          converterStiffness:    cv.converterStiffness,
          fluidType:             cv.fluidType,
          lockupClutchTorque:    cv.lockupClutchTorque,
          lockupClutchDampRatio: cv.lockupClutchDampRatio,
        };
        var list = $scope.presets.slice();
        for (var i = 0; i < list.length; i++) {
          if (list[i].name === name) { list[i].vals = vals; list[i].shifter = shifterSnap; list[i].tc = tcSnap; list[i].conv = convSnap; $scope.presets = list; _persistPresets(); $scope.presetName = ''; return; }
        }
        list.push({ name: name, vals: vals, shifter: shifterSnap, tc: tcSnap, conv: convSnap });
        $scope.presets = list;
        _persistPresets();
        $scope.presetName = '';
      };

      $scope.loadPreset = function(preset) {
        if (!preset || !preset.vals) return;
        var vals = preset.vals;
        // Snapshot this preset as the new reset target — convert raw vals to display scale
        _presetOriginals = {};
        $scope._presetShifterOriginals = preset.shifter ? Object.assign({}, preset.shifter) : null;
        $scope.activePresetName = preset.name;
        for (var gi = 0; gi < $scope.tuneGroups.length; gi++) {
          var vars = _tuneGroupVars($scope.tuneGroups[gi]);
          for (var vi = 0; vi < vars.length; vi++) {
            var tv = vars[vi];
            if (!vals.hasOwnProperty(tv.name)) continue;
            var rawV = parseFloat(vals[tv.name]);
            var dispV = rawV;
            if (tv._hasDis && tv._rawMin != null && tv._rawMax != null) {
              var rawSpan = tv._rawMax - tv._rawMin;
              if (rawSpan !== 0) dispV = tv.min + (rawV - tv._rawMin) / rawSpan * (tv.max - tv.min);
            }
            dispV = parseFloat(dispV.toFixed(tv.dec + 1));
            _presetOriginals[tv.name] = dispV;
            tv.val = dispV;
            _tunePending[tv.name] = true;
          }
        }
        // Load shifter settings if present
        if (preset.shifter) {
          var sc = preset.shifter;
          if (sc.enabled !== undefined)            $scope.shifter.enabled = !!sc.enabled;
          if (sc.shift12RPM !== undefined)         $scope.shifter.shift12RPM = sc.shift12RPM;
          if (sc.shift23RPM !== undefined)         $scope.shifter.shift23RPM = sc.shift23RPM;
          if (sc.shift34RPM !== undefined)         $scope.shifter.shift34RPM = sc.shift34RPM;
          if (sc.shift45RPM !== undefined)         $scope.shifter.shift45RPM = sc.shift45RPM;
          if (sc.shift56RPM !== undefined)         $scope.shifter.shift56RPM = sc.shift56RPM;
          if (sc.minThrottlePct !== undefined)     $scope.shifter.minThrottlePct = sc.minThrottlePct;
          if (sc.minShiftIntervalMs !== undefined) $scope.shifter.minShiftIntervalMs = sc.minShiftIntervalMs;
          _applyShifterConfig();
        }
        // Load TC settings if present
        if (preset.tc) {
          var tc = preset.tc;
          if (tc.atcEnabled      !== undefined) $scope.tc.atcEnabled      = !!tc.atcEnabled;
          if (tc.atcTargetSlip   !== undefined) $scope.tc.atcTargetSlip   = +tc.atcTargetSlip;
          if (tc.atcAggression   !== undefined) $scope.tc.atcAggression   = +tc.atcAggression;
          if (tc.atcMinSpeedKph  !== undefined) $scope.tc.atcMinSpeedKph  = +tc.atcMinSpeedKph;
          if (tc.atcCutStyle     !== undefined) $scope.tc.atcCutStyle     = tc.atcCutStyle;
          if (tc.awlEnabled      !== undefined) $scope.tc.awlEnabled      = !!tc.awlEnabled;
          if (tc.awlMethod       !== undefined) $scope.tc.awlMethod       = tc.awlMethod;
          if (tc.awlTargetDeg    !== undefined) $scope.tc.awlTargetDeg    = +tc.awlTargetDeg;
          if (tc.awlAggression   !== undefined) $scope.tc.awlAggression   = +tc.awlAggression;
          if (tc.awlMinSpeedKph  !== undefined) $scope.tc.awlMinSpeedKph  = +tc.awlMinSpeedKph;
          if (tc.recoveryRate    !== undefined) $scope.tc.recoveryRate    = +tc.recoveryRate;
          if (tc.attackRate      !== undefined) $scope.tc.attackRate      = +tc.attackRate;
          _sendTCConfig();
          _saveVehicleConfig();
        }
        // Load converter settings if present
        if (preset.conv) {
          var pc = preset.conv;
          if (pc.overrideEnabled       !== undefined) $scope.converter.overrideEnabled       = !!pc.overrideEnabled;
          if (pc.diameterIn            !== undefined) $scope.converter.diameterIn            = +pc.diameterIn;
          if (pc.stallTorqueRatio      !== undefined) $scope.converter.stallTorqueRatio      = +pc.stallTorqueRatio;
          if (pc.couplingAVRatio       !== undefined) $scope.converter.couplingAVRatio       = +pc.couplingAVRatio;
          if (pc.converterStiffness    !== undefined) $scope.converter.converterStiffness    = +pc.converterStiffness;
          if (pc.fluidType             !== undefined) $scope.converter.fluidType             = pc.fluidType;
          if (pc.lockupClutchTorque    !== undefined) $scope.converter.lockupClutchTorque    = +pc.lockupClutchTorque;
          if (pc.lockupClutchDampRatio !== undefined) $scope.converter.lockupClutchDampRatio = +pc.lockupClutchDampRatio;
          if ($scope.converter.overrideEnabled) _applyConverterConfig();
        }
        setTimeout(function() {
          var sliders = document.querySelectorAll('.fl-tune-slider');
          for (var si = 0; si < sliders.length; si++) {
            var s = sliders[si];
            var nm = s.getAttribute('data-tvname');
            if (!nm || !vals.hasOwnProperty(nm)) continue;
            var v = parseFloat(vals[nm]);
            s.value = v;
            var mn = parseFloat(s.min), mx = parseFloat(s.max);
            var pct = mx > mn ? ((v - mn) / (mx - mn)) * 100 : 0;
            var fill = s.parentNode && s.parentNode.querySelector('.fl-tune-track-fill');
            if (fill) fill.style.width = pct + '%';
            var row = s.parentNode && s.parentNode.parentNode;
            if (row) {
              var valSpan = row.querySelector('.fl-tune-val');
              var _d = s.getAttribute('data-dec'); var dec = parseInt(_d != null ? _d : '2', 10);
              if (valSpan) valSpan.textContent = v.toFixed(dec);
            }
          }
        }, 60);
      };

      $scope.deletePreset = function(preset, $event) {
        if ($event) $event.stopPropagation();
        if (!preset) return;
        $scope.presets = $scope.presets.filter(function(p) { return p.name !== preset.name; });
        _persistPresets();
      };

      // ─────────────────────────────────────────────
      // UNIT FORMATTERS
      // ─────────────────────────────────────────────
      var IN_TO_M  = 0.0254;
      var IN_TO_MM = 25.4;
      var FT_TO_M = 0.3048;
      var M_TO_FT = 3.28084;
      var KG_TO_LBS = 2.20462;

      $scope.fmtLen = function(vIn) {
        if (!$scope.hasNum(vIn)) return 'n/a';
        return $scope.useMetric
          ? (vIn * IN_TO_MM).toFixed(0) + ' mm'
          : parseFloat(vIn).toFixed(1) + '"';
      };

      $scope.fmtDeg = function(deg) {
        if (!$scope.hasNum(deg)) return 'n/a';
        return parseFloat(deg).toFixed(2) + '\u00b0';
      };

      $scope.fmtWeight = function() {
        var d = $scope.data;
        if (!$scope.hasNum(d.massKg)) return 'n/a';
        return $scope.useMetric
          ? parseFloat(d.massKg).toFixed(0) + ' kg'
          : (d.massKg * KG_TO_LBS).toFixed(0) + ' lbs';
      };

      $scope.fmtSpeed = function(ms) {
        if (!$scope.hasNum(ms)) return 'n/a';
        var abs = Math.abs(ms);
        return $scope.useMetric
          ? (abs * 3.6).toFixed(1) + ' km/h'
          : (abs * 2.23694).toFixed(1) + ' mph';
      };

      $scope.fmtRideHeight = function(m) {
        if (!$scope.hasNum(m)) return 'n/a';
        return $scope.useMetric
          ? (m * 1000).toFixed(0) + ' mm'
          : (m / IN_TO_M).toFixed(2) + '"';
      };

      $scope.fmtBoost = function(kpa) {
        if (!$scope.hasNum(kpa)) return 'n/a';
        return $scope.useMetric
          ? (kpa / 100).toFixed(2) + ' bar'
          : (kpa / 6.89475729).toFixed(2) + ' psi';
      };

      // ─────────────────────────────────────────────
      $scope.fmtDistance = function(m) {
        if (!$scope.hasNum(m)) return 'n/a';
        return $scope.useMetric
          ? parseFloat(m).toFixed(1) + ' m'
          : (m * M_TO_FT).toFixed(1) + ' ft';
      };
      $scope.logStopDistanceUnit = function() {
        return $scope.useMetric ? 'm' : 'ft';
      };
      $scope.syncLogStopDistanceDisplay = function() {
        var meters = parseFloat($scope.logOptions.stopDistanceM);
        if (!isFinite(meters)) {
          $scope.logOptions.stopDistanceDisplay = '';
          return;
        }
        var displayValue = $scope.useMetric ? meters : (meters * M_TO_FT);
        $scope.logOptions.stopDistanceDisplay = Math.round(displayValue);
      };
      $scope.syncLogStopDistanceDisplay();
      $scope.fmtLogVelocity = function(ms) {
        if (!$scope.hasNum(ms)) return 'n/a';
        return $scope.useMetric
          ? (ms * 1000).toFixed(0) + ' mm/s'
          : (ms * 39.37007874015748).toFixed(2) + ' in/s';
      };
      $scope.logDurationS = function() {
        var rows = _asArray($scope.logState.rows);
        if (!rows.length) return 0;
        return rows[rows.length - 1].t || 0;
      };
      $scope.lastLogRow = function() {
        var rows = _asArray($scope.logState.rows);
        return rows.length ? rows[rows.length - 1] : null;
      };

      $scope.fmtLogSignalValue = function(sig, value) {
        if (!sig || value === null || value === undefined || value === '') return 'n/a';
        if (sig.fmt !== 'gear' && isNaN(value)) return 'n/a';
        switch (sig.fmt) {
          case 'lenM':    return $scope.fmtRideHeight(value);
          case 'travelM': return $scope.fmtRideHeight(value);
          case 'lenIn':   return $scope.fmtLen(value);
          case 'velMps':  return $scope.fmtLogVelocity(value);
          case 'pct':     return parseFloat(value).toFixed(1) + '%';
          case 'deg':     return $scope.fmtDeg(value);
          case 'speed':   return $scope.fmtSpeed(value);
          case 'boost':   return $scope.fmtBoost(value);
          case 'rpm':     return parseFloat(value).toFixed(0) + ' rpm';
          case 'gear':    return String(value);
          case 'g':       return parseFloat(value).toFixed(2) + ' g';
          case 'onoff':   return value ? 'ON' : 'OFF';
          default:        return parseFloat(value).toFixed(3);
        }
      };
      $scope.logSignalReadout = function(sig) {
        var row = $scope.lastLogRow();
        if (!row || !sig) return 'n/a';
        return $scope.fmtLogSignalValue(sig, row[sig.key]);
      };
      $scope.logAxisDisplayName = function() {
        var mode = $scope.logOptions.xAxisMode || 'time';
        if (mode === 'speed') return 'Speed axis';
        if (mode === 'rpm') return 'RPM axis';
        if (mode === 'distance') return 'Distance axis';
        return 'Time axis';
      };
      $scope.logAxisLabel = function() {
        var mode = $scope.logOptions.xAxisMode || 'time';
        for (var i = 0; i < $scope.logAxisModes.length; i++) {
          if ($scope.logAxisModes[i].key === mode) return $scope.logAxisModes[i].label;
        }
        return 'Time';
      };
      $scope.logTimelineEnabledCount = function() {
        return _asArray($scope.logTimelineMarkers).filter(function(marker) {
          return !!(marker && marker.enabled);
        }).length;
      };
      $scope.logTimelineLabel = function() {
        var markers = _asArray($scope.logTimelineMarkers);
        var enabled = $scope.logTimelineEnabledCount();
        if (!markers.length || enabled <= 0) return 'Off';
        if (enabled >= markers.length) return 'All';
        if (enabled === 1) {
          for (var i = 0; i < markers.length; i++) {
            if (markers[i] && markers[i].enabled) return markers[i].label;
          }
        }
        return enabled + ' On';
      };
      $scope.logOptionsSummary = function() {
        var parts = [];
        if ($scope.logOptions.autoStartOnTransbrake) parts.push('TB');
        if ($scope.logOptions.stopOnBrake) parts.push('Brake');
        if ($scope.logOptions.stopOnMissionRestart) parts.push('Restart');
        if ($scope.logOptions.stopAtDistance) parts.push('Distance');
        if (!parts.length) return 'All off';
        return parts.join(' / ');
      };
      $scope.logStatusLabel = function() {
        if ($scope.logState.active) return $scope.logState.paused ? 'Paused' : 'REC';
        if ($scope.logOptions.autoStartOnTransbrake && $scope.logState.transbrakeArmed) return 'Armed';
        return 'Ready';
      };
      $scope.logBadgeLabel = function() {
        if ($scope.logState.active) return $scope.logState.paused ? 'PAUSED' : 'REC';
        if ($scope.logOptions.autoStartOnTransbrake && $scope.logState.transbrakeArmed) return 'ARMED';
        return 'READY';
      };
      $scope.logStatusClass = function() {
        if ($scope.logState.active) return $scope.logState.paused ? 'fl-status-chip--paused' : 'fl-status-chip--rec';
        if ($scope.logOptions.autoStartOnTransbrake && $scope.logState.transbrakeArmed) return 'fl-status-chip--armed';
        return 'fl-status-chip--ready';
      };
      $scope.logStatusDotClass = function() {
        if ($scope.logState.active) return $scope.logState.paused ? 'fl-status-chip-dot--paused' : 'fl-status-chip-dot--rec';
        if ($scope.logOptions.autoStartOnTransbrake && $scope.logState.transbrakeArmed) return 'fl-status-chip-dot--armed';
        return 'fl-status-chip-dot--ready';
      };
      $scope.logStatusLine = function() {
        if ($scope.logState.active) {
          return 'Distance ' + $scope.fmtDistance($scope.logState.distanceM);
        }
        if ($scope.logOptions.autoStartOnTransbrake) {
          return 'Waiting for transbrake release';
        }
        return 'Ready for manual start';
      };

      // ACTIONS  (all route to the independent launchlab GE extension)
      // ─────────────────────────────────────────────
      $scope.toggleUnit = function() {
        $scope.useMetric = !$scope.useMetric;
        $scope.syncLogStopDistanceDisplay();
        bngApi.engineLua(
          'extensions.launchlab.setMetric(' + ($scope.useMetric ? 'true' : 'false') + ')'
        );
        _lsSave();
      };

      $scope.doRefresh   = function() { bngApi.engineLua('extensions.launchlab.refresh()'); };
      $scope.doReset     = function() { bngApi.engineLua('extensions.launchlab.reset()'); };
      $scope.doReloadLua = function() {
        if (window._launchlabDevReloadAll) return window._launchlabDevReloadAll();
        bngApi.engineLua('if extensions and extensions.reload then extensions.reload("launchlab") elseif extensions and extensions.load then extensions.load("launchlab") end if extensions and extensions.launchlab and extensions.launchlab.setLogMaster then extensions.launchlab.setLogMaster(true) end if extensions and extensions.launchlab and extensions.launchlab.refresh then extensions.launchlab.refresh() end if type(reloadUI) == "function" then reloadUI() end');
      };

      function _asArray(value) {
        return Array.isArray(value) ? value : [];
      }

      function _commitScope(mutator) {
        if ($scope.$$destroyed) return;
        $scope.$evalAsync(mutator);
      }

      window._launchlabCadInvoke = function(fnName, arg) {
        try {
          if ($scope.$$destroyed || typeof $scope[fnName] !== 'function') return false;
          $scope.$evalAsync(function() {
            if (arg !== undefined) $scope[fnName](arg);
            else $scope[fnName]();
          });
          return true;
        } catch (e) {
          return false;
        }
      };

      window._launchlabCadPointer = function(evt, fnName, arg) {
        try {
          if (evt) {
            if (typeof evt.preventDefault === 'function') evt.preventDefault();
            if (typeof evt.stopPropagation === 'function') evt.stopPropagation();
            if (typeof evt.stopImmediatePropagation === 'function') evt.stopImmediatePropagation();
          }
        } catch (e) {}
        return window._launchlabCadInvoke ? window._launchlabCadInvoke(fnName, arg) : false;
      };

      window._launchlabCadPointerAttr = function(evt, el, fnName, attrName) {
        var arg;
        try {
          arg = el && typeof el.getAttribute === 'function' ? el.getAttribute(attrName) : undefined;
        } catch (e) {
          arg = undefined;
        }
        return window._launchlabCadPointer ? window._launchlabCadPointer(evt, fnName, arg) : false;
      };

      function _luaBool(method, value) {
        bngApi.engineLua('extensions.launchlab.' + method + '(' + (value ? 'true' : 'false') + ')');
      }

      $scope.startLog = function() {
        $scope.logState.sampleCount = 0;
        $scope.logState.distanceM = 0;
        $scope.logState.rows = [];
        $scope.logState.cols = [];
        _resetLogView();
        bngApi.engineLua('extensions.launchlab.startLog()');
      };
      $scope.stopLog  = function() { bngApi.engineLua('extensions.launchlab.stopLog()'); };
      $scope.pauseLog = function() { bngApi.engineLua('extensions.launchlab.pauseLog()'); };
      $scope.resumeLog = function() { bngApi.engineLua('extensions.launchlab.resumeLog()'); };
      $scope.clearLog = function() {
        bngApi.engineLua('extensions.launchlab.clearLog()');
        $scope.logState.sampleCount = 0;
        $scope.logState.distanceM = 0;
        $scope.logState.rows = [];
        $scope.logState.cols = [];
        _logGhostRun = null;
        $scope.logHasGhost = false;
        $scope.logGhostSampleCount = 0;
        $scope.logGhostDistanceM   = 0;
        $scope.logGhostDurationS   = 0;
        $scope.logViewRun = 1;
        _resetLogView();
      };
      $scope.switchLogRun = function(n) {
        if (n === 2 && !$scope.logHasGhost) return;
        $scope.logViewRun = n;
        _resetLogView();
      };
      $scope.toggleLogMaster = function() {
        $scope.logOptions.masterEnabled = !$scope.logOptions.masterEnabled;
        _luaBool('setLogMaster', $scope.logOptions.masterEnabled);
        _lsSave();
      };
      $scope.toggleLogAutoStart = function() {
        $scope.logOptions.autoStartOnTransbrake = !$scope.logOptions.autoStartOnTransbrake;
        _luaBool('setLogAutoStartOnTransbrake', $scope.logOptions.autoStartOnTransbrake);
        _lsSave();
      };
      $scope.toggleLogStopOnBrake = function() {
        $scope.logOptions.stopOnBrake = !$scope.logOptions.stopOnBrake;
        _luaBool('setLogStopOnBrake', $scope.logOptions.stopOnBrake);
        _lsSave();
      };
      $scope.toggleLogStopOnMissionRestart = function() {
        $scope.logOptions.stopOnMissionRestart = !$scope.logOptions.stopOnMissionRestart;
        _luaBool('setLogStopOnMissionRestart', $scope.logOptions.stopOnMissionRestart);
        _lsSave();
      };
      $scope.toggleLogStopAtDistance = function() {
        $scope.logOptions.stopAtDistance = !$scope.logOptions.stopAtDistance;
        _luaBool('setLogStopAtDistance', $scope.logOptions.stopAtDistance);
        _lsSave();
      };
      $scope.toggleLogOptionsCard = function() {
        $scope.logOptionsCardOpen = !$scope.logOptionsCardOpen;
        if (!$scope.logOptionsCardOpen) {
          $scope.logAxisMenuOpen = false;
          $scope.logTimelineMenuOpen = false;
        }
      };
      $scope.toggleLogAxisMenu = function() {
        $scope.logOptionsCardOpen = true;
        $scope.logTimelineMenuOpen = false;
        $scope.logAxisMenuOpen = !$scope.logAxisMenuOpen;
      };
      $scope.toggleLogTimelineMenu = function() {
        $scope.logOptionsCardOpen = true;
        $scope.logAxisMenuOpen = false;
        $scope.logTimelineMenuOpen = !$scope.logTimelineMenuOpen;
      };
      $scope.commitLogStopDistance = function() {
        var displayValue = parseFloat($scope.logOptions.stopDistanceDisplay);
        if (isNaN(displayValue)) displayValue = $scope.useMetric ? 402 : Math.round(402 * M_TO_FT);
        var meters = $scope.useMetric ? displayValue : (displayValue / M_TO_FT);
        if (meters < 1) meters = 1;
        if (meters > 5000) meters = 5000;
        $scope.logOptions.stopDistanceM = meters;
        $scope.syncLogStopDistanceDisplay();
        bngApi.engineLua('extensions.launchlab.setLogStopDistanceM(' + meters + ')');
        _lsSave();
      };
      $scope.setLogAxisMode = function(mode) {
        $scope.logOptions.xAxisMode = mode;
        $scope.logAxisMenuOpen = false;
        _resetLogView();
      };
      $scope.toggleLogTimelineMarker = function(key) {
        var markers = _asArray($scope.logTimelineMarkers);
        for (var i = 0; i < markers.length; i++) {
          if (markers[i] && markers[i].key === key) {
            markers[i].enabled = !markers[i].enabled;
            break;
          }
        }
      };
      $scope.toggleLogChannelByKey = function(key) {
        var i;
        for (i = 0; i < $scope.logSignals.length; i++) {
          if ($scope.logSignals[i].key === key) {
            $scope.toggleChannel($scope.logSignals[i]);
            break;
          }
        }
      };
      $scope.toggleLogSignalGroup = function(groupKey) {
        $scope.logSignalGroupOpen[groupKey] = !$scope.logSignalGroupOpen[groupKey]; _lsSave();
      };
      $scope.isLogSignalGroupOpen = function(groupKey) {
        return !!$scope.logSignalGroupOpen[groupKey];
      };
      $scope.logSignalGroupActiveCount = function(groupKey) {
        var i;
        for (i = 0; i < $scope.logSignalGroups.length; i++) {
          if ($scope.logSignalGroups[i].key !== groupKey) continue;
          return $scope.logSignalGroups[i].signals.filter(function(sig) { return !!sig.enabled; }).length;
        }
        return 0;
      };
      $scope.logSignalGroupCountLabel = function(group) {
        if (!group || !group.signals) return '0';
        var active = $scope.logSignalGroupActiveCount(group.key);
        return active + '/' + group.signals.length;
      };

      $scope.recentLogRows = function() {
        var rows = _asArray($scope.logState.rows);
        return rows.length > 80 ? rows.slice(rows.length - 80) : rows;
      };

      $scope.exportCsv = function() {
        var rows = _asArray($scope.logState.rows);
        var cols = _asArray($scope.logState.cols);
        if (!rows.length || !cols.length) return;

        var M_TO_IN    = 39.37007874;
        var MPS_TO_MPH = 2.23693629;
        var KPA_TO_PSI = 0.14503774;
        var M_TO_FT    = 3.28084;
        var KG_TO_LB   = 2.20462262;

        // Map raw key → { label, convert, decimals }
        var colDefs = {
          t:                    { label: 'Time (s)',               mult: 1,          dec: 3 },
          distance_m:           { label: 'Distance (ft)',          mult: M_TO_FT,    dec: 2 },
          shockFL_m:            { label: 'Shock FL (in)',          mult: M_TO_IN,    dec: 3 },
          shockFR_m:            { label: 'Shock FR (in)',          mult: M_TO_IN,    dec: 3 },
          shockRL_m:            { label: 'Shock RL (in)',          mult: M_TO_IN,    dec: 3 },
          shockRR_m:            { label: 'Shock RR (in)',          mult: M_TO_IN,    dec: 3 },
          frontTravel_m:        { label: 'Front Travel (in)',      mult: M_TO_IN,    dec: 3 },
          rearTravel_m:         { label: 'Rear Travel (in)',       mult: M_TO_IN,    dec: 3 },
          frontShockVel_mps:    { label: 'Front Shock Vel (in/s)', mult: M_TO_IN,    dec: 3 },
          rearShockVel_mps:     { label: 'Rear Shock Vel (in/s)',  mult: M_TO_IN,    dec: 3 },
          rideFront_m:          { label: 'Ride Height F (in)',     mult: M_TO_IN,    dec: 3 },
          rideRear_m:           { label: 'Ride Height R (in)',     mult: M_TO_IN,    dec: 3 },
          antiSquat_pct:        { label: 'Anti-Squat (%)',         mult: 1,          dec: 1 },
          icHeight_in:          { label: 'IC Height (in)',         mult: 1,          dec: 2 },
          upper_deg:            { label: 'Upper Link (deg)',       mult: 1,          dec: 2 },
          lower_deg:            { label: 'Lower Link (deg)',       mult: 1,          dec: 2 },
          axleSteer_deg:        { label: 'Axle Steer (deg)',       mult: 1,          dec: 3 },
          pinion_deg:           { label: 'Pinion (deg)',           mult: 1,          dec: 2 },
          pitch_deg:            { label: 'Pitch (deg)',            mult: 1,          dec: 2 },
          speed_mps:            { label: 'Speed (mph)',            mult: MPS_TO_MPH, dec: 2 },
          frontWheelSpeed_mps:  { label: 'Front Wheel Speed (mph)',mult: MPS_TO_MPH, dec: 2 },
          rearWheelSpeed_mps:   { label: 'Rear Wheel Speed (mph)', mult: MPS_TO_MPH, dec: 2 },
          driveshaft_rpm:       { label: 'Driveshaft (rpm)',       mult: 1,          dec: 0 },
          throttle_pct:         { label: 'Throttle (%)',           mult: 1,          dec: 1 },
          boost_kpa:            { label: 'Boost (psi)',            mult: KPA_TO_PSI, dec: 2 },
          engineRpm:            { label: 'Engine (rpm)',           mult: 1,          dec: 0 },
          gear:                 { label: 'Gear',                   mult: null,       dec: 0 },
          converterSlip_pct:    { label: 'Conv. Slip (%)',         mult: 1,          dec: 1 },
          gLong:                { label: 'G-Long',                 mult: 1,          dec: 3 },
          brakeInput:           { label: 'Brake (%)',              mult: 1,          dec: 2 }
        };

        function fmtVal(v, mult, dec) {
          if (v === undefined || v === null || v === '') return '';
          var n = parseFloat(v);
          if (isNaN(n)) return v;
          if (mult !== null && mult !== 1) n = n * mult;
          return dec === 0 ? Math.round(n) : n.toFixed(dec);
        }

        function fmtNum(v, dec) { return fmtVal(v, 1, dec); }

        // ── Static geometry metadata block ───────────────────────────────
        var d   = $scope.data       || {};
        var r0  = rows[0]           || {};   // first log row — matches what was on screen at log start
        var M_TO_IN_META = 39.37007874;
        var M_TO_FT_META = 3.28084;
        var meta = [];

        meta.push('# LAUNCHLAB DATA LOG — ' + new Date().toLocaleString());
        meta.push('#');

        // ── Suspension geometry ───────────────────────────────────────────
        meta.push('# ── SUSPENSION GEOMETRY ─────────────────────────────────');
        if (d.wheelbaseIn   != null) meta.push('# Wheelbase,' + fmtNum(d.wheelbaseIn, 2) + ',in');
        if (d.upperLenIn    != null) meta.push('# Upper Link Length,' + fmtNum(d.upperLenIn, 3) + ',in');
        if (d.lowerLenIn    != null) meta.push('# Lower Link Length,' + fmtNum(d.lowerLenIn, 3) + ',in');
        if (d.separationIn  != null) meta.push('# Link Separation (vertical),' + fmtNum(d.separationIn, 3) + ',in');
        if (d.rearRadiusIn  != null) meta.push('# Rear Tire Diameter,' + fmtNum(d.rearRadiusIn * 2, 3) + ',in');
        if (d.frontRadiusIn != null) meta.push('# Front Tire Diameter,' + fmtNum(d.frontRadiusIn * 2, 3) + ',in');
        // Use first log row values so these match what was on screen during the run
        var r0AS = r0.antiSquat_pct; if (r0AS != null && r0AS !== '') meta.push('# Anti-Squat (at start),' + fmtNum(r0AS, 1) + ',%');
        var r0IC = r0.icHeight_in;   if (r0IC != null && r0IC !== '') meta.push('# IC Height (at start),' + fmtNum(r0IC, 2) + ',in');
        var r0PN = r0.pinion_deg;    if (r0PN != null && r0PN !== '') meta.push('# Pinion Angle (at start),' + fmtNum(r0PN, 2) + ',deg');
        var r0UL = r0.upper_deg;     if (r0UL != null && r0UL !== '') meta.push('# Upper Link Angle (at start),' + fmtNum(r0UL, 2) + ',deg');
        var r0LL = r0.lower_deg;     if (r0LL != null && r0LL !== '') meta.push('# Lower Link Angle (at start),' + fmtNum(r0LL, 2) + ',deg');
        meta.push('#');

        // ── Weight & balance ──────────────────────────────────────────────
        meta.push('# ── WEIGHT & BALANCE ────────────────────────────────────');
        if (d.massKg   != null) meta.push('# Vehicle Weight,' + fmtNum(d.massKg * KG_TO_LB, 0) + ',lb');
        if (d.massKg   != null) meta.push('# Vehicle Weight,' + fmtNum(d.massKg, 0) + ',kg');
        if (d.frontPct != null) meta.push('# Weight Front,' + fmtNum(d.frontPct, 1) + ',%');
        if (d.rearPct  != null) meta.push('# Weight Rear,' + fmtNum(d.rearPct, 1) + ',%');
        if (d.cg0 && d.cg0.z != null) meta.push('# CG Height,' + fmtNum(d.cg0.z, 2) + ',in');
        if (d.cg0 && d.cg0.y != null) meta.push('# CG Distance from Rear Axle,' + fmtNum(d.cg0.y, 2) + ',in');
        meta.push('#');

        // ── Tuning variables grouped by category ─────────────────────────
        var tvars = d.tuningVars;
        if (tvars && tvars.length) {
          // Detect front/rear from raw variable name (_F… vs _R/_RL/_RR…)
          var _getFR = function(name) {
            var n = (name || '').toUpperCase();
            if (/_F([_0-9]|$)/.test(n)) return 'front';
            if (/_R([LR_0-9]|$)/.test(n)) return 'rear';
            return null;
          };

          // Render one header + rows block; skips silently when vars is empty
          var _renderSection = function(heading, sVars) {
            if (!sVars || !sVars.length) return;
            meta.push('# ── ' + heading + ' ─────────────────────────────────────────────');
            meta.push('# Name,Current,Min,Max,Unit');
            for (var vi = 0; vi < sVars.length; vi++) {
              var tv    = sVars[vi];
              var label = (tv.title && tv.title !== '') ? tv.title : tv.name;
              if (label.charAt(0) === '$') label = label.slice(1);
              meta.push('# ' + label + ',' + fmtNum(tv.val, 3) + ',' + fmtNum(tv.min, 3) + ',' + fmtNum(tv.max, 3) + ',' + (tv.unit || ''));
            }
            meta.push('#');
          };

          // Group by BeamNG category, preserving insertion order
          var catOrder = [];
          var catMap   = {};
          for (var ti = 0; ti < tvars.length; ti++) {
            var tv  = tvars[ti];
            var cat = (tv.category && tv.category !== '') ? tv.category : 'Other';
            cat = cat.charAt(0).toUpperCase() + cat.slice(1);
            if (!catMap[cat]) { catMap[cat] = []; catOrder.push(cat); }
            catMap[cat].push(tv);
          }

          for (var ci = 0; ci < catOrder.length; ci++) {
            var cat     = catOrder[ci];
            var catVars = catMap[cat];
            var catU    = cat.toUpperCase();

            if (catU === 'SUSPENSION') {
              var sF = [], sR = [], sO = [];
              for (var vi = 0; vi < catVars.length; vi++) {
                var fr = _getFR(catVars[vi].name);
                if (fr === 'front') sF.push(catVars[vi]);
                else if (fr === 'rear') sR.push(catVars[vi]);
                else sO.push(catVars[vi]);
              }
              _renderSection('SUSPENSION — FRONT', sF);
              _renderSection('SUSPENSION — REAR',  sR);
              _renderSection('SUSPENSION — OTHER', sO);

            } else if (catU === 'WHEELS') {
              var wF = [], wR = [], wO = [];
              for (var vi = 0; vi < catVars.length; vi++) {
                var fr = _getFR(catVars[vi].name);
                if (fr === 'front') wF.push(catVars[vi]);
                else if (fr === 'rear') wR.push(catVars[vi]);
                else wO.push(catVars[vi]);
              }
              _renderSection('WHEELS — FRONT', wF);
              _renderSection('WHEELS — REAR',  wR);
              _renderSection('WHEELS — OTHER', wO);

            } else if (catU === 'ENGINE') {
              var eMPH = [], ePSI = [], eOther = [];
              for (var vi = 0; vi < catVars.length; vi++) {
                var u = (catVars[vi].unit || '').toUpperCase();
                if (u === 'MPH') eMPH.push(catVars[vi]);
                else if (u === 'PSI') ePSI.push(catVars[vi]);
                else eOther.push(catVars[vi]);
              }
              // Sort speed/boost targets by their numeric index (Speed 0, 1, 2…)
              var _numSort = function(a, b) {
                var na = parseInt((a.title || a.name).replace(/\D/g,''), 10) || 0;
                var nb = parseInt((b.title || b.name).replace(/\D/g,''), 10) || 0;
                return na - nb;
              };
              eMPH.sort(_numSort);
              ePSI.sort(_numSort);
              _renderSection('ENGINE — SPEED TARGETS (MPH)',  eMPH);
              _renderSection('ENGINE — BOOST TARGETS (PSI)',  ePSI);
              _renderSection('ENGINE — OTHER',                eOther);

            } else {
              _renderSection(catU, catVars);
            }
          }
        }

        // ── Time-series data ──────────────────────────────────────────────
        var allKeys = ['t'].concat(cols);
        var headers = allKeys.map(function(k) {
          return colDefs[k] ? colDefs[k].label : k;
        });

        var lines = rows.map(function(r) {
          return allKeys.map(function(k) {
            var def = colDefs[k];
            var raw = k === 't' ? r.t : r[k];
            if (!def) return (raw !== undefined ? raw : '');
            return fmtVal(raw, def.mult, def.dec);
          }).join(',');
        });

        var csv  = meta.join('\n') + '\n' + headers.join(',') + '\n' + lines.join('\n');
        var escaped = csv.replace(/\\/g, '\\\\').replace(/'/g, "\\'").replace(/\r/g, '').replace(/\n/g, '\\n');
        bngApi.engineLua('extensions.launchlab.saveCsv(\'' + escaped + '\')');
      };

      $scope.copyDebug = function() {
        var el = document.getElementById('fl-debug-pre');
        if (el) { window.getSelection().selectAllChildren(el); }
      };

      $scope.toggleChannel = function(ch) { ch.enabled = !ch.enabled; _lsSave(); };

      // ─────────────────────────────────────────────
      // GUIHOOKS — receive data from launchlab.lua
      // ─────────────────────────────────────────────
      var unListenData = $scope.$on('LaunchLabUpdate', function(event, d) {
        if (!d) return;
        _commitScope(function() {
          // Detect vehicle switch — load saved config or reset to defaults
          var vehicleChanged = d.vehicleKey && d.vehicleKey !== _activeVehicleKey;
          if (vehicleChanged) {
            _activeVehicleKey = d.vehicleKey;
            // Reset live telemetry/display state first
            $scope.converter.hasConverter = null;
            $scope.converter.slipRPM     = 0;
            $scope.converter.speedRatio  = 0;
            $scope.converter.lockupRatio = 0;
            $scope.converter.efficiency  = 0;
            $scope.converter.presetInfo  = null;
            $scope.converter.presetKey   = '';
            $scope.converter.presetLabel = '';
            $scope.ecu.hasEngine        = null;
            $scope.ecu.origMaxRPM       = 0;
            $scope.ecu.origMaxTorqueNm  = 0;
            $scope.ecu.idleRPM          = 0;
            // NOW load saved config — overwrites defaults with persisted values
            _loadVehicleConfig(_activeVehicleKey);
            _sendTCConfig();
            _sendTwoStepConfig();
            _applyShifterConfig();
            bngApi.engineLua('extensions.launchlab.requestConverterState()');
            if ($scope.converter.overrideEnabled) { _applyConverterConfig(); }
            $scope.ecu.hasTurbo     = null;
            bngApi.engineLua('extensions.launchlab.requestEcuState()');
            if ($scope.ecu.overrideEnabled) { _applyEcuConfig(); }
            if ($scope.ecu.boostEnabled)    { _applyBoostCurve(); }
            if ($scope.ecu.timingEnabled)   { _applyTimingCurve(); }
            // Clear tuning state so the new vehicle's vars are built fresh
            $scope.tuneGroups    = [];
            _tuneOriginals       = {};
            _presetOriginals     = null;
            _tunePending         = {};
            _tuneVarsFingerprint = null;
          }
          $scope.data = d;
          if (d.tuningVars) {
            // Build a fingerprint of the current var-set (names only) to detect parts changes.
            // When the fingerprint changes the vehicle's available tuning vars have changed → rebuild.
            var fp = d.tuningVars.map(function(v) { return v.name; }).sort().join('|');
            var varsChanged = fp !== _tuneVarsFingerprint;
            if (varsChanged) {
              _tuneVarsFingerprint = fp;
              $scope.tuneGroups = [];
              _tuneOriginals    = {};
              _presetOriginals  = null;
              _tunePending      = {};
            }
            if (!$scope.tuneGroups.length) {
              // Initial build or after vehicle/parts switch
              _buildTuneGroups(d.tuningVars);
            } else if ($scope.tab === 'tuning') {
              // Tab is open: refresh values in-place, never tear down groups
              _refreshTuneValues(d.tuningVars);
            }
          }
          // TC live state piggybacked on the main packet
          if (d.tc) {
            var t = d.tc;
            $scope.tc.atcActive  = !!t.atcActive;
            $scope.tc.awlActive  = !!t.awlActive;
            $scope.tc.slipPct    = t.slipPct  || 0;
            $scope.tc.cutPct     = t.cutPct   || 0;
            $scope.tc.pitchDeg   = t.pitchDeg || 0;
            $scope.tc.frontDown  = t.frontDown !== false;
            $scope.tc.rearDown   = t.rearDown  !== false;
            $scope.tc.speedKph   = Math.round((t.speedMps || 0) * 3.6 * 10) / 10;
            $scope.tc.snapPedal  = t.snapPedal != null ? t.snapPedal : $scope.tc.snapPedal;
            $scope.tc.physTicks  = t.physTicks != null ? t.physTicks : $scope.tc.physTicks;
            $scope.tc.cutTarget  = t.cutTarget != null ? t.cutTarget : 0;
            $scope.tc.ticks      = t.ticks || 0;
            $scope.tc.err        = t.err || null;
          }
          // Converter live state piggybacked on the main packet
          if (d.converter) {
            var cv = d.converter;
            $scope.converter.hasConverter = cv.hasConverter !== undefined ? cv.hasConverter : $scope.converter.hasConverter;
            if (cv.inputRPM    !== undefined) $scope.converter.inputRPM    = cv.inputRPM    || 0;
            if (cv.outputRPM   !== undefined) $scope.converter.outputRPM   = cv.outputRPM   || 0;
            if (cv.speedRatio  !== undefined) $scope.converter.speedRatio  = cv.speedRatio  || 0;
            if (cv.slipRPM     !== undefined) $scope.converter.slipRPM     = cv.slipRPM     || 0;
            if (cv.lockupRatio !== undefined) $scope.converter.lockupRatio = cv.lockupRatio || 0;
            if (cv.efficiency  !== undefined) $scope.converter.efficiency  = cv.efficiency  || 0;
            // Store actual device params so stall calc uses real factory values when override is OFF
            if (cv.converterDiameter  > 0)  $scope.converter.dbgDiam         = cv.converterDiameter;
            if (cv.converterStiffness > 0)  $scope.converter.dbgStiffness    = cv.converterStiffness;
            if (cv.fluidDensity       > 0)  $scope.converter.dbgFluidDensity = cv.fluidDensity;
            if (cv.kFactorCoef        > 0)  $scope.converter.dbgKFC          = cv.kFactorCoef;
            var converterCalcDirty = false;
            // Engine peak data inlined in every live packet — keep this live so
            // the analysis follows the current engine state, not just the first packet.
            if (cv.engPeakNm && cv.engPeakNm > 0) {
              if ($scope.converter.engPeakNm !== cv.engPeakNm
                || $scope.converter.engPeakRPM !== (cv.engPeakRPM || 0)
                || $scope.converter.engMaxRPM !== (cv.engMaxRPM || 0)) {
                converterCalcDirty = true;
              }
              $scope.converter.engPeakNm  = cv.engPeakNm;
              $scope.converter.engPeakRPM = cv.engPeakRPM || 0;
              $scope.converter.engMaxRPM  = cv.engMaxRPM  || 0;
            }
            // Engine torque curve (sent periodically — kept for chart and curve-based calc)
            if (cv.engineData) {
              var ed = cv.engineData;
              if (ed.maxRPM > 0) $scope.converter.engMaxRPM = ed.maxRPM;
              if (ed.curve && ed.curve.length > 0) {
                var pts = ed.curve.split(',');
                var arr = [];
                for (var pi = 0; pi + 1 < pts.length; pi += 2) {
                  arr.push({ rpm: +pts[pi], nm: +pts[pi+1] });
                }
                $scope.converter.engCurve = arr;
                converterCalcDirty = converterCalcDirty || arr.length >= 4;
              }
            }
            if (converterCalcDirty && $scope.converter.engPeakNm > 0) {
              _updateStallCalc();
            }
          }
          // ECU live state piggybacked on the main packet
          if (d.ecu) {
            var ec = d.ecu;
            if (ec.hasEngine          !== undefined) $scope.ecu.hasEngine         = ec.hasEngine;
            if (ec.origMaxRPM         !== undefined) $scope.ecu.origMaxRPM        = ec.origMaxRPM        || 0;
            if (ec.origMaxTorqueNm    !== undefined) $scope.ecu.origMaxTorqueNm   = ec.origMaxTorqueNm   || 0;
            if (ec.idleRPM            !== undefined) $scope.ecu.idleRPM           = ec.idleRPM           || 0;
            if (ec.currentRevLimiterRPM !== undefined) $scope.ecu.currentRevLimiterRPM = ec.currentRevLimiterRPM || 0;
            if (ec.hasTurbo           !== undefined) $scope.ecu.hasTurbo          = ec.hasTurbo;
            if (ec.stockBoostPsi      !== undefined) {
              $scope.ecu.stockBoostPsi = ec.stockBoostPsi || 0;
              $scope.ecu.boostMaxPsi   = Math.max(25, Math.ceil((ec.stockBoostPsi || 0) * 2));
            }
          }
          // Restore persisted settings after Lua reload (sent once via savedSettings)
          if (d.savedSettings) {
            var ss = d.savedSettings;
            if (ss.logMaster            !== undefined) $scope.logOptions.masterEnabled         = !!ss.logMaster;
            if (ss.logAutoStart         !== undefined) $scope.logOptions.autoStartOnTransbrake = !!ss.logAutoStart;
            if (ss.logStopOnBrake       !== undefined) $scope.logOptions.stopOnBrake           = !!ss.logStopOnBrake;
            if (ss.logStopOnRestart     !== undefined) $scope.logOptions.stopOnMissionRestart  = !!ss.logStopOnRestart;
            if (ss.logStopAtDistance    !== undefined) $scope.logOptions.stopAtDistance        = !!ss.logStopAtDistance;
            if (ss.logStopDistanceM     !== undefined) { $scope.logOptions.stopDistanceM = +ss.logStopDistanceM; $scope.syncLogStopDistanceDisplay(); }
            // NOTE: useMetric is intentionally NOT restored from Lua — localStorage is the sole source of truth
            // Per-vehicle store is authoritative for TC+shifter — override whatever Lua had
            // Ensure activeVehicleKey is set even if vehicleChanged block hasn't fired yet
            if (!_activeVehicleKey && d.vehicleKey) _activeVehicleKey = d.vehicleKey;
            _loadVehicleConfig(_activeVehicleKey);
            _sendTCConfig();
            _sendTwoStepConfig();
            _applyShifterConfig();
            if ($scope.converter.overrideEnabled) { _applyConverterConfig(); }
            if ($scope.ecu.overrideEnabled) { _applyEcuConfig(); }
            if ($scope.ecu.boostEnabled)    { _applyBoostCurve(); }
            if ($scope.ecu.timingEnabled)   { _applyTimingCurve(); }
            _lsSave();
          }
        });
      });

      var unListenLog = $scope.$on('LaunchLabLogUpdate', function(event, d) {
        if (!d) return;
        _commitScope(function() {
          var rows = _asArray($scope.logState.rows);
          if ((d.sampleCount || 0) === 0 && !d.row) {
            // New log starting — snapshot current run into ghost slot
            if (rows.length > 20) {
              var ghostDurS = rows.length ? (rows[rows.length - 1].t || 0) : 0;
              _logGhostRun = { rows: rows.slice(), distanceM: $scope.logState.distanceM, durationS: ghostDurS };
              $scope.logHasGhost        = true;
              $scope.logGhostSampleCount = rows.length;
              $scope.logGhostDistanceM   = $scope.logState.distanceM;
              $scope.logGhostDurationS   = ghostDurS;
            }
            $scope.logViewRun = 1;  // always watch live recording when it starts
            rows = [];
          }
          $scope.logState.active      = !!d.active;
          $scope.logState.paused      = !!d.paused;
          $scope.logState.transbrakeArmed = !!d.transbrakeArmed;
          $scope.logState.sampleCount = d.sampleCount || 0;
          $scope.logState.distanceM   = d.distanceM   || 0;
          $scope.logState.cols        = _asArray(d.cols);
            if (d.settings) {
              if (d.settings.masterEnabled !== undefined) $scope.logOptions.masterEnabled = !!d.settings.masterEnabled;
              if (d.settings.autoStartOnTransbrake !== undefined) $scope.logOptions.autoStartOnTransbrake = !!d.settings.autoStartOnTransbrake;
              if (d.settings.stopOnBrake !== undefined) $scope.logOptions.stopOnBrake = !!d.settings.stopOnBrake;
              if (d.settings.stopOnMissionRestart !== undefined) $scope.logOptions.stopOnMissionRestart = !!d.settings.stopOnMissionRestart;
              if (d.settings.stopAtDistance !== undefined) $scope.logOptions.stopAtDistance = !!d.settings.stopAtDistance;
              if (d.settings.stopDistanceM !== undefined && d.settings.stopDistanceM !== null && !isNaN(d.settings.stopDistanceM)) {
                $scope.logOptions.stopDistanceM = parseFloat(d.settings.stopDistanceM);
                $scope.syncLogStopDistanceDisplay();
              }
          }
          if (d.row) {
            rows.push(d.row);
            if (rows.length > 600) rows.shift();
          }
          $scope.logState.rows = rows;
        });
      });

      var unListenUpdater = $scope.$on('LaunchLabUpdaterState', function(event, d) {
        if (!d) return;
        _commitScope(function() {
          if (d.currentVersion) $scope.updater.currentVersion = String(d.currentVersion);
          if (d.latestVersion !== undefined) $scope.updater.latestVersion = String(d.latestVersion || '');
          if (d.latestTag !== undefined) $scope.updater.latestTag = String(d.latestTag || '');
          if (d.releaseUrl !== undefined) $scope.updater.releaseUrl = String(d.releaseUrl || '');
          if (d.downloadUrl !== undefined) $scope.updater.downloadUrl = String(d.downloadUrl || '');
          if (d.status !== undefined) $scope.updater.status = String(d.status || 'idle');
          if (d.message !== undefined) $scope.updater.message = String(d.message || '');
          if (d.error !== undefined) $scope.updater.error = String(d.error || '');
          if (d.canAutoUpdate !== undefined) $scope.updater.canAutoUpdate = !!d.canAutoUpdate;
          if (d.progress !== undefined && d.progress !== null && isFinite(+d.progress)) {
            $scope.updater.progressPct = Math.max(0, Math.min(100, Math.round((+d.progress) * 100)));
          }
          if (d.bytesNow !== undefined && d.bytesNow !== null && isFinite(+d.bytesNow)) $scope.updater.bytesNow = +d.bytesNow;
          if (d.bytesTotal !== undefined && d.bytesTotal !== null && isFinite(+d.bytesTotal)) {
            $scope.updater.bytesTotal = +d.bytesTotal;
          }
          if (d.needsReload !== undefined) $scope.updater.needsReload = !!d.needsReload;
          if (d.updateAvailable !== undefined) $scope.updater.updateAvailable = !!d.updateAvailable;
          if ($scope.updater.status === 'downloading' && $scope.updater.bytesNow > 0) {
            $scope.updater.message = _formatUpdaterBytes($scope.updater.bytesNow) + ($scope.updater.bytesTotal > 0 ? (' / ' + _formatUpdaterBytes($scope.updater.bytesTotal)) : '');
          }
          _updateUpdaterView();
          if ($scope.updater.needsReload) {
            _scheduleUpdaterReload();
          }
        });
      });

      $scope.$on('$destroy', function() {
        $timeout.cancel(_initCanvasesTimeout);
        unListenData();
        unListenLog();
        unListenUpdater();
        unListenShifter();
        if (_updateReloadTimer) $timeout.cancel(_updateReloadTimer);
        if (_rafId) { cancelAnimationFrame(_rafId); _rafId = null; }
        if (_geomView.detach) _geomView.detach();
        if (_logPlotView.detach) _logPlotView.detach();
        _geomObs && _geomObs.disconnect();
        _logObs && _logObs.disconnect();
      });

      // ─────────────────────────────────────────────
      // AIR SHIFTER  (integrated from separate mod)
      // ─────────────────────────────────────────────
      // TRACTION CONTROL
      // ─────────────────────────────────────────────
      $scope.tc = {
        // Config (bound to UI sliders/toggles)
        atcEnabled:     false,
        atcTargetSlip:  10,    // percent
        atcAggression:  70,    // percent → 0.7
        atcMinSpeedKph: 10,
        atcCutStyle:    'pid',
        awlEnabled:     false,
        awlMethod:      'both',
        awlTargetDeg:   1.5,
        awlAggression:  80,
        awlMinSpeedKph: 36,
        awlSensDelayMs: 0,     // ms condition must be held before AWL fires (0–500)
        recoveryRate:   3.0,
        attackRate:     12,
        atcMinThrottle: 25,    // percent floor (0–90), default 25 = 75% max cut
        // Live state (from LaunchLabTCState)
        atcActive:   false,
        awlActive:   false,
        slipPct:     0,
        cutPct:      0,
        pitchDeg:    0,
        frontDown:   true,
        rearDown:    true,
        speedKph:    0,
        snapPedal:   0,
        physTicks:   0,
        cutTarget:   0,
        // Debug
        ticks:       0,
        err:         null,
      };

      // ── Two-step launch control ────────────────────────────────────────────
      $scope.twoStep = {
        // Config
        enabled:      true,
        launchRPM:    4500,
        // Live telemetry (from onLaunchlabTwoStepState)
        engaged:  false,   // transbrake+WOT condition active
        active:   false,   // currently cutting throttle
        rpmNow:   0,
        cutPct:   0,
      };

      var _sendTwoStepConfig = function() {
        var ts = $scope.twoStep;
        var cfg = {
          enabled:     ts.enabled,
          launchRPM:   ts.launchRPM,
        };
        bngApi.engineLua(
          'extensions.launchlab.setTwoStepConfig(\'' +
          JSON.stringify(cfg).replace(/\\/g, '\\\\').replace(/'/g, "\\'") + '\')'
        );
        _saveVehicleConfig();
        _lsSave();
      };

      $scope.applyTwoStepConfig = _sendTwoStepConfig;

      $scope.toggleTwoStep = function() {
        $scope.twoStep.enabled = !$scope.twoStep.enabled;
        _sendTwoStepConfig();
      };

      $scope.$on('onLaunchlabTwoStepState', function(evt, data) {
        if (!data) return;
        if (data.enabled  !== undefined) $scope.twoStep.enabled  = !!data.enabled;
        if (data.engaged  !== undefined) $scope.twoStep.engaged  = !!data.engaged;
        if (data.active   !== undefined) $scope.twoStep.active   = !!data.active;
        if (data.rpmNow   !== undefined) $scope.twoStep.rpmNow   = +data.rpmNow;
        if (data.cutPct   !== undefined) $scope.twoStep.cutPct   = +data.cutPct;
        if (data.launchRPM !== undefined) $scope.twoStep.launchRPM = +data.launchRPM;
      });

      // ── LaunchLab Transbrake ──────────────────────────────────────
      $scope.llTB = { active: false, bumping: false, bumpTime: 0.1 };
      $scope.$on('onLaunchlabLLTBState', function(evt, data) {
        if (!data) return;
        if (data.active   !== undefined) $scope.llTB.active   = !!data.active;
        if (data.bumping  !== undefined) $scope.llTB.bumping  = !!data.bumping;
      });
      $scope.applyBumpTime = function() {
        var t = parseFloat($scope.llTB.bumpTime);
        if (isNaN(t)) return;
        t = Math.max(0.02, Math.min(1.0, t));
        $scope.llTB.bumpTime = t;
        try { bngApi.engineLua('extensions.launchlab.setLLTBBumpTime(' + t + ')'); } catch(e) {}
      };


      var _sendTCConfig = function() {
        var t = $scope.tc;
        var cfg = {
          atcEnabled:     t.atcEnabled,
          atcTargetSlip:  t.atcTargetSlip / 100,
          atcAggression:  t.atcAggression / 100,
          atcMinSpeedMps: t.atcMinSpeedKph / 3.6,
          atcCutStyle:    t.atcCutStyle,
          awlEnabled:     t.awlEnabled,
          awlMethod:      t.awlMethod,
          awlTargetDeg:   t.awlTargetDeg,
          awlAggression:  t.awlAggression / 100,
          awlMinSpeedMps: t.awlMinSpeedKph / 3.6,
          awlSensDelay:   t.awlSensDelayMs / 1000,
          recoveryRate:   t.recoveryRate,
          attackRate:     t.attackRate,
          atcMinThrottle: t.atcMinThrottle / 100,
        };
        bngApi.engineLua(
          'extensions.launchlab.setTractionConfig(\'' +
          JSON.stringify(cfg).replace(/\\/g, '\\\\').replace(/'/g, "\\'") + '\')'
        );
        _saveVehicleConfig();
        _lsSave();
      };

      $scope.applyTCConfig = _sendTCConfig;

      // applyTCTuning: skickar BARA tuning-parametrar, aldrig atcEnabled/awlEnabled.
      // Används av sliders/dropdowns så att en slider-rörelse aldrig kan stänga av TC.
      var _sendTCTuning = function() {
        var t = $scope.tc;
        var cfg = {
          atcTargetSlip:  t.atcTargetSlip / 100,
          atcAggression:  t.atcAggression / 100,
          atcMinSpeedMps: t.atcMinSpeedKph / 3.6,
          atcCutStyle:    t.atcCutStyle,
          awlMethod:      t.awlMethod,
          awlTargetDeg:   t.awlTargetDeg,
          awlAggression:  t.awlAggression / 100,
          awlMinSpeedMps: t.awlMinSpeedKph / 3.6,
          awlSensDelay:   t.awlSensDelayMs / 1000,
          recoveryRate:   t.recoveryRate,
          attackRate:     t.attackRate,
          atcMinThrottle: t.atcMinThrottle / 100,
        };
        bngApi.engineLua(
          'extensions.launchlab.setTractionConfig(\'' +
          JSON.stringify(cfg).replace(/\\/g, '\\\\').replace(/'/g, "\\'") + '\')'
        );
        _saveVehicleConfig();
        _lsSave();
      };
      $scope.applyTCTuning = _sendTCTuning;

      $scope.openDropdown = null;

      // ─────────────────────────────────────────────
      // ECU TUNING  (FuelTech-style)
      // ─────────────────────────────────────────────
      var ECU_CURVE_RPMS   = [1000, 2000, 3000, 4500, 6000, 7500];
      var ECU_RETARD_PSIS  = [0, 5, 10, 15, 20];  // PSI breakpoints for boost-retard table

      $scope.ecu = {
        // Rev-limiter override
        overrideEnabled: false,
        revLimiterRPM:   7500,
        // Live state
        hasEngine:              null,
        origMaxRPM:             0,
        origMaxTorqueNm:        0,
        idleRPM:                0,
        currentRevLimiterRPM:   0,
        // Boost target curve
        hasTurbo:     null,
        boostEnabled: false,
        boostCurve:   [3, 8, 15, 18, 20, 20],   // PSI gauge at each RPM breakpoint
        boostMaxPsi:  25,
        stockBoostPsi: 0,
        // Per-gear boost limits (FuelTech "Boost by Gear") — % of target curve
        gearLimits:   [60, 85],   // [Gear1%, Gear2%]   Gear3+ = 100%
        // Spark advance table — degrees offset from stock (0=stock, +10=advance, -10=retard)
        timingEnabled: false,
        timingCurve:   [0, 3, 5, 4, 2, -2],
        // Boost-based timing retard (FuelTech style) — degrees retard at each PSI breakpoint
        boostRetardCurve: [0, 3, 6, 10, 14],
      };

      var _applyEcuConfig = function() {
        var e = $scope.ecu;
        var cfg = { enabled: !!e.overrideEnabled, revLimiterRPM: +e.revLimiterRPM };
        bngApi.engineLua(
          'extensions.launchlab.applyEcuTiming(\'' +
          JSON.stringify(cfg).replace(/\\/g, '\\\\').replace(/'/g, "\\'") + '\')'
        );
        _saveVehicleConfig();
      };
      $scope.applyEcuConfig = _applyEcuConfig;

      var _applyBoostCurve = function() {
        var e = $scope.ecu;
        var cfg = {
          enabled:    !!e.boostEnabled,
          points:     ECU_CURVE_RPMS.map(function(rpm, i) { return [rpm, +(e.boostCurve[i] || 0)]; }),
          gearLimits: e.gearLimits.slice()   // [Gear1%, Gear2%]
        };
        bngApi.engineLua(
          'extensions.launchlab.applyEcuBoost(\'' +
          JSON.stringify(cfg).replace(/\\/g, '\\\\').replace(/'/g, "\\'") + '\')'
        );
        _saveVehicleConfig();
      };
      $scope.applyBoostCurve = _applyBoostCurve;

      var _applyTimingCurve = function() {
        var e = $scope.ecu;
        // Degrees offset → coef: 0° = 1.0, +10° = 1.2, -10° = 0.8  (±10° = ±20% coef)
        var cfg = {
          enabled:     !!e.timingEnabled,
          points:      ECU_CURVE_RPMS.map(function(rpm, i) {
            return [rpm, 1.0 + (+(e.timingCurve[i] || 0)) * 0.02];
          }),
          // Boost retard: [[psi, retardCoef],...] — subtracted from base coef
          boostRetard: ECU_RETARD_PSIS.map(function(psi, i) {
            return [psi, (+(e.boostRetardCurve[i] || 0)) * 0.02];
          })
        };
        bngApi.engineLua(
          'extensions.launchlab.applyEcuIgnition(\'' +
          JSON.stringify(cfg).replace(/\\/g, '\\\\').replace(/'/g, "\\'") + '\')'
        );
        _saveVehicleConfig();
      };
      $scope.applyTimingCurve = _applyTimingCurve;

      // SVG polyline — boost target (PSI)
      $scope.boostPolyline = function() {
        var e = $scope.ecu, n = ECU_CURVE_RPMS.length, max = e.boostMaxPsi || 25;
        return e.boostCurve.map(function(psi, i) {
          return ((i / (n-1)) * 100).toFixed(1) + ',' +
                 (74 - (Math.min(Math.max(+psi||0, 0), max) / max) * 60).toFixed(1);
        }).join(' ');
      };

      // SVG polyline — spark advance (degrees, range -10 to +10)
      $scope.timingPolyline = function() {
        var e = $scope.ecu, n = ECU_CURVE_RPMS.length;
        return e.timingCurve.map(function(deg, i) {
          // y: -10° → bottom (74), 0° → middle (44), +10° → top (14)
          var y = 74 - ((Math.min(Math.max(+deg||0, -10), 10) + 10) / 20) * 60;
          return ((i / (n-1)) * 100).toFixed(1) + ',' + y.toFixed(1);
        }).join(' ');
      };

      // SVG polyline — boost retard curve (0-20°, 5 breakpoints at ECU_RETARD_PSIS)
      $scope.boostRetardPolyline = function() {
        var e = $scope.ecu, n = ECU_RETARD_PSIS.length;
        return e.boostRetardCurve.map(function(deg, i) {
          var y = 74 - (Math.min(Math.max(+deg||0, 0), 20) / 20) * 60;
          return ((i / (n-1)) * 100).toFixed(1) + ',' + y.toFixed(1);
        }).join(' ');
      };

      var unListenEcu = $scope.$on('onLaunchlabEcuState', function(event, d) {
        if (!d) return;
        _commitScope(function() {
          if (d.hasEngine          !== undefined) $scope.ecu.hasEngine              = d.hasEngine;
          if (d.origMaxRPM         !== undefined) $scope.ecu.origMaxRPM             = d.origMaxRPM        || 0;
          if (d.origMaxTorqueNm    !== undefined) $scope.ecu.origMaxTorqueNm        = d.origMaxTorqueNm   || 0;
          if (d.idleRPM            !== undefined) $scope.ecu.idleRPM                = d.idleRPM           || 0;
          if (d.currentRevLimiterRPM !== undefined) $scope.ecu.currentRevLimiterRPM = d.currentRevLimiterRPM || 0;
          if (d.hasTurbo           !== undefined) $scope.ecu.hasTurbo               = d.hasTurbo;
          if (d.stockBoostPsi      !== undefined) {
            $scope.ecu.stockBoostPsi = d.stockBoostPsi || 0;
            $scope.ecu.boostMaxPsi   = Math.max(25, Math.ceil((d.stockBoostPsi || 0) * 2));
          }
          if (d.reason === 'loaded' && d.origMaxRPM > 0 && !$scope.ecu.overrideEnabled) {
            $scope.ecu.revLimiterRPM = d.origMaxRPM;
          }
        });
      });

      // ─────────────────────────────────────────────
      // TORQUE CONVERTER
      // ─────────────────────────────────────────────
      $scope.converter = {
        // Config (bound to UI sliders/dropdowns)
        overrideEnabled:       false,
        diameterIn:            12.0,    // 8–15 inches
        stallTorqueRatio:      2.0,     // 1.0–3.5
        couplingAVRatio:       0.85,    // 0.50–0.95
        converterStiffness:    10,      // 1–30
        fluidType:             'atf',   // dropdown key
        lockupClutchTorque:    200,     // Nm 50–3000
        lockupClutchDampRatio: 0.15,    // 0.05–0.50
        presetKey:             '',      // currently applied preset key
        presetLabel:           '',      // display label
        presetInfo:            null,    // enriched spec object for spec card
        // Live state (from LaunchLabUpdate payload.converter)
        hasConverter:   null,           // null=unknown, true/false
        inputRPM:       0,
        outputRPM:      0,
        speedRatio:     0,
        slipRPM:        0,
        lockupRatio:    0,
        efficiency:     0,

        // Engine torque curve
        engPeakNm:      0,
        engPeakRPM:     0,
        engMaxRPM:      0,
        engCurve:       [],
        // Stall calculator results
        calc: {
          currentStallRPM:  null,   // estimated stall with current converter
          targetRPM:        null,   // reference target = engPeakRPM
          referenceRPM:     null,
          referenceDeltaRPM:null,
          peakTorqueRPM:    null,
          neededDiamIn:     null,   // diameter needed to hit target
          neededDiamMm:     null,
          stallRating:      null,   // 'low' | 'good' | 'high'
          targetTorqueNm:   null,   // engine torque at peakRPM
          torqueMultNm:     null,   // torque at transmission input at launch
          engHp:            null,   // estimated horsepower
          brakeGuideMinRPM: null,
          brakeGuideMaxRPM: null,
          recRatioMin:      null,   // recommended stallTorqueRatio min
          recRatioMax:      null,
          recStifMin:       null,   // recommended converterStiffness min
          recStifMax:       null,
          top3:             [],     // [{key, label, diamIn, score, stallRPM}]
          closestPreset:    null,   // key of best matching preset
          closestLabel:     null,
        },
      };

      var _fluidPresets = {
        'dexron2':   840,  // GM Dexron II — older, thinner stock ATF
        'dexron6':   848,  // GM Dexron VI — modern full-synthetic, low viscosity
        'mercon5':   851,  // Ford Mercon V — standard Ford/Mercury ATF
        'atf':       855,  // Generic ATF (Dexron III equivalent, baseline)
        'type_f':    862,  // Ford Type-F — higher friction, pre-lockup era
        'mopar_atf': 858,  // Chrysler ATF+4 — Mopar/ZF applications
        'maxlife':   853,  // Valvoline MaxLife — universal semi-synthetic
        'redline_d4':875,  // Red Line D4 ATF — high-performance racing fluid
      };

      // ─── Real-world converter presets ─────────────────────────────────────────
      // Specs sourced from manufacturer data (protorque.com, circledspecialties.com,
      // racingconverters.com/NCRC, summitracing.com/FTI). Torque ratios and coupling
      // points are derived from published stall RPM ranges, HP ratings, and
      // stator/diode specs.
      var _converterPresets = [
        // ── ProTorque ────────────────────────────────────────────────────────────
        // Street Muscle: 10"-12", 1200-3500 RPM stall, up to 850HP
        { key:'pt_street_muscle_low',  brand:'ProTorque',   label:'Street Muscle 10" / 1800',     diameterIn:10.0,  stallTorqueRatio:2.00, couplingAVRatio:0.90, converterStiffness:8.5,  fluidType:'atf',    lockupClutchTorque:450,  lockupClutchDampRatio:0.30 },
        { key:'pt_street_muscle_mid',  brand:'ProTorque',   label:'Street Muscle 10" / 2800',     diameterIn:10.0,  stallTorqueRatio:2.15, couplingAVRatio:0.88, converterStiffness:11.0, fluidType:'atf',    lockupClutchTorque:600,  lockupClutchDampRatio:0.28 },
        // Pro Drive: 9.5"-11", 500-850HP, street/strip multi-clutch
        { key:'pt_pro_drive',          brand:'ProTorque',   label:'Pro Drive 10" / 3200',         diameterIn:10.0,  stallTorqueRatio:2.30, couplingAVRatio:0.85, converterStiffness:14.5, fluidType:'atf',    lockupClutchTorque:900,  lockupClutchDampRatio:0.22 },
        // Bullet Race: 8"-10", 450-1500HP, 3800-7000 stall — NHRA sportsman/bracket
        { key:'pt_bullet_race_9',      brand:'ProTorque',   label:'Bullet Race 9" / 4000',        diameterIn:9.0,   stallTorqueRatio:2.55, couplingAVRatio:0.80, converterStiffness:18.0, fluidType:'redline_d4', lockupClutchTorque:1200, lockupClutchDampRatio:0.18 },
        // X8: 8", 1000-2000HP, NHRA Factory Stock/sportsman (spragless or mech. diode)
        { key:'pt_x8_8',               brand:'ProTorque',   label:'X8 8" Sportsman / 5000',       diameterIn:8.0,   stallTorqueRatio:2.85, couplingAVRatio:0.74, converterStiffness:22.0, fluidType:'redline_d4', lockupClutchTorque:1800, lockupClutchDampRatio:0.14 },
        // UX Series (U9): 8", 1200-2000HP, 4500-7000 stall — NHRA Pro classes
        { key:'pt_ux_8',               brand:'ProTorque',   label:'UX Series 8" / 5500',          diameterIn:8.0,   stallTorqueRatio:3.10, couplingAVRatio:0.68, converterStiffness:26.0, fluidType:'redline_d4', lockupClutchTorque:2500, lockupClutchDampRatio:0.12 },
        // EV Series: 8", 1200-5500HP, 3800-6500 stall — ProTorque top competition line
        { key:'pt_ev_8',               brand:'ProTorque',   label:'EV Series 8" Pro Race',        diameterIn:8.0,   stallTorqueRatio:3.40, couplingAVRatio:0.62, converterStiffness:29.0, fluidType:'redline_d4', lockupClutchTorque:3000, lockupClutchDampRatio:0.10 },

        // ── Circle D Specialties ─────────────────────────────────────────────────
        // HP Series 10" 8HP70: factory-core billet stator, 2800-4000 stall, ≤850whp
        { key:'cds_hp_8hp70_2800',     brand:'Circle D',    label:'HP 10" 8HP70 / 2800',          diameterIn:10.0,  stallTorqueRatio:2.00, couplingAVRatio:0.89, converterStiffness:9.0,  fluidType:'atf',    lockupClutchTorque:700,  lockupClutchDampRatio:0.28 },
        { key:'cds_hp_8hp70_3500',     brand:'Circle D',    label:'HP 10" 8HP70 / 3500',          diameterIn:10.0,  stallTorqueRatio:2.25, couplingAVRatio:0.86, converterStiffness:13.0, fluidType:'atf',    lockupClutchTorque:850,  lockupClutchDampRatio:0.24 },
        { key:'cds_hp_8hp70_4000',     brand:'Circle D',    label:'HP 10" 8HP70 / 4000',          diameterIn:10.0,  stallTorqueRatio:2.45, couplingAVRatio:0.83, converterStiffness:16.0, fluidType:'dexron6', lockupClutchTorque:950,  lockupClutchDampRatio:0.20 },
        // Pro Series 10" 8HP70/8HP90: billet front cover + lockup piston, ~1200whp
        { key:'cds_pro_8hp',           brand:'Circle D',    label:'Pro 10" 8HP70/90 / 3200',      diameterIn:10.0,  stallTorqueRatio:2.35, couplingAVRatio:0.84, converterStiffness:17.0, fluidType:'dexron6', lockupClutchTorque:1400, lockupClutchDampRatio:0.18 },
        // HP Series 11" 545RFE: Dodge Hemi, 5/6-speed NAG1/RFE based
        { key:'cds_hp_545rfe',         brand:'Circle D',    label:'HP 11" 545RFE / 3000',         diameterIn:11.0,  stallTorqueRatio:2.10, couplingAVRatio:0.87, converterStiffness:11.5, fluidType:'mopar_atf',    lockupClutchTorque:750,  lockupClutchDampRatio:0.26 },
        // Pro Series 258mm 545RFE: billet cover + flanged hub, performance Hemi
        { key:'cds_pro_258_545rfe',    brand:'Circle D',    label:'Pro 258mm 545RFE / 3600',      diameterIn:10.16, stallTorqueRatio:2.40, couplingAVRatio:0.82, converterStiffness:16.5, fluidType:'mopar_atf', lockupClutchTorque:1300, lockupClutchDampRatio:0.17 },

        // ── Neal Chance Racing Converters ─────────────────────────────────────────
        // Street & Strip Lockup: custom stall, 10.5"-ish, street/strip ($1499)
        { key:'nc_street_strip',       brand:'Neal Chance', label:'Street/Strip Lockup',        diameterIn:10.5,  stallTorqueRatio:2.05, couplingAVRatio:0.89, converterStiffness:9.5,  fluidType:'atf',    lockupClutchTorque:550,  lockupClutchDampRatio:0.28 },
        // Late Model Race Lockup: 10", race lockup, OEM-core based ($2099)
        { key:'nc_lm_lockup',          brand:'Neal Chance', label:'Late Model Race Lockup',       diameterIn:10.0,  stallTorqueRatio:2.40, couplingAVRatio:0.84, converterStiffness:16.0, fluidType:'redline_d4', lockupClutchTorque:1200, lockupClutchDampRatio:0.20 },
        // Welded Race 9" & 9.9": heliarc welded fins, 7 welds per fin, non-lockup
        { key:'nc_welded_9',           brand:'Neal Chance', label:'Welded Race 9"',               diameterIn:9.0,   stallTorqueRatio:2.60, couplingAVRatio:0.80, converterStiffness:18.5, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.15 },
        { key:'nc_welded_9_9',         brand:'Neal Chance', label:'Welded Race 9.9"',             diameterIn:9.9,   stallTorqueRatio:2.45, couplingAVRatio:0.81, converterStiffness:17.5, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.18 },
        // Bolt Together 9" & 10.5": world's first bolt-together (1986), removable pump cover
        { key:'nc_bolt_9',             brand:'Neal Chance', label:'Bolt Together 9"',             diameterIn:9.0,   stallTorqueRatio:2.70, couplingAVRatio:0.77, converterStiffness:21.0, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.14 },
        { key:'nc_bolt_10_5',          brand:'Neal Chance', label:'Bolt Together 10.5"',          diameterIn:10.5,  stallTorqueRatio:2.50, couplingAVRatio:0.80, converterStiffness:19.0, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.16 },
        // Full Billet Aluminum 8": 12-20 lbs lighter than steel, 5-axis CNC fins, ADRL 3.485
        { key:'nc_full_billet_8',      brand:'Neal Chance', label:'Full Billet Race 8"',          diameterIn:8.0,   stallTorqueRatio:2.95, couplingAVRatio:0.72, converterStiffness:24.5, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.12 },
        // Billet Lockup 8": holds ALL PDRA Turbo + Pro Nitrous records; handles Nitro Blown Hemi
        { key:'nc_billet_lockup_8',    brand:'Neal Chance', label:'Billet Race Lockup 8"',        diameterIn:8.0,   stallTorqueRatio:3.20, couplingAVRatio:0.65, converterStiffness:28.0, fluidType:'redline_d4', lockupClutchTorque:3000, lockupClutchDampRatio:0.10 },

        // ── FTI Performance ───────────────────────────────────────────────────────
        // SB Series 12" (700R4 30-spline): furnace brazed, steel body, street/strip
        { key:'fti_sb2400_12',         brand:'FTI',         label:'SB 12" / 2400 (700R4)',        diameterIn:12.0,  stallTorqueRatio:1.95, couplingAVRatio:0.90, converterStiffness:8.0,  fluidType:'atf',    lockupClutchTorque:450,  lockupClutchDampRatio:0.32 },
        // SB Series 11" (4L60E): tight-stall street/strip with lockup
        { key:'fti_sb2800_11',         brand:'FTI',         label:'SB 11" / 2800 (4L60E)',        diameterIn:11.0,  stallTorqueRatio:2.10, couplingAVRatio:0.88, converterStiffness:10.5, fluidType:'atf',    lockupClutchTorque:550,  lockupClutchDampRatio:0.28 },
        { key:'fti_sb3200_11',         brand:'FTI',         label:'SB 11" / 3200 (4L60E)',        diameterIn:11.0,  stallTorqueRatio:2.25, couplingAVRatio:0.85, converterStiffness:13.5, fluidType:'atf',    lockupClutchTorque:650,  lockupClutchDampRatio:0.25 },
        // ESR Series 9.5" (TH350/TH400): Extended Street Race, no lockup
        { key:'fti_esr3200_9_5',       brand:'FTI',         label:'ESR 9.5" / 3200 (TH400)',      diameterIn:9.5,   stallTorqueRatio:2.40, couplingAVRatio:0.82, converterStiffness:16.5, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.20 },
        { key:'fti_esr3600_9_5',       brand:'FTI',         label:'ESR 9.5" / 3600 (TH400)',      diameterIn:9.5,   stallTorqueRatio:2.60, couplingAVRatio:0.79, converterStiffness:19.0, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.18 },
        { key:'fti_esr4000_9_5',       brand:'FTI',         label:'ESR 9.5" / 3800-4000 (TH400)', diameterIn:9.5,   stallTorqueRatio:2.75, couplingAVRatio:0.76, converterStiffness:21.5, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.16 },
        // MR Series 9.5" (TH350/TH400): Motor Race full-race, hard-hitting
        { key:'fti_mr4000_9_5',        brand:'FTI',         label:'MR Series 9.5" Race',          diameterIn:9.5,   stallTorqueRatio:2.90, couplingAVRatio:0.72, converterStiffness:24.0, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.13 },
        // SRL Billet Lockup 9.5" (4L60E/4L80E): billet body with lockup
        { key:'fti_srl_3200_4l60e',    brand:'FTI',         label:'SRL Billet Lockup 9.5" / 3200',    diameterIn:9.5,   stallTorqueRatio:2.45, couplingAVRatio:0.81, converterStiffness:17.5, fluidType:'redline_d4', lockupClutchTorque:1400, lockupClutchDampRatio:0.18 },
        // SRL-3 Triple Clutch 9.5" (4L80E / 6L80E): triple-disc lockup, max power
        { key:'fti_srl3_3600_4l80e',   brand:'FTI',         label:'SRL-3 Triple Lockup 9.5"',  diameterIn:9.5,   stallTorqueRatio:2.65, couplingAVRatio:0.78, converterStiffness:20.0, fluidType:'redline_d4', lockupClutchTorque:2200, lockupClutchDampRatio:0.15 },

        // ── TCI Automotive ───────────────────────────────────────────────────────
        { key:'tci_street_rod_12',           brand:'TCI',         label:'Street Rod 12" / 1500',           diameterIn:12.0,  stallTorqueRatio:1.90, couplingAVRatio:0.91, converterStiffness:7.5,  fluidType:'atf',    lockupClutchTorque:380,  lockupClutchDampRatio:0.32 },
        { key:'tci_streetfighter_10',         brand:'TCI',         label:'StreetFighter 10" / 2600',         diameterIn:10.0,  stallTorqueRatio:2.20, couplingAVRatio:0.87, converterStiffness:12.5, fluidType:'atf',    lockupClutchTorque:700,  lockupClutchDampRatio:0.26 },
        { key:'tci_super_streetfighter_10',   brand:'TCI',         label:'Super StreetFighter 10" / 3400',   diameterIn:10.0,  stallTorqueRatio:2.35, couplingAVRatio:0.84, converterStiffness:15.0, fluidType:'atf',    lockupClutchTorque:1100, lockupClutchDampRatio:0.22 },
        { key:'tci_drag_race_9',              brand:'TCI',         label:'Drag Race 9" / 4000',              diameterIn:9.0,   stallTorqueRatio:2.65, couplingAVRatio:0.78, converterStiffness:20.5, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.14 },

        // ── B&M Racing ───────────────────────────────────────────────────────────
        { key:'bm_holeshot_2000_12',          brand:'B&M Racing',  label:'Holeshot 12" / 2000',              diameterIn:12.0,  stallTorqueRatio:2.05, couplingAVRatio:0.89, converterStiffness:9.0,  fluidType:'atf',    lockupClutchTorque:420,  lockupClutchDampRatio:0.30 },
        { key:'bm_holeshot_2500_10',          brand:'B&M Racing',  label:'Holeshot 10" / 2500',              diameterIn:10.0,  stallTorqueRatio:2.20, couplingAVRatio:0.86, converterStiffness:12.0, fluidType:'atf',    lockupClutchTorque:600,  lockupClutchDampRatio:0.27 },
        { key:'bm_tork_master_10',            brand:'B&M Racing',  label:'Tork Master 10" / 3000',           diameterIn:10.0,  stallTorqueRatio:2.55, couplingAVRatio:0.79, converterStiffness:20.0, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.15 },

        // ── Hughes Performance ───────────────────────────────────────────────────
        { key:'hp_street_4r70w_10',           brand:'Hughes',      label:'HP 4R70W Street 10" / 2800',          diameterIn:10.0,  stallTorqueRatio:2.25, couplingAVRatio:0.86, converterStiffness:11.5, fluidType:'mercon5',    lockupClutchTorque:700,  lockupClutchDampRatio:0.25 },
        { key:'hp_billet_race_9',             brand:'Hughes',      label:'HP Billet Race 9" / 4500',            diameterIn:9.0,   stallTorqueRatio:2.80, couplingAVRatio:0.73, converterStiffness:23.0, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.13 },

        // ── PTC Performance Torque Converters ────────────────────────────────────
        { key:'ptc_billet_street_10',         brand:'PTC',         label:'Billet Street 10" / 2400',         diameterIn:10.0,  stallTorqueRatio:2.18, couplingAVRatio:0.87, converterStiffness:11.0, fluidType:'atf',    lockupClutchTorque:800,  lockupClutchDampRatio:0.26 },
        { key:'ptc_pro_race_9',               brand:'PTC',         label:'Pro Race 9" / 4000',               diameterIn:9.0,   stallTorqueRatio:2.75, couplingAVRatio:0.74, converterStiffness:22.5, fluidType:'redline_d4', lockupClutchTorque:50,   lockupClutchDampRatio:0.14 },
        { key:'ptc_triple_disc_9',            brand:'PTC',         label:'Triple Disc 9" / 3600',            diameterIn:9.0,   stallTorqueRatio:2.50, couplingAVRatio:0.79, converterStiffness:18.5, fluidType:'redline_d4', lockupClutchTorque:2000, lockupClutchDampRatio:0.16 },
      ];

      // ─── Static spec lookup for preset info card ────────────────────────────
      var _presetInfo = {
        'pt_street_muscle_low':  { stallRPM: '1800-2200',          stallRPMMax: 2200,  hpRating: 'up to 500 HP',              lockupType: 'Lockup',              application: 'TH350 / TH400 / PG / 4L60E',               category: 'Street'       },
        'pt_street_muscle_mid':  { stallRPM: '2600-3000',          stallRPMMax: 3000,  hpRating: 'up to 850 HP',              lockupType: 'Lockup',              application: 'TH350 / TH400 / PG / 4L60E',               category: 'Street/Strip' },
        'pt_pro_drive':          { stallRPM: '3000-3500',          stallRPMMax: 3500,  hpRating: '500-850 HP',                lockupType: 'Multi-disc Lockup',   application: 'TH350/TH400/4L60E/4L80E/6L80E/Ford/Mopar', category: 'Street/Strip' },
        'pt_bullet_race_9':      { stallRPM: '3800-7000',          stallRPMMax: 5000,  hpRating: '450-1500 HP',               lockupType: 'Mech. Diode',         application: 'TH350 / TH400 / PG / C4 / C6 / 727',       category: 'Race'         },
        'pt_x8_8':               { stallRPM: 'Custom (up to 6k+)', stallRPMMax: 5500,  hpRating: '1000-2000 HP',              lockupType: 'Spragless / Mech. Diode', application: 'TH350 / TH400 / Powerglide (30-spline)', category: 'Race'         },
        'pt_ux_8':               { stallRPM: '4500-7000',          stallRPMMax: 6000,  hpRating: '1200-2000 HP',              lockupType: 'Spragless / Mech. Diode', application: 'GM — TH350 / TH400 / PG',               category: 'Race'         },
        'pt_ev_8':               { stallRPM: '3800-6500',          stallRPMMax: 6000,  hpRating: '1200-5500 HP',              lockupType: 'Mech. Diode',         application: 'GM / Ford / Chrysler',                      category: 'Pro Race'     },
        'cds_hp_8hp70_2800':     { stallRPM: '2800',               stallRPMMax: 2800,  hpRating: 'up to 850 whp',             lockupType: 'Multi-disc Lockup',   application: 'ZF 8HP70 (BMW / Dodge / Jeep)',             category: 'Street/Strip' },
        'cds_hp_8hp70_3500':     { stallRPM: '3500',               stallRPMMax: 3500,  hpRating: 'up to 850 whp',             lockupType: 'Multi-disc Lockup',   application: 'ZF 8HP70 (BMW / Dodge / Jeep)',             category: 'Street/Strip' },
        'cds_hp_8hp70_4000':     { stallRPM: '4000',               stallRPMMax: 4000,  hpRating: 'up to 850 whp',             lockupType: 'Multi-disc Lockup',   application: 'ZF 8HP70 (BMW / Dodge / Jeep)',             category: 'Race'         },
        'cds_pro_8hp':           { stallRPM: '3200',               stallRPMMax: 3200,  hpRating: 'up to 1200 whp',            lockupType: 'Billet Multi-disc LU', application: 'ZF 8HP70 / 8HP90',                         category: 'Race'         },
        'cds_hp_545rfe':         { stallRPM: '3000',               stallRPMMax: 3000,  hpRating: 'up to 700 whp',             lockupType: 'Multi-disc Lockup',   application: 'Chrysler 545RFE / 65RFE',                   category: 'Street/Strip' },
        'cds_pro_258_545rfe':    { stallRPM: '2800-4000',          stallRPMMax: 3800,  hpRating: 'up to 1000 whp',            lockupType: 'Billet Lockup',       application: 'Chrysler 545RFE / 65RFE',                   category: 'Race'         },
        'nc_street_strip':       { stallRPM: '2500-3500 (custom)', stallRPMMax: 3500,  hpRating: 'up to 800 HP',              lockupType: 'Lockup',              application: 'TH400 / Powerglide',                        category: 'Street/Strip' },
        'nc_lm_lockup':          { stallRPM: '3000-4500 (custom)', stallRPMMax: 4000,  hpRating: '800-1500 HP',               lockupType: 'Race Lockup',         application: 'Late Model GM / Ford',                      category: 'Race'         },
        'nc_welded_9':           { stallRPM: '3500-5500 (custom)', stallRPMMax: 5000,  hpRating: 'up to 2000 HP',             lockupType: 'Non-lockup',          application: 'TH350 / TH400 / Powerglide',                category: 'Race'         },
        'nc_welded_9_9':         { stallRPM: '3000-5000 (custom)', stallRPMMax: 4500,  hpRating: 'up to 1500 HP',             lockupType: 'Non-lockup',          application: 'TH350 / TH400 / Powerglide',                category: 'Race'         },
        'nc_bolt_9':             { stallRPM: '3500-6000 (custom)', stallRPMMax: 5500,  hpRating: 'up to 2500 HP',             lockupType: 'Non-lockup',          application: 'TH350 / TH400 / Powerglide',                category: 'Race'         },
        'nc_bolt_10_5':          { stallRPM: '3000-5000 (custom)', stallRPMMax: 4500,  hpRating: 'up to 2000 HP',             lockupType: 'Non-lockup',          application: 'TH400 / Powerglide',                        category: 'Race'         },
        'nc_full_billet_8':      { stallRPM: '3500-6000+ (custom)',stallRPMMax: 5500,  hpRating: 'up to 3000+ HP',            lockupType: 'Non-lockup',          application: 'TH350/TH400/PG — 8"/9"/10" shells',       category: 'Pro Race'     },
        'nc_billet_lockup_8':    { stallRPM: '3500-6000+ (custom)',stallRPMMax: 5500,  hpRating: 'Unlimited (Pro N / Turbo)', lockupType: 'Full Billet Lockup',  application: 'TH400 / Ty-Drive / Bruno Drive',           category: 'Pro Race'     },
        'fti_sb2400_12':         { stallRPM: '2400',               stallRPMMax: 2400,  hpRating: 'up to 500 HP',              lockupType: 'Lockup',              application: '700R4 / 4L60 (30-spline)',                   category: 'Street/Strip' },
        'fti_sb2800_11':         { stallRPM: '2800',               stallRPMMax: 2800,  hpRating: 'up to 600 HP',              lockupType: 'Lockup',              application: '4L60E / 4L65E',                             category: 'Street/Strip' },
        'fti_sb3200_11':         { stallRPM: '3200',               stallRPMMax: 3200,  hpRating: 'up to 650 HP',              lockupType: 'Lockup',              application: '4L60E / 4L65E',                             category: 'Street/Strip' },
        'fti_esr3200_9_5':       { stallRPM: '3200',               stallRPMMax: 3200,  hpRating: 'up to 800 HP',              lockupType: 'Non-lockup',          application: 'TH350 / TH400',                             category: 'Race'         },
        'fti_esr3600_9_5':       { stallRPM: '3400-3600',          stallRPMMax: 3600,  hpRating: 'up to 900 HP',              lockupType: 'Non-lockup',          application: 'TH350 / TH400',                             category: 'Race'         },
        'fti_esr4000_9_5':       { stallRPM: '3800-4000',          stallRPMMax: 4000,  hpRating: 'up to 1000 HP',             lockupType: 'Non-lockup',          application: 'TH350 / TH400',                             category: 'Race'         },
        'fti_mr4000_9_5':        { stallRPM: '4000+',              stallRPMMax: 4200,  hpRating: 'up to 1200 HP',             lockupType: 'Non-lockup',          application: 'TH350 / TH400',                             category: 'Pro Race'     },
        'fti_srl_3200_4l60e':    { stallRPM: '3200',               stallRPMMax: 3200,  hpRating: 'up to 1200 HP',             lockupType: 'Billet Lockup',       application: '4L60E / 4L80E / 4L85E',                     category: 'Street/Strip' },
        'fti_srl3_3600_4l80e':   { stallRPM: '2800-3600',          stallRPMMax: 3600,  hpRating: 'up to 1500 HP',             lockupType: 'Triple-disc Lockup',  application: '4L80E / 4L85E / 6L80E',                     category: 'Race'         },
        // TCI
        'tci_street_rod_12':           { stallRPM: '1400-1600', stallRPMMax: 1600,  hpRating: 'up to 450 HP',   lockupType: 'Lockup',              application: '700R4 / TH350 / TH400',             category: 'Street'       },
        'tci_streetfighter_10':         { stallRPM: '2400-2800', stallRPMMax: 2800,  hpRating: 'up to 700 HP',   lockupType: 'Lockup',              application: '4L60E / TH400 / TH350',             category: 'Street/Strip' },
        'tci_super_streetfighter_10':   { stallRPM: '3200-3600', stallRPMMax: 3600,  hpRating: 'up to 900 HP',   lockupType: 'Multi-disc Lockup',   application: '4L60E / 4L80E / TH400',             category: 'Street/Strip' },
        'tci_drag_race_9':              { stallRPM: '3500-4500', stallRPMMax: 4500,  hpRating: 'up to 1200 HP',  lockupType: 'Non-lockup',          application: 'TH400 / Powerglide',                category: 'Race'         },
        // B&M
        'bm_holeshot_2000_12':          { stallRPM: '2000-2200', stallRPMMax: 2200,  hpRating: 'up to 500 HP',   lockupType: 'Lockup',              application: 'TH350 / TH400 / 700R4',             category: 'Street'       },
        'bm_holeshot_2500_10':          { stallRPM: '2400-2600', stallRPMMax: 2600,  hpRating: 'up to 600 HP',   lockupType: 'Lockup',              application: '4L60E / TH400',                     category: 'Street/Strip' },
        'bm_tork_master_10':            { stallRPM: '2800-3200', stallRPMMax: 3200,  hpRating: 'up to 800 HP',   lockupType: 'Non-lockup',          application: 'TH400 / Powerglide',                category: 'Race'         },
        // Hughes
        'hp_street_4r70w_10':           { stallRPM: '2600-3000', stallRPMMax: 3000,  hpRating: 'up to 750 HP',   lockupType: 'Multi-disc Lockup',   application: 'Ford 4R70W / AOD / 4R75',           category: 'Street/Strip' },
        'hp_billet_race_9':             { stallRPM: '4000-5000', stallRPMMax: 5000,  hpRating: 'up to 1500 HP',  lockupType: 'Non-lockup',          application: 'TH400 / Powerglide',                category: 'Race'         },
        // PTC
        'ptc_billet_street_10':         { stallRPM: '2200-2600', stallRPMMax: 2600,  hpRating: 'up to 800 HP',   lockupType: 'Billet Lockup',       application: '4L60E / 4L80E',                     category: 'Street/Strip' },
        'ptc_pro_race_9':               { stallRPM: '3600-4200', stallRPMMax: 4200,  hpRating: 'up to 1500 HP',  lockupType: 'Non-lockup',          application: 'TH350 / TH400 / Powerglide',        category: 'Race'         },
        'ptc_triple_disc_9':            { stallRPM: '3200-3800', stallRPMMax: 3800,  hpRating: 'up to 1800 HP',  lockupType: 'Triple-disc Lockup',  application: '4L80E / 4L85E',                     category: 'Race'         },
      };

      // ─── Stall Calculator ─────────────────────────────────────────────────────
      // BeamNG stall physics (torqueConverter.lua):
      //   Converter absorbs:  T_abs = kFstall × kFC × ω²
      //   kFstall (avRatio=0) = 0.004 × stiffness / (1 + stiffness)
      //   kFC = fluidDensity × D^5    (D in metres)
      //   Stall condition:    T_engine(stallRPM) = T_abs(stallRPM)
      //   → Engine settles at the RPM where its torque equals converter demand.
      //
      // _calcStallFromCurve: walks the engine torque curve and finds the exact
      // RPM where converter demand crosses engine torque (linearly interpolated).
      // Converter demand is a parabola rising with ω²; engine torque rises then
      // falls — first crossing going upward is the stall point.
      // Returns null when the converter is so loose it never stalls before redline.
      var _calcStallFromCurve = function(curve, kFstall, kFC) {
        if (!curve || curve.length < 2 || kFstall <= 0 || kFC <= 0) return null;
        for (var i = 1; i < curve.length; i++) {
          var rpm1    = curve[i].rpm,     tq1 = curve[i].nm;
          var om1     = rpm1 * Math.PI / 30;
          var demand1 = kFstall * kFC * om1 * om1;
          if (demand1 >= tq1) {
            // Interpolate between i-1 and i
            var rpm0    = curve[i - 1].rpm, tq0 = curve[i - 1].nm;
            var om0     = rpm0 * Math.PI / 30;
            var demand0 = kFstall * kFC * om0 * om0;
            // Guard: if demand already exceeded tq at i-1, stall is at or before rpm0
            if (demand0 >= tq0) return Math.round(rpm0);
            // Solve: tq0 + dTq*t = demand0 + dDemand*t  →  t = (demand0-tq0) / (dTq-dDemand)
            var dTq   = tq1 - tq0;
            var dDem  = demand1 - demand0;
            var denom = dTq - dDem;
            if (Math.abs(denom) < 1e-9) return Math.round(rpm0);
            var t = (demand0 - tq0) / denom;
            if (t < 0) t = 0; if (t > 1) t = 1; // clamp to segment
            return Math.round(rpm0 + t * (rpm1 - rpm0));
          }
        }
        return null; // converter too loose — stall beyond redline
      };

      var _updateStallCalc = function() {
        var c    = $scope.converter;
        var calc = c.calc;
        // Compute kFC from the converter parameters.
        // When override is ON:  compute from user-set diameter + fluid type.
        // When override is OFF: use dbgKFC (= dev.kFactorCoef from packet) which
        //   is exact for ALL converter types (standard, GCBG, GCBS, GCDV) without
        //   needing to know the effective diameter separately.
        var diamM, stif, density;
        if (c.overrideEnabled) {
          diamM   = (+c.diameterIn || 0) * 0.0254;
          stif    = +c.converterStiffness || 10;
          density = _fluidPresets[c.fluidType] || 855;
        } else {
          // dbgDiam is in metres (sent directly from dev.converterDiameter in Lua)
          diamM   = (c.dbgDiam && c.dbgDiam > 0) ? c.dbgDiam : (+c.diameterIn || 0) * 0.0254;
          stif    = (c.dbgStiffness != null && c.dbgStiffness > 0) ? c.dbgStiffness : (+c.converterStiffness || 10);
          // Use actual device fluid density (BeamNG hardcodes 844 unless we overrode it)
          density = (c.dbgFluidDensity && c.dbgFluidDensity > 0) ? c.dbgFluidDensity : 844;
        }
        var peakNm  = c.engPeakNm;
        var peakRPM = c.engPeakRPM;
        // Use the torque curve if we have enough points (at least 4 samples)
        var curve = (c.engCurve && c.engCurve.length >= 4) ? c.engCurve : null;
        var kfc;
        if (c.overrideEnabled) {
          kfc = density * Math.pow(diamM, 5);
        } else {
          // Prefer the raw kFactorCoef the device reports — this is exact for all
          // converter types (standard, GCBG, GCBS, GCDV) regardless of whether
          // dev.converterDiameter is the nominal or effective diameter.
          kfc = (c.dbgKFC && c.dbgKFC > 0) ? c.dbgKFC : density * Math.pow(diamM, 5);
        }

        if (diamM <= 0 || kfc <= 0 || peakNm <= 0) {
          calc.currentStallRPM = null;
          return;
        }

        var kFstall = 0.004 * stif / (1 + stif);

        // ── Current converter stall RPM ────────────────────────────────────────
        // Preferred: actual curve intersection. Fallback: peak-torque formula.
        var stallRpm = _calcStallFromCurve(curve, kFstall, kfc);
        if (stallRpm === null) {
          stallRpm = Math.round(Math.sqrt(peakNm / (kFstall * kfc)) * 30 / Math.PI);
        }
        calc.currentStallRPM = stallRpm;
        calc.curveUsed = (curve !== null);

        // ── Target = peak torque RPM ───────────────────────────────────────────
        var targetRPM = peakRPM > 0 ? peakRPM : stallRpm;
        calc.targetRPM      = targetRPM;
        calc.targetTorqueNm = Math.round(peakNm);

        // Engine power estimate (hp)
        calc.engHp = Math.round(peakNm * (peakRPM * Math.PI / 30) * 0.001341);

        // ── Engine torque at targetRPM (from curve when available) ────────────
        // Used for more accurate "needed diameter" calculation.
        var tqAtTarget = peakNm;
        if (curve) {
          for (var ci = curve.length - 1; ci >= 0; ci--) {
            if (curve[ci].rpm <= targetRPM) { tqAtTarget = curve[ci].nm; break; }
          }
        }
        calc.targetTorqueNm    = Math.round(tqAtTarget);
        calc.referenceRPM      = targetRPM;
        calc.referenceDeltaRPM = stallRpm - targetRPM;
        calc.peakTorqueRPM     = peakRPM || targetRPM;
        if (peakRPM > 0) {
          calc.brakeGuideMinRPM = Math.max(0, Math.round(peakRPM - 700));
          calc.brakeGuideMaxRPM = Math.max(0, Math.round(peakRPM - 500));
        } else {
          calc.brakeGuideMinRPM = null;
          calc.brakeGuideMaxRPM = null;
        }
        calc.engHp = Math.round(peakNm * ((peakRPM || targetRPM) * Math.PI / 30) * 0.001341);

        // ── Needed diameter to stall at targetRPM (same stiffness) ────────────
        // Solve: T(targetRPM) = kFstall × (ρ × D^5) × ωTarget²
        //   → D = ((T / (kFstall × ωTarget²)) / ρ)^(1/5)
        var omTarget  = targetRPM * Math.PI / 30;
        var kfcNeeded = tqAtTarget / (kFstall * omTarget * omTarget);
        var dNeeded   = Math.pow(kfcNeeded / density, 1 / 5);
        calc.neededDiamIn = Math.round(dNeeded * 39.3701 * 10) / 10;
        calc.neededDiamMm = Math.round(dNeeded * 1000);

        // ── Torque at transmission input at launch ─────────────────────────────
        calc.torqueMultNm = Math.round(tqAtTarget * (+c.stallTorqueRatio || 2));

        // ── Rating ────────────────────────────────────────────────────────────
        var ratio = calc.currentStallRPM / targetRPM;
        if      (ratio < 0.80)  calc.stallRating = 'low';   // stall too low — too tight
        else if (ratio <= 1.15) calc.stallRating = 'good';
        else                    calc.stallRating = 'high';  // stall too high — too loose

        // ── Recommended stallTorqueRatio (user CAN change this slider) ─────────
        var hp = calc.engHp;
        if      (hp < 300)  { calc.recRatioMin = 1.8; calc.recRatioMax = 2.1; }
        else if (hp < 500)  { calc.recRatioMin = 2.0; calc.recRatioMax = 2.4; }
        else if (hp < 800)  { calc.recRatioMin = 2.2; calc.recRatioMax = 2.7; }
        else if (hp < 1200) { calc.recRatioMin = 2.5; calc.recRatioMax = 3.1; }
        else                { calc.recRatioMin = 2.8; calc.recRatioMax = 3.5; }
        calc.recRatioMin = null;
        calc.recRatioMax = null;

        // ── Top 3 presets ─────────────────────────────────────────────────────
        // Ranked by absolute difference between each preset's estimated stall RPM
        // and the target RPM — closest stall wins.
        // For each preset: use actual torque curve intersection for accuracy.
        var scored = [];
        for (var pi = 0; pi < _converterPresets.length; pi++) {
          var pr    = _converterPresets[pi];
          var prDensity = _fluidPresets[pr.fluidType] || density;
          var prKfc = prDensity * Math.pow(pr.diameterIn * 0.0254, 5);
          var prKfs = 0.004 * pr.converterStiffness / (1 + pr.converterStiffness);
          var prStall = _calcStallFromCurve(curve, prKfs, prKfc);
          if (prStall === null) {
            prStall = (prKfs > 0 && prKfc > 0) ? Math.round(Math.sqrt(peakNm / (prKfs * prKfc)) * 30 / Math.PI) : 0;
          }
          var delta = prStall - targetRPM;
          scored.push({
            key:     pr.key,
            label:   pr.brand + ' — ' + pr.label,
            diamIn:  pr.diameterIn,
            stallRPM: prStall,
            delta:   delta,     // negative = stalls below target, positive = above
            ratio:   pr.stallTorqueRatio,
          });
        }
        scored.sort(function(a, b) { return Math.abs(a.delta) - Math.abs(b.delta); });
        calc.top3          = scored.slice(0, 3);
        calc.closestPreset = scored[0] ? scored[0].key   : null;
        calc.closestLabel  = scored[0] ? scored[0].label : null;
      };

      var _applyConverterConfig = function() {
        var c = $scope.converter;
        var density = _fluidPresets[c.fluidType] || _fluidPresets['atf'];
        var diamM   = c.diameterIn * 0.0254;
        var cfg = {
          overrideEnabled:       !!c.overrideEnabled,
          stallTorqueRatio:      +c.stallTorqueRatio,
          couplingAVRatio:       +c.couplingAVRatio,
          converterStiffness:    +c.converterStiffness,
          converterDiameter:     diamM,
          fluidDensity:          density,
          lockupClutchTorque:    +c.lockupClutchTorque,
          lockupClutchDampRatio: +c.lockupClutchDampRatio,
          // Send JS-side engine peak so Lua setConfig can correctly size converterTorque
          // even for modded engines that only store torque in torqueCurve (not torqueData).
          engPeakNm:             +(c.engPeakNm || 0),
        };
        bngApi.engineLua(
          'extensions.launchlab.setConverterConfig(\'' +
          JSON.stringify(cfg).replace(/\\/g, '\\\\').replace(/'/g, "\\'") + '\')'
        );
        _saveVehicleConfig();
        // Recompute stall immediately with new diameter/stiffness (don't wait for next packet)
        if ($scope.converter.engPeakNm > 0) _updateStallCalc();
      };
      $scope.applyConverterConfig = _applyConverterConfig;

      $scope.applyConverterPreset = function(key) {
        var p = null;
        for (var i = 0; i < _converterPresets.length; i++) {
          if (_converterPresets[i].key === key) { p = _converterPresets[i]; break; }
        }
        if (!p) return;
        var c = $scope.converter;
        c.diameterIn            = p.diameterIn;
        c.stallTorqueRatio      = p.stallTorqueRatio;
        c.couplingAVRatio       = p.couplingAVRatio;
        c.converterStiffness    = p.converterStiffness;
        c.fluidType             = p.fluidType;
        c.lockupClutchTorque    = p.lockupClutchTorque;
        c.lockupClutchDampRatio = p.lockupClutchDampRatio;
        c.presetKey             = p.key;
        c.presetLabel           = p.brand + ' — ' + p.label;
        c.overrideEnabled       = true;
        var info = _presetInfo[key] || {};
        c.presetInfo = {
          brand:        p.brand,
          label:        p.label,
          diameterIn:   p.diameterIn,
          stallRPM:     info.stallRPM     || '—',
          stallRPMMax:  info.stallRPMMax  || 0,
          hpRating:     info.hpRating     || '—',
          lockupType:   info.lockupType   || '—',
          application:  info.application  || '—',
          category:     info.category     || '—',
        };
        _applyConverterConfig();
      };

      // ─────────────────────────────────────────────
      $scope.shifter = {
        enabled: false,
        transmissionType: 'th400',
        shift12RPM: 7600,
        shift23RPM: 7450,
        shift34RPM: 7300,
        shift45RPM: 7200,
        shift56RPM: 7100,
        minThrottlePct: 88,
        minShiftIntervalMs: 180,
        connected: false,
        detectedTransmissionLabel: 'Detecting...',
        detectedGearCount: 0
      };

      var _pushShifterManager = function() {
        bngApi.engineLua(
          'if extensions and extensions.launchlabShifter then ' +
          '  if extensions.launchlabShifter.refresh then extensions.launchlabShifter.refresh() end ' +
          'elseif extensions and extensions.load then ' +
          '  extensions.load("launchlabShifter") ' +
          'end'
        );
      };

      var _applyShifterConfig = function() {
        var s = $scope.shifter;
        bngApi.engineLua(
          'if extensions and extensions.launchlabShifter and extensions.launchlabShifter.setConfig then ' +
          'extensions.launchlabShifter.setConfig({' +
          'enabled=' + (s.enabled ? 'true' : 'false') + ',' +
          'transmissionType="' + s.transmissionType + '",' +
          'shift12RPM=' + (+s.shift12RPM) + ',' +
          'shift23RPM=' + (+s.shift23RPM) + ',' +
          'shift34RPM=' + (+s.shift34RPM) + ',' +
          'shift45RPM=' + (+s.shift45RPM) + ',' +
          'shift56RPM=' + (+s.shift56RPM) + ',' +
          'minThrottlePct=' + (+s.minThrottlePct) + ',' +
          'minShiftIntervalMs=' + (+s.minShiftIntervalMs) +
          '}) end'
        );
        _saveVehicleConfig();
        _lsSave();
      };

      $scope.applyShifterConfig = _applyShifterConfig;

      // Initialise fill widths on all shifter sliders (called on tab open and after first data load)
      var _initShifterFills = function() {
        setTimeout(function() {
          var sliders = document.querySelectorAll('.fl-tune-category .fl-tune-slider[ng-model^="shifter."]');
          for (var i = 0; i < sliders.length; i++) {
            var el = sliders[i];
            var mn = parseFloat(el.min), mx = parseFloat(el.max), v = parseFloat(el.value);
            if (isNaN(mn) || isNaN(mx) || mx === mn) continue;
            var pct = ((v - mn) / (mx - mn)) * 100;
            var fill = el.parentNode && el.parentNode.querySelector('.fl-tune-track-fill');
            if (fill) fill.style.width = pct + '%';
          }
        }, 80);
      };

      var unListenShifter = $scope.$on('DragAutoShifterState', function(event, d) {
        if (!d) return;
        _commitScope(function() {
          $scope.shifter.connected = !!d.connected;
          $scope.shifter.detectedGearCount = d.detectedGearCount || 0;
          // Always show detected label
          if (d.detectedTransmissionLabel && d.detectedTransmissionLabel !== 'Detecting...') {
            $scope.shifter.detectedTransmissionLabel = d.detectedTransmissionLabel;
          } else if (d.resolvedGearboxName && d.resolvedGearboxName !== 'none') {
            $scope.shifter.detectedTransmissionLabel = d.resolvedGearboxName;
          }
          // Always sync transmissionType from runtime (auto-detected)
          if (d.transmissionType === 'powerglide' || d.transmissionType === 'th400') {
            $scope.shifter.transmissionType = d.transmissionType;
          }
          // When vehicle extension freshly loads, push UI's current config back so
          // GE defaults never overwrite the user's saved settings. The UI's
          // localStorage is the sole source of truth for RPM/throttle values.
          if (d.reason === 'loaded') {
            _applyShifterConfig();
          }
        });
      });

      // Load manager and refresh fills when tuning tab opens
      $scope.$watch('tab', function(newTab) {
        if (newTab === 'tuning') { _pushShifterManager(); _initShifterFills(); }
        if (newTab === 'converter') { bngApi.engineLua('extensions.launchlab.requestConverterState()'); }
        if (newTab === 'ecu') { bngApi.engineLua('extensions.launchlab.requestEcuState()'); }
      });
      _pushShifterManager();



      // ─────────────────────────────────────────────
      // CANVAS — setup & draw loop
      // ─────────────────────────────────────────────
      var _geomCanvas = null;
      var _logCanvas  = null;
      var _logGhostRun = null;  // snapshot of previous run for comparison
      var _rafId      = null;
      var _geomObs    = null;
      var _logObs     = null;
      var _geomView = {
        zoom: 1,
        panY: 0,
        panZ: 0,
        dragging: false,
        dragPointerId: null,
        dragStartX: 0,
        dragStartY: 0,
        dragStartPanY: 0,
        dragStartPanZ: 0,
        dragScale: 1,
        info: null,
        detach: null
      };
      var _logPlotView = {
        zoom: 1,
        offset: 0,
        dragging: false,
        dragPointerId: null,
        dragStartX: 0,
        dragStartViewMin: 0,
        dragRange: 1,
        hoverX: 0,
        hoverY: 0,
        hoverInside: false,
        info: null,
        detach: null
      };
      function _clamp(v, mn, mx) {
        return Math.max(mn, Math.min(mx, v));
      }

      function _setGeomCanvasCursor(canvas) {
        if (!canvas || !canvas.style) return;
        canvas.style.cursor = _geomView.dragging ? 'grabbing' : 'grab';
      }

      function _resetGeomView() {
        _geomView.zoom = 1;
        _geomView.panY = 0;
        _geomView.panZ = 0;
        _geomView.dragging = false;
        _geomView.dragPointerId = null;
        _geomView.dragStartX = 0;
        _geomView.dragStartY = 0;
        _geomView.dragStartPanY = 0;
        _geomView.dragStartPanZ = 0;
        _geomView.dragScale = 1;
        _geomView.info = null;
        _geomView.lcZBaseline = null;
        _setGeomCanvasCursor(_geomCanvas);
      }

      function _setLogCanvasCursor(canvas) {
        if (!canvas || !canvas.style) return;
        canvas.style.cursor = _logPlotView.dragging ? 'grabbing' : 'crosshair';
      }

      function _resetLogView() {
        _logPlotView.zoom = 1;
        _logPlotView.offset = 0;
        _logPlotView.dragging = false;
        _logPlotView.dragPointerId = null;
        _logPlotView.dragStartX = 0;
        _logPlotView.dragStartViewMin = 0;
        _logPlotView.dragRange = 1;
        _logPlotView.hoverX = 0;
        _logPlotView.hoverY = 0;
        _logPlotView.hoverInside = false;
        _logPlotView.info = null;
        _setLogCanvasCursor(_logCanvas);
      }

      function _getCanvasPointerPos(canvas, evt) {
        var rect = canvas.getBoundingClientRect();
        return {
          x: evt.clientX - rect.left,
          y: evt.clientY - rect.top
        };
      }

      function _geoScreenToWorld(pos) {
        var info = _geomView.info;
        if (!info || !pos) return null;
        return {
          y: info.centerY + (pos.x - info.width * 0.5) / Math.max(1e-9, info.scale),
          z: info.centerZ - (pos.y - info.height * 0.5) / Math.max(1e-9, info.scale)
        };
      }

      function _attachGeometryInteractions(canvas) {
        if (!canvas) return;
        if (_geomView.detach) _geomView.detach();
        if (canvas.style) canvas.style.touchAction = 'none';

        function stopDrag(evt) {
          if (!_geomView.dragging) return;
          if (evt && _geomView.dragPointerId !== null && evt.pointerId !== undefined && evt.pointerId !== _geomView.dragPointerId) return;
          _geomView.dragging = false;
          _geomView.dragPointerId = null;
          if (evt && canvas.releasePointerCapture && evt.pointerId !== undefined) {
            try { canvas.releasePointerCapture(evt.pointerId); } catch (e) {}
          }
          _setGeomCanvasCursor(canvas);
        }

        function onPointerDown(evt) {
          if (evt.button !== undefined && evt.button !== 0) return;
          if (!$scope || $scope.tab !== 'inputs' || !_geomView.info) return;
          var pos = _getCanvasPointerPos(canvas, evt);
          _geomView.dragging = true;
          _geomView.dragPointerId = evt.pointerId !== undefined ? evt.pointerId : null;
          _geomView.dragStartX = pos.x;
          _geomView.dragStartY = pos.y;
          _geomView.dragStartPanY = _geomView.panY || 0;
          _geomView.dragStartPanZ = _geomView.panZ || 0;
          _geomView.dragScale = Math.max(1e-9, _geomView.info.scale || 1);
          if (canvas.setPointerCapture && evt.pointerId !== undefined) {
            try { canvas.setPointerCapture(evt.pointerId); } catch (e) {}
          }
          _setGeomCanvasCursor(canvas);
          evt.preventDefault();
          evt.stopPropagation();
        }

        function onPointerMove(evt) {
          if (!_geomView.dragging || !$scope || $scope.tab !== 'inputs') return;
          var pos = _getCanvasPointerPos(canvas, evt);
          var dx = pos.x - _geomView.dragStartX;
          var dy = pos.y - _geomView.dragStartY;
          _geomView.panY = _geomView.dragStartPanY - dx / Math.max(1e-9, _geomView.dragScale);
          _geomView.panZ = _geomView.dragStartPanZ + dy / Math.max(1e-9, _geomView.dragScale);
          evt.preventDefault();
          evt.stopPropagation();
        }

        function onWheel(evt) {
          if (!$scope || $scope.tab !== 'inputs') return;
          var info = _geomView.info;
          if (!info) return;

          var pos = _getCanvasPointerPos(canvas, evt);
          var anchorWorld = _geoScreenToWorld(pos);
          if (!anchorWorld) return;

          var oldZoom = _clamp(_geomView.zoom || 1, 1, 40);
          var zoomFactor = evt.deltaY < 0 ? 1.14 : (1 / 1.14);
          var newZoom = _clamp(oldZoom * zoomFactor, 1, 40);
          if (Math.abs(newZoom - oldZoom) < 1e-6) return;

          var newScale = Math.max(1e-9, info.baseScale * newZoom);
          var newCenterY = anchorWorld.y - (pos.x - info.width * 0.5) / newScale;
          var newCenterZ = anchorWorld.z + (pos.y - info.height * 0.5) / newScale;

          _geomView.zoom = newZoom;
          _geomView.panY = newCenterY - info.baseCenterY;
          _geomView.panZ = newCenterZ - info.baseCenterZ;

          evt.preventDefault();
          evt.stopPropagation();
        }

        function onDoubleClick(evt) {
          if (!$scope || $scope.tab !== 'inputs') return;
          _resetGeomView();
          evt.preventDefault();
          evt.stopPropagation();
        }

        canvas.addEventListener('pointerdown', onPointerDown);
        canvas.addEventListener('pointermove', onPointerMove);
        canvas.addEventListener('pointerup', stopDrag);
        canvas.addEventListener('pointercancel', stopDrag);
        canvas.addEventListener('wheel', onWheel, { passive: false });
        canvas.addEventListener('dblclick', onDoubleClick);
        window.addEventListener('pointerup', stopDrag);

        _setGeomCanvasCursor(canvas);
        _geomView.detach = function() {
          canvas.removeEventListener('pointerdown', onPointerDown);
          canvas.removeEventListener('pointermove', onPointerMove);
          canvas.removeEventListener('pointerup', stopDrag);
          canvas.removeEventListener('pointercancel', stopDrag);
          canvas.removeEventListener('wheel', onWheel);
          canvas.removeEventListener('dblclick', onDoubleClick);
          window.removeEventListener('pointerup', stopDrag);
          _geomView.detach = null;
        };
      }

      function _attachLogPlotInteractions(canvas) {
        if (!canvas) return;
        if (_logPlotView.detach) _logPlotView.detach();

        function infoHit(pos) {
          var info = _logPlotView.info;
          if (!info) return false;
          return pos.x >= info.plotLeft && pos.x <= info.plotRight &&
                 pos.y >= info.plotTop  && pos.y <= info.plotBottom;
        }

        function stopDrag(evt) {
          if (!_logPlotView.dragging) return;
          if (evt && _logPlotView.dragPointerId !== null && evt.pointerId !== undefined && evt.pointerId !== _logPlotView.dragPointerId) return;
          _logPlotView.dragging = false;
          _logPlotView.dragPointerId = null;
          if (evt && canvas.releasePointerCapture && evt.pointerId !== undefined) {
            try { canvas.releasePointerCapture(evt.pointerId); } catch (e) {}
          }
          _setLogCanvasCursor(canvas);
        }

        function onPointerDown(evt) {
          if (evt.button !== undefined && evt.button !== 0) return;
          var pos = _getCanvasPointerPos(canvas, evt);
          _logPlotView.hoverX = pos.x;
          _logPlotView.hoverY = pos.y;
          _logPlotView.hoverInside = infoHit(pos);
          if (!_logPlotView.hoverInside || !_logPlotView.info) return;

          _logPlotView.dragging = true;
          _logPlotView.dragPointerId = evt.pointerId !== undefined ? evt.pointerId : null;
          _logPlotView.dragStartX = pos.x;
          _logPlotView.dragStartViewMin = _logPlotView.info.viewMin;
          _logPlotView.dragRange = _logPlotView.info.viewRange;
          if (canvas.setPointerCapture && evt.pointerId !== undefined) {
            try { canvas.setPointerCapture(evt.pointerId); } catch (e) {}
          }
          _setLogCanvasCursor(canvas);
          evt.preventDefault();
          evt.stopPropagation();
        }

        function onPointerMove(evt) {
          var pos = _getCanvasPointerPos(canvas, evt);
          _logPlotView.hoverX = pos.x;
          _logPlotView.hoverY = pos.y;
          _logPlotView.hoverInside = infoHit(pos);

          if (_logPlotView.dragging && _logPlotView.info) {
            var info = _logPlotView.info;
            var fullRange = Math.max(1e-9, info.fullMax - info.fullMin);
            var viewRange = Math.max(1e-9, Math.min(_logPlotView.dragRange || info.viewRange, fullRange));
            var maxLeft = Math.max(0, fullRange - viewRange);
            var dx = pos.x - _logPlotView.dragStartX;
            var newViewMin = _logPlotView.dragStartViewMin - (dx / Math.max(1, info.plotWidth)) * viewRange;
            _logPlotView.offset = maxLeft <= 1e-9 ? 0 : _clamp((newViewMin - info.fullMin) / maxLeft, 0, 1);
            evt.preventDefault();
            evt.stopPropagation();
          }

          _setLogCanvasCursor(canvas);
        }

        function onPointerLeave() {
          if (_logPlotView.dragging) return;
          _logPlotView.hoverInside = false;
          _setLogCanvasCursor(canvas);
        }

        function onWheel(evt) {
          var info = _logPlotView.info;
          if (!info) return;
          var pos = _getCanvasPointerPos(canvas, evt);
          if (!infoHit(pos)) return;

          var fullRange = Math.max(1e-9, info.fullMax - info.fullMin);
          var oldZoom = _clamp(_logPlotView.zoom || 1, 1, 120);
          var zoomFactor = evt.deltaY < 0 ? 1.16 : (1 / 1.16);
          var newZoom = _clamp(oldZoom * zoomFactor, 1, 120);
          if (Math.abs(newZoom - oldZoom) < 1e-6) return;

          var anchorNorm = _clamp((pos.x - info.plotLeft) / Math.max(1, info.plotWidth), 0, 1);
          var anchorValue = info.viewMin + anchorNorm * info.viewRange;
          var newViewRange = Math.max(fullRange / newZoom, fullRange / 120);
          var maxLeft = Math.max(0, fullRange - newViewRange);
          var newViewMin = anchorValue - anchorNorm * newViewRange;

          _logPlotView.zoom = newZoom;
          _logPlotView.offset = maxLeft <= 1e-9 ? 0 : _clamp((newViewMin - info.fullMin) / maxLeft, 0, 1);
          evt.preventDefault();
          evt.stopPropagation();
        }

        function onDoubleClick(evt) {
          var pos = _getCanvasPointerPos(canvas, evt);
          if (!infoHit(pos)) return;
          _resetLogView();
          evt.preventDefault();
          evt.stopPropagation();
        }

        canvas.addEventListener('pointerdown', onPointerDown);
        canvas.addEventListener('pointermove', onPointerMove);
        canvas.addEventListener('pointerleave', onPointerLeave);
        canvas.addEventListener('pointerup', stopDrag);
        canvas.addEventListener('pointercancel', stopDrag);
        canvas.addEventListener('wheel', onWheel, { passive: false });
        canvas.addEventListener('dblclick', onDoubleClick);
        window.addEventListener('pointerup', stopDrag);

        _setLogCanvasCursor(canvas);
        _logPlotView.detach = function() {
          canvas.removeEventListener('pointerdown', onPointerDown);
          canvas.removeEventListener('pointermove', onPointerMove);
          canvas.removeEventListener('pointerleave', onPointerLeave);
          canvas.removeEventListener('pointerup', stopDrag);
          canvas.removeEventListener('pointercancel', stopDrag);
          canvas.removeEventListener('wheel', onWheel);
          canvas.removeEventListener('dblclick', onDoubleClick);
          window.removeEventListener('pointerup', stopDrag);
          _logPlotView.detach = null;
        };
      }

      function _makeResizeObs(canvas) {
        function _resize() {
          var dpr  = window.devicePixelRatio || 1;
          var logW = canvas.clientWidth  || 1;
          var logH = canvas.clientHeight || 1;
          canvas._dpr  = dpr;
          canvas._logW = logW;
          canvas._logH = logH;
          if (canvas && canvas.tagName && canvas.tagName.toLowerCase() === 'canvas') {
            canvas.width  = Math.round(logW * dpr);
            canvas.height = Math.round(logH * dpr);
          } else if (canvas && canvas.setAttribute) {
            canvas.setAttribute('viewBox', '0 0 ' + logW + ' ' + logH);
          }
        }
        var obs = new ResizeObserver(_resize);
        obs.observe(canvas);
        _resize();
        return obs;
      }

      function _initCanvases() {
        _geomCanvas = document.getElementById('fl-geometry-canvas');
        _logCanvas  = document.getElementById('fl-log-canvas');
        if (_geomCanvas) {
          _geomObs = _makeResizeObs(_geomCanvas);
          _attachGeometryInteractions(_geomCanvas);
          _setGeomCanvasCursor(_geomCanvas);
        }
        if (_logCanvas) {
          _logObs = _makeResizeObs(_logCanvas);
          _attachLogPlotInteractions(_logCanvas);
          _setLogCanvasCursor(_logCanvas);
        }
        _startLoop();
      }

      function _startLoop() {
        if (_rafId) cancelAnimationFrame(_rafId);
        function loop() {
          var t = $scope.tab;
          if (_geomCanvas && t === 'inputs')  _drawGeometry(_geomCanvas);
          if (_logCanvas  && t === 'logging') _drawLoggedSignalsPlot(_logCanvas);
          // Only keep RAF alive while on a canvas-rendering tab
          if (t === 'inputs' || t === 'logging') {
            _rafId = requestAnimationFrame(loop);
          } else {
            _rafId = null;
          }
        }
        _rafId = requestAnimationFrame(loop);
      }

      // Restart RAF loop when switching to a canvas tab
      $scope.$watch('tab', function(newTab) {
        if ((newTab === 'inputs' || newTab === 'logging') && !_rafId) {
          _startLoop();
        }
      });

      var _initCanvasesTimeout = $timeout(_initCanvases, 120);
      $timeout(function() {
        bngApi.engineLua('if extensions and extensions.reload then extensions.reload("launchlab") elseif extensions and extensions.load then extensions.load("launchlab") end if extensions and extensions.launchlab and extensions.launchlab.setLogMaster then extensions.launchlab.setLogMaster(true) end if extensions and extensions.launchlab and extensions.launchlab.refresh then extensions.launchlab.refresh() end');
        // Presets laddas nu från localStorage direkt — ingen Lua-request behövs
      }, 0);

      // ─────────────────────────────────────────────
      // GEOMETRY CANVAS
      // ─────────────────────────────────────────────
      // ─────────────────────────────────────────────────────────
      // How a 4-link rear suspension works (side-view, Y-Z plane):
      //
      //  Front of car →                        ← Rear axle (Y=0)
      //
      //    Uc ●━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━● Ua   (upper bar, white)
      //                                           |   axle housing
      //    Lc ■━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━■ La   (lower bar)
      //
      //  Lines through the bars intersect at the Instant Center (IC).
      //  The anti-squat % = height of AS-line at CoG X / CoG height * 100.
      //  100% reference line: rear contact patch → CoG height at front axle.
      // ─────────────────────────────────────────────────────────
      function _cssVar(name, fallback) {
        var v = getComputedStyle(document.documentElement).getPropertyValue(name).trim();
        return v || fallback;
      }

      var _geoSvgUidCounter = 0;

      function _svgNum(value) {
        var n = parseFloat(value);
        if (!isFinite(n)) return '0';
        return String(Math.round(n * 100) / 100);
      }

      function _svgTextWidth(text, fontSize, padX) {
        return Math.ceil(String(text || '').length * fontSize * 0.58 + (padX || 0) * 2);
      }

      function _ensureGeoSvgUid(svg) {
        if (!svg._flGeoUid) svg._flGeoUid = 'fl-geo-' + (++_geoSvgUidCounter);
        return svg._flGeoUid;
      }

      var _SVG_NS = 'http://www.w3.org/2000/svg';

      function _svgCreate(tagName) {
        return document.createElementNS(_SVG_NS, tagName);
      }

      function _svgSet(el, name, value) {
        if (!el) return;
        if (value === null || value === undefined || value === false) {
          el.removeAttribute(name);
          return;
        }
        el.setAttribute(name, String(value));
      }

      function _svgSetMany(el, attrs) {
        if (!el || !attrs) return;
        Object.keys(attrs).forEach(function(key) {
          _svgSet(el, key, attrs[key]);
        });
      }

      function _svgApplyExtra(el, extra) {
        if (!el) return;
        ['filter', 'letter-spacing', 'opacity', 'paint-order'].forEach(function(name) {
          el.removeAttribute(name);
        });
        if (!extra) return;
        if (typeof extra === 'string') {
          extra.replace(/([\w:-]+)="([^"]*)"/g, function(_, name, value) {
            _svgSet(el, name, value);
            return _;
          });
          return;
        }
        if (typeof extra === 'object') _svgSetMany(el, extra);
      }

      function _svgEnsureIndexedChild(parent, index, tagName) {
        var el = parent.children[index];
        if (!el || el.tagName.toLowerCase() !== tagName) {
          var replacement = _svgCreate(tagName);
          if (el) parent.replaceChild(replacement, el);
          else parent.appendChild(replacement);
          el = replacement;
        }
        return el;
      }

      function _svgTrimChildren(parent, keepCount) {
        while (parent.children.length > keepCount) parent.removeChild(parent.lastChild);
      }

      function _svgSetGradientStops(gradient, stops) {
        for (var i = 0; i < stops.length; i++) {
          var stopEl = _svgEnsureIndexedChild(gradient, i, 'stop');
          _svgSet(stopEl, 'offset', stops[i][0]);
          _svgSet(stopEl, 'stop-color', stops[i][1]);
        }
        _svgTrimChildren(gradient, stops.length);
      }

      function _svgMakeDropShadowFilter(id, stdDeviation, color, opacity, x, y, width, height) {
        var filter = _svgCreate('filter');
        _svgSetMany(filter, {
          id: id,
          x: x,
          y: y,
          width: width,
          height: height
        });
        var fe = _svgCreate('feDropShadow');
        _svgSetMany(fe, {
          dx: 0,
          dy: 0,
          'stdDeviation': stdDeviation,
          'flood-color': color,
          'flood-opacity': opacity
        });
        filter.appendChild(fe);
        return filter;
      }

      function _ensureGeoSvgScene(svg) {
        if (svg._flGeoScene) return svg._flGeoScene;

        var uid = _ensureGeoSvgUid(svg);
        var scene = {
          svg: svg,
          uid: uid,
          defs: _svgCreate('defs'),
          layerNames: ['bg', 'grid', 'ground', 'construction', 'hardware', 'labels', 'overlay', 'hud'],
          layers: {},
          bucketGroups: {},
          bucketCursors: {},
          currentLayer: 'hardware',
          currentBucket: 'main',
          defCursor: 0,
          staticDefCount: 0
        };

        while (svg.firstChild) svg.removeChild(svg.firstChild);
        _svgSet(svg, 'overflow', 'hidden');
        _svgSet(svg, 'text-rendering', 'geometricPrecision');
        _svgSet(svg, 'shape-rendering', 'geometricPrecision');

        svg.appendChild(scene.defs);
        scene.defs.appendChild(_svgMakeDropShadowFilter(uid + '-link-shadow', 3, '#000000', 0.34, '-25%', '-25%', '150%', '150%'));
        scene.defs.appendChild(_svgMakeDropShadowFilter(uid + '-wheel-glow', 7, '#E1E7F0', 0.10, '-160%', '-160%', '320%', '320%'));
        scene.defs.appendChild(_svgMakeDropShadowFilter(uid + '-ic-glow', 6, '#FF9843', 0.30, '-200%', '-200%', '400%', '400%'));
        scene.staticDefCount = scene.defs.children.length;

        scene.layerNames.forEach(function(layerName) {
          var group = _svgCreate('g');
          _svgSet(group, 'data-layer', layerName);
          _svgSet(group, 'pointer-events', 'none');
          if (layerName === 'grid') _svgSet(group, 'shape-rendering', 'crispEdges');
          if (layerName === 'hardware') _svgSet(group, 'shape-rendering', 'geometricPrecision');
          if (layerName === 'labels' || layerName === 'overlay' || layerName === 'hud') {
            _svgSet(group, 'text-rendering', 'geometricPrecision');
          }
          svg.appendChild(group);
          scene.layers[layerName] = group;
        });

        svg._flGeoScene = scene;
        return scene;
      }

      function _geoSvgBucketKey(layerName, bucketName) {
        return layerName + '::' + (bucketName || 'main');
      }

      function _useGeoSvgBucket(scene, layerName, bucketName) {
        var key = _geoSvgBucketKey(layerName, bucketName);
        var bucket = scene.bucketGroups[key];
        if (!bucket) {
          bucket = _svgCreate('g');
          _svgSet(bucket, 'data-bucket', bucketName || 'main');
          _svgSet(bucket, 'pointer-events', 'none');
          scene.layers[layerName].appendChild(bucket);
          scene.bucketGroups[key] = bucket;
        }
        bucket.style.display = '';
        return bucket;
      }

      function _beginGeoSvgFrame(scene) {
        scene.defCursor = 0;
        scene.currentLayer = 'hardware';
        scene.currentBucket = 'main';
        Object.keys(scene.bucketCursors).forEach(function(key) {
          scene.bucketCursors[key] = 0;
        });
        Object.keys(scene.bucketGroups).forEach(function(key) {
          scene.bucketGroups[key].style.display = 'none';
        });
      }

      function _useGeoSvgElement(scene, tagName, layerName, bucketName) {
        var targetLayer = layerName || scene.currentLayer;
        var targetBucket = bucketName || scene.currentBucket || 'main';
        var bucketKey = _geoSvgBucketKey(targetLayer, targetBucket);
        var bucket = _useGeoSvgBucket(scene, targetLayer, targetBucket);
        var index = scene.bucketCursors[bucketKey] || 0;
        scene.bucketCursors[bucketKey] = index + 1;
        return _svgEnsureIndexedChild(bucket, index, tagName);
      }

      function _useGeoSvgDef(scene, tagName) {
        var index = scene.staticDefCount + scene.defCursor;
        scene.defCursor += 1;
        return _svgEnsureIndexedChild(scene.defs, index, tagName);
      }

      function _endGeoSvgFrame(scene) {
        _svgTrimChildren(scene.defs, scene.staticDefCount + scene.defCursor);
        Object.keys(scene.bucketGroups).forEach(function(key) {
          var bucket = scene.bucketGroups[key];
          _svgTrimChildren(bucket, scene.bucketCursors[key] || 0);
        });
      }

      function _svgStripIds(node) {
        if (!node) return;
        if (node.removeAttribute) node.removeAttribute('id');
        var children = node.children || [];
        for (var i = 0; i < children.length; i++) _svgStripIds(children[i]);
      }

      function _svgParseMatrix(transformStr) {
        var identity = { a: 1, b: 0, c: 0, d: 1, e: 0, f: 0 };
        if (!transformStr) return identity;
        var match = /matrix\(([^)]+)\)/.exec(transformStr);
        if (!match) return identity;
        var nums = match[1]
          .trim()
          .split(/[ ,]+/)
          .map(function(value) { return parseFloat(value); })
          .filter(function(value) { return isFinite(value); });
        if (nums.length !== 6) return identity;
        return {
          a: nums[0],
          b: nums[1],
          c: nums[2],
          d: nums[3],
          e: nums[4],
          f: nums[5]
        };
      }

      function _svgApplyMatrixPoint(matrix, point) {
        if (!matrix || !point) return null;
        return {
          x: matrix.a * point.x + matrix.c * point.y + matrix.e,
          y: matrix.b * point.x + matrix.d * point.y + matrix.f
        };
      }

      function _loadText(url) {
        if (window.fetch) {
          return window.fetch(url, { cache: 'no-store' }).then(function(response) {
            if (!response.ok) throw new Error('HTTP ' + response.status);
            return response.text();
          });
        }
        return new Promise(function(resolve, reject) {
          var xhr = new XMLHttpRequest();
          xhr.open('GET', url, true);
          xhr.onreadystatechange = function() {
            if (xhr.readyState !== 4) return;
            if ((xhr.status >= 200 && xhr.status < 300) || xhr.status === 0) {
              resolve(xhr.responseText);
              return;
            }
            reject(new Error('HTTP ' + xhr.status));
          };
          xhr.onerror = function() { reject(new Error('Network error')); };
          xhr.send();
        });
      }

      function _geoAnchorPairTransform(assetAnchor, assetA, assetB, worldAnchor, worldA, worldB) {
        var state = _geoAnchorPairState(assetAnchor, assetA, assetB, worldAnchor, worldA, worldB, 1);
        return state ? _geoAnchorPairTransformFromState(state) : null;
      }

      function _geoAnchorPairState(assetAnchor, assetA, assetB, worldAnchor, worldA, worldB, scaleFactor) {
        if (!assetAnchor || !assetA || !assetB || !worldAnchor || !worldA || !worldB) return null;

        var assetDx = assetB.x - assetA.x;
        var assetDy = assetB.y - assetA.y;
        var worldDx = worldB.x - worldA.x;
        var worldDy = worldB.y - worldA.y;
        var assetLen = Math.sqrt(assetDx * assetDx + assetDy * assetDy) || 0;
        var worldLen = Math.sqrt(worldDx * worldDx + worldDy * worldDy) || 0;
        var scaleMul = scaleFactor == null ? 1 : scaleFactor;

        if (assetLen < 0.001 || worldLen < 0.001) {
          return {
            assetAnchor: assetAnchor,
            worldAnchor: worldAnchor,
            rotDeg: 0,
            rotRad: 0,
            scale: scaleMul
          };
        }

        var rotRad = Math.atan2(worldDy, worldDx) - Math.atan2(assetDy, assetDx);
        return {
          assetAnchor: assetAnchor,
          worldAnchor: worldAnchor,
          rotDeg: rotRad * 180 / Math.PI,
          rotRad: rotRad,
          scale: (worldLen / assetLen) * scaleMul
        };
      }

      function _geoAnchorPairTransformFromState(state) {
        if (!state || !state.assetAnchor || !state.worldAnchor) return null;
        return 'translate(' + _svgNum(state.worldAnchor.x) + ' ' + _svgNum(state.worldAnchor.y) + ') ' +
          'rotate(' + _svgNum(state.rotDeg || 0) + ') ' +
          'scale(' + _svgNum(state.scale == null ? 1 : state.scale) + ') ' +
          'translate(' + _svgNum(-state.assetAnchor.x) + ' ' + _svgNum(-state.assetAnchor.y) + ')';
      }

      function _geoAnchorPairMapPoint(state, point) {
        if (!state || !point || !state.assetAnchor || !state.worldAnchor) return null;
        var dx = point.x - state.assetAnchor.x;
        var dy = point.y - state.assetAnchor.y;
        var cos = Math.cos(state.rotRad || 0);
        var sin = Math.sin(state.rotRad || 0);
        var scale = state.scale == null ? 1 : state.scale;
        return {
          x: state.worldAnchor.x + ((dx * cos) - (dy * sin)) * scale,
          y: state.worldAnchor.y + ((dx * sin) + (dy * cos)) * scale
        };
      }

      function _placeGeoSvgAssetPart(scene, layerName, bucketName, templateKey, templateNode, transform, opacity) {
        if (!scene || !templateNode || !transform) return null;
        var wrapper = _useGeoSvgElement(scene, 'g', layerName, bucketName);
        if (wrapper._flAssetTemplateKey !== templateKey) {
          while (wrapper.firstChild) wrapper.removeChild(wrapper.firstChild);
          wrapper.appendChild(templateNode.cloneNode(true));
          wrapper._flAssetTemplateKey = templateKey;
        }
        _svgSet(wrapper, 'pointer-events', 'none');
        _svgSet(wrapper, 'transform', transform);
        _svgSet(wrapper, 'opacity', opacity == null ? null : opacity);
        return wrapper;
      }

      function _drawGeometrySvg(svg) {
        var d = $scope.data;
        var W = svg._logW || svg.clientWidth || 1;
        var H = svg._logH || svg.clientHeight || 1;
        if (!W || !H) {
          _geomView.info = null;
          return;
        }

        var scene = _ensureGeoSvgScene(svg);
        var uid = scene.uid;
        var gradIdx = 0;
        var currentLayer = 'hardware';
        var currentBucket = 'main';
        _beginGeoSvgFrame(scene);

        function setLayer(layerName, bucketName) {
          currentLayer = layerName;
          scene.currentLayer = layerName;
          setBucket(bucketName || 'main');
        }
        function setBucket(bucketName) {
          currentBucket = bucketName || 'main';
          scene.currentBucket = currentBucket;
        }
        function gradId(prefix) {
          gradIdx += 1;
          return uid + '-' + prefix + '-' + gradIdx;
        }
        function addLinearGradient(id, x1, y1, x2, y2, stops) {
          var gradient = _useGeoSvgDef(scene, 'linearGradient');
          _svgSetMany(gradient, {
            id: id,
            gradientUnits: 'userSpaceOnUse',
            x1: _svgNum(x1),
            y1: _svgNum(y1),
            x2: _svgNum(x2),
            y2: _svgNum(y2)
          });
          _svgSetGradientStops(gradient, stops);
        }
        function addRadialGradient(id, cx, cy, r, stops, fx, fy) {
          var gradient = _useGeoSvgDef(scene, 'radialGradient');
          _svgSetMany(gradient, {
            id: id,
            gradientUnits: 'userSpaceOnUse',
            cx: _svgNum(cx),
            cy: _svgNum(cy),
            r: _svgNum(r),
            fx: fx != null ? _svgNum(fx) : null,
            fy: fy != null ? _svgNum(fy) : null
          });
          _svgSetGradientStops(gradient, stops);
        }
        function linePx(a, b, col, lw, dash, cap, extra) {
          if (!a || !b) return;
          var line = _useGeoSvgElement(scene, 'line', currentLayer, currentBucket);
          var isGridLine = currentLayer === 'grid';
          var x1 = a.x;
          var y1 = a.y;
          var x2 = b.x;
          var y2 = b.y;
          if (isGridLine) {
            x1 = Math.round(x1) + 0.5;
            y1 = Math.round(y1) + 0.5;
            x2 = Math.round(x2) + 0.5;
            y2 = Math.round(y2) + 0.5;
          }
          _svgSetMany(line, {
            x1: _svgNum(x1),
            y1: _svgNum(y1),
            x2: _svgNum(x2),
            y2: _svgNum(y2),
            stroke: col,
            'stroke-width': _svgNum(lw || 1),
            fill: 'none',
            'stroke-dasharray': dash ? dash.join(' ') : null,
            'stroke-linecap': cap || null,
            'vector-effect': 'non-scaling-stroke',
            'shape-rendering': isGridLine ? 'crispEdges' : null
          });
          _svgApplyExtra(line, extra);
        }
        function circlePx(p, r, fill, stroke, lw, extra) {
          if (!p) return;
          var circle = _useGeoSvgElement(scene, 'circle', currentLayer, currentBucket);
          _svgSetMany(circle, {
            cx: _svgNum(p.x),
            cy: _svgNum(p.y),
            r: _svgNum(r),
            fill: fill || 'none',
            stroke: stroke || null,
            'stroke-width': stroke ? _svgNum(lw || 1) : null,
            'vector-effect': stroke ? 'non-scaling-stroke' : null
          });
          _svgApplyExtra(circle, extra);
        }
        function rectPx(x, y, w, h, rx, fill, stroke, lw, extra) {
          var rect = _useGeoSvgElement(scene, 'rect', currentLayer, currentBucket);
          _svgSetMany(rect, {
            x: _svgNum(x),
            y: _svgNum(y),
            width: _svgNum(w),
            height: _svgNum(h),
            rx: rx ? _svgNum(rx) : null,
            ry: rx ? _svgNum(rx) : null,
            fill: fill || 'none',
            stroke: stroke || null,
            'stroke-width': stroke ? _svgNum(lw || 1) : null,
            'vector-effect': stroke ? 'non-scaling-stroke' : null
          });
          _svgApplyExtra(rect, extra);
        }
        function polyFill(points, fill, stroke, lw, extra) {
          if (!points || points.length < 3) return;
          var polygon = _useGeoSvgElement(scene, 'polygon', currentLayer, currentBucket);
          _svgSetMany(polygon, {
            points: points.map(function(p) { return _svgNum(p.x) + ',' + _svgNum(p.y); }).join(' '),
            fill: fill || 'none',
            stroke: stroke || null,
            'stroke-width': stroke ? _svgNum(lw || 1) : null,
            'vector-effect': stroke ? 'non-scaling-stroke' : null
          });
          _svgApplyExtra(polygon, extra);
        }
        function textPx(x, y, text, fill, fontSize, weight, anchor, extra) {
          var textEl = _useGeoSvgElement(scene, 'text', currentLayer, currentBucket);
          _svgSetMany(textEl, {
            x: _svgNum(x),
            y: _svgNum(y),
            fill: fill || 'rgba(240,242,248,0.92)',
            'font-family': 'Segoe UI, sans-serif',
            'font-size': _svgNum(fontSize || 8.5),
            'font-weight': weight || null,
            'text-anchor': anchor || null,
            'text-rendering': 'geometricPrecision'
          });
          _svgApplyExtra(textEl, extra);
          textEl.textContent = text;
        }
        function imagePx(href, x, y, w, h, extra) {
          if (!href || !isFinite(w) || !isFinite(h) || w <= 0 || h <= 0) return;
          var imageEl = _useGeoSvgElement(scene, 'image', currentLayer, currentBucket);
          _svgSetMany(imageEl, {
            href: href,
            'xlink:href': href,
            x: _svgNum(x),
            y: _svgNum(y),
            width: _svgNum(w),
            height: _svgNum(h),
            preserveAspectRatio: 'none'
          });
          _svgApplyExtra(imageEl, extra);
        }
        function usePx(href, x, y, w, h, extra) {
          if (!href || !isFinite(w) || !isFinite(h) || w <= 0 || h <= 0) return;
          var useEl = _useGeoSvgElement(scene, 'use', currentLayer, currentBucket);
          _svgSetMany(useEl, {
            href: href,
            'xlink:href': href,
            x: _svgNum(x),
            y: _svgNum(y),
            width: _svgNum(w),
            height: _svgNum(h),
            preserveAspectRatio: 'none'
          });
          _svgApplyExtra(useEl, extra);
        }
        function clippedAssetPartPx(assetHref, assetW, assetH, partRect, transform, opacity, extra) {
          if (!assetHref || !partRect || !isFinite(assetW) || !isFinite(assetH) || assetW <= 0 || assetH <= 0) return;
          var clipId = gradId('asset-clip');
          var clipPath = _useGeoSvgDef(scene, 'clipPath');
          _svgSetMany(clipPath, {
            id: clipId,
            clipPathUnits: 'userSpaceOnUse'
          });
          var clipRect = _svgEnsureIndexedChild(clipPath, 0, 'rect');
          _svgSetMany(clipRect, {
            x: _svgNum(partRect.x),
            y: _svgNum(partRect.y),
            width: _svgNum(partRect.width),
            height: _svgNum(partRect.height),
            transform: transform || null
          });
          _svgTrimChildren(clipPath, 1);

          var imageEl = _useGeoSvgElement(scene, 'image', currentLayer, currentBucket);
          _svgSetMany(imageEl, {
            href: assetHref,
            'xlink:href': assetHref,
            x: 0,
            y: 0,
            width: _svgNum(assetW),
            height: _svgNum(assetH),
            preserveAspectRatio: 'none',
            transform: transform || null,
            'clip-path': 'url(#' + clipId + ')'
          });
          if (opacity != null) _svgSet(imageEl, 'opacity', opacity);
          _svgApplyExtra(imageEl, extra);
        }
        function tagPx(px, py, text, col, dx, dy) {
          if (!text) return;
          var x = px + (dx || 0);
          var y = py + (dy || 0);
          var padX = 5;
          var boxH = 14;
          var fontSize = 8;
          var boxW = _svgTextWidth(text, fontSize, padX);
          rectPx(
            x,
            y - boxH + 2,
            boxW,
            boxH,
            4,
            _cssVar('--cad-label-bg', 'rgba(18,22,28,0.82)'),
            _cssVar('--cad-label-stroke', 'rgba(255,255,255,0.08)'),
            1
          );
          textPx(x + padX, y - 3, text, col || _cssVar('--cad-label', 'rgba(232,238,245,0.58)'), fontSize, 400, 'start');
        }
        function segInfo(a, b) {
          var dx = b.x - a.x;
          var dy = b.y - a.y;
          var len = Math.sqrt(dx * dx + dy * dy) || 1;
          return {
            len: len,
            ux: dx / len,
            uy: dy / len,
            nx: -dy / len,
            ny: dx / len
          };
        }
        function offsetPx(p, vx, vy, dist) {
          return { x: p.x + vx * dist, y: p.y + vy * dist };
        }
        function drawCadJoint(p, r, accent, ghost) {
          var shell = ghost
            ? _cssVar('--cad-dim-joint', 'rgba(214,222,232,0.14)')
            : _cssVar('--cad-joint-shell', '#D6DEE8');
          var ring = ghost
            ? 'rgba(255,255,255,0.08)'
            : _cssVar('--cad-joint-ring', 'rgba(255,255,255,0.16)');
          var bore = ghost
            ? 'rgba(20,24,30,0.48)'
            : _cssVar('--cad-joint-bore', '#1C2128');
          circlePx(p, r + (ghost ? 1.5 : 2.5), ghost ? 'rgba(0,0,0,0.12)' : 'rgba(0,0,0,0.22)');
          circlePx(p, r, shell, ring, 1);
          circlePx(p, Math.max(1.4, r * 0.48), bore);
          if (!ghost && accent) circlePx(p, Math.max(1.0, r * 0.16), accent);
        }
        function drawCadLinkPx(a, b, opts) {
          if (!a || !b) return;
          opts = opts || {};
          var seg = segInfo(a, b);
          if (seg.len < 8) return;

          var ghost = !!opts.ghost;
          var jointR = opts.jointR || (ghost ? 3.0 : 4.2);
          var bodyW = opts.bodyW || (ghost ? 3.5 : 6.4);
          var bodyInset = Math.max(jointR * 1.15, bodyW * 1.08);
          var bodyA = offsetPx(a, seg.ux, seg.uy, bodyInset);
          var bodyB = offsetPx(b, -seg.ux, -seg.uy, bodyInset);
          var guideA = offsetPx(a, -seg.ux, -seg.uy, 12);
          var guideB = offsetPx(b, seg.ux, seg.uy, 12);

          linePx(
            guideA,
            guideB,
            ghost ? 'rgba(255,255,255,0.06)' : _cssVar('--cad-centerline', 'rgba(155,164,177,0.34)'),
            ghost ? 0.8 : 1,
            [4, 7],
            'round'
          );

          if (ghost) {
            linePx(bodyA, bodyB, _cssVar('--cad-dim-link', 'rgba(184,192,204,0.16)'), bodyW, null, 'round');
            linePx(bodyA, bodyB, 'rgba(245,248,252,0.10)', bodyW * 0.34, null, 'round');
            drawCadJoint(a, jointR, null, true);
            drawCadJoint(b, jointR * 0.96, null, true);
            return;
          }

          var sleeveLen = bodyInset + 2;
          var sleeveA2 = offsetPx(bodyA, -seg.ux, -seg.uy, sleeveLen);
          var sleeveB2 = offsetPx(bodyB,  seg.ux,  seg.uy, sleeveLen);
          var linkGradId = gradId('cad-link');
          addLinearGradient(linkGradId, bodyA.x, bodyA.y, bodyB.x, bodyB.y, [
            ['0%', _cssVar('--cad-link-edge', '#68707C')],
            ['18%', _cssVar('--cad-link-core', '#A7B1BE')],
            ['50%', _cssVar('--cad-link-face', '#D8E0EA')],
            ['82%', _cssVar('--cad-link-core', '#A7B1BE')],
            ['100%', _cssVar('--cad-link-edge', '#68707C')]
          ]);

          linePx(bodyA, bodyB, 'rgba(0,0,0,0.34)', bodyW + 3.5, null, 'round', 'filter="url(#' + uid + '-link-shadow)"');
          linePx(bodyA, bodyB, 'url(#' + linkGradId + ')', bodyW, null, 'round');
          linePx(bodyA, bodyB, 'rgba(255,255,255,0.16)', bodyW * 0.44, null, 'round');
          linePx(bodyA, bodyB, 'rgba(58,64,74,0.26)', bodyW * 0.18, null, 'round');
          linePx(bodyA, sleeveA2, 'rgba(236,240,246,0.70)', bodyW * 1.02, null, 'round');
          linePx(bodyB, sleeveB2, 'rgba(236,240,246,0.70)', bodyW * 1.02, null, 'round');
          linePx(
            offsetPx(bodyA, seg.nx, seg.ny, -bodyW * 0.16),
            offsetPx(bodyB, seg.nx, seg.ny, -bodyW * 0.16),
            'rgba(255,255,255,0.38)',
            Math.max(1.0, bodyW * 0.10),
            null,
            'round'
          );
          linePx(
            offsetPx(bodyA, seg.nx, seg.ny, bodyW * 0.17),
            offsetPx(bodyB, seg.nx, seg.ny, bodyW * 0.17),
            'rgba(60,66,76,0.28)',
            Math.max(1.0, bodyW * 0.11),
            null,
            'round'
          );
          var capExt = bodyW * 0.50;
          var capStroke = Math.max(1.2, bodyW * 0.26);
          linePx(
            offsetPx(a, seg.nx, seg.ny, capExt),
            offsetPx(a, -seg.nx, -seg.ny, capExt),
            'rgba(228,234,242,0.40)',
            capStroke,
            null,
            'round'
          );
          linePx(
            offsetPx(b, seg.nx, seg.ny, capExt),
            offsetPx(b, -seg.nx, -seg.ny, capExt),
            'rgba(228,234,242,0.26)',
            capStroke,
            null,
            'round'
          );

          drawCadJoint(a, jointR, opts.accent, false);
          drawCadJoint(b, jointR * 0.96, opts.accent, false);

          if (opts.label) {
            var mid = { x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5 };
            tagPx(mid.x, mid.y, opts.label, _cssVar('--cad-label', 'rgba(232,238,245,0.58)'), 10, -8);
          }
        }
        function drawObjArmLinkPx(a, b, opts) {
          if (!a || !b) return;
          opts = opts || {};
          var seg = segInfo(a, b);
          if (seg.len < 8) return;
          var endOpacity = opts.endOpacity == null ? 1 : opts.endOpacity;
          var midImageOpacity = opts.midImageOpacity == null ? 1 : opts.midImageOpacity;
          var candyOpacity = opts.candyOpacity == null ? 0 : opts.candyOpacity;
          var edgeOpacity = opts.edgeOpacity == null ? 0 : opts.edgeOpacity;
          var lowerEdgeOpacity = opts.lowerEdgeOpacity == null ? edgeOpacity * 0.72 : opts.lowerEdgeOpacity;

          var guideA = offsetPx(a, -seg.ux, -seg.uy, 12);
          var guideB = offsetPx(b, seg.ux, seg.uy, 12);
          linePx(guideA, guideB, _cssVar('--cad-centerline', 'rgba(155,164,177,0.20)'), 1, [4, 7], 'round');

          var asset = _flObjArmAsset;
          var srcLeftHoleX = (asset.srcLeftHoleX != null ? asset.srcLeftHoleX : (asset.srcHoleOffset || 0));
          var srcRightHoleX = (asset.srcRightHoleX != null ? asset.srcRightHoleX : (asset.srcRightW - (asset.srcHoleOffset || 0)));
          var ecs = asset.endCapScale != null ? asset.endCapScale : 1.0;
          var heightScale = Math.max(4.4, asset.bodyOdIn * scale) / asset.srcHeight;
          var bodyPx = heightScale * asset.srcHeight;
          var imageH = (asset.srcTotalHeight || asset.srcHeight) * heightScale;
          var bodyCenterPx = (asset.srcBodyCenterY != null ? asset.srcBodyCenterY : ((asset.srcTotalHeight || asset.srcHeight) * 0.5)) * heightScale;
          var leftW = asset.srcLeftW * heightScale * ecs;
          var rightW = asset.srcRightW * heightScale * ecs;
          var leftHoleX = srcLeftHoleX * heightScale * ecs;
          var rightHoleX = srcRightHoleX * heightScale * ecs;
          var midW = seg.len + leftHoleX - leftW - rightHoleX;
          // If the arm is too short for the end caps, shrink heightScale so caps fit
          if (midW < 0) {
            var scaleFactor = seg.len / (leftW + rightHoleX - leftHoleX);
            heightScale *= scaleFactor;
            bodyPx   = heightScale * asset.srcHeight;
            imageH   = (asset.srcTotalHeight || asset.srcHeight) * heightScale;
            bodyCenterPx = (asset.srcBodyCenterY != null ? asset.srcBodyCenterY : ((asset.srcTotalHeight || asset.srcHeight) * 0.5)) * heightScale;
            leftW    = asset.srcLeftW * heightScale * ecs;
            rightW   = asset.srcRightW * heightScale * ecs;
            leftHoleX  = srcLeftHoleX * heightScale * ecs;
            rightHoleX = srcRightHoleX * heightScale * ecs;
            endCapH  = imageH * ecs;
            midW     = Math.max(0, seg.len + leftHoleX - leftW - rightHoleX);
          }
          var leftEdge = {
            x: a.x - seg.ux * leftHoleX,
            y: a.y - seg.uy * leftHoleX
          };
          var angleDeg = Math.atan2(seg.uy, seg.ux) * 180 / Math.PI;
          var transform = 'translate(' + _svgNum(leftEdge.x) + ' ' + _svgNum(leftEdge.y) + ') rotate(' + _svgNum(angleDeg) + ')';
          var topY = -bodyCenterPx;
          var endCapH = imageH * ecs;
          var endCapTopY = topY + (imageH - endCapH) * 0.5;
          var tubeInsetA = Math.max(0, leftW - leftHoleX);
          var tubeInsetB = Math.max(0, rightHoleX);
          var tubeA = offsetPx(a, seg.ux, seg.uy, tubeInsetA);
          var tubeB = offsetPx(b, -seg.ux, -seg.uy, tubeInsetB);
          var candyGradId = gradId('obj-arm-candy');
          addLinearGradient(candyGradId, leftW, topY, leftW, topY + bodyPx, [
            ['0%', '#2A050A'],
            ['15%', '#70111B'],
            ['48%', '#C9263E'],
            ['63%', '#F26A7F'],
            ['82%', '#8B1424'],
            ['100%', '#250408']
          ]);

          usePx(asset.leftHref, 0, endCapTopY, leftW, endCapH, { transform: transform, opacity: String(endOpacity) });
          usePx(asset.midHref, leftW, topY, midW, imageH, { transform: transform, opacity: String(midImageOpacity) });
          if ((asset.hasCandyOverlay !== false) && candyOpacity > 0.001) {
            rectPx(leftW, -bodyPx * 0.5, midW, bodyPx, bodyPx * 0.44, 'url(#' + candyGradId + ')', null, null, {
              transform: transform,
              opacity: String(candyOpacity)
            });
          }
          usePx(asset.rightHref, leftW + midW, endCapTopY, rightW, endCapH, { transform: transform, opacity: String(endOpacity) });

          var upperEdgeA = offsetPx(tubeA, seg.nx, seg.ny, -bodyPx * 0.27);
          var upperEdgeB = offsetPx(tubeB, seg.nx, seg.ny, -bodyPx * 0.27);
          var lowerEdgeA = offsetPx(tubeA, seg.nx, seg.ny, bodyPx * 0.27);
          var lowerEdgeB = offsetPx(tubeB, seg.nx, seg.ny, bodyPx * 0.27);
          var edgeW = Math.max(0.55, bodyPx * 0.032);
          if (asset.drawEdgeLines !== false && edgeOpacity > 0.001) {
            linePx(upperEdgeA, upperEdgeB, 'rgba(255,226,232,' + edgeOpacity + ')', edgeW, null, 'round');
            linePx(lowerEdgeA, lowerEdgeB, 'rgba(40,5,9,' + lowerEdgeOpacity + ')', edgeW, null, 'round');
          }

          // Make actual 3D bar length readable in the side view by driving
          // tube witness-band count from real length, not only projected span.
          var realLenIn = opts.realLenIn;
          if (realLenIn != null && isFinite(realLenIn) && seg.len > 24) {
            var fixedEndIn = (tubeInsetA + tubeInsetB) / Math.max(1e-9, scale);
            var adjustableIn = Math.max(0, realLenIn - fixedEndIn);
            var bandCount = Math.max(0, Math.min(8, Math.round(adjustableIn / 4.5)));
            var bandSpan = bodyPx * 0.72;
            var bandStroke = Math.max(0.85, bodyPx * 0.06);
            for (var bi = 0; bi < bandCount; bi++) {
              var bt = bandCount === 1 ? 0.5 : ((bi + 1) / (bandCount + 1));
              var bp = {
                x: tubeA.x + (tubeB.x - tubeA.x) * bt,
                y: tubeA.y + (tubeB.y - tubeA.y) * bt
              };
              linePx(
                offsetPx(bp, seg.nx, seg.ny, -bandSpan * 0.5),
                offsetPx(bp, seg.nx, seg.ny, bandSpan * 0.5),
                'rgba(245,247,250,0.18)',
                bandStroke,
                null,
                'round'
              );
              linePx(
                offsetPx(bp, seg.nx, seg.ny, -bandSpan * 0.36),
                offsetPx(bp, seg.nx, seg.ny, bandSpan * 0.36),
                'rgba(28,32,38,0.16)',
                Math.max(0.6, bandStroke * 0.42),
                null,
                'round'
              );
            }
          }

          if (opts.label) {
            var _lbl = opts.label;
            var _fs = 8;
            var _padX = 3;
            var _boxH = 13;
            var _boxW = _svgTextWidth(_lbl, _fs, _padX);
            var _offY = -bodyPx * 0.5 - _boxH - 3;
            rectPx(b.x - _boxW * 0.5, b.y + _offY, _boxW, _boxH, 3,
              _cssVar('--cad-label-bg', 'rgba(18,22,28,0.82)'),
              _cssVar('--cad-label-stroke', 'rgba(255,255,255,0.08)'), 1);
            textPx(b.x, b.y + _offY + _fs * 0.88, _lbl,
              _cssVar('--cad-label', 'rgba(232,238,245,0.58)'), _fs, 400, 'middle');
          }
        }
        function drawPlateHoleColumn(x, y1, y2, count, r) {
          if (!count || count < 1) return;
          var start = Math.min(y1, y2);
          var end = Math.max(y1, y2);
          for (var i = 0; i < count; i++) {
            var t = count === 1 ? 0.5 : i / (count - 1);
            circlePx(
              { x: x, y: start + (end - start) * t },
              r,
              _cssVar('--plate-hole', 'rgba(28,31,37,0.86)'),
              'rgba(255,255,255,0.08)',
              1
            );
          }
        }
        function drawChassisPlate(uc, lc, outerDir) {
          if (!uc || !lc) return null;
          outerDir = outerDir >= 0 ? 1 : -1;
          var topY = Math.min(uc.y, lc.y);
          var botY = Math.max(uc.y, lc.y);
          var span = Math.max(18, botY - topY);
          var baseX = outerDir > 0 ? Math.max(uc.x, lc.x) + 1 : Math.min(uc.x, lc.x) - 1;
          var depth = Math.max(16, Math.min(24, span * 0.34));
          var top = topY - span * 0.18;
          var bottom = botY + span * 0.18;
          var mid = (topY + botY) * 0.5;
          function px(offset) { return baseX + outerDir * offset; }

          var minX = Math.min(px(0), px(depth));
          var maxX = Math.max(px(0), px(depth));
          var plateGradId = gradId('chassis-plate');
          addLinearGradient(plateGradId, minX, top, maxX, bottom, [
            ['0%', _cssVar('--plate-edge', '#938B82')],
            ['45%', _cssVar('--plate-face', '#B1AAA1')],
            ['100%', '#C7C0B7']
          ]);

          polyFill([
            { x: px(depth), y: top },
            { x: px(6), y: top + 2 },
            { x: px(0), y: uc.y - 8 },
            { x: px(0), y: lc.y + 8 },
            { x: px(6), y: bottom - 2 },
            { x: px(depth), y: bottom }
          ], 'url(#' + plateGradId + ')', _cssVar('--plate-edge', '#938B82'), 1.0);

          linePx(
            { x: px(depth - 2), y: top + 4 },
            { x: px(7), y: top + 6 },
            _cssVar('--plate-highlight', 'rgba(255,255,255,0.22)'),
            1.1,
            null,
            'round'
          );

          drawPlateHoleColumn(px(depth * 0.52), uc.y - span * 0.12, lc.y + span * 0.12, 4, 2.4);
          circlePx({ x: px(1.5), y: uc.y }, 3.2, _cssVar('--plate-bolt', 'rgba(228,232,238,0.78)'), 'rgba(0,0,0,0.24)', 1);
          circlePx({ x: px(1.5), y: lc.y }, 3.2, _cssVar('--plate-bolt', 'rgba(228,232,238,0.78)'), 'rgba(0,0,0,0.24)', 1);

          return { innerX: px(0), outerX: px(depth), top: top, bottom: bottom, midY: mid, outerDir: outerDir };
        }
        function drawAxlePlate(ua, la, hole, outerDir) {
          if (!ua || !la) return null;
          outerDir = outerDir >= 0 ? 1 : -1;
          var topY = Math.min(ua.y, la.y);
          var botY = Math.max(ua.y, la.y);
          var span = Math.max(22, botY - topY);
          var baseX = outerDir > 0 ? Math.min(ua.x, la.x) - 3 : Math.max(ua.x, la.x) + 3;
          var depth = Math.max(24, Math.min(34, span * 0.62));
          var top = topY - span * 0.24;
          var bottom = botY + span * 0.24;
          var midY = (topY + botY) * 0.5;
          function px(offset) { return baseX + outerDir * offset; }

          var holePt = hole || { x: px(Math.max(12, Math.min(depth - 9, span * 0.30 + 6))), y: midY - span * 0.04 };
          var holeR = Math.max(7.5, Math.min(15, span * 0.22));
          var minHoleX = Math.min(px(10), px(depth - 8));
          var maxHoleX = Math.max(px(10), px(depth - 8));
          holePt = {
            x: Math.max(minHoleX, Math.min(maxHoleX, holePt.x)),
            y: Math.max(top + holeR + 4, Math.min(bottom - holeR - 4, holePt.y))
          };

          var minX = Math.min(px(0), px(depth));
          var maxX = Math.max(px(0), px(depth));
          var plateGradId = gradId('axle-plate');
          addLinearGradient(plateGradId, minX, top, maxX, bottom, [
            ['0%', '#C3BCB3'],
            ['42%', _cssVar('--plate-face', '#B1AAA1')],
            ['100%', _cssVar('--plate-edge', '#938B82')]
          ]);

          polyFill([
            { x: px(2), y: ua.y - 9 },
            { x: px(11), y: top + 2 },
            { x: px(depth), y: top + 8 },
            { x: px(depth), y: bottom - 8 },
            { x: px(12), y: bottom - 2 },
            { x: px(2), y: la.y + 12 },
            { x: px(0), y: midY + 4 }
          ], 'url(#' + plateGradId + ')', _cssVar('--plate-edge', '#938B82'), 1.0);

          circlePx(holePt, holeR + 2, 'rgba(255,255,255,0.05)');
          circlePx(holePt, holeR, _cssVar('--plate-hole', 'rgba(28,31,37,0.86)'), 'rgba(255,255,255,0.16)', 1.0);
          circlePx(holePt, holeR * 0.52, 'rgba(210,214,220,0.18)', 'rgba(255,255,255,0.12)', 0.8);

          drawPlateHoleColumn(px(11), ua.y - span * 0.08, la.y + span * 0.08, 4, 2.5);
          drawPlateHoleColumn(px(depth - 5), holePt.y - holeR * 0.56, holePt.y + holeR * 0.68, 4, 2.2);
          circlePx({ x: px(3), y: ua.y }, 3.2, _cssVar('--plate-bolt', 'rgba(228,232,238,0.78)'), 'rgba(0,0,0,0.24)', 1);
          circlePx({ x: px(3), y: la.y }, 3.2, _cssVar('--plate-bolt', 'rgba(228,232,238,0.78)'), 'rgba(0,0,0,0.24)', 1);

          return { innerX: px(0), outerX: px(depth), top: top, bottom: bottom, hole: holePt, holeR: holeR, outerDir: outerDir };
        }
        function drawCoiloverFromPlate(plate, ua, la) {
          if (!plate || !ua || !la) return;
          var dir = plate.outerDir >= 0 ? 1 : -1;
          var linkSpan = Math.max(1, Math.abs(la.y - ua.y));
          var shockHeight = Math.max(58, Math.min(92, linkSpan * 0.92));
          var springRad = Math.max(4.2, Math.min(5.6, linkSpan * 0.08));
          var shadowW = springRad * 1.25 + 1.4;
          var bodyW = Math.max(2.8, springRad * 0.48);
          var seatHalfW = springRad + 1.1;
          var mountR = Math.max(2.4, springRad * 0.42);
          var seatInset = Math.max(5, springRad * 1.1);
          var springLoops = 6;
          var lower = {
            x: plate.outerX + dir * 7,
            y: Math.max(la.y + 7, plate.hole.y + plate.holeR + 8)
          };
          var upper = {
            x: lower.x + dir * 5,
            y: lower.y - shockHeight
          };
          var dx = upper.x - lower.x;
          var dy = upper.y - lower.y;
          var len = Math.sqrt(dx * dx + dy * dy) || 1;
          var ux = dx / len;
          var uy = dy / len;
          var nx = -uy;
          var ny = ux;
          var topSeat = {
            x: upper.x - ux * seatInset,
            y: upper.y - uy * seatInset
          };
          var bottomSeat = {
            x: lower.x + ux * seatInset,
            y: lower.y + uy * seatInset
          };

          linePx(topSeat, bottomSeat, _cssVar('--coil-shadow', 'rgba(0,0,0,0.22)'), shadowW, null, 'round');
          linePx(topSeat, bottomSeat, _cssVar('--coil-body', 'rgba(82,88,96,0.92)'), bodyW, null, 'round');
          linePx(
            { x: topSeat.x + nx * 0.6, y: topSeat.y + ny * 0.6 },
            { x: bottomSeat.x + nx * 0.6, y: bottomSeat.y + ny * 0.6 },
            'rgba(255,255,255,0.14)',
            Math.max(1.0, bodyW * 0.28),
            null,
            'round'
          );

          for (var i = 0; i < springLoops; i++) {
            var t = i / (springLoops - 1);
            var cx = topSeat.x + dx * (0.08 + t * 0.84);
            var cy = topSeat.y + dy * (0.08 + t * 0.84);
            linePx(
              { x: cx - nx * springRad, y: cy - ny * springRad },
              { x: cx + nx * springRad, y: cy + ny * springRad },
              _cssVar('--coil-spring', 'rgba(226,230,236,0.78)'),
              Math.max(1.4, springRad * 0.28),
              null,
              'round'
            );
          }

          linePx(offsetPx(upper, nx, ny, seatHalfW), offsetPx(upper, -nx, -ny, seatHalfW), _cssVar('--coil-endcap', 'rgba(198,204,214,0.72)'), Math.max(2.8, bodyW * 0.86), null, 'round');
          linePx(offsetPx(lower, nx, ny, seatHalfW + 0.8), offsetPx(lower, -nx, -ny, seatHalfW + 0.8), _cssVar('--coil-endcap', 'rgba(198,204,214,0.72)'), Math.max(3.0, bodyW * 0.96), null, 'round');
          circlePx(upper, mountR, _cssVar('--plate-bolt', 'rgba(228,232,238,0.78)'), 'rgba(0,0,0,0.20)', 1);
          circlePx(lower, mountR, _cssVar('--plate-bolt', 'rgba(228,232,238,0.78)'), 'rgba(0,0,0,0.20)', 1);
        }
        setLayer('grid', 'major');
        var gridCol = _cssVar('--canvas-grid', 'rgba(255,255,255,0.04)');
        for (var gx = 0; gx < W; gx += 32) linePx({ x: gx, y: 0 }, { x: gx, y: H }, gridCol, 0.5);
        for (var gy = 0; gy < H; gy += 32) linePx({ x: 0, y: gy }, { x: W, y: gy }, gridCol, 0.5);

        setLayer('overlay', 'badge');
        rectPx(14, 14, 168, 34, 6, 'rgba(18,22,28,0.86)', 'rgba(255,255,255,0.08)', 1);
        textPx(24, 28, 'CAD RIGHT-SIDE VIEW', 'rgba(232,238,245,0.82)', 8, 600, 'start');
        textPx(24, 40, 'CHASSIS / LINKS / AXLE', 'rgba(180,186,200,0.48)', 7, 400, 'start');

        if (!d || !d.hasData) {
          _geomView.info = null;
          textPx(W / 2, H / 2, '- waiting for vehicle data -', 'rgba(200,200,200,0.30)', 11, 400, 'middle');
          _endGeoSvgFrame(scene);
          return;
        }

        var gPrimary = (d.side === 'R' ? d.sideGeomR : d.sideGeomL) || d.sideGeomL || d.sideGeomR || d;
        var gSecondary = null;
        if (d.sideGeomL && d.sideGeomR) gSecondary = (gPrimary === d.sideGeomL) ? d.sideGeomR : d.sideGeomL;
        var wb = d.wheelbaseIn || 100;
        var rr = d.rearRadiusIn || 14;
        var fr = d.frontRadiusIn || 12;

        var pts = [];
        function addP(p) { if (p && p.y != null && p.z != null) pts.push({ y: p.y, z: p.z }); }
        addP(gPrimary.Uc); addP(gPrimary.Ua); addP(gPrimary.Lc); addP(gPrimary.La);
        if (gSecondary) { addP(gSecondary.Uc); addP(gSecondary.Ua); addP(gSecondary.Lc); addP(gSecondary.La); }
        addP(d.cg0);
        addP(d.dsFrom);
        addP(d.dsTo);
        // Keep auto-fit stable: IC can move far away or jump abruptly, so render it as an overlay only.
        if (gPrimary && gPrimary.Uc && gPrimary.Lc && gPrimary.Ua && gPrimary.La) {
          var mountSpan = Math.max(4, Math.abs(gPrimary.La.z - gPrimary.Ua.z));
          var chassisReach = Math.max(2.5, mountSpan * 0.35);
          var axleReach = Math.max(3.0, mountSpan * 0.46);
          var coilRise = Math.max(10, mountSpan * 1.35);
          addP({ y: Math.max(gPrimary.Uc.y, gPrimary.Lc.y) + chassisReach, z: Math.max(gPrimary.Uc.z, gPrimary.Lc.z) + mountSpan * 0.18 });
          addP({ y: Math.min(gPrimary.Ua.y, gPrimary.La.y) - axleReach, z: Math.max(gPrimary.Ua.z, gPrimary.La.z) + mountSpan * 0.28 });
          addP({ y: Math.min(gPrimary.Ua.y, gPrimary.La.y) - axleReach, z: Math.max(gPrimary.Ua.z, gPrimary.La.z) + coilRise });
        }
        pts.push({ y: -rr * 0.6, z: 0 });
        pts.push({ y: 0, z: rr * 2.1 });
        pts.push({ y: wb, z: 0 });
        pts.push({ y: wb, z: fr * 2.1 });
        if (!pts.length) {
          _geomView.info = null;
          _endGeoSvgFrame(scene);
          return;
        }

        var minY = pts[0].y, maxY = pts[0].y;
        var minZ = pts[0].z, maxZ = pts[0].z;
        for (var pi = 1; pi < pts.length; pi++) {
          if (pts[pi].y < minY) minY = pts[pi].y;
          if (pts[pi].y > maxY) maxY = pts[pi].y;
          if (pts[pi].z < minZ) minZ = pts[pi].z;
          if (pts[pi].z > maxZ) maxZ = pts[pi].z;
        }
        var padY = (maxY - minY) * 0.10 + rr * 0.4;
        var padZ = (maxZ - minZ) * 0.12 + rr * 0.3;
        minY -= padY; maxY += padY;
        minZ -= padZ; maxZ += padZ + rr * 0.7;

        // Symmetrize Y around the wheelbase midpoint so the ground plane
        // extends equally behind the rear axle and beyond the front axle.
        var wbMid   = wb / 2;
        var reach   = Math.max(maxY - wbMid, wbMid - minY);
        minY = wbMid - reach;
        maxY = wbMid + reach;

        var spanY = maxY - minY || 1;
        var spanZ = maxZ - minZ || 1;
        var baseScale = Math.min(W * 0.90 / spanY, H * 0.80 / spanZ);
        var baseCy = (minY + maxY) / 2;
        var baseCz = (minZ + maxZ) / 2;
        var geoZoom = _clamp(_geomView.zoom || 1, 1, 40);
        var scale = Math.max(1e-9, baseScale * geoZoom);
        var cy = baseCy + (_geomView.panY || 0);
        var cz = baseCz + (_geomView.panZ || 0);

        _geomView.info = {
          width: W,
          height: H,
          baseScale: baseScale,
          scale: scale,
          baseCenterY: baseCy,
          baseCenterZ: baseCz,
          centerY: cy,
          centerZ: cz,
          minY: minY,
          maxY: maxY,
          minZ: minZ,
          maxZ: maxZ
        };

        function sc(wy, wz) {
          return { x: W / 2 + (wy - cy) * scale, y: H / 2 - (wz - cz) * scale };
        }
        function line(y1, z1, y2, z2, col, lw, dash) {
          linePx(sc(y1, z1), sc(y2, z2), col, lw || 1, dash);
        }
        function dot(wy, wz, r, fill, strokeCol, lw, extra) {
          circlePx(sc(wy, wz), r, fill, strokeCol, lw, extra);
        }
        function lbl(wy, wz, text, col, dx, dy) {
          var p = sc(wy, wz);
          textPx(p.x + (dx || 0), p.y + (dy || 0), text, col || 'rgba(180,186,200,0.35)', 8.5, 400, 'start');
        }
        function tag(wy, wz, text, col, dx, dy) {
          var p = sc(wy, wz);
          tagPx(p.x, p.y, text, col, dx, dy);
        }
        function drawGhostWheel(wy, radiusIn, rimDiaIn, opts) {
          if (!radiusIn || radiusIn <= 0) return;
          opts = opts || {};

          var center = sc(wy, radiusIn);
          var outerR = Math.max(10, radiusIn * scale);
          var rimRadiusIn = Math.max(5, (rimDiaIn || 15) * 0.5);
          var rimR = Math.max(outerR * 0.42, Math.min(outerR * 0.76, rimRadiusIn * scale));
          var sidewallR = Math.max(rimR + outerR * 0.10, outerR * 0.79);
          var shoulderR = outerR * 0.94;
          var cavityR = Math.max(rimR + outerR * 0.06, outerR * 0.72);
          var hubR = Math.max(outerR * 0.11, rimR * 0.17);
          var boreR = Math.max(outerR * 0.045, rimR * 0.08);
          var boltCircleR = Math.max(hubR * 1.55, rimR * 0.26);
          var beadlockRingR = rimR * 0.965;
          var beadR = rimR * 0.94;
          var bowlR = rimR * 0.84;
          var spokeInnerR = hubR * 1.30;
          var spokeOuterR = rimR * 0.70;
          var opacity = opts.opacity == null ? 1 : Math.max(0, Math.min(1, opts.opacity));
          var slotCount = opts.slotCount || 5;
          var boltCount = opts.boltCount || 12;


          function a(value) {
            return Math.max(0, Math.min(1, value * opacity));
          }
          function polar(r, deg) {
            var rad = deg * Math.PI / 180;
            return {
              x: center.x + Math.cos(rad) * r,
              y: center.y + Math.sin(rad) * r
            };
          }

          var tireGradId = gradId('ghost-wheel-tire');
          addRadialGradient(
            tireGradId,
            center.x,
            center.y,
            outerR,
            [
              ['0%',   'rgba(248,250,254,' + a(0.010) + ')'],
              ['46%',  'rgba(206,214,224,' + a(0.016) + ')'],
              ['72%',  'rgba(146,156,170,' + a(0.038) + ')'],
              ['87%',  'rgba(228,234,242,' + a(0.082) + ')'],
              ['96%',  'rgba(34,38,46,' + a(0.045) + ')'],
              ['100%', 'rgba(255,255,255,' + a(0.010) + ')']
            ],
            center.x - outerR * 0.22,
            center.y - outerR * 0.26
          );

          var sidewallGradId = gradId('ghost-wheel-sidewall');
          addRadialGradient(
            sidewallGradId,
            center.x,
            center.y,
            shoulderR,
            [
              ['0%',   'rgba(255,255,255,' + a(0.003) + ')'],
              ['58%',  'rgba(164,174,188,' + a(0.010) + ')'],
              ['82%',  'rgba(230,236,244,' + a(0.060) + ')'],
              ['100%', 'rgba(18,22,28,' + a(0.000) + ')']
            ],
            center.x - shoulderR * 0.20,
            center.y - shoulderR * 0.24
          );

          var cavityGradId = gradId('ghost-wheel-cavity');
          addRadialGradient(
            cavityGradId,
            center.x,
            center.y,
            cavityR,
            [
              ['0%',   'rgba(232,238,246,' + a(0.016) + ')'],
              ['54%',  'rgba(120,130,144,' + a(0.030) + ')'],
              ['82%',  'rgba(28,32,38,' + a(0.072) + ')'],
              ['100%', 'rgba(255,255,255,' + a(0.006) + ')']
            ],
            center.x - cavityR * 0.26,
            center.y - cavityR * 0.32
          );

          var lipGradId = gradId('ghost-wheel-lip');
          addRadialGradient(
            lipGradId,
            center.x,
            center.y,
            rimR + 2,
            [
              ['0%',   'rgba(248,250,254,' + a(0.010) + ')'],
              ['62%',  'rgba(168,178,192,' + a(0.022) + ')'],
              ['86%',  'rgba(238,242,248,' + a(0.125) + ')'],
              ['100%', 'rgba(34,38,46,' + a(0.055) + ')']
            ],
            center.x - rimR * 0.20,
            center.y - rimR * 0.26
          );

          var bowlGradId = gradId('ghost-wheel-bowl');
          addRadialGradient(
            bowlGradId,
            center.x,
            center.y,
            bowlR,
            [
              ['0%',   'rgba(246,248,252,' + a(0.022) + ')'],
              ['34%',  'rgba(210,218,228,' + a(0.042) + ')'],
              ['66%',  'rgba(132,144,158,' + a(0.034) + ')'],
              ['100%', 'rgba(18,22,28,' + a(0.160) + ')']
            ],
            center.x - bowlR * 0.24,
            center.y - bowlR * 0.30
          );

          var hubGradId = gradId('ghost-wheel-hub');
          addRadialGradient(
            hubGradId,
            center.x,
            center.y,
            hubR * 1.22,
            [
              ['0%',   'rgba(240,244,248,' + a(0.12) + ')'],
              ['55%',  'rgba(178,188,200,' + a(0.08) + ')'],
              ['100%', 'rgba(24,28,34,' + a(0.16) + ')']
            ],
            center.x - hubR * 0.26,
            center.y - hubR * 0.30
          );

          circlePx(center, outerR + 6.0, 'rgba(235,240,247,' + a(0.014) + ')', null, null, 'filter="url(#' + uid + '-wheel-glow)"');
          circlePx(center, outerR + 2.2, 'rgba(244,248,252,' + a(0.008) + ')', null, null, 'filter="url(#' + uid + '-wheel-glow)"');
          circlePx(center, outerR, 'url(#' + tireGradId + ')', 'rgba(226,232,240,' + a(0.080) + ')', 0.7);
          circlePx(center, shoulderR, 'url(#' + sidewallGradId + ')', null);
          circlePx(center, sidewallR, 'transparent', 'rgba(190,198,210,' + a(0.028) + ')', 0.6);
          circlePx(center, cavityR, 'url(#' + cavityGradId + ')', 'rgba(230,236,244,' + a(0.024) + ')', 0.6);

          circlePx(center, rimR + 1.6, 'url(#' + lipGradId + ')', 'rgba(236,240,246,' + a(0.12) + ')', 0.8);
          circlePx(center, beadlockRingR + 0.8, 'none', 'rgba(248,250,254,' + a(0.060) + ')', 0.7);
          circlePx(center, beadlockRingR - 0.9, 'none', 'rgba(16,20,26,' + a(0.085) + ')', 0.7);
          circlePx(center, bowlR, 'url(#' + bowlGradId + ')', 'rgba(236,240,246,' + a(0.08) + ')', 0.7);
          circlePx(center, rimR * 0.60, 'none', 'rgba(250,252,255,' + a(0.06) + ')', 0.7);

          for (var bi = 0; bi < boltCount; bi++) {
            var beadPt = polar(beadR, -90 + (360 / boltCount) * bi);
            circlePx(
              beadPt,
              Math.max(0.8, outerR * 0.014),
              'rgba(236,240,246,' + a(0.16) + ')',
              'rgba(0,0,0,' + a(0.10) + ')',
              0.6
            );
          }

          for (var si = 0; si < slotCount; si++) {
            var baseDeg = -90 + (360 / slotCount) * si;
            var halfDeg = 10;
            var spokePts = [
              polar(spokeInnerR, baseDeg - halfDeg * 0.42),
              polar(spokeOuterR, baseDeg - halfDeg),
              polar(spokeOuterR, baseDeg + halfDeg),
              polar(spokeInnerR, baseDeg + halfDeg * 0.42)
            ];
            polyFill(
              spokePts,
              'rgba(234,238,244,' + a(0.060) + ')',
              'rgba(246,248,252,' + a(0.035) + ')',
              0.7
            );
            linePx(
              polar(spokeInnerR, baseDeg),
              polar(spokeOuterR * 0.98, baseDeg),
              'rgba(255,255,255,' + a(0.050) + ')',
              Math.max(1.0, rimR * 0.022),
              null,
              'round'
            );
          }

          circlePx(center, hubR, 'url(#' + hubGradId + ')', 'rgba(236,240,246,' + a(0.14) + ')', 0.8);
          circlePx(center, hubR * 0.62, 'none', 'rgba(248,250,254,' + a(0.06) + ')', 0.6);
          circlePx(center, boreR, 'rgba(20,24,30,' + a(0.52) + ')', 'rgba(255,255,255,' + a(0.08) + ')', 0.7);

          for (var li = 0; li < 5; li++) {
            var lugPt = polar(boltCircleR, -90 + li * 72);
            circlePx(
              lugPt,
              Math.max(0.9, hubR * 0.16),
              'rgba(238,242,248,' + a(0.22) + ')',
              'rgba(0,0,0,' + a(0.10) + ')',
              0.6
            );
          }
        }
        setLayer('labels', 'orientation');
        var rearPx = sc(0, 0);
        var frontPx = sc(wb, 0);
        textPx(frontPx.x, frontPx.y - 14, 'FRONT', 'rgba(180,186,200,0.22)', 8, 400, 'middle', 'letter-spacing="0.08em"');
        textPx(rearPx.x, rearPx.y - 14, 'REAR', 'rgba(180,186,200,0.22)', 8, 400, 'middle', 'letter-spacing="0.08em"');

        setLayer('ground', 'baseline');
        line(minY, 0, maxY, 0, 'rgba(180,186,200,0.18)', 1);
        // Ground fill — fades downward to give a sense of solid ground
        var _gfDepth = Math.max(28, H * 0.10);
        var _gfL = sc(minY, 0);
        var _gfR = sc(maxY, 0);
        var _gfLeft = Math.min(_gfL.x, _gfR.x);
        var _gfTop = _gfL.y;
        var _gfW = Math.abs(_gfR.x - _gfL.x);
        var _gfId = uid + '-gf';
        addLinearGradient(_gfId, _gfLeft, _gfTop, _gfLeft, _gfTop + _gfDepth, [
          [0,    'rgba(90,80,62,0.22)'],
          [0.55, 'rgba(70,62,47,0.08)'],
          [1,    'rgba(55,48,36,0)']
        ]);
        rectPx(_gfLeft, _gfTop, _gfW, _gfDepth, 0, 'url(#' + _gfId + ')');
        // Soft horizontal edge fades — overlay background colour on left/right ~18%
        var _gfFadeW = _gfW * 0.18;
        var _gfBg = 'rgba(20,18,16,0.97)';
        var _gfFlId = uid + '-gffl';
        var _gfFrId = uid + '-gffr';
        addLinearGradient(_gfFlId, _gfLeft, _gfTop, _gfLeft + _gfFadeW, _gfTop, [
          [0, _gfBg],
          [1, 'rgba(20,18,16,0)']
        ]);
        addLinearGradient(_gfFrId, _gfLeft + _gfW - _gfFadeW, _gfTop, _gfLeft + _gfW, _gfTop, [
          [0, 'rgba(20,18,16,0)'],
          [1, _gfBg]
        ]);
        rectPx(_gfLeft, _gfTop, _gfFadeW, _gfDepth, 0, 'url(#' + _gfFlId + ')');
        rectPx(_gfLeft + _gfW - _gfFadeW, _gfTop, _gfFadeW, _gfDepth, 0, 'url(#' + _gfFrId + ')');
        var hatchLeft = Math.min(frontPx.x, rearPx.x);
        var hatchRight = Math.max(frontPx.x, rearPx.x);
        var hStep = Math.max(14, (hatchRight - hatchLeft + 60) / 14);
        for (var hx = hatchLeft - hStep * 3; hx <= hatchRight + hStep * 3; hx += hStep) {
          linePx({ x: hx + 2, y: rearPx.y + 2 }, { x: hx - 7, y: rearPx.y + 11 }, 'rgba(180,186,200,0.06)', 0.8);
        }

        setLayer('construction', 'guides');
        if (d.cg0 && d.cg0.y && Math.abs(d.cg0.y) > 1e-6) {
          var neutralSlope = d.cg0.z / d.cg0.y;
          var neutralEndY = Math.max(maxY, d.cg0.y);
          line(0, 0, neutralEndY, neutralSlope * neutralEndY, 'rgba(255,214,167,0.10)', 1, [6, 8]);
          setLayer('labels', 'guides');
          lbl(d.cg0.y * 0.72, d.cg0.z * 0.72, '100%', 'rgba(255,214,167,0.35)', 3, -8);
          setLayer('construction', 'guides');
        }
        if (d.ic && Math.abs(d.ic.y) > 0.5) {
          var asSlope = d.ic.z / d.ic.y;
          line(0, 0, maxY, asSlope * maxY, 'rgba(255,152,67,0.18)', 1.2, [9, 7]);
        }

        setLayer('ground', 'wheels');
        if (rr > 0) {
          drawGhostWheel(0, rr, 15, { opacity: 0.95, slotCount: 5, boltCount: 14 });
        }
        if (fr > 0) {
          drawGhostWheel(wb, fr, 15, { opacity: 0.48, slotCount: 5, boltCount: 10 });
        }

        setLayer('hardware', 'plates');
        var primaryUcPx = gPrimary.Uc ? sc(gPrimary.Uc.y, gPrimary.Uc.z) : null;
        var primaryUaPx = gPrimary.Ua ? sc(gPrimary.Ua.y, gPrimary.Ua.z) : null;
        var primaryLcPx = gPrimary.Lc ? sc(gPrimary.Lc.y, gPrimary.Lc.z) : null;
        var primaryLaPx = gPrimary.La ? sc(gPrimary.La.y, gPrimary.La.z) : null;
        var chassisMidX = (primaryUcPx && primaryLcPx) ? (primaryUcPx.x + primaryLcPx.x) * 0.5 : 0;
        var axleMidX = (primaryUaPx && primaryLaPx) ? (primaryUaPx.x + primaryLaPx.x) * 0.5 : 0;
        var chassisOuterDir = chassisMidX >= axleMidX ? 1 : -1;
        var axleOuterDir = axleMidX >= chassisMidX ? 1 : -1;
        var pinionPx = d.dsTo ? sc(d.dsTo.y, d.dsTo.z) : null;
        if (!pinionPx && primaryUaPx && primaryLaPx) {
          pinionPx = {
            x: (primaryUaPx.x + primaryLaPx.x) * 0.5 + axleOuterDir * 10,
            y: (primaryUaPx.y + primaryLaPx.y) * 0.5 - 2
          };
        }
        var wheelAxlePx = sc(0, rr);

        // Chassis underbody line + tire arc — connected seamlessly
        {
          setLayer('construction', 'chassis-floor');
          // Base: 10 cm above ground. Delta tracks chassis mount vertical movement.
          var lcZNow = (gPrimary.Lc && gPrimary.Lc.z != null) ? gPrimary.Lc.z : null;
          if (lcZNow != null && _geomView.lcZBaseline == null) _geomView.lcZBaseline = lcZNow;
          var lcDelta = (lcZNow != null && _geomView.lcZBaseline != null) ? (lcZNow - _geomView.lcZBaseline) : 0;
          var floorHeightIn = 3.937 + lcDelta;  // 10 cm at static, follows chassis live
          var pitchRad      = (d.pitchDeg || 0) * Math.PI / 180;
          var forwardDir    = frontPx.x < rearPx.x ? -1 : 1;
          var floorReachIn  = Math.abs(wb) * 0.45;

          // Longitudinal start: just past tire forward edge (unchanged)
          var floorStartIn = forwardDir * (rr + 3.0);
          var floorEndIn   = forwardDir * floorReachIn;
          var startZ = floorHeightIn + Math.tan(pitchRad) * floorStartIn;
          var endZ   = floorHeightIn + Math.tan(pitchRad) * floorEndIn;

          var floorA = sc(floorStartIn, startZ);
          var floorB = sc(floorEndIn,   endZ);

          // Floor line — starts at floorA, fades forward
          var cfEdgeId = gradId('cf-edge');
          addLinearGradient(cfEdgeId, floorA.x, floorA.y, floorB.x, floorB.y, [
            ['0%',   'rgba(210,218,232,0.50)'],
            ['55%',  'rgba(210,218,232,0.18)'],
            ['100%', 'rgba(210,218,232,0.00)']
          ]);
          linePx(floorA, floorB, 'url(#' + cfEdgeId + ')', 1.0, null, 'butt');

          // Tire arc — radius = exact distance from tire center to floorA, so they connect
          // tireCenter tracks lcDelta so the wheel arch moves with the body (squat/anti-squat)
          var tireCenter  = sc(0, rr + lcDelta);
          var adx         = floorA.x - tireCenter.x;
          var ady         = floorA.y - tireCenter.y;
          var arcR        = Math.sqrt(adx * adx + ady * ady);
          var fwdAngle    = forwardDir > 0 ? 0 : Math.PI;
          var connAngle   = Math.atan2(ady, adx);
          // Original symmetric start point
          var origAx1     = tireCenter.x + arcR * Math.cos(2 * fwdAngle - connAngle);
          var origAy1     = tireCenter.y + arcR * Math.sin(2 * fwdAngle - connAngle);
          // Rotate WHOLE arc 25° around floorA — arcR unchanged (rigid rotation)
          var pivRotRad   = -forwardDir * 25 * Math.PI / 180;
          var pdx         = origAx1 - floorA.x;
          var pdy         = origAy1 - floorA.y;
          var ax1         = floorA.x + pdx * Math.cos(pivRotRad) - pdy * Math.sin(pivRotRad);
          var ay1         = floorA.y + pdx * Math.sin(pivRotRad) + pdy * Math.cos(pivRotRad);
          var sweepFlag   = forwardDir > 0 ? 1 : 0;

          var tireArcGid = gradId('tire-arc');
          addLinearGradient(tireArcGid, ax1, ay1, floorA.x, floorA.y, [
            ['0%',   'rgba(210,218,232,0.00)'],
            ['25%',  'rgba(210,218,232,0.45)'],
            ['100%', 'rgba(210,218,232,0.50)']   // matches floor line start
          ]);
          var dArc = 'M ' + _svgNum(ax1) + ' ' + _svgNum(ay1) +
            ' A ' + _svgNum(arcR) + ' ' + _svgNum(arcR) + ' 0 0 ' + sweepFlag +
            ' ' + _svgNum(floorA.x) + ' ' + _svgNum(floorA.y);
          var arcEl = _useGeoSvgElement(scene, 'path', currentLayer, currentBucket);
          _svgSetMany(arcEl, {
            d: dArc,
            fill: 'none',
            stroke: 'url(#' + tireArcGid + ')',
            'stroke-width': _svgNum(1.0),
            'stroke-linecap': 'round',
            'vector-effect': 'non-scaling-stroke'
          });
        }


        // Secondary side bars intentionally not drawn
        setBucket('ghost-links');

        function drawPrimary(g) {
          if (!g || !g.Uc || !g.Ua || !g.Lc || !g.La) return;
          var lcP = sc(g.Lc.y, g.Lc.z);
          var laP = sc(g.La.y, g.La.z);
          var ucP = sc(g.Uc.y, g.Uc.z);
          var uaP = sc(g.Ua.y, g.Ua.z);

          var sideIc = (g.ic && g.ic.y != null) ? g.ic : d.ic;
          if (sideIc) {
            var icPt = sc(sideIc.y, sideIc.z);
            linePx(laP, icPt, 'rgba(220,226,234,0.10)', 0.8, [4, 8]);
            linePx(uaP, icPt, 'rgba(220,226,234,0.10)', 0.8, [4, 8]);
          }

          drawObjArmLinkPx(lcP, laP, {
            realLenIn: g.lowerLenIn,
            label: g.lowerDeg != null ? parseFloat(g.lowerDeg).toFixed(1) + '\u00b0' : null
          });
          drawObjArmLinkPx(ucP, uaP, {
            realLenIn: g.upperLenIn,
            label: g.upperDeg != null ? parseFloat(g.upperDeg).toFixed(1) + '\u00b0' : null
          });


        }
        setBucket('primary-links');
        drawPrimary(gPrimary);

        setLayer('overlay', 'markers');
        if (d.ic) {
          var icVis = (d.ic.y >= minY && d.ic.y <= maxY && d.ic.z >= minZ && d.ic.z <= maxZ);
          if (icVis) {
            var icP = sc(d.ic.y, d.ic.z);
            circlePx(icP, 6, null, 'rgba(255,152,67,0.55)', 1.2, 'filter="url(#' + uid + '-ic-glow)"');
            circlePx(icP, 2.5, '#FF9843');
            setLayer('labels', 'markers');
            textPx(icP.x + 8, icP.y - 12, 'IC', 'rgba(255,152,67,0.65)', 8.5, 400, 'start');
            setLayer('overlay', 'markers');
          }
        }

        if (d.cg0) {
          setLayer('construction', 'cog-guide');
          line(d.cg0.y, 0, d.cg0.y, d.cg0.z, 'rgba(180,186,200,0.08)', 0.8, [3, 6]);
          setLayer('overlay', 'markers');
          var _cgRingCol = d.autoCogOk ? 'rgba(180,186,200,0.20)' : 'rgba(220,60,60,0.55)';
          var _cgDotCol  = d.autoCogOk ? 'rgba(220,224,234,0.70)' : 'rgba(255,80,80,0.90)';
          dot(d.cg0.y, d.cg0.z, 7, null, _cgRingCol, 1.2);
          dot(d.cg0.y, d.cg0.z, 2.5, _cgDotCol, null);
          var cgPx = sc(d.cg0.y, d.cg0.z);
          linePx({ x: cgPx.x - 12, y: cgPx.y }, { x: cgPx.x - 9, y: cgPx.y }, 'rgba(180,186,200,0.18)', 0.8);
          linePx({ x: cgPx.x + 9, y: cgPx.y }, { x: cgPx.x + 12, y: cgPx.y }, 'rgba(180,186,200,0.18)', 0.8);
          linePx({ x: cgPx.x, y: cgPx.y - 12 }, { x: cgPx.x, y: cgPx.y - 9 }, 'rgba(180,186,200,0.18)', 0.8);
          linePx({ x: cgPx.x, y: cgPx.y + 9 }, { x: cgPx.x, y: cgPx.y + 12 }, 'rgba(180,186,200,0.18)', 0.8);
          setLayer('labels', 'markers');
          textPx(cgPx.x + 10, cgPx.y - 12, 'CoG', 'rgba(180,186,200,0.45)', 8.5, 400, 'start');
          /* DEBUG: raw cg0 coordinates in inches + auto-cog source
          var _dbgY = typeof d.cg0.y === 'number' ? d.cg0.y.toFixed(1) : '?';
          var _dbgZ = typeof d.cg0.z === 'number' ? d.cg0.z.toFixed(1) : '?';
          var _dbgSrc = d.autoCogOk ? ('AUTO (' + (d.cogMethod || '?') + ')') : 'FALLBACK';
          var _dbgCol = d.autoCogOk ? 'rgba(80,220,120,0.85)' : 'rgba(255,100,80,0.85)';
          textPx(cgPx.x + 10, cgPx.y, 'y=' + _dbgY + '" z=' + _dbgZ + '"', 'rgba(255,200,80,0.75)', 7.5, 400, 'start');
          textPx(cgPx.x + 10, cgPx.y + 10, _dbgSrc, _dbgCol, 7.5, 400, 'start');
          */
        }

        /* DEBUG: axle node positions
        if (d.rearRadiusIn != null) {
          var _axCol   = 'rgba(80,180,255,0.70)';
          var _axLblCol = 'rgba(80,180,255,0.85)';
          var _rz = d.rearRadiusIn;
          dot(0, _rz, 4, null, _axCol, 1.2);
          var _rPx = sc(0, _rz);
          textPx(_rPx.x + 6, _rPx.y - 5, 'REAR ' + _rz.toFixed(1) + '"r', _axLblCol, 7.5, 400, 'start');
          if (d.wheelbaseIn != null && d.frontRadiusIn != null) {
            var _fz = d.frontRadiusIn;
            dot(d.wheelbaseIn, _fz, 4, null, _axCol, 1.2);
            var _fPx = sc(d.wheelbaseIn, _fz);
            textPx(_fPx.x + 6, _fPx.y - 5, 'FRONT ' + _fz.toFixed(1) + '"r', _axLblCol, 7.5, 400, 'start');
          }
        } */

        /* DEBUG: 4-link arm node points
        var _4lNodes = [
          { p: d.Uc, lbl: 'Uc (' + ((d.launchlabSel && d.launchlabSel.rx2) || '?') + ')' },
          { p: d.Ua, lbl: 'Ua (' + ((d.launchlabSel && d.launchlabSel.ax4) || '?') + ')' },
          { p: d.Lc, lbl: 'Lc (' + ((d.launchlabSel && d.launchlabSel.rx1) || '?') + ')' },
          { p: d.La, lbl: 'La (' + ((d.launchlabSel && d.launchlabSel.axsh) || '?') + ')' }
        ];
        var _4lCol = 'rgba(255,160,40,0.85)';
        for (var _ni = 0; _ni < _4lNodes.length; _ni++) {
          var _n = _4lNodes[_ni];
          if (_n.p && _n.p.y != null && _n.p.z != null) {
            dot(_n.p.y, _n.p.z, 4, 'rgba(255,160,40,0.55)', _4lCol, 1.2);
            var _nPx = sc(_n.p.y, _n.p.z);
            textPx(_nPx.x + 5, _nPx.y - 5, _n.lbl + ' (' + _n.p.y.toFixed(1) + '," ' + _n.p.z.toFixed(1) + '")', _4lCol, 7.5, 400, 'start');
          }
        } */

        _endGeoSvgFrame(scene);
      }

      function _drawGeometry(canvas) {
        if (!canvas) return;
        _drawGeometrySvg(canvas);
      }

      function _drawLoggedSignalsPlot(canvas) {
        var rows = _asArray(
          ($scope.logViewRun === 2 && _logGhostRun) ? _logGhostRun.rows : $scope.logState.rows
        );
        var enabledChs = $scope.logSignals.filter(function(c) { return c.enabled; });
        var ctx = canvas.getContext('2d');
        var dpr = canvas._dpr  || 1;
        var W   = canvas._logW || canvas.clientWidth  || canvas.width;
        var H   = canvas._logH || canvas.clientHeight || canvas.height;
        if (!W || !H) return;
        ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

        ctx.clearRect(0, 0, W, H);
        _logPlotView.info = null;

        if (rows.length < 2 || !enabledChs.length) {
          ctx.fillStyle = 'rgba(200,200,200,0.30)';
          ctx.font = '11px "Segoe UI",sans-serif';
          ctx.textAlign = 'center';
          ctx.fillText($scope.logState.active ? 'Recording log...' : 'Press Start to begin recording.', W / 2, H / 2);
          return;
        }

        var pad = { t: 30, r: 16, b: 30, l: 50 };
        var pw = W - pad.l - pad.r;
        var ph = H - pad.t - pad.b;
        var n  = rows.length;
        var axisMode = ($scope.logOptions && $scope.logOptions.xAxisMode) || 'time';

        function toSpeedAxis(ms) {
          if (ms === null || ms === undefined || isNaN(ms)) return null;
          return $scope.useMetric ? Math.abs(ms) * 3.6 : Math.abs(ms) * 2.23694;
        }

        function axisValue(row) {
          if (!row) return null;
          if (axisMode === 'speed') return toSpeedAxis(row.speed_mps);
          return row.t !== undefined ? parseFloat(row.t) : null;
        }

        function axisLabel() {
          if (axisMode === 'speed') return 'SPEED';
          return 'TIME';
        }

        function axisValueLabel(v) {
          if (v === null || v === undefined || isNaN(v)) return 'n/a';
          if (axisMode === 'speed') return v.toFixed(1) + ($scope.useMetric ? ' km/h' : ' mph');
          return v.toFixed(1) + ' s';
        }

        var xVals = rows.map(axisValue);
        var finiteX = xVals.filter(function(v) { return v !== null && v !== undefined && isFinite(v); });
        if (finiteX.length < 2) {
          ctx.fillStyle = 'rgba(200,200,200,0.30)';
          ctx.font = '11px "Segoe UI",sans-serif';
          ctx.textAlign = 'center';
          ctx.fillText('Selected x-axis has no data yet.', W / 2, H / 2);
          return;
        }

        var xMin = Math.min.apply(null, finiteX);
        var xMax = Math.max.apply(null, finiteX);
        if (Math.abs(xMax - xMin) < 1e-9) xMax = xMin + 1;
        var fullRange = Math.max(1e-9, xMax - xMin);

        _logPlotView.zoom = _clamp(_logPlotView.zoom || 1, 1, 120);
        if (_logPlotView.zoom <= 1.000001) _logPlotView.offset = 0;

        var viewRange = Math.min(fullRange, Math.max(fullRange / _logPlotView.zoom, 1e-9));
        var maxLeft = Math.max(0, fullRange - viewRange);
        _logPlotView.offset = maxLeft <= 1e-9 ? 0 : _clamp(_logPlotView.offset || 0, 0, 1);
        var viewMin = xMin + _logPlotView.offset * maxLeft;
        var viewMax = viewMin + viewRange;

        function isVisibleX(xv) {
          return xv !== null && xv !== undefined && isFinite(xv) && xv >= viewMin && xv <= viewMax;
        }

        function plotXValue(xv) {
          if (xv === null || xv === undefined || !isFinite(xv)) return null;
          return pad.l + ((xv - viewMin) / Math.max(1e-9, viewRange)) * pw;
        }

        function findTimelineRow(targetDistanceM) {
          var foundIndex = -1;
          var lastIndex = -1;
          var lastDistance = null;
          for (var i = 0; i < n; i++) {
            var distanceM = parseFloat(rows[i].distance_m);
            if (!isFinite(distanceM)) continue;
            lastIndex = i;
            lastDistance = distanceM;
            if (foundIndex < 0 && distanceM >= targetDistanceM) {
              foundIndex = i;
              break;
            }
          }
          if (foundIndex >= 0) return foundIndex;
          if (lastIndex >= 0 && lastDistance !== null && Math.abs(lastDistance - targetDistanceM) <= 0.75) {
            return lastIndex;
          }
          return -1;
        }

        function collectTimelineMarkers() {
          var markers = _asArray($scope.logTimelineMarkers).filter(function(marker) {
            return !!(marker && marker.enabled);
          });
          var visible = [];
          for (var i = 0; i < markers.length; i++) {
            var marker = markers[i];
            var rowIndex = findTimelineRow(marker.distanceM);
            if (rowIndex < 0) continue;
            var xv = xVals[rowIndex];
            if (!isVisibleX(xv)) continue;
            var px = plotXValue(xv);
            if (px === null) continue;
            visible.push({
              key: marker.key,
              label: marker.label,
              plotLabel: String(marker.label).replace(/\s+/g, '').toUpperCase(),
              rowIndex: rowIndex,
              xValue: xv,
              x: px,
              timeS: (rows[rowIndex] && rows[rowIndex].t != null) ? parseFloat(rows[rowIndex].t) : null
            });
          }
          return visible;
        }

        var channelRanges = {};
        var hasVisibleSignalData = false;
        enabledChs.forEach(function(ch) {
          var mn = Infinity;
          var mx = -Infinity;
          var count = 0;
          for (var i = 0; i < n; i++) {
            var xv = xVals[i];
            var v = rows[i][ch.key];
            if (!isVisibleX(xv) || v === null || v === undefined || isNaN(v)) continue;
            if (v < mn) mn = v;
            if (v > mx) mx = v;
            count++;
          }
          if (!count) return;
          var rng = mx - mn;
          if (Math.abs(rng) < 1e-9) {
            mn -= 0.5;
            mx += 0.5;
          } else {
            mn -= rng * 0.08;
            mx += rng * 0.08;
          }
          channelRanges[ch.key] = { min: mn, max: mx, range: Math.max(1e-9, mx - mn), count: count };
          hasVisibleSignalData = true;
        });

        _logPlotView.info = {
          plotLeft: pad.l,
          plotRight: pad.l + pw,
          plotTop: pad.t,
          plotBottom: pad.t + ph,
          plotWidth: pw,
          plotHeight: ph,
          fullMin: xMin,
          fullMax: xMax,
          viewMin: viewMin,
          viewMax: viewMax,
          viewRange: viewRange,
          xVals: xVals,
          axisMode: axisMode,
          axisName: axisLabel(),
          axisValueLabel: axisValueLabel,
          channelRanges: channelRanges
        };

        ctx.save();
        ctx.strokeStyle = 'rgba(255,255,255,0.028)';
        ctx.lineWidth = 1;
        for (var gy = 1; gy <= 3; gy++) {
          var yy = pad.t + (gy / 4) * ph;
          ctx.beginPath(); ctx.moveTo(pad.l, yy); ctx.lineTo(pad.l + pw, yy); ctx.stroke();
        }
        for (var gx = 1; gx <= 4; gx++) {
          var xx = pad.l + (gx / 5) * pw;
          ctx.beginPath(); ctx.moveTo(xx, pad.t); ctx.lineTo(xx, pad.t + ph); ctx.stroke();
        }
        ctx.restore();

        var timelineMarkers = collectTimelineMarkers();
        if (timelineMarkers.length) {
          ctx.save();
          ctx.beginPath();
          ctx.rect(pad.l - 12, pad.t, pw + 12, ph);
          ctx.clip();
          timelineMarkers.forEach(function(marker) {
            ctx.save();
            ctx.strokeStyle = 'rgba(236,240,245,0.15)';
            ctx.lineWidth = 0.9;
            ctx.setLineDash([3, 5]);
            ctx.beginPath();
            ctx.moveTo(marker.x, pad.t);
            ctx.lineTo(marker.x, pad.t + ph);
            ctx.stroke();
            ctx.setLineDash([]);
            ctx.strokeStyle = 'rgba(246,248,252,0.24)';
            ctx.lineWidth = 1.0;
            ctx.beginPath();
            ctx.moveTo(marker.x, pad.t);
            ctx.lineTo(marker.x, pad.t + 8);
            ctx.stroke();
            ctx.restore();
          });
          ctx.restore();
        }

        if (!hasVisibleSignalData) {
          ctx.fillStyle = 'rgba(200,200,200,0.30)';
          ctx.font = '11px "Segoe UI",sans-serif';
          ctx.textAlign = 'center';
          ctx.fillText(_logPlotView.zoom > 1.000001 ? 'No enabled signal data in this zoom window.' : 'Enabled signals have no drawable data yet.', W / 2, H / 2);
          ctx.fillStyle = 'rgba(180,186,196,0.36)';
          ctx.font = '7px "Segoe UI",system-ui,sans-serif';
          ctx.textAlign = 'left';
          if (axisMode !== 'time') ctx.fillText(axisValueLabel(viewMin), pad.l, pad.t + ph + 18);
          ctx.textAlign = 'center';
          ctx.fillText(axisLabel(), pad.l + pw * 0.5, pad.t + ph + 26);
          ctx.textAlign = 'right';
          if (axisMode !== 'time') ctx.fillText(axisValueLabel(viewMax), pad.l + pw, pad.t + ph + 18);
          ctx.fillText('PER-SIGNAL SCALE', pad.l - 6, pad.t - 10);
          return;
        }

        enabledChs.forEach(function(ch, ci) {
          var rangeData = channelRanges[ch.key];
          if (!rangeData) return;

          ctx.save();
          ctx.beginPath();
          ctx.rect(pad.l - 12, pad.t, pw + 12, ph);
          ctx.clip();

          ctx.beginPath();
          var first = true;
          for (var i = 0; i < n; i++) {
            var v = rows[i][ch.key];
            var px = plotXValue(xVals[i]);
            if (v === null || v === undefined || isNaN(v) || px === null) { first = true; continue; }
            var py = pad.t + ph - ((v - rangeData.min) / rangeData.range) * ph;
            if (first) {
              ctx.moveTo(Math.max(pad.l - 10, px - 10), py);
              ctx.lineTo(px, py);
              first = false;
            }
            else        { ctx.lineTo(px, py); }
          }

          ctx.shadowColor = ch.color;
          ctx.shadowBlur  = ci === 0 ? 2 : 1;
          ctx.strokeStyle = ch.color;
          ctx.lineWidth   = ci === 0 ? 1.2 : 0.95;
          ctx.lineJoin    = 'round';
          ctx.lineCap     = 'round';
          ctx.stroke();
          ctx.restore();
        });

        enabledChs.forEach(function(ch) {
          var rangeData = channelRanges[ch.key];
          if (!rangeData) return;
          for (var i = n - 1; i >= 0; i--) {
            var xv = xVals[i];
            var v = rows[i][ch.key];
            if (!isVisibleX(xv) || v === null || v === undefined || isNaN(v)) continue;
            var dotX = plotXValue(xv);
            var dotY = pad.t + ph - ((v - rangeData.min) / rangeData.range) * ph;
            if (dotX === null) break;
            ctx.save();
            ctx.beginPath();
            ctx.arc(dotX, dotY, 1.8, 0, Math.PI * 2);
            ctx.fillStyle = ch.color;
            ctx.fill();
            ctx.restore();
            break;
          }
        });

        ctx.save();
        ctx.beginPath();
        ctx.rect(pad.l - 12, pad.t, pw + 12, ph);
        ctx.clip();
        ctx.globalCompositeOperation = 'destination-in';
        var fadeMask = ctx.createLinearGradient(pad.l - 14, 0, pad.l + pw, 0);
        var leftFadeNorm = _clamp(36 / Math.max(1, pw), 0.045, 0.09);
        fadeMask.addColorStop(0.00, 'rgba(255,255,255,0.00)');
        fadeMask.addColorStop(leftFadeNorm * 0.28, 'rgba(255,255,255,0.10)');
        fadeMask.addColorStop(leftFadeNorm * 0.62, 'rgba(255,255,255,0.54)');
        fadeMask.addColorStop(leftFadeNorm, 'rgba(255,255,255,0.98)');
        fadeMask.addColorStop(1.00, 'rgba(255,255,255,0.98)');
        ctx.fillStyle = fadeMask;
        ctx.fillRect(pad.l - 12, pad.t, pw + 12, ph);
        ctx.restore();

        var hoverInfo = null;
        if (_logPlotView.hoverInside) {
          var bestIdx = -1;
          var bestPx = 0;
          var bestDist = Infinity;
          for (var hi = 0; hi < n; hi++) {
            var hxv = xVals[hi];
            if (!isVisibleX(hxv)) continue;
            var hpx = plotXValue(hxv);
            if (hpx === null) continue;
            var dist = Math.abs(hpx - _logPlotView.hoverX);
            if (dist < bestDist) {
              bestDist = dist;
              bestIdx = hi;
              bestPx = hpx;
            }
          }
          if (bestIdx >= 0) {
            hoverInfo = {
              index: bestIdx,
              row: rows[bestIdx],
              xValue: xVals[bestIdx],
              x: bestPx
            };
          }
        }

        if (hoverInfo) {
          ctx.save();
          ctx.strokeStyle = 'rgba(226,232,240,0.12)';
          ctx.lineWidth = 1;
          ctx.setLineDash([2, 5]);
          ctx.beginPath();
          ctx.moveTo(hoverInfo.x, pad.t);
          ctx.lineTo(hoverInfo.x, pad.t + ph);
          ctx.stroke();
          ctx.restore();

          enabledChs.forEach(function(ch) {
            var rangeData = channelRanges[ch.key];
            var v = hoverInfo.row[ch.key];
            if (!rangeData || v === null || v === undefined || isNaN(v)) return;
            var py = pad.t + ph - ((v - rangeData.min) / rangeData.range) * ph;
            if (py < pad.t - 4 || py > pad.t + ph + 4) return;
            ctx.save();
            ctx.beginPath();
            ctx.arc(hoverInfo.x, py, 2.6, 0, Math.PI * 2);
            ctx.strokeStyle = 'rgba(228,234,241,0.22)';
            ctx.lineWidth = 1;
            ctx.stroke();
            ctx.beginPath();
            ctx.arc(hoverInfo.x, py, 1.2, 0, Math.PI * 2);
            ctx.fillStyle = ch.color;
            ctx.fill();
            ctx.restore();
          });
        }

        ctx.strokeStyle = 'rgba(255,255,255,0.34)';
        ctx.lineWidth   = 1.15;
        ctx.beginPath();
        ctx.moveTo(pad.l, pad.t);
        ctx.lineTo(pad.l, pad.t + ph);
        ctx.lineTo(pad.l + pw, pad.t + ph);
        ctx.stroke();

        ctx.fillStyle = 'rgba(180,186,196,0.36)';
        ctx.font = '7px "Segoe UI",system-ui,sans-serif';
        ctx.textAlign = 'left';
        if (axisMode !== 'time') ctx.fillText(axisValueLabel(viewMin), pad.l, pad.t + ph + 18);
        ctx.textAlign = 'center';
        ctx.fillText(axisLabel(), pad.l + pw * 0.5, pad.t + ph + 26);
        ctx.textAlign = 'right';
        if (axisMode !== 'time') ctx.fillText(axisValueLabel(viewMax), pad.l + pw, pad.t + ph + 18);
        ctx.fillText('PER-SIGNAL SCALE', pad.l - 6, pad.t - 10);

        if (timelineMarkers.length) {
          ctx.save();
          ctx.save();
          ctx.font = '7px "Segoe UI",system-ui,sans-serif';
          ctx.fillStyle = 'rgba(234,238,244,0.44)';
          ctx.textAlign = 'center';
          timelineMarkers.forEach(function(marker) {
            var tx = _clamp(marker.x, pad.l + 12, pad.l + pw - 12);
            ctx.fillText(marker.plotLabel, tx, pad.t - 10);
            // Time at marker — shown below the x-axis line
            if (marker.timeS !== null && marker.timeS !== undefined && isFinite(marker.timeS)) {
              ctx.save();
              ctx.font = '8.5px "Segoe UI",system-ui,sans-serif';
              ctx.fillStyle = 'rgba(200,208,220,0.68)';
              ctx.fillText(marker.timeS.toFixed(3) + 's', tx, pad.t + ph + 18);
              ctx.restore();
            }
          });
          ctx.restore();
        }

        if (hoverInfo) {
          var metaLines = [{
            kind: 'meta',
            label: axisLabel(),
            value: axisValueLabel(hoverInfo.xValue)
          }];
          if (axisMode !== 'time' && hoverInfo.row && hoverInfo.row.t !== undefined && hoverInfo.row.t !== null && !isNaN(hoverInfo.row.t)) {
            metaLines.push({
              kind: 'meta',
              label: 'Time',
              value: parseFloat(hoverInfo.row.t).toFixed(2) + ' s'
            });
          }

          var signalLines = [];
          enabledChs.forEach(function(ch) {
            var v = hoverInfo.row[ch.key];
            if (v === null || v === undefined || v === '') return;
            if (ch.fmt !== 'gear' && isNaN(v)) return;
            signalLines.push({
              kind: 'signal',
              color: ch.color,
              label: ch.label,
              value: $scope.fmtLogSignalValue(ch, v)
            });
          });

          var maxSignalLines = _clamp(Math.floor((ph - 64) / 13), 4, 9);
          var tooltipLines = metaLines.concat(signalLines.slice(0, maxSignalLines));
          if (signalLines.length > maxSignalLines) {
            tooltipLines.push({
              kind: 'meta',
              label: 'More',
              value: '+' + (signalLines.length - maxSignalLines)
            });
          }

          var lineH = 13;
          var boxPadX = 10;
          var boxPadY = 8;
          var swatchGap = 12;
          var boxW = 0;
          ctx.save();
          tooltipLines.forEach(function(line, idx) {
            ctx.font = idx === 0 ? '600 9.5px "Segoe UI",system-ui,sans-serif' : '9px "Segoe UI",system-ui,sans-serif';
            var rowW = ctx.measureText(line.label).width;
            if (line.kind === 'signal') rowW += swatchGap;
            if (line.value) rowW += 14 + ctx.measureText(line.value).width;
            if (rowW > boxW) boxW = rowW;
          });
          boxW += boxPadX * 2;
          var boxH = boxPadY * 2 + tooltipLines.length * lineH + 6;
          var boxX = pad.l + pw - boxW - 12;
          var boxY = pad.t + 10;

          ctx.fillStyle = 'rgba(18,22,28,0.92)';
          ctx.strokeStyle = 'rgba(255,255,255,0.08)';
          ctx.lineWidth = 1;
          if (ctx.roundRect) {
            ctx.beginPath();
            ctx.roundRect(boxX, boxY, boxW, boxH, 6);
            ctx.fill();
            ctx.stroke();
          } else {
            ctx.fillRect(boxX, boxY, boxW, boxH);
            ctx.strokeRect(boxX, boxY, boxW, boxH);
          }

          ctx.strokeStyle = 'rgba(255,255,255,0.06)';
          ctx.beginPath();
          ctx.moveTo(boxX + 1, boxY + boxPadY + 11);
          ctx.lineTo(boxX + boxW - 1, boxY + boxPadY + 11);
          ctx.stroke();

          var textY = boxY + boxPadY + 9;
          tooltipLines.forEach(function(line, idx) {
            var textX = boxX + boxPadX;
            ctx.font = idx === 0 ? '600 9.5px "Segoe UI",system-ui,sans-serif' : '9px "Segoe UI",system-ui,sans-serif';
            if (line.kind === 'signal') {
              ctx.fillStyle = line.color;
              ctx.fillRect(textX, textY - 5, 7, 1.5);
              textX += swatchGap;
              ctx.fillStyle = 'rgba(220,226,236,0.80)';
            } else if (idx === 0) {
              ctx.fillStyle = 'rgba(242,246,250,0.92)';
            } else {
              ctx.fillStyle = 'rgba(178,186,198,0.66)';
            }
            ctx.textAlign = 'left';
            ctx.fillText(idx === 0 ? line.label.toUpperCase() : line.label, textX, textY);
            if (line.value) {
              ctx.textAlign = 'right';
              ctx.fillStyle = idx === 0 ? 'rgba(242,246,250,0.92)' : 'rgba(228,234,241,0.84)';
              ctx.fillText(line.value, boxX + boxW - boxPadX, textY);
            }
            textY += lineH;
          });
          ctx.restore();
        }
      }

      // ─── Body-portal tooltip ───────────────────────────────────────────────
      var _tipEl = document.createElement('div');
      _tipEl.id = 'fl-tip-portal';
      _tipEl.style.cssText = [
        'position:fixed',
        'z-index:2147483647',
        'pointer-events:none',
        'background:rgba(20,18,16,0.97)',
        'border:1px solid rgba(255,152,67,0.22)',
        'color:rgba(255,214,167,0.88)',
        'font-size:10px',
        'font-family:inherit',
        'line-height:1.5',
        'letter-spacing:0.03em',
        'padding:6px 10px',
        'border-radius:4px',
        'box-shadow:0 4px 16px rgba(0,0,0,0.45)',
        'white-space:pre-wrap',
        'max-width:260px',
        'word-break:break-word',
        'display:none'
      ].join(';');
      document.body.appendChild(_tipEl);

      var _tipTimer = null;
      var _tipRoot = $element[0];

      function _showTip(text, rect) {
        _tipEl.textContent = text;
        _tipEl.style.display = 'block';
        var tw = _tipEl.offsetWidth;
        var th = _tipEl.offsetHeight;
        var left = rect.left + rect.width / 2 - tw / 2;
        var top  = rect.bottom + 7;
        if (left < 4) left = 4;
        if (left + tw > window.innerWidth - 4) left = window.innerWidth - 4 - tw;
        if (top + th > window.innerHeight - 4) top = rect.top - th - 7;
        _tipEl.style.left = left + 'px';
        _tipEl.style.top  = top  + 'px';
      }

      function _onTipEnter(e) {
        var target = e.target && e.target.closest
          ? (e.target.closest('[data-tip-down]') || e.target.closest('[data-tip]'))
          : null;
        if (!target) return;
        var raw = target.getAttribute('data-tip-down') || target.getAttribute('data-tip');
        var text = raw.replace(/&#10;/g, '\n');
        _tipTimer = setTimeout(function() {
          _showTip(text, target.getBoundingClientRect());
        }, 600);
      }

      function _onTipLeave() {
        clearTimeout(_tipTimer);
        _tipEl.style.display = 'none';
      }

      _tipRoot.addEventListener('mouseenter', _onTipEnter, true);
      _tipRoot.addEventListener('mouseleave', _onTipLeave, true);
      _tipRoot.addEventListener('mousedown',  _onTipLeave, true);

      $timeout(function() {
        try { bngApi.engineLua('extensions.launchlab.requestUpdaterState()'); } catch (e) {}
        _checkForUpdates(false);
      }, 250);

      $scope.$on('$destroy', function() {
        if (window._launchlabCadInvoke) delete window._launchlabCadInvoke;
        if (window._launchlabCadPointer) delete window._launchlabCadPointer;
        if (window._launchlabCadPointerAttr) delete window._launchlabCadPointerAttr;
        if (window._launchlabTuneInput)  delete window._launchlabTuneInput;
        if (window._launchlabShifterSlider) delete window._launchlabShifterSlider;
        if (window._launchlabTuneStep)   delete window._launchlabTuneStep;
        clearTimeout(_tipTimer);
        _tipRoot.removeEventListener('mouseenter', _onTipEnter, true);
        _tipRoot.removeEventListener('mouseleave', _onTipLeave, true);
        _tipRoot.removeEventListener('mousedown',  _onTipLeave, true);
        if (_tipEl.parentNode) _tipEl.parentNode.removeChild(_tipEl);
      });

    }] // end controller
  }; // end return
}]); // end directive
