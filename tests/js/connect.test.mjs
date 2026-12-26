import { test, mock } from "node:test";
import assert from "node:assert/strict";
import { checkConnection, startConnect } from "../../src/connect.mjs";

const URL_ = "https://endstep.cc/";

function makeWin() {
  return Object.assign(new EventTarget(), { location: { replace: mock.fn() } });
}

function opts(win, fetchFn, extra = {}) {
  return {
    fetchFn,
    win,
    url: URL_,
    timeoutMs: 50,
    onOffline: mock.fn(),
    onChecking: mock.fn(),
    ...extra,
  };
}

const flush = () => new Promise((r) => setTimeout(r, 10));

test("navigates when fetch resolves", async () => {
  const win = makeWin();
  const o = opts(win, mock.fn(async () => ({})));
  await startConnect(o);
  assert.equal(o.onChecking.mock.callCount(), 1);
  assert.deepEqual(win.location.replace.mock.calls[0].arguments, [URL_]);
  assert.equal(o.onOffline.mock.callCount(), 0);
});

test("passes no-cors and no-store to fetch", async () => {
  const fetchFn = mock.fn(async () => ({}));
  await checkConnection({ fetchFn, url: URL_, timeoutMs: 50 });
  const [url, init] = fetchFn.mock.calls[0].arguments;
  assert.equal(url, URL_);
  assert.equal(init.mode, "no-cors");
  assert.equal(init.cache, "no-store");
  assert.ok(init.signal);
});

test("shows offline when fetch rejects", async () => {
  const win = makeWin();
  const o = opts(win, mock.fn(async () => { throw new TypeError("Failed to fetch"); }));
  await startConnect(o);
  assert.equal(o.onOffline.mock.callCount(), 1);
  assert.equal(win.location.replace.mock.callCount(), 0);
});

test("times_out_when_fetch_hangs", async () => {
  const fetchFn = (_url, { signal }) =>
    new Promise((_, reject) => signal.addEventListener("abort", () => reject(new Error("aborted"))));
  const ok = await checkConnection({ fetchFn, url: URL_, timeoutMs: 20 });
  assert.equal(ok, false);
});

test("retries_on_online_event", async () => {
  const win = makeWin();
  let calls = 0;
  const fetchFn = mock.fn(async () => {
    calls += 1;
    if (calls === 1) throw new TypeError("offline");
    return {};
  });
  await startConnect(opts(win, fetchFn));
  assert.equal(win.location.replace.mock.callCount(), 0);
  win.dispatchEvent(new Event("online"));
  await flush();
  assert.deepEqual(win.location.replace.mock.calls[0].arguments, [URL_]);
});

test("registers the online listener only once", async () => {
  const win = makeWin();
  const fetchFn = mock.fn(async () => { throw new TypeError("offline"); });
  const o = opts(win, fetchFn);
  await startConnect(o);
  await startConnect(o);
  win.dispatchEvent(new Event("online"));
  await flush();
  assert.equal(fetchFn.mock.callCount(), 3);
});
