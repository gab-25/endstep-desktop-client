import { test, mock, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { installNotificationShim } = require("../../src-tauri/scripts/notification-shim.js");

let win;
let invoke;

beforeEach(() => {
  win = {};
  invoke = mock.fn(async () => {});
  installNotificationShim(win, invoke);
});

test("reports granted permission", async () => {
  assert.equal(win.Notification.permission, "granted");
  assert.equal(await win.Notification.requestPermission(), "granted");
});

test("requestPermission also calls the legacy callback", async () => {
  const cb = mock.fn();
  await win.Notification.requestPermission(cb);
  assert.deepEqual(cb.mock.calls[0].arguments, ["granted"]);
});

test("forwards title, body and tag to invoke", () => {
  new win.Notification("Your turn", { body: "Pod 3", tag: "turn" });
  assert.deepEqual(invoke.mock.calls[0].arguments, [
    "show_notification",
    { id: 1, title: "Your turn", body: "Pod 3", tag: "turn" },
  ]);
});

test("exposes title, body, tag and icon like the Web API", () => {
  const n = new win.Notification("Hi", { body: "b", tag: "t", icon: "/icon-192.png" });
  assert.equal(n.title, "Hi");
  assert.equal(n.body, "b");
  assert.equal(n.tag, "t");
  assert.equal(n.icon, "/icon-192.png");
});

test("missing options send null body and tag", () => {
  new win.Notification("Only title");
  assert.deepEqual(invoke.mock.calls[0].arguments[1], { id: 1, title: "Only title", body: null, tag: null });
});

test("click callback dispatches onclick and click listeners", () => {
  const n = new win.Notification("x");
  let hits = 0;
  n.onclick = () => hits++;
  n.addEventListener("click", () => hits++);
  win.__endstepNotificationClick(n.id);
  assert.equal(hits, 2);
});

test("unknown click id is a no-op", () => {
  assert.doesNotThrow(() => win.__endstepNotificationClick(999));
});

test("invoke_failure_calls_onerror_without_throwing", async () => {
  invoke = mock.fn(async () => { throw new Error("ipc down"); });
  win = {};
  installNotificationShim(win, invoke);
  let n;
  assert.doesNotThrow(() => { n = new win.Notification("x"); });
  n.onerror = mock.fn();
  await new Promise((r) => setImmediate(r));
  assert.equal(n.onerror.mock.callCount(), 1);
});

test("synchronous invoke failure does not throw into the page", () => {
  invoke = mock.fn(() => { throw new Error("no ipc"); });
  win = {};
  installNotificationShim(win, invoke);
  assert.doesNotThrow(() => new win.Notification("x"));
});

test("close is a no-op", () => {
  const n = new win.Notification("x");
  assert.doesNotThrow(() => n.close());
});
