'use strict';

var _flTplUrl = '/ui/modules/apps/fourlinkWebApp/app.html?v=' + Date.now();

angular.module('beamng.apps').directive('fourlinkWebApp', ['$timeout', '$templateCache', function($timeout, $templateCache) {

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

      $scope.data = {
        hasData: false,
        antiSquatPct: null, icLengthIn: null, icHeightIn: null,
        pinionAngleDeg: null, upperLenIn: null, lowerLenIn: null,
        upperDeg: null, lowerDeg: null, separationIn: null, axleSteerDeg: null,
        wheelbaseIn: null, massKg: null, frontPct: null, rearPct: null,
        rearRadiusIn: null, frontRadiusIn: null,
        Uc: null, Ua: null, Lc: null, La: null,
        cg0: null, ic: null, dsFrom: null, dsTo: null,
        sideGeomL: null, sideGeomR: null, side: 'L',
        speedMS: null, engineRpm: null, gearIndex: null,
        boostKPa: null, boostSource: null,
        rideHeightFrontM: null, rideHeightRearM: null, pitchDeg: null,
      };

      $scope.logState = {
        active: false, sampleCount: 0, distanceM: 0,
        rows: [], cols: [],
      };

      $scope.plotChannels = [
        { key: 'antiSquat', label: 'Anti-Squat', color: 'rgba(245,247,250,0.92)', enabled: true },
        { key: 'icLen',     label: 'IC Length',  color: '#5ED4C8',                 enabled: true },
        { key: 'pinion',    label: 'Pinion °',   color: 'rgba(245,224,132,0.80)',  enabled: false },
        { key: 'pitch',     label: 'Pitch °',    color: 'rgba(192,198,208,0.68)',  enabled: false },
      ];

      // Pre-compute faded fill color for each channel (avoids regex per frame)
      (function _preCalcFade() {
        var rgbaRe = /^rgba\(([^,]+),([^,]+),([^,]+),([^\)]+)\)$/;
        $scope.plotChannels.forEach(function(ch) {
          var m = ch.color.match(rgbaRe);
          ch._colorFade = m ? 'rgba(' + m[1] + ',' + m[2] + ',' + m[3] + ',0.16)' : 'rgba(255,255,255,0.12)';
        });
      })();

      // ─────────────────────────────────────────────
      // NAV / HELPERS
      // ─────────────────────────────────────────────
      $scope.setTab = function(t) { $scope.tab = t; };

      $scope.hasData = function() { return $scope.data && $scope.data.hasData; };
      $scope.hasNum  = function(v) { return v !== null && v !== undefined && !isNaN(v); };
      $scope.fmt0    = function(v) { return $scope.hasNum(v) ? parseFloat(v).toFixed(0) : 'n/a'; };

      // ─────────────────────────────────────────────
      // UNIT FORMATTERS
      // ─────────────────────────────────────────────
      var IN_TO_M  = 0.0254;
      var IN_TO_MM = 25.4;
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
          ? parseFloat(kpa).toFixed(1) + ' kPa'
          : (kpa / 6.89475729).toFixed(2) + ' psi';
      };

      // ─────────────────────────────────────────────
      // ACTIONS  (all route to the independent fourlinkWebApp GE extension)
      // ─────────────────────────────────────────────
      $scope.toggleUnit = function() {
        $scope.useMetric = !$scope.useMetric;
        bngApi.engineLua(
          'extensions.fourlinkWebApp.setMetric(' + ($scope.useMetric ? 'true' : 'false') + ')'
        );
      };

      $scope.doRefresh   = function() { bngApi.engineLua('extensions.fourlinkWebApp.refresh()'); };
      $scope.doReset     = function() { bngApi.engineLua('extensions.fourlinkWebApp.reset()'); };
      $scope.doReloadLua = function() {
        bngApi.engineLua('extensions.fourlinkWebApp.reloadApp()');
      };

      function _asArray(value) {
        return Array.isArray(value) ? value : [];
      }

      function _commitScope(mutator) {
        if ($scope.$$destroyed) return;
        $scope.$evalAsync(mutator);
      }

      $scope.startLog = function() {
        $scope.logState.sampleCount = 0;
        $scope.logState.distanceM = 0;
        $scope.logState.rows = [];
        $scope.logState.cols = [];
        bngApi.engineLua('extensions.fourlinkWebApp.startLog()');
      };
      $scope.stopLog  = function() { bngApi.engineLua('extensions.fourlinkWebApp.stopLog()'); };
      $scope.clearLog = function() {
        bngApi.engineLua('extensions.fourlinkWebApp.clearLog()');
        $scope.logState.sampleCount = 0;
        $scope.logState.distanceM = 0;
        $scope.logState.rows = [];
        $scope.logState.cols = [];
      };

      $scope.recentLogRows = function() {
        var rows = _asArray($scope.logState.rows);
        return rows.length > 80 ? rows.slice(rows.length - 80) : rows;
      };

      $scope.exportCsv = function() {
        var rows = _asArray($scope.logState.rows);
        var cols = _asArray($scope.logState.cols);
        if (!rows.length || !cols.length) return;
        function esc(v) {
          if (v === undefined || v === null) return '';
          var s = String(v);
          if (s.indexOf(',') !== -1 || s.indexOf('"') !== -1 || s.indexOf('\n') !== -1) {
            return '"' + s.replace(/"/g, '""') + '"';
          }
          return s;
        }
        var header = ['t'].concat(cols).map(esc).join(',');
        var lines  = rows.map(function(r) {
          return [r.t].concat(cols.map(function(c) {
            return r[c] !== undefined ? r[c] : '';
          })).map(esc).join(',');
        });
        var csv  = header + '\n' + lines.join('\n');
        var blob = new Blob([csv], { type: 'text/csv' });
        var a    = document.createElement('a');
        a.href   = URL.createObjectURL(blob);
        a.download = '4link_shock_log_' + Date.now() + '.csv';
        a.click();
        URL.revokeObjectURL(a.href);
      };

      $scope.copyDebug = function() {
        var el = document.getElementById('fl-debug-pre');
        if (el) { window.getSelection().selectAllChildren(el); }
      };

      $scope.toggleChannel = function(ch) { ch.enabled = !ch.enabled; };

      // ─────────────────────────────────────────────
      // GUIHOOKS — receive data from fourlinkWebApp.lua
      // ─────────────────────────────────────────────
      var unListenData = $scope.$on('FourLinkUpdate', function(event, d) {
        if (!d) return;
        _commitScope(function() { $scope.data = d; });
        if (d.antiSquatPct !== null && d.antiSquatPct !== undefined) {
          _feedHistory(d);
        }
      });

      var unListenLog = $scope.$on('FourLinkLogUpdate', function(event, d) {
        if (!d) return;
        _commitScope(function() {
          var rows = _asArray($scope.logState.rows);
          if ((d.sampleCount || 0) === 0 && !d.row) rows = [];
          $scope.logState.active      = !!d.active;
          $scope.logState.sampleCount = d.sampleCount || 0;
          $scope.logState.distanceM   = d.distanceM   || 0;
          $scope.logState.cols        = _asArray(d.cols);
          if (d.row) {
            rows.push(d.row);
            if (rows.length > 600) rows.shift();
          }
          $scope.logState.rows = rows;
        });
      });

      $scope.$on('$destroy', function() {
        unListenData();
        unListenLog();
        if (_rafId) { cancelAnimationFrame(_rafId); _rafId = null; }
        if (_geomObs) { _geomObs.disconnect(); _geomObs = null; }
        if (_plotObs) { _plotObs.disconnect(); _plotObs = null; }
        if (_visHandler) { document.removeEventListener('visibilitychange', _visHandler); _visHandler = null; }
        _geomCanvas = null;
        _plotCanvas = null;
      });

      // ─────────────────────────────────────────────
      // CANVAS — setup & draw loop
      // ─────────────────────────────────────────────
      var _geomCanvas  = null;
      var _plotCanvas  = null;
      var _rafId       = null;
      var _geomObs     = null;
      var _plotObs     = null;
      var _visHandler  = null;

      function _makeResizeObs(canvas) {
        function _resize() {
          var dpr  = window.devicePixelRatio || 1;
          var logW = canvas.clientWidth  || 1;
          var logH = canvas.clientHeight || 1;
          canvas._dpr  = dpr;
          canvas._logW = logW;
          canvas._logH = logH;
          canvas.width  = Math.round(logW * dpr);
          canvas.height = Math.round(logH * dpr);
        }
        var obs = new ResizeObserver(_resize);
        obs.observe(canvas);
        _resize();
        return obs;
      }

      function _initCanvases() {
        _geomCanvas = document.getElementById('fl-geometry-canvas');
        _plotCanvas = document.getElementById('fl-plot-canvas');
        if (_geomCanvas) _geomObs = _makeResizeObs(_geomCanvas);
        if (_plotCanvas) _plotObs = _makeResizeObs(_plotCanvas);
        _startLoop();
      }

      function _startLoop() {
        if (_rafId) cancelAnimationFrame(_rafId);
        function loop() {
          if (document.hidden) { _rafId = requestAnimationFrame(loop); return; }
          if (_geomCanvas && $scope.tab === 'inputs') _drawGeometry(_geomCanvas);
          if (_plotCanvas && $scope.tab === 'plot')   _drawHistoricalPlot(_plotCanvas);
          _rafId = requestAnimationFrame(loop);
        }
        _rafId = requestAnimationFrame(loop);
        _visHandler = function() {
          if (!document.hidden && !_rafId) {
            _rafId = requestAnimationFrame(loop);
          }
        };
        document.addEventListener('visibilitychange', _visHandler);
      }

      $timeout(_initCanvases, 120);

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
      //    Lc ■━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━■ La   (lower bar, lime)
      //
      //  Lines through the bars intersect at the Instant Center (IC).
      //  The anti-squat % = height of AS-line at CoG X / CoG height * 100.
      //  100% reference line: rear contact patch → CoG height at front axle.
      // ─────────────────────────────────────────────────────────
      function _cssVar(name, fallback) {
        var v = getComputedStyle(document.documentElement).getPropertyValue(name).trim();
        return v || fallback;
      }

      function _drawGeometry(canvas) {
        var d   = $scope.data;
        var ctx = canvas.getContext('2d');
        if (!ctx) return;
        var dpr = canvas._dpr  || 1;
        var W   = canvas._logW || canvas.clientWidth  || canvas.width;
        var H   = canvas._logH || canvas.clientHeight || canvas.height;
        if (!W || !H) return;
        ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

        ctx.clearRect(0, 0, W, H);
        ctx.fillStyle = _cssVar('--canvas-bg', '#2A2A2A');
        ctx.fillRect(0, 0, W, H);
        _drawGrid(ctx, W, H);
        ctx.save();
        ctx.fillStyle = 'rgba(18,22,28,0.86)';
        ctx.strokeStyle = 'rgba(255,255,255,0.08)';
        ctx.lineWidth = 1;
        if (ctx.roundRect) {
          ctx.beginPath();
          ctx.roundRect(14, 14, 168, 34, 6);
          ctx.fill();
          ctx.stroke();
        } else {
          ctx.fillRect(14, 14, 168, 34);
          ctx.strokeRect(14, 14, 168, 34);
        }
        ctx.fillStyle = 'rgba(232,238,245,0.82)';
        ctx.font = '600 8px "Segoe UI",sans-serif';
        ctx.textAlign = 'left';
        ctx.fillText('CAD RIGHT-SIDE VIEW', 24, 28);
        ctx.fillStyle = 'rgba(180,186,200,0.48)';
        ctx.font = '7px "Segoe UI",sans-serif';
        ctx.fillText('CHASSIS / LINKS / AXLE / COILOVER', 24, 40);
        ctx.restore();

        if (!d || !d.hasData) {
          ctx.fillStyle = 'rgba(200,200,200,0.30)';
          ctx.font = '11px "Segoe UI",sans-serif';
          ctx.textAlign = 'center';
          ctx.fillText('— waiting for vehicle data —', W / 2, H / 2);
          return;
        }

        // ── side geometry — prefer L, fall back to root fields ──────
        var gPrimary = (d.side === 'R' ? d.sideGeomR : d.sideGeomL) || d.sideGeomL || d.sideGeomR || d;
        var gSecondary = null;
        if (d.sideGeomL && d.sideGeomR) {
          gSecondary = (gPrimary === d.sideGeomL) ? d.sideGeomR : d.sideGeomL;
        }
        var wb = d.wheelbaseIn || 100;
        var rr = d.rearRadiusIn  || 14;
        var fr = d.frontRadiusIn || 12;

        // Collect all points for viewport auto-fit (clamp IC to ±4×wheelbase)
        var pts = [];
        function addP(p) { if (p && p.y != null && p.z != null) pts.push({y: p.y, z: p.z}); }
        addP(gPrimary.Uc); addP(gPrimary.Ua); addP(gPrimary.Lc); addP(gPrimary.La);
        if (gSecondary) { addP(gSecondary.Uc); addP(gSecondary.Ua); addP(gSecondary.Lc); addP(gSecondary.La); }
        addP(d.cg0);
        addP(d.dsFrom);
        addP(d.dsTo);
        if (d.ic && Math.abs(d.ic.y) < wb * 4 && d.ic.z > -rr * 2) addP(d.ic);
        if (gPrimary && gPrimary.Uc && gPrimary.Lc && gPrimary.Ua && gPrimary.La) {
          var mountSpan = Math.max(4, Math.abs(gPrimary.La.z - gPrimary.Ua.z));
          var chassisReach = Math.max(2.5, mountSpan * 0.35);
          var axleReach = Math.max(3.0, mountSpan * 0.46);
          var coilRise = Math.max(10, mountSpan * 1.35);
          addP({ y: Math.max(gPrimary.Uc.y, gPrimary.Lc.y) + chassisReach, z: Math.max(gPrimary.Uc.z, gPrimary.Lc.z) + mountSpan * 0.18 });
          addP({ y: Math.min(gPrimary.Ua.y, gPrimary.La.y) - axleReach, z: Math.max(gPrimary.Ua.z, gPrimary.La.z) + mountSpan * 0.28 });
          addP({ y: Math.min(gPrimary.Ua.y, gPrimary.La.y) - axleReach, z: Math.max(gPrimary.Ua.z, gPrimary.La.z) + coilRise });
        }
        pts.push({y: -rr * 0.6, z: 0});
        pts.push({y: 0,         z: rr * 2.1});
        pts.push({y: wb,        z: 0});
        pts.push({y: wb,        z: fr * 2.1});
        if (!pts.length) return;

        var minY = pts[0].y, maxY = pts[0].y;
        var minZ = pts[0].z, maxZ = pts[0].z;
        for (var i = 1; i < pts.length; i++) {
          if (pts[i].y < minY) minY = pts[i].y;
          if (pts[i].y > maxY) maxY = pts[i].y;
          if (pts[i].z < minZ) minZ = pts[i].z;
          if (pts[i].z > maxZ) maxZ = pts[i].z;
        }
        var padY = (maxY - minY) * 0.10 + rr * 0.4;
        var padZ = (maxZ - minZ) * 0.12 + rr * 0.3;
        minY -= padY; maxY += padY;
        minZ -= padZ; maxZ += padZ + rr * 0.7;  // extra top space for labels

        var spanY  = maxY - minY || 1;
        var spanZ  = maxZ - minZ || 1;
        var scale  = Math.min(W * 0.90 / spanY, H * 0.80 / spanZ);
        var cy     = (minY + maxY) / 2;
        var cz     = (minZ + maxZ) / 2;

        function sc(wy, wz) {
          return {x: W / 2 + (wy - cy) * scale, y: H / 2 - (wz - cz) * scale};
        }

        function line(y1, z1, y2, z2, col, lw, dash) {
          var a = sc(y1, z1), b = sc(y2, z2);
          ctx.save();
          ctx.beginPath(); ctx.moveTo(a.x, a.y); ctx.lineTo(b.x, b.y);
          ctx.strokeStyle = col; ctx.lineWidth = lw || 1;
          if (dash) ctx.setLineDash(dash);
          ctx.stroke();
          ctx.restore();
        }

        function dot(wy, wz, r, fill, strokeCol, lw) {
          var p = sc(wy, wz);
          ctx.beginPath(); ctx.arc(p.x, p.y, r, 0, Math.PI * 2);
          if (fill)      { ctx.fillStyle   = fill;      ctx.fill(); }
          if (strokeCol) { ctx.strokeStyle = strokeCol; ctx.lineWidth = lw || 1; ctx.stroke(); }
        }

        function lbl(wy, wz, text, col, dx, dy) {
          var p = sc(wy, wz);
          ctx.fillStyle = col || 'rgba(180,186,200,0.35)';
          ctx.font = '8.5px "Segoe UI",sans-serif';
          ctx.textAlign = 'left';
          ctx.fillText(text, p.x + (dx || 0), p.y + (dy || 0));
        }

        function linePx(a, b, col, lw, dash, cap) {
          if (!a || !b) return;
          ctx.save();
          ctx.beginPath();
          ctx.moveTo(a.x, a.y);
          ctx.lineTo(b.x, b.y);
          ctx.strokeStyle = col;
          ctx.lineWidth = lw || 1;
          ctx.lineCap = cap || 'butt';
          if (dash) ctx.setLineDash(dash);
          ctx.stroke();
          ctx.restore();
        }

        function tagPx(px, py, text, col, dx, dy) {
          if (!text) return;
          var x = px + (dx || 0);
          var y = py + (dy || 0);
          var padX = 5;
          var boxH = 14;
          ctx.save();
          ctx.font = '8px "Segoe UI",sans-serif';
          ctx.textAlign = 'left';
          var boxW = ctx.measureText(text).width + padX * 2;
          ctx.fillStyle = _cssVar('--cad-label-bg', 'rgba(18,22,28,0.82)');
          ctx.strokeStyle = _cssVar('--cad-label-stroke', 'rgba(255,255,255,0.08)');
          ctx.lineWidth = 1;
          if (ctx.roundRect) {
            ctx.beginPath();
            ctx.roundRect(x, y - boxH + 2, boxW, boxH, 4);
            ctx.fill();
            ctx.stroke();
          } else {
            ctx.fillRect(x, y - boxH + 2, boxW, boxH);
            ctx.strokeRect(x, y - boxH + 2, boxW, boxH);
          }
          ctx.fillStyle = col || _cssVar('--cad-label', 'rgba(232,238,245,0.58)');
          ctx.fillText(text, x + padX, y - 3);
          ctx.restore();
        }

        function tag(wy, wz, text, col, dx, dy) {
          var p = sc(wy, wz);
          tagPx(p.x, p.y, text, col, dx, dy);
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
          ctx.save();
          ctx.beginPath();
          ctx.arc(p.x, p.y, r + (ghost ? 1.5 : 2.5), 0, Math.PI * 2);
          ctx.fillStyle = ghost ? 'rgba(0,0,0,0.12)' : 'rgba(0,0,0,0.22)';
          ctx.fill();
          ctx.beginPath();
          ctx.arc(p.x, p.y, r, 0, Math.PI * 2);
          ctx.fillStyle = shell;
          ctx.fill();
          ctx.strokeStyle = ring;
          ctx.lineWidth = 1;
          ctx.stroke();
          ctx.beginPath();
          ctx.arc(p.x, p.y, Math.max(1.4, r * 0.48), 0, Math.PI * 2);
          ctx.fillStyle = bore;
          ctx.fill();
          if (!ghost && accent) {
            ctx.beginPath();
            ctx.arc(p.x, p.y, Math.max(1.0, r * 0.16), 0, Math.PI * 2);
            ctx.fillStyle = accent;
            ctx.fill();
          }
          ctx.restore();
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
            ghost
              ? 'rgba(255,255,255,0.06)'
              : _cssVar('--cad-centerline', 'rgba(155,164,177,0.34)'),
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

          var sleeveLen = Math.max(bodyInset + 3, bodyW * 1.4);
          var sleeveA2 = offsetPx(bodyA, -seg.ux, -seg.uy, sleeveLen);
          var sleeveB2 = offsetPx(bodyB,  seg.ux,  seg.uy, sleeveLen);
          var bodyGrad = ctx.createLinearGradient(bodyA.x, bodyA.y, bodyB.x, bodyB.y);
          bodyGrad.addColorStop(0.00, _cssVar('--cad-link-edge', '#68707C'));
          bodyGrad.addColorStop(0.18, _cssVar('--cad-link-core', '#A7B1BE'));
          bodyGrad.addColorStop(0.50, _cssVar('--cad-link-face', '#D8E0EA'));
          bodyGrad.addColorStop(0.82, _cssVar('--cad-link-core', '#A7B1BE'));
          bodyGrad.addColorStop(1.00, _cssVar('--cad-link-edge', '#68707C'));

          ctx.save();
          ctx.shadowColor = _cssVar('--cad-link-shadow', 'rgba(0,0,0,0.36)');
          ctx.shadowBlur = 10;
          linePx(bodyA, bodyB, 'rgba(0,0,0,0.34)', bodyW + 3.5, null, 'round');
          ctx.restore();

          linePx(bodyA, bodyB, bodyGrad, bodyW, null, 'round');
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
          var capExt = Math.max(bodyW * 0.58, jointR);
          linePx(
            offsetPx(a, seg.nx, seg.ny, capExt),
            offsetPx(a, -seg.nx, -seg.ny, capExt),
            'rgba(228,234,242,0.40)',
            Math.max(1.4, bodyW * 0.54),
            null,
            'round'
          );
          linePx(
            offsetPx(b, seg.nx, seg.ny, capExt * 0.94),
            offsetPx(b, -seg.nx, -seg.ny, capExt * 0.94),
            'rgba(228,234,242,0.26)',
            Math.max(1.2, bodyW * 0.48),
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

        function circlePx(p, r, fill, stroke, lw) {
          if (!p) return;
          ctx.beginPath();
          ctx.arc(p.x, p.y, r, 0, Math.PI * 2);
          if (fill) {
            ctx.fillStyle = fill;
            ctx.fill();
          }
          if (stroke) {
            ctx.strokeStyle = stroke;
            ctx.lineWidth = lw || 1;
            ctx.stroke();
          }
        }

        function polyFill(points, fill, stroke, lw) {
          if (!points || points.length < 3) return;
          ctx.save();
          ctx.beginPath();
          ctx.moveTo(points[0].x, points[0].y);
          for (var i = 1; i < points.length; i++) ctx.lineTo(points[i].x, points[i].y);
          ctx.closePath();
          if (fill) {
            ctx.fillStyle = fill;
            ctx.fill();
          }
          if (stroke) {
            ctx.strokeStyle = stroke;
            ctx.lineWidth = lw || 1;
            ctx.stroke();
          }
          ctx.restore();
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
          var baseX = outerDir > 0 ? Math.min(uc.x, lc.x) - 1 : Math.max(uc.x, lc.x) + 1;
          var depth = Math.max(16, Math.min(24, span * 0.34));
          var top = topY - span * 0.18;
          var bottom = botY + span * 0.18;
          var mid = (topY + botY) * 0.5;
          function px(offset) { return baseX + outerDir * offset; }

          var minX = Math.min(px(0), px(depth));
          var maxX = Math.max(px(0), px(depth));
          var plateGrad = ctx.createLinearGradient(minX, top, maxX, bottom);
          plateGrad.addColorStop(0, _cssVar('--plate-edge', '#938B82'));
          plateGrad.addColorStop(0.45, _cssVar('--plate-face', '#B1AAA1'));
          plateGrad.addColorStop(1, '#C7C0B7');

          polyFill([
            { x: px(depth), y: top },
            { x: px(6), y: top + 2 },
            { x: px(0), y: uc.y - 8 },
            { x: px(0), y: lc.y + 8 },
            { x: px(6), y: bottom - 2 },
            { x: px(depth), y: bottom }
          ], plateGrad, _cssVar('--plate-edge', '#938B82'), 1.0);

          linePx(
            { x: px(depth - 2), y: top + 4 },
            { x: px(7), y: top + 6 },
            _cssVar('--plate-highlight', 'rgba(255,255,255,0.22)'),
            1.1,
            null,
            'round'
          );

          drawPlateHoleColumn(px(depth * 0.52), uc.y - span * 0.12, lc.y + span * 0.12, 4, 2.4);
          circlePx({ x: uc.x, y: uc.y }, 3.2, _cssVar('--plate-bolt', 'rgba(228,232,238,0.78)'), 'rgba(0,0,0,0.24)', 1);
          circlePx({ x: lc.x, y: lc.y }, 3.2, _cssVar('--plate-bolt', 'rgba(228,232,238,0.78)'), 'rgba(0,0,0,0.24)', 1);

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
          var plateGrad = ctx.createLinearGradient(minX, top, maxX, bottom);
          plateGrad.addColorStop(0, '#C3BCB3');
          plateGrad.addColorStop(0.42, _cssVar('--plate-face', '#B1AAA1'));
          plateGrad.addColorStop(1, _cssVar('--plate-edge', '#938B82'));

          polyFill([
            { x: px(2), y: ua.y - 9 },
            { x: px(11), y: top + 2 },
            { x: px(depth), y: top + 8 },
            { x: px(depth), y: bottom - 8 },
            { x: px(12), y: bottom - 2 },
            { x: px(2), y: la.y + 12 },
            { x: px(0), y: midY + 4 }
          ], plateGrad, _cssVar('--plate-edge', '#938B82'), 1.0);

          circlePx(holePt, holeR + 2, 'rgba(255,255,255,0.05)', null);
          circlePx(holePt, holeR, _cssVar('--plate-hole', 'rgba(28,31,37,0.86)'), 'rgba(255,255,255,0.16)', 1.0);
          circlePx(holePt, holeR * 0.52, 'rgba(210,214,220,0.18)', 'rgba(255,255,255,0.12)', 0.8);

          drawPlateHoleColumn(px(11), ua.y - span * 0.08, la.y + span * 0.08, 4, 2.5);
          drawPlateHoleColumn(px(depth - 5), holePt.y - holeR * 0.56, holePt.y + holeR * 0.68, 4, 2.2);
          circlePx({ x: ua.x, y: ua.y }, 3.2, _cssVar('--plate-bolt', 'rgba(228,232,238,0.78)'), 'rgba(0,0,0,0.24)', 1);
          circlePx({ x: la.x, y: la.y }, 3.2, _cssVar('--plate-bolt', 'rgba(228,232,238,0.78)'), 'rgba(0,0,0,0.24)', 1);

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

        // ── Direction labels ───────────────────────────────────────
        var rearPx  = sc(0,  0);
        var frontPx = sc(wb, 0);
        ctx.fillStyle = 'rgba(180,186,200,0.22)';
        ctx.font = '8px "Segoe UI",sans-serif';
        ctx.textAlign = 'center';
        ctx.letterSpacing = '0.08em';
        ctx.fillText('FRONT', frontPx.x, frontPx.y - 14);
        ctx.fillText('REAR',  rearPx.x,  rearPx.y  - 14);
        ctx.letterSpacing = '0';

        // ── Ground plane with hatch ───────────────────────────────
        line(minY, 0, maxY, 0, 'rgba(180,186,200,0.18)', 1);
        var hatchLeft = Math.min(frontPx.x, rearPx.x);
        var hatchRight = Math.max(frontPx.x, rearPx.x);
        var hStep = Math.max(14, (hatchRight - hatchLeft + 60) / 14);
        ctx.save();
        ctx.strokeStyle = 'rgba(180,186,200,0.06)'; ctx.lineWidth = 0.8;
        for (var hx = hatchLeft - hStep * 3; hx <= hatchRight + hStep * 3; hx += hStep) {
          ctx.beginPath(); ctx.moveTo(hx + 2, rearPx.y + 2); ctx.lineTo(hx - 7, rearPx.y + 11); ctx.stroke();
        }
        ctx.restore();

        // ── 100% anti-squat reference line (faint dashed) ─────────
        // Runs from rear contact patch to [front-axle X, CoG height].
        // If the IC sits on this line → exactly 100% anti-squat.
        if (d.cg0 && wb) {
          line(0, 0, wb, d.cg0.z, 'rgba(94,212,200,0.10)', 1, [6, 8]);
          lbl(wb * 0.70, d.cg0.z * 0.70, '100%', 'rgba(94,212,200,0.35)', 3, -8);
        }

        // ── Anti-squat line from contact patch through IC ──────────
        if (d.ic && Math.abs(d.ic.y) > 0.5) {
          var asSlope = d.ic.z / d.ic.y;
          line(0, 0, maxY, asSlope * maxY, 'rgba(163,255,76,0.18)', 1.2, [9, 7]);
        }

        // ── Rear wheel ─────────────────────────────────────────────
        if (rr > 0) {
          dot(0, rr, rr * scale,        null,                    'rgba(180,186,200,0.22)', 1.2);
          dot(0, rr, rr * scale * 0.88, 'rgba(180,186,200,0.02)', null);
          dot(0, rr, 3,                 'rgba(180,186,200,0.55)', null);
          ctx.fillStyle = 'rgba(180,186,200,0.35)';
          ctx.fillRect(rearPx.x - 5, rearPx.y - 1.5, 10, 3);
        }

        // ── Front wheel ────────────────────────────────────────────
        if (fr > 0) {
          dot(wb, fr, fr * scale, null,                     'rgba(180,186,200,0.14)', 0.8);
          dot(wb, fr, 2.5,        'rgba(180,186,200,0.40)', null);
        }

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
        var chassisPlate = drawChassisPlate(primaryUcPx, primaryLcPx, chassisOuterDir);
        var axlePlate = drawAxlePlate(primaryUaPx, primaryLaPx, pinionPx, axleOuterDir);
        drawCoiloverFromPlate(axlePlate, primaryUaPx, primaryLaPx);

        // ── Secondary side bars (dimmed) ───────────────────────────
        function drawDim(g) {
          if (!g || !g.Uc || !g.Ua || !g.Lc || !g.La) return;
          var lcG = sc(g.Lc.y, g.Lc.z), laG = sc(g.La.y, g.La.z);
          var ucG = sc(g.Uc.y, g.Uc.z), uaG = sc(g.Ua.y, g.Ua.z);
          var ghostLenPx = Math.min(segInfo(lcG, laG).len, segInfo(ucG, uaG).len);
          var ghostBodyW = Math.max(2.2, Math.min(3.8, ghostLenPx * 0.028));
          drawCadLinkPx(lcG, laG, { ghost: true, bodyW: ghostBodyW });
          drawCadLinkPx(ucG, uaG, { ghost: true, bodyW: ghostBodyW * 0.90 });
        }
        if (gSecondary) {
          var _ep1 = sc(gPrimary.Lc.y, gPrimary.Lc.z);
          var _ep2 = sc(gSecondary.Lc.y, gSecondary.Lc.z);
          if (Math.abs(_ep1.x - _ep2.x) > 4 || Math.abs(_ep1.y - _ep2.y) > 4) drawDim(gSecondary);
        }

        // ── Primary side bars — X-ray white look ────────────────────
        // Both bars rendered as bright white with soft radiographic glow
        function drawPrimary(g) {
          if (!g || !g.Uc || !g.Ua || !g.Lc || !g.La) return;
          var lcP = sc(g.Lc.y, g.Lc.z);
          var laP = sc(g.La.y, g.La.z);
          var ucP = sc(g.Uc.y, g.Uc.z);
          var uaP = sc(g.Ua.y, g.Ua.z);
          var linkLenPx = Math.min(segInfo(lcP, laP).len, segInfo(ucP, uaP).len);
          var barBodyW = Math.max(2.8, Math.min(4.4, linkLenPx * 0.032));
          var barJointR = Math.max(2.4, Math.min(3.3, barBodyW * 0.72));

          // IC extension dashes — shows where bar lines converge (use per-side IC when available)
          var sideIc = (g.ic && g.ic.y != null) ? g.ic : d.ic;
          if (sideIc) {
            var icPt = sc(sideIc.y, sideIc.z);
            ctx.save();
            ctx.setLineDash([4, 8]); ctx.strokeStyle = 'rgba(220,226,234,0.10)'; ctx.lineWidth = 0.8;
            ctx.beginPath(); ctx.moveTo(laP.x, laP.y); ctx.lineTo(icPt.x, icPt.y); ctx.stroke();
            ctx.beginPath(); ctx.moveTo(uaP.x, uaP.y); ctx.lineTo(icPt.x, icPt.y); ctx.stroke();
            ctx.restore();
          }

          // Lower bar — x-ray with outer glow
          drawCadLinkPx(lcP, laP, {
            bodyW: barBodyW,
            jointR: barJointR,
            accent: _cssVar('--accent', '#A3FF4C'),
            label: g.lowerDeg != null ? parseFloat(g.lowerDeg).toFixed(1) + '\u00b0' : null
          });

          // Upper bar — slightly thinner x-ray
          drawCadLinkPx(ucP, uaP, {
            bodyW: Math.max(2.5, barBodyW * 0.90),
            jointR: Math.max(2.2, barJointR * 0.94),
            accent: _cssVar('--cyan', '#5ED4C8'),
            label: g.upperDeg != null ? parseFloat(g.upperDeg).toFixed(1) + '\u00b0' : null
          });

          // Endpoint labels: c = chassis, a = axle
          tag(g.Lc.y, g.Lc.z, 'Lc', _cssVar('--cad-label', 'rgba(232,238,245,0.58)'), -26, -10);
          tag(g.La.y, g.La.z, 'La', _cssVar('--cad-label', 'rgba(232,238,245,0.58)'), 10, 16);
          tag(g.Uc.y, g.Uc.z, 'Uc', _cssVar('--cad-label', 'rgba(232,238,245,0.58)'), -26, -10);
          tag(g.Ua.y, g.Ua.z, 'Ua', _cssVar('--cad-label', 'rgba(232,238,245,0.58)'), 10, 16);
        }
        drawPrimary(gPrimary);

        // ── Driveshaft ─────────────────────────────────────────────
        if (d.dsFrom && d.dsTo) {
          line(d.dsFrom.y, d.dsFrom.z, d.dsTo.y, d.dsTo.z, 'rgba(40,44,56,0.85)',    4.5);
          line(d.dsFrom.y, d.dsFrom.z, d.dsTo.y, d.dsTo.z, 'rgba(140,146,160,0.40)', 1.5);
          dot(d.dsFrom.y, d.dsFrom.z, 2.5, 'rgba(140,146,160,0.55)', null);
          dot(d.dsTo.y,   d.dsTo.z,   2.5, 'rgba(140,146,160,0.55)', null);
        }

        // ── Instant Center ─────────────────────────────────────────
        if (d.ic) {
          var icVis = (d.ic.y >= minY && d.ic.y <= maxY && d.ic.z >= minZ && d.ic.z <= maxZ);
          if (icVis) {
            ctx.save();
            ctx.shadowColor = 'rgba(94,212,200,0.30)'; ctx.shadowBlur = 16;
            dot(d.ic.y, d.ic.z, 6, null, 'rgba(94,212,200,0.55)', 1.2);
            ctx.restore();
            dot(d.ic.y, d.ic.z, 2.5, '#5ED4C8', null);
            lbl(d.ic.y, d.ic.z, 'IC', 'rgba(94,212,200,0.65)', 8, -12);
          }
        }

        // ── Center of Gravity ──────────────────────────────────────
        if (d.cg0) {
          line(d.cg0.y, 0, d.cg0.y, d.cg0.z, 'rgba(180,186,200,0.08)', 0.8, [3, 6]);
          dot(d.cg0.y, d.cg0.z, 7,   null,                     'rgba(180,186,200,0.20)', 1.2);
          dot(d.cg0.y, d.cg0.z, 2.5, 'rgba(220,224,234,0.70)', null);
          var cgPx = sc(d.cg0.y, d.cg0.z);
          ctx.strokeStyle = 'rgba(180,186,200,0.18)'; ctx.lineWidth = 0.8;
          ctx.beginPath(); ctx.moveTo(cgPx.x-12, cgPx.y); ctx.lineTo(cgPx.x-9,  cgPx.y); ctx.stroke();
          ctx.beginPath(); ctx.moveTo(cgPx.x+9,  cgPx.y); ctx.lineTo(cgPx.x+12, cgPx.y); ctx.stroke();
          ctx.beginPath(); ctx.moveTo(cgPx.x, cgPx.y-12); ctx.lineTo(cgPx.x, cgPx.y-9);  ctx.stroke();
          ctx.beginPath(); ctx.moveTo(cgPx.x, cgPx.y+9);  ctx.lineTo(cgPx.x, cgPx.y+12); ctx.stroke();
          lbl(d.cg0.y, d.cg0.z, 'CoG', 'rgba(180,186,200,0.45)', 10, -12);
        }

        // ── HUD overlay (bottom-right) ─────────────────────────────
        var hudW = 148, hudH = 56;
        var hudX = W - hudW - 12, hudY = H - hudH - 12;
        // Glass background
        ctx.save();
        ctx.fillStyle = _cssVar('--canvas-hud', 'rgba(30,30,30,0.90)');
        if (ctx.roundRect) { ctx.beginPath(); ctx.roundRect(hudX, hudY, hudW, hudH, 6); ctx.fill(); }
        else                { ctx.fillRect(hudX, hudY, hudW, hudH); }
        // Subtle border
        ctx.strokeStyle = 'rgba(255,255,255,0.06)'; ctx.lineWidth = 1;
        if (ctx.roundRect) { ctx.beginPath(); ctx.roundRect(hudX, hudY, hudW, hudH, 6); ctx.stroke(); }
        else                { ctx.strokeRect(hudX, hudY, hudW, hudH); }
        // Top edge glow
        ctx.strokeStyle = 'rgba(163,255,76,0.12)'; ctx.lineWidth = 1;
        ctx.beginPath(); ctx.moveTo(hudX + 12, hudY); ctx.lineTo(hudX + hudW - 12, hudY); ctx.stroke();
        ctx.restore();
        ctx.textAlign = 'right';
        ctx.font = 'bold 22px "Segoe UI",sans-serif';
        if ($scope.hasNum(d.antiSquatPct)) {
          ctx.save();
          ctx.shadowColor = 'rgba(163,255,76,0.30)'; ctx.shadowBlur = 12;
          ctx.fillStyle = '#A3FF4C';
          ctx.fillText($scope.fmt0(d.antiSquatPct) + '%', hudX + hudW - 10, hudY + 28);
          ctx.restore();
        } else {
          ctx.fillStyle = 'rgba(180,186,200,0.20)';
          ctx.fillText('\u2014', hudX + hudW - 10, hudY + 28);
        }
        ctx.font = '7.5px "Segoe UI",sans-serif';
        ctx.fillStyle = 'rgba(180,186,200,0.40)';
        ctx.fillText('ANTI-SQUAT',                            hudX + hudW - 10, hudY + 40);
        ctx.fillText('IC \u00b7 ' + $scope.fmtLen(d.icLengthIn), hudX + hudW - 10, hudY + 52);
      }

      // ─────────────────────────────────────────────
      // GRID HELPER
      // ─────────────────────────────────────────────
      function _drawGrid(ctx, W, H) {
        var step = 32;
        ctx.strokeStyle = _cssVar('--canvas-grid', 'rgba(255,255,255,0.04)');
        ctx.lineWidth = 0.5;
        for (var x = 0; x < W; x += step) { ctx.beginPath(); ctx.moveTo(x,0); ctx.lineTo(x,H); ctx.stroke(); }
        for (var y = 0; y < H; y += step) { ctx.beginPath(); ctx.moveTo(0,y); ctx.lineTo(W,y); ctx.stroke(); }
      }

      // ─────────────────────────────────────────────
      // HISTORICAL PLOT CANVAS
      // ─────────────────────────────────────────────
      var _plotHistory = [];
      var MAX_HIST = 400;

      function _feedHistory(d) {
        _plotHistory.push({
          t:         Date.now(),
          antiSquat: d.antiSquatPct,
          icLen:     d.icLengthIn,
          pinion:    d.pinionAngleDeg,
          pitch:     d.pitchDeg,
        });
        if (_plotHistory.length > MAX_HIST) _plotHistory.shift();
      }

      function _drawHistoricalPlot(canvas) {
        var ctx = canvas.getContext('2d');
        if (!ctx) return;
        var dpr = canvas._dpr  || 1;
        var W   = canvas._logW || canvas.clientWidth  || canvas.width;
        var H   = canvas._logH || canvas.clientHeight || canvas.height;
        if (!W || !H) return;
        ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

        ctx.clearRect(0, 0, W, H);
        ctx.fillStyle = _cssVar('--canvas-bg', '#2A2A2A');
        ctx.fillRect(0, 0, W, H);

        var bgGrad = ctx.createLinearGradient(0, 0, 0, H);
        bgGrad.addColorStop(0, 'rgba(255,255,255,0.015)');
        bgGrad.addColorStop(1, 'rgba(0,0,0,0.08)');
        ctx.fillStyle = bgGrad;
        ctx.fillRect(0, 0, W, H);

        var enabledChs = $scope.plotChannels.filter(function(c) { return c.enabled; });

        if (_plotHistory.length < 2) {
        ctx.fillStyle = 'rgba(200,200,200,0.30)';
        ctx.font = '11px "Segoe UI",sans-serif';
          ctx.textAlign = 'center';
          ctx.fillText('Collecting data\u2026', W / 2, H / 2);
          return;
        }

        var pad = { t: 30, r: 16, b: 30, l: 50 };
        var pw = W - pad.l - pad.r;
        var ph = H - pad.t - pad.b;
        var n  = _plotHistory.length;

        ctx.save();
        ctx.strokeStyle = 'rgba(255,255,255,0.035)';
        ctx.lineWidth = 1;
        for (var gy = 0; gy <= 4; gy++) {
          var yy = pad.t + (gy / 4) * ph;
          ctx.beginPath(); ctx.moveTo(pad.l, yy); ctx.lineTo(pad.l + pw, yy); ctx.stroke();
        }
        for (var gx = 0; gx <= 6; gx++) {
          var xx = pad.l + (gx / 6) * pw;
          ctx.beginPath(); ctx.moveTo(xx, pad.t); ctx.lineTo(xx, pad.t + ph); ctx.stroke();
        }
        ctx.restore();

        enabledChs.forEach(function(ch, ci) {
          var vals = _plotHistory.map(function(r) { return r[ch.key]; })
                                  .filter(function(v) { return v != null && !isNaN(v); });
          if (!vals.length) return;

          var mn = Math.min.apply(null, vals);
          var mx = Math.max.apply(null, vals);
          var rng = mx - mn || 1;
          mn -= rng * 0.08; mx += rng * 0.08; rng = mx - mn;

          ctx.fillStyle = 'rgba(220,224,232,0.45)';
          ctx.font = '8px "Segoe UI",system-ui,sans-serif';
          ctx.textAlign = 'right';
          ctx.fillText(mx.toFixed(1), pad.l - 4, pad.t + 8);
          ctx.fillText(mn.toFixed(1), pad.l - 4, pad.t + ph);

          ctx.save();
          ctx.beginPath();
          ctx.rect(pad.l, pad.t, pw, ph);
          ctx.clip();

          var areaDone = false;
          for (var j = 0; j < n; j++) {
            var av = _plotHistory[j][ch.key];
            if (av == null || isNaN(av)) { areaDone = true; continue; }
            var ax = pad.l + (j / (n - 1)) * pw;
            var ay = pad.t + ph - ((av - mn) / rng) * ph;
            if (!areaDone) {
              ctx.beginPath();
              ctx.moveTo(ax, pad.t + ph);
              for (var k = j; k < n; k++) {
                var fv = _plotHistory[k][ch.key];
                if (fv == null || isNaN(fv)) break;
                var fx = pad.l + (k / (n - 1)) * pw;
                var fy = pad.t + ph - ((fv - mn) / rng) * ph;
                ctx.lineTo(fx, fy);
                ax = fx;
              }
              ctx.lineTo(ax, pad.t + ph);
              ctx.closePath();
              var fill = ctx.createLinearGradient(0, pad.t, 0, pad.t + ph);
              fill.addColorStop(0, ch._colorFade || 'rgba(255,255,255,0.12)');
              fill.addColorStop(1, 'rgba(255,255,255,0.01)');
              ctx.fillStyle = fill;
              ctx.fill();
              areaDone = true;
            }
          }

          ctx.beginPath();
          var first = true;
          for (var i = 0; i < n; i++) {
            var v = _plotHistory[i][ch.key];
            if (v == null || isNaN(v)) { first = true; continue; }
            var px = pad.l + (i / (n - 1)) * pw;
            var py = pad.t + ph - ((v - mn) / rng) * ph;
            if (first) { ctx.moveTo(px, py); first = false; }
            else        { ctx.lineTo(px, py); }
          }

          ctx.shadowColor = ch.color;
          ctx.shadowBlur  = ci === 0 ? 14 : 10;
          ctx.strokeStyle = ch.color;
          ctx.lineWidth   = ci === 0 ? 2.1 : 1.7;
          ctx.stroke();
          ctx.restore();

          ctx.fillStyle = ch.color;
          ctx.font = '8px "Segoe UI",system-ui,sans-serif';
          ctx.textAlign = 'left';
          ctx.fillText(ch.label.toUpperCase(), pad.l + 8 + ci * 94, pad.t - 8);
        });

        if (_plotHistory.length) {
          var last = _plotHistory[_plotHistory.length - 1];
          ctx.textAlign = 'right';
          ctx.font = 'bold 10px "Segoe UI",system-ui,sans-serif';
          enabledChs.forEach(function(ch) {
            var v = last[ch.key];
            if (v != null && !isNaN(v)) {
              var vals2 = _plotHistory.map(function(r){ return r[ch.key]; });
              var mn2 = Math.min.apply(null, vals2.filter(function(x){ return x!=null; }));
              var mx2 = Math.max.apply(null, vals2.filter(function(x){ return x!=null; }));
              var rng2 = mx2 - mn2 || 1;
              mn2 -= rng2*0.08; mx2 += rng2*0.08; rng2 = mx2-mn2;
              var dotY = pad.t + ph - ((v - mn2) / rng2) * ph;
              ctx.save();
              ctx.shadowColor = ch.color;
              ctx.shadowBlur = 10;
              ctx.beginPath();
              ctx.arc(pad.l + pw, dotY, 3.5, 0, Math.PI*2);
              ctx.fillStyle = ch.color;
              ctx.fill();
              ctx.restore();

              ctx.fillStyle = ch.color;
              ctx.font = '7px "Segoe UI",system-ui,sans-serif';
              ctx.textAlign = 'left';
              ctx.fillText(ch.label.toUpperCase(), pad.l + pw - 72, dotY - 6);
            }
          });
        }

        ctx.strokeStyle = 'rgba(255,255,255,0.12)';
        ctx.lineWidth   = 1;
        ctx.beginPath();
        ctx.moveTo(pad.l, pad.t);
        ctx.lineTo(pad.l, pad.t + ph);
        ctx.lineTo(pad.l + pw, pad.t + ph);
        ctx.stroke();

        ctx.fillStyle = 'rgba(180,186,196,0.36)';
        ctx.font = '7px "Segoe UI",system-ui,sans-serif';
        ctx.textAlign = 'left';
        ctx.fillText('TIME', pad.l, pad.t + ph + 18);
        ctx.textAlign = 'right';
        ctx.fillText('VALUE', pad.l - 6, pad.t - 10);
      }

    }] // end controller
  }; // end return
}]); // end directive
