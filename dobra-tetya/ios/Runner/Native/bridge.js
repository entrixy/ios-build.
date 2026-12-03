(function () {
  'use strict';
  // Injected at document start, main frame only; native verifies frame origin again.
  if (window.top !== window || location.protocol !== 'https:' ||
      !['app.xn--80abi4blna6hcs.xn--p1ai', 'xn--80abi4blna6hcs.xn--p1ai'].includes(location.hostname) ||
      (location.port && location.port !== '443')) return;
  const send = function (channel, payload) {
    window.webkit.messageHandlers[channel].postMessage(JSON.stringify(payload));
  };
  ['DobraTeyaGeo', 'DobraTeyaService', 'DobraTeyaSound'].forEach(function (name) {
    Object.defineProperty(window, name, {value: Object.freeze({postMessage: function (value) {
      window.webkit.messageHandlers[name].postMessage(value);
    }}), configurable: false, writable: false});
  });
  window.DobraTetya = {
    platform: 'ios', version: '__APP_VERSION__', fcmToken: null,
    capabilities: Object.freeze({foregroundLocation: true, backgroundLocation: false,
      push: false, customNotificationSound: false}),
    startGeoTracking: function (interval) { send('DobraTeyaGeo', {action: 'start', interval: interval || 30}); },
    stopGeoTracking: function () { send('DobraTeyaGeo', {action: 'stop'}); },
    getPosition: function () { send('DobraTeyaGeo', {action: 'getPosition'}); },
    openGeoSettings: function () { send('DobraTeyaGeo', {action: 'settings'}); },
    getGeoStatus: function () { send('DobraTeyaGeo', {action: 'status'}); },
    requestGeoPermission: function () { send('DobraTeyaGeo', {action: 'requestPermission'}); },
    getLogs: function () { send('DobraTeyaGeo', {action: 'getLogs'}); },
    // A refresh hint only: native must never use this as authentication.
    setUserId: function (uid) { send('DobraTeyaGeo', {action: 'setUserId', user_id: uid}); },
    startService: function (opts) { send('DobraTeyaService', Object.assign({}, opts || {}, {action: 'start'})); },
    stopService: function () { send('DobraTeyaService', {action: 'stop'}); },
    setNotificationSound: function (id, url) { send('DobraTeyaSound', {action: 'download', sound_id: id, url: url}); }
  };
  const ready = function () { window.dispatchEvent(new Event('DobraTeyaReady')); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', ready, {once: true});
  else ready();
}());
