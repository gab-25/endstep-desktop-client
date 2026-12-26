// Scorciatoie da tastiera (Linux e Windows non hanno barra dei menu).
// F11 schermo intero, F5 / Ctrl+R ricarica, Ctrl+1/2/3 Play, Decks, Cubes.
// Sono attive anche sulle pagine di login di Discord, così Ctrl+1 riporta sempre a Endstep.
// Lo zoom (Ctrl+più/meno/0) è gestito dalla webview (zoom_hotkeys_enabled).
"use strict";

// URL assoluti: dalle pagine di Discord un path relativo resterebbe su discord.com.
const SHORTCUT_URLS = {
  1: "https://endstep.cc/",
  2: "https://endstep.cc/decks",
  3: "https://endstep.cc/cubes",
};

function shouldInstallShortcuts(hostname) {
  return /(^|\.)endstep\.cc$/.test(hostname) || hostname === "discord.com";
}

function shortcutAction(e) {
  if (e.defaultPrevented) return null;
  const mod = e.ctrlKey || e.metaKey;
  if (e.key === "F11" && !mod) return { type: "fullscreen" };
  if (e.key === "F5" || (mod && !e.altKey && (e.key === "r" || e.key === "R"))) return { type: "reload" };
  if (mod && !e.altKey && !e.shiftKey && Object.hasOwn(SHORTCUT_URLS, e.key)) {
    return { type: "go", url: SHORTCUT_URLS[e.key] };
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
          win.location.assign(action.url);
          break;
      }
    },
    { capture: true },
  );
}

if (typeof module !== "undefined") {
  module.exports = { shortcutAction, installShortcuts, shouldInstallShortcuts };
}

if (
  typeof window !== "undefined" &&
  window.top === window &&
  shouldInstallShortcuts(location.hostname)
) {
  // Su discord.com il comando di schermo intero non è permesso: l'errore viene ignorato.
  installShortcuts(window, (cmd, args) => window.__TAURI_INTERNALS__.invoke(cmd, args));
}
