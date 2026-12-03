const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const script = fs.readFileSync('ios/Runner/Native/bridge.js', 'utf8').replace('__APP_VERSION__', '1.1.44');
function load(host = 'app.xn--80abi4blna6hcs.xn--p1ai', opts = {}) {
  const calls = [], events = [];
  const window = {dispatchEvent: e => events.push(e.type), webkit: {messageHandlers: {}}};
  window.top = opts.iframe ? {} : window;
  for (const name of ['DobraTeyaGeo', 'DobraTeyaService', 'DobraTeyaSound']) {
    window.webkit.messageHandlers[name] = {postMessage: raw => calls.push([name, JSON.parse(raw)])};
  }
  let onReady;
  const document = {readyState: opts.loading ? 'loading' : 'complete', addEventListener: (name, fn) => {onReady = fn;}};
  vm.runInNewContext(script, {window, document, location: {protocol: opts.protocol || 'https:', hostname: host, port: opts.port || ''}, Event: class {constructor(type) {this.type=type;}}});
  return {window, calls, events, ready: () => onReady()};
}
for (const host of ['app.xn--80abi4blna6hcs.xn--p1ai', 'xn--80abi4blna6hcs.xn--p1ai']) {
  const x=load(host, {loading: true});
  assert.equal(x.window.DobraTetya.platform, 'ios');
  assert.equal(x.window.DobraTetya.capabilities.backgroundLocation, false);
  assert.equal(x.window.DobraTetya.capabilities.push, false);
  assert.deepEqual(x.events, []); x.ready();
  assert.deepEqual(x.events, ['DobraTeyaReady']);
  const b=x.window.DobraTetya;
  b.startGeoTracking(12); b.stopGeoTracking(); b.getPosition(); b.getGeoStatus();
  b.requestGeoPermission(); b.getLogs(); b.setUserId(123);
  b.startService({trip_id: 9, action: 'forged'}); b.stopService(); b.setNotificationSound('id', 'https://evil.test/file');
  assert.deepEqual(x.calls.map(c=>c[1].action), ['start','stop','getPosition','status','requestPermission','getLogs','setUserId','start','stop','download']);
  assert.equal(x.calls[7][1].trip_id, 9);
  assert.equal(b.fcmToken, null);
  b.openGeoSettings();
  assert.equal(x.calls.at(-1)[1].action, 'settings');
}
for (const [host, opts] of [
  ['app.xn--80abi4blna6hcs.xn--p1ai.evil.test', {}], ['evil.test', {}], ['bot.tyotya.ru', {}],
  ['app.xn--80abi4blna6hcs.xn--p1ai', {protocol:'http:'}],
  ['app.xn--80abi4blna6hcs.xn--p1ai', {port:'8443'}],
  ['app.xn--80abi4blna6hcs.xn--p1ai', {iframe:true}],
]) {
  const x=load(host, opts); assert.equal(x.window.DobraTetya, undefined); assert.equal(x.calls.length, 0);
}
console.log('Bridge contract/origin tests passed (two app origins, six denied contexts).');
