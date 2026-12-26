// Controllo della connessione prima di caricare endstep.cc.
// Una fetch `no-cors` riesce (con risposta opaca) se il server è raggiungibile
// e fallisce se si è offline o il DNS non risponde.

/**
 * @returns {Promise<boolean>} true se `url` è raggiungibile entro `timeoutMs`.
 */
export async function checkConnection({ fetchFn, url, timeoutMs }) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    await fetchFn(url, { mode: "no-cors", cache: "no-store", signal: controller.signal });
    return true;
  } catch {
    return false;
  } finally {
    clearTimeout(timer);
  }
}

const onlineListeners = new WeakMap();

/**
 * Controlla la connessione: se c'è naviga su `url`, altrimenti chiama `onOffline`
 * e ritenta da solo al prossimo evento `online` della finestra.
 * @returns {Promise<void>} si risolve quando il controllo corrente è finito.
 */
export async function startConnect(options) {
  const { fetchFn, win, url, timeoutMs, onOffline, onChecking } = options;
  onChecking();
  if (await checkConnection({ fetchFn, url, timeoutMs })) {
    win.location.replace(url);
    return;
  }
  onOffline();
  if (!onlineListeners.has(win)) {
    const retry = () => {
      onlineListeners.delete(win);
      startConnect(options);
    };
    onlineListeners.set(win, retry);
    win.addEventListener("online", retry, { once: true });
  }
}
