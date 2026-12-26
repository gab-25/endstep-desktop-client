import { test, mock } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { shortcutAction, installShortcuts, shouldInstallShortcuts } = require("../../src-tauri/scripts/shortcuts.js");

const k = (key, mods = {}) => ({
  key,
  ctrlKey: false,
  metaKey: false,
  altKey: false,
  shiftKey: false,
  defaultPrevented: false,
  ...mods,
});

test("F11 toggles fullscreen", () => {
  assert.deepEqual(shortcutAction(k("F11")), { type: "fullscreen" });
});

test("reload keys", () => {
  assert.deepEqual(shortcutAction(k("F5")), { type: "reload" });
  assert.deepEqual(shortcutAction(k("r", { ctrlKey: true })), { type: "reload" });
  assert.deepEqual(shortcutAction(k("r", { metaKey: true })), { type: "reload" });
});

test("manifest shortcuts", () => {
  assert.deepEqual(shortcutAction(k("1", { ctrlKey: true })), { type: "go", url: "https://endstep.cc/" });
  assert.deepEqual(shortcutAction(k("2", { ctrlKey: true })), { type: "go", url: "https://endstep.cc/decks" });
  assert.deepEqual(shortcutAction(k("3", { metaKey: true })), { type: "go", url: "https://endstep.cc/cubes" });
});

test("plain digits and modified combos are ignored", () => {
  assert.equal(shortcutAction(k("1")), null);
  assert.equal(shortcutAction(k("r")), null);
  assert.equal(shortcutAction(k("1", { ctrlKey: true, shiftKey: true })), null);
  assert.equal(shortcutAction(k("2", { ctrlKey: true, altKey: true })), null);
});

test("events the page already handled are ignored", () => {
  assert.equal(shortcutAction(k("F11", { defaultPrevented: true })), null);
});

function makeWin() {
  return Object.assign(new EventTarget(), {
    location: { assign: mock.fn(), reload: mock.fn() },
  });
}

function keydown(key, mods = {}) {
  const e = new Event("keydown", { cancelable: true });
  Object.assign(e, { key, ctrlKey: false, metaKey: false, altKey: false, shiftKey: false, ...mods });
  return e;
}

test("installShortcuts routes go and fullscreen", () => {
  const win = makeWin();
  const invoke = mock.fn(async () => {});
  installShortcuts(win, invoke);

  const go = keydown("2", { ctrlKey: true });
  win.dispatchEvent(go);
  assert.deepEqual(win.location.assign.mock.calls[0].arguments, ["https://endstep.cc/decks"]);
  assert.equal(go.defaultPrevented, true);

  win.dispatchEvent(keydown("F11"));
  assert.deepEqual(invoke.mock.calls[0].arguments, ["toggle_fullscreen"]);

  win.dispatchEvent(keydown("F5"));
  assert.equal(win.location.reload.mock.callCount(), 1);
});

test("installShortcuts leaves other keys alone", () => {
  const win = makeWin();
  const invoke = mock.fn(async () => {});
  installShortcuts(win, invoke);
  const e = keydown("a");
  win.dispatchEvent(e);
  assert.equal(e.defaultPrevented, false);
  assert.equal(invoke.mock.callCount(), 0);
});

test("fullscreen invoke failure does not throw into the page", async () => {
  const win = makeWin();
  installShortcuts(win, mock.fn(async () => { throw new Error("ipc down"); }));
  assert.doesNotThrow(() => win.dispatchEvent(keydown("F11")));
  await new Promise((r) => setImmediate(r));
});

test("shortcuts are installed on endstep and on the Discord login pages", () => {
  assert.equal(shouldInstallShortcuts("endstep.cc"), true);
  assert.equal(shouldInstallShortcuts("api.endstep.cc"), true);
  assert.equal(shouldInstallShortcuts("discord.com"), true);
  assert.equal(shouldInstallShortcuts("evilendstep.cc"), false);
  assert.equal(shouldInstallShortcuts("example.com"), false);
});
