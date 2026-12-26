// Scorciatoie da tastiera per le pagine di endstep.cc (Linux e Windows non hanno barra dei menu).
// F11 schermo intero, F5 / Ctrl+R ricarica, Ctrl+1/2/3 Play, Decks, Cubes.
// Lo zoom (Ctrl+più/meno/0) è gestito dalla webview (zoom_hotkeys_enabled).
"use strict";

const SHORTCUT_PATHS = { 1: "/", 2: "/decks", 3: "/cubes" };

function shortcutAction(e) {
  if (e.defaultPrevented) return null;
  const mod = e.ctrlKey || e.metaKey;
  if (e.key === "F11" && !mod) return { type: "fullscreen" };
  if (e.key === "F5" || (mod && !e.altKey && (e.key === "r" || e.key === "R"))) return { type: "reload" };
  if (mod && !e.altKey && !e.shiftKey && Object.hasOwn(SHORTCUT_PATHS, e.key)) {
    return { type: "go", path: SHORTCUT_PATHS[e.key] };
  }
  return null;
}

function installShortcuts(win, invoke) {
  win.addEventListener(
    "keydown",
    (e) => {
      const action = shortcutAction(e);
      if (!action) return;
      e.preventDefault();
      switch (action.type) {
        case "fullscreen":
          try {
            Promise.resolve(invoke("toggle_fullscreen")).catch(() => {});
          } catch (_) { /* IPC non disponibile */ }
          break;
        case "reload":
          win.location.reload();
          break;
        case "go":
          win.location.assign(action.path);
          break;
      }
    },
    { capture: true },
  );
}

if (typeof module !== "undefined") {
  module.exports = { shortcutAction, installShortcuts };
}

if (
  typeof window !== "undefined" &&
  window.top === window &&
  /(^|\.)endstep\.cc$/.test(location.hostname) &&
  window.__TAURI_INTERNALS__
) {
  installShortcuts(window, (cmd, args) => window.__TAURI_INTERNALS__.invoke(cmd, args));
}
