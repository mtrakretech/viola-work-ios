const { test } = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../native/bridge.js'), 'utf8');

function load(haptics, media, more, heard = []) {
  const values = new Map();
  const window = {
    Capacitor: { Plugins: { Haptics: haptics, ...(media && { ViolaMedia: media }), ...more } },
    localStorage: { getItem: key => values.get(key) ?? null, setItem: (key, value) => values.set(key, value) },
    addEventListener() {}, dispatchEvent: event => heard.push(event.type),
  };
  const context = vm.createContext({ window, navigator: {}, document: { addEventListener() {} }, location: { origin: 'https://workspace.violakrd.com' }, console, atob, btoa, Blob, File, setTimeout, CustomEvent: class { constructor(type) { this.type = type; } } });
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

/** A stand-in for native/ViolaMediaPlugin.swift that keeps its files in memory. */
function library(chosen, change = {}) {
  const calls = { pick: [], read: [], left: new Set() };
  const stored = new Map(chosen.map((file, index) => [`id-${index}`, file]));
  return { calls,
    pick: async options => {
      calls.pick.push({ ...options });
      stored.forEach((_, id) => calls.left.add(id));
      return { failed: change.failed ?? 0, files: [...stored].map(([id, file]) => ({ id, name: file.name, type: file.type, size: file.size ?? file.bytes.length })) };
    },
    read: async ({ id, offset, length }) => {
      calls.read.push([id, offset]);
      if (stored.get(id).broken) throw new Error('This file could not be read.');
      return { data: Buffer.from(stored.get(id).bytes.subarray(offset, offset + length)).toString('base64') };
    },
    discard: async ({ ids }) => { ids.forEach(id => calls.left.delete(id)); },
  };
}
const photo = { name: 'IMG_1.jpg', type: 'image/jpeg', bytes: Buffer.from([255, 216, 251, 239, 190, 0]) };

test('the photo library is only offered when the native plugin exists', () => {
  assert.equal(load(undefined).window.violaPickMedia, undefined);
  assert.equal(typeof load(undefined, library([])).window.violaPickMedia, 'function');
});

test('chosen files arrive whole and in order, large ones in parts, and nothing temporary is left', async () => {
  const film = { name: 'IMG_2.mov', type: 'video/quicktime', bytes: Buffer.alloc(5 * 1024 * 1024 + 7, 'viola') };
  const media = library([photo, film]);
  const { files, problem } = await load(undefined, media).window.violaPickMedia({ photos: true, videos: true, limit: 99, maxVideoMB: 100 });
  assert.equal(problem, undefined);
  assert.deepEqual([...files].map(file => [file.name, file.type, file.size]), [['IMG_1.jpg', 'image/jpeg', 6], ['IMG_2.mov', 'video/quicktime', film.bytes.length]]);
  assert.ok(Buffer.from(await files[0].arrayBuffer()).equals(photo.bytes));
  assert.ok(Buffer.from(await files[1].arrayBuffer()).equals(film.bytes));
  assert.equal(media.calls.read.filter(([id]) => id === 'id-1').length, 3);
  assert.deepEqual(media.calls.pick, [{ photos: true, videos: true, limit: 30 }]);
  assert.equal(media.calls.left.size, 0);
});

test('only photos are asked for when videos are not allowed', async () => {
  const media = library([]);
  await load(undefined, media).window.violaPickMedia({ photos: true, videos: false });
  assert.deepEqual(media.calls.pick, [{ photos: true, videos: false, limit: 30 }]);
});

test('cancel gives no files and no problem', async () => {
  const { files, problem } = await load(undefined, library([])).window.violaPickMedia();
  assert.equal(files.length, 0);
  assert.equal(problem, undefined);
});

test('too large and unreadable files are named, the others still arrive', async () => {
  const media = library([{ name: 'big.mov', type: 'video/quicktime', size: 101 * 1048576 }, { ...photo, broken: true }, photo], { failed: 1 });
  const { files, problem } = await load(undefined, media).window.violaPickMedia({ maxVideoMB: 100 });
  assert.equal(files.length, 1);
  assert.equal(problem, 'A video is larger than 100 MB. 2 files could not be opened.');
  assert.ok(!media.calls.read.some(([id]) => id === 'id-0'));
  assert.equal(media.calls.left.size, 0);
});

test('a file that ends too early is an error, not a damaged story or an endless wait', async () => {
  const { files, problem } = await load(undefined, library([{ ...photo, size: 60 }])).window.violaPickMedia();
  assert.equal(files.length, 0);
  assert.equal(problem, 'One file could not be opened.');
});

test('a failing photo library reaches the page as an error', async () => {
  const media = { ...library([]), pick: async () => { throw new Error('The photo library is already open.'); } };
  await assert.rejects(load(undefined, media).window.violaPickMedia(), /already open/);
});

test('a tapped reminder waits for the page, and other addresses are ignored', async () => {
  let open;
  const kept = [];
  const started = [];
  const heard = [];
  const { window } = load(undefined, undefined, {
    App: { addListener: (name, run) => { if (name === 'appUrlOpen') open = run; } },
    ViolaReminders: { addListener() {}, phone: async () => ({ token: 'abc', local: true, shown: ['4'] }), start: async options => { started.push(options.items.length); }, keep: async options => { kept.push([...options.ids]); } },
  }, heard);
  assert.equal(await window.violaReminders.token(), 'abc');
  assert.equal((await window.violaReminders.phone()).local, true);
  await window.violaReminders.start([{}, {}]);
  assert.deepEqual(started, [2]);
  await window.violaReminders.keep(['4']);
  assert.deepEqual(kept, [['4']]);
  open({ url: 'viola://reminder/r1/../../x' });
  open({ url: 'https://example.com/reminder/r1' });
  assert.equal(window.violaReminders.opened, null);
  open({ url: 'viola://reminder/r12' });
  assert.equal(window.violaReminders.opened, 'r12');
  assert.deepEqual(heard, ['viola-reminder-open']);
  assert.equal(load(undefined).window.violaReminders, undefined);
});

test('a story the app fetched while it was closed arrives whole, and a missing one is null', async () => {
  const bytes = Buffer.alloc(5 * 1024 * 1024 + 7, 'viola'); let cleared = 0;
  const { window } = load(undefined, undefined, { ViolaStories: {
    find: async ({ path }) => path === 'stories/1/media' ? { size: bytes.length, type: 'video/mp4' } : { size: 0, type: '' },
    read: async ({ offset, length }) => ({ data: bytes.subarray(offset, offset + length).toString('base64') }),
    clear: async () => { cleared++; },
  } });
  const story = await window.violaStory('stories/1/media');
  assert.equal(story.type, 'video/mp4');
  assert.ok(Buffer.from(await story.arrayBuffer()).equals(bytes));
  assert.equal(await window.violaStory('stories/2/media'), null);
  window.violaForgetStories();
  assert.equal(cleared, 1);
  assert.equal(load().window.violaStory, undefined);
});
