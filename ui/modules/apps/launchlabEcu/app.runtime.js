// Author: DankeQT
/* global angular, bngApi, guihooks */
'use strict';

var _flEcuTplUrl = '/ui/modules/apps/launchlabEcu/app.html?v=' + Date.now();

angular.module('beamng.apps').directive('launchlabEcu', ['$timeout', '$templateCache', function ($timeout, $templateCache) {

  var RPM_STEPS = [500,750,1000,1250,1500,1750,2000,2500,3000,3500,4000,4500,5000,5500,6000,6500,7000,7500,8000];
  var DEG_MIN = -40, DEG_MAX = 10;

  function degToMult(deg) {
    if (deg < 0) { var r = -deg; return Math.max(0, 1 - r*0.015 - r*r*0.0003); }
    return Math.max(0, 1 + deg*0.012 - deg*deg*0.003);
  }
  function effDeg(bd, trim) { var d = bd+trim; return d<DEG_MIN?DEG_MIN:d>DEG_MAX?DEG_MAX:d; }
  function effPct(bd, trim) { return Math.round(degToMult(effDeg(bd, trim))*100); }

  var CA='#FF9843', CA_A='rgba(255,152,67,0.18)', CA_F='rgba(255,152,67,0)', CG='rgba(255,255,255,0.06)', CGH='rgba(255,255,255,0.10)', CT='rgba(130,138,158,0.55)', CL='#66bb6a';

  return {
    restrict: 'EA',
    replace: true,
    scope: true,
    templateUrl: function () { return _flEcuTplUrl; },

    controller: ['$scope', '$element', function ($scope, $element) {

      $scope.tab         = 'graph';
      $scope.enabled     = false;
      $scope.globalTrim  = 0;
      $scope.ecuState    = { engineFound: false, engineName: null, maxTorqueNm: null };
      $scope.currentRPM  = null;
      $scope.hoverRPM    = null;
      $scope.justApplied = false;
      $scope.bands       = RPM_STEPS.map(function (r) { return { rpm: r, degrees: 0 }; });

      var _cv=null, _ctx=null, _raf=null, _dirty=true, _drag=null, _hov=null;

      function _initCanvas() {
        _cv = $element[0].querySelector('#ecu-timing-canvas');
        if (!_cv) { $timeout(_initCanvas, 150); return; }
        _ctx = _cv.getContext('2d');
        if (_raf) return;
        (function tick() { _raf=requestAnimationFrame(tick); if(!_dirty)return; _dirty=false; _draw(); }());
      }
      $timeout(_initCanvas, 100);

      function _draw() {
        if (!_cv||!_ctx) return;
        var W=_cv.offsetWidth, H=_cv.offsetHeight;
        if (!W||!H) return;
        _cv.width=W; _cv.height=H;
        var c=_ctx, tr=+$scope.globalTrim||0;
        var PL=44,PR=14,PT=14,PB=30,cw=W-PL-PR,ch=H-PT-PB,PX=105,PN=55;
        function rx(r){return PL+(r-500)/(8000-500)*cw;}
        function py(p){return PT+ch-(p-PN)/(PX-PN)*ch;}
        c.fillStyle='#1a1a1a'; c.fillRect(0,0,W,H);
        c.textBaseline='middle'; c.textAlign='right'; c.font='9px "Segoe UI",sans-serif';
        for(var p=60;p<=100;p+=10){var yg=py(p);c.beginPath();c.moveTo(PL,yg);c.lineTo(W-PR,yg);c.strokeStyle=p===100?CGH:CG;c.lineWidth=p===100?1.2:0.75;c.stroke();c.fillStyle=CT;c.fillText(p+'%',PL-4,yg);}
        c.textBaseline='top'; c.textAlign='center';
        [1e3,2e3,3e3,4e3,5e3,6e3,7e3,8e3].forEach(function(r){var xg=rx(r);c.beginPath();c.moveTo(xg,PT);c.lineTo(xg,H-PB);c.strokeStyle=CG;c.lineWidth=0.7;c.stroke();c.fillStyle=CT;c.fillText(r/1e3+'k',xg,H-PB+4);});
        var gr=c.createLinearGradient(0,PT,0,H-PB);gr.addColorStop(0,CA_A);gr.addColorStop(1,CA_F);
        c.beginPath();c.moveTo(rx(500),py(100));
        $scope.bands.forEach(function(b){c.lineTo(rx(b.rpm),py(effPct(b.degrees,tr)));});
        c.lineTo(rx(8000),py(100));c.closePath();c.fillStyle=gr;c.fill();
        c.beginPath();
        $scope.bands.forEach(function(b,i){var x=rx(b.rpm),y=py(effPct(b.degrees,tr));if(!i)c.moveTo(x,y);else c.lineTo(x,y);});
        c.strokeStyle=CA;c.lineWidth=2;c.lineJoin='round';c.stroke();
        $scope.bands.forEach(function(b,i){var x=rx(b.rpm),y=py(effPct(b.degrees,tr)),h=_hov===i;c.beginPath();c.arc(x,y,h?6:4,0,Math.PI*2);c.fillStyle=h?'rgba(255,152,67,0.3)':'rgba(0,0,0,0.45)';c.fill();c.strokeStyle=h?'#FFB060':CA;c.lineWidth=h?2:1.5;c.stroke();});
        if($scope.currentRPM!=null){var lx=rx($scope.currentRPM);if(lx>=PL&&lx<=W-PR){c.save();c.beginPath();c.moveTo(lx,PT);c.lineTo(lx,H-PB);c.strokeStyle=CL;c.lineWidth=1.5;c.setLineDash([4,3]);c.globalAlpha=0.7;c.stroke();c.restore();}}
        if(_hov!=null){var hx=rx($scope.bands[_hov].rpm);c.beginPath();c.moveTo(hx,PT);c.lineTo(hx,H-PB);c.strokeStyle='rgba(255,152,67,0.25)';c.lineWidth=1;c.stroke();}
      }

      $scope.redrawCanvas = function () { _dirty=true; };

      function bFromX(cx){var cw2=(_cv?_cv.width:600)-58,rpm=500+(cx-44)/cw2*(8000-500),best=-1,bd=1e9;$scope.bands.forEach(function(b,i){var d=Math.abs(b.rpm-rpm);if(d<bd){bd=d;best=i;}});return best;}
      function toC(e){var r=_cv.getBoundingClientRect(),sx=_cv.width/r.width,sy=_cv.height/r.height;return{x:(e.clientX-r.left)*sx,y:(e.clientY-r.top)*sy};}

      $scope.onCanvasMouseDown=function(e){if(!_cv)return;var p=toC(e),i=bFromX(p.x);if(i<0)return;_drag={i:i,sy:p.y,sd:$scope.bands[i].degrees};e.preventDefault();};
      $scope.onCanvasMouseMove=function(e){if(!_cv)return;var p=toC(e),n=bFromX(p.x);if(_hov!==n){_hov=n;_dirty=true;$scope.hoverRPM=n>=0?$scope.bands[n].rpm+' rpm':null;}if(!_drag)return;var nd=Math.max(DEG_MIN,Math.min(DEG_MAX,Math.round(_drag.sd-(p.y-_drag.sy)*0.3)));$scope.bands[_drag.i].degrees=nd;_dirty=true;if(!$scope.$$phase)$scope.$digest();};
      $scope.onCanvasMouseUp=function(){_drag=null;_dirty=true;};
      $scope.onCanvasMouseLeave=function(){_drag=null;_hov=null;$scope.hoverRPM=null;_dirty=true;};

      $scope.ecuChipLabel=function(){return !$scope.enabled?'DISABLED':(!$scope.ecuState||!$scope.ecuState.engineFound)?'NO ENGINE':'ACTIVE';};
      $scope.trimLabel=function(){var t=+$scope.globalTrim||0;return(t>=0?'+':'')+t+'deg';};

      function iDeg(rpm){if(rpm<=500)return $scope.bands[0].degrees;if(rpm>=8000)return $scope.bands[$scope.bands.length-1].degrees;for(var i=0;i<$scope.bands.length-1;i++){var a=$scope.bands[i],b=$scope.bands[i+1];if(rpm>=a.rpm&&rpm<=b.rpm)return a.degrees+(rpm-a.rpm)/(b.rpm-a.rpm)*(b.degrees-a.degrees);}return 0;}
      function nearIdx(rpm){var best=0,bd=1e9;$scope.bands.forEach(function(b,i){var d=Math.abs(b.rpm-rpm);if(d<bd){bd=d;best=i;}});return best;}

      $scope.liveEffLabel=function(){if($scope.currentRPM==null)return '--';return effPct(iDeg($scope.currentRPM)-(+$scope.globalTrim||0),+$scope.globalTrim||0)+'%';};
      $scope.liveDegLabel=function(){if($scope.currentRPM==null)return '';var d=Math.max(DEG_MIN,Math.min(DEG_MAX,Math.round(iDeg($scope.currentRPM))));return(d>=0?'+':'')+d+'deg @ '+Math.round($scope.currentRPM)+' rpm';};
      $scope.trimEffPct=function(){return Math.round(degToMult(+$scope.globalTrim||0)*100);};
      $scope.minEffPct=function(){var t=+$scope.globalTrim||0,m=100;$scope.bands.forEach(function(b){var e=effPct(b.degrees,t);if(e<m)m=e;});return m;};
      $scope.maxEffPct=function(){return 100;};
      $scope.getCellBarStyle=function(b){return{height:Math.max(1,effPct(b.degrees,+$scope.globalTrim||0))+'%',background:b.degrees<0?CA:'rgba(77,208,225,0.55)'};};
      $scope.cellEffLabel=function(b){return effPct(b.degrees,+$scope.globalTrim||0)+'%';};
      $scope.isActiveBand=function(i){return $scope.currentRPM!=null&&nearIdx($scope.currentRPM)===i;};

      $scope.applyTiming=function(){var pl={enabled:$scope.enabled,globalTrim:+$scope.globalTrim||0,timingTable:$scope.bands.map(function(b){return{rpm:b.rpm,degrees:b.degrees};})};$scope.justApplied=true;_dirty=true;try{bngApi.engineLua('extensions.launchlab.applyEcuTiming('+JSON.stringify(JSON.stringify(pl))+')');}catch(e){}$timeout(function(){$scope.justApplied=false;},1600);};
      $scope.resetTiming=function(){$scope.bands.forEach(function(b){b.degrees=0;});$scope.globalTrim=0;bngApi.engineLua('extensions.launchlab.resetEcuTiming()');$scope.justApplied=false;_dirty=true;};
      $scope.setFlatZero=function(){$scope.bands.forEach(function(b){b.degrees=0;});_dirty=true;};
      $scope.presetMildRetard=function(){var m={500:-2,750:-2,1000:-2,1250:-3,1500:-3,1750:-4,2000:-5,2500:-6,3000:-7,3500:-8,4000:-10,4500:-12,5000:-14,5500:-16,6000:-18,6500:-20,7000:-22,7500:-24,8000:-24};$scope.bands.forEach(function(b){b.degrees=m[b.rpm]!==undefined?m[b.rpm]:0;});_dirty=true;};
      $scope.presetLaunchRetard=function(){var m={500:-20,750:-22,1000:-22,1250:-20,1500:-18,1750:-14,2000:-10,2500:-6,3000:-4,3500:-3,4000:-2,4500:-2,5000:-2,5500:-2,6000:-2,6500:-2,7000:-2,7500:-2,8000:-2};$scope.bands.forEach(function(b){b.degrees=m[b.rpm]!==undefined?m[b.rpm]:0;});_dirty=true;};

      var _h1=guihooks.on('onLaunchlabEcuState',function(d){$timeout(function(){if(d)$scope.ecuState=d;_dirty=true;},0);});
      var _h2=guihooks.on('onLaunchlabData',function(d){if(!d)return;$timeout(function(){if(d.engineRPM!=null)$scope.currentRPM=d.engineRPM;else if(d.wheelRPM!=null)$scope.currentRPM=d.wheelRPM;_dirty=true;},0);});

      bngApi.engineLua('extensions.launchlab.requestEcuState()');

      $scope.$on('$destroy',function(){if(_h1)_h1();if(_h2)_h2();if(_raf){cancelAnimationFrame(_raf);_raf=null;}});
    }]
  };
}]);
