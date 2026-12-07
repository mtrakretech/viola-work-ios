const { test } = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../native/bridge.js'), 'utf8');

function load(haptics) {
  const values = new Map();
  const window = {
    Capacitor: { Plugins: { Haptics: haptics } },
    localStorage: { getItem: key => values.get(key) ?? null, setItem: (key, value) => values.set(key, value) },
    addEventListener() {},
  };
  const context = vm.createContext({ window, navigator: {}, document: { addEventListener() {} }, location: { origin: 'https://workspace.violakrd.com' }, console });
  vm.runInContext(source, context);
  return { window, context };
}

test('each tab request makes exactly one light native impact, including after reinjection', async () => {
  const calls = [];
  const { window, context } = load({ impact: async options => calls.push(options.style) });
  await window.violaTabHaptic();
  vm.runInContext(source, context);
  await window.violaTabHaptic();
  assert.deepEqual(calls, ['LIGHT', 'LIGHT']);
});

test('absent or late native plugins do not break navigation', async () => {
  const { window } = load(undefined);
  await window.violaTabHaptic();
  let calls = 0;
  window.Capacitor.Plugins.Haptics = { impact: async () => { calls++; } };
  await window.violaTabHaptic();
  assert.equal(calls, 1);
});

test('native rejection and synchronous failure are contained', async () => {
  const { window } = load({ impact: () => Promise.reject(new Error('Unavailable hardware')) });
  await window.violaTabHaptic();
  window.Capacitor.Plugins.Haptics.impact = () => { throw new Error('Bridge unavailable'); };
  await window.violaTabHaptic();
});
