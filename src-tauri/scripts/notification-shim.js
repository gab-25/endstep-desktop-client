// Shim della Web Notifications API per le pagine di endstep.cc.
// Sostituisce window.Notification con un'implementazione compatibile che inoltra
// le notifiche al backend Rust (comando `show_notification`), che le mostra come
// notifiche di sistema. Usa solo l'API standard: nessuna dipendenza dal codice di Endstep.
"use strict";

function installNotificationShim(win, invoke) {
  const instances = new Map();
  let nextId = 1;

  function fail(n, err) {
    if (typeof n.onerror === "function") {
      try { n.onerror(err); } catch (_) { /* l'errore della pagina non deve risalire qui */ }
    }
    n.dispatchEvent(new Event("error"));
  }

  class Notification extends EventTarget {
    static get permission() {
      return "granted";
    }

    static requestPermission(callback) {
      if (typeof callback === "function") callback("granted");
      return Promise.resolve("granted");
    }

    constructor(title, options = {}) {
      super();
      this.id = nextId++;
      this.title = String(title);
      this.body = options.body ?? "";
      this.tag = options.tag ?? "";
      this.icon = options.icon ?? "";
      this.onclick = null;
      this.onclose = null;
      this.onerror = null;
      this.onshow = null;
      instances.set(this.id, this);

      const args = { id: this.id, title: this.title, body: options.body ?? null, tag: options.tag ?? null };
      let pending;
      try {
        pending = Promise.resolve(invoke("show_notification", args));
      } catch (err) {
        pending = Promise.reject(err);
      }
      pending.catch((err) => fail(this, err));
    }

    close() {}
  }

  win.Notification = Notification;
  win.__endstepNotificationClick = (id) => {
    const n = instances.get(id);
    if (!n) return;
    n.dispatchEvent(new Event("click"));
    if (typeof n.onclick === "function") n.onclick(new Event("click"));
  };
}

if (typeof module !== "undefined") {
  module.exports = { installNotificationShim };
}

if (
  typeof window !== "undefined" &&
  window.top === window &&
  /(^|\.)endstep\.cc$/.test(location.hostname) &&
  window.__TAURI_INTERNALS__
) {
  installNotificationShim(window, (cmd, args) => window.__TAURI_INTERNALS__.invoke(cmd, args));
}
