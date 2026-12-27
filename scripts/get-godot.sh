#!/usr/bin/env bash
# Scarica in tools/ il binario Godot pinnato (con verifica SHA512) e vende GUT in
# godot/addons/gut. Idempotente.
#
# Opzionale, solo per lo spike webview (godot/spikes/wry_login): con `--with-wry` (o WITH_WRY=1)
# compila anche godot-wry da sorgente e lo installa in godot/addons/godot_wry (gitignorato).
# Richiede una toolchain Rust e i pacchetti di sviluppo di webkit2gtk-4.1/gtk3 (container
# endstep-dev). Di default non viene installato: l'estensione si caricherebbe a ogni avvio.
set -euo pipefail

GODOT_VERSION="4.8-stable"
GUT_VERSION="v9.7.1"
# La release v1.0.2 di godot-wry su Linux va in panic ("GTK has not been initialized"; corretto
# in master dalla PR #79, non ancora rilasciato): si compila un commit pinnato di master.
WRY_VERSION="b1783bbd610a630b2f315dd66251f8b7a5ced445" # master del 2026-05-09
WRY_SHA256="90ecd1a280eb51cab2d923f43f512f85dfffdf2dcf87e2db4dea13413a6759b8"

WITH_WRY="${WITH_WRY:-0}"
for arg in "$@"; do
  case "$arg" in
    --with-wry) WITH_WRY=1 ;;
    *) echo "uso: $0 [--with-wry]" >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_DIR="$ROOT/tools/godot"
GODOT_BIN="$GODOT_DIR/Godot_v${GODOT_VERSION}_linux.x86_64"
BASE="https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}"
ZIP="Godot_v${GODOT_VERSION}_linux.x86_64.zip"

TMPDIRS=()
cleanup() { if [ ${#TMPDIRS[@]} -gt 0 ]; then rm -rf "${TMPDIRS[@]}"; fi; }
trap cleanup EXIT
new_tmp() { local d; d="$(mktemp -d)"; TMPDIRS+=("$d"); echo "$d"; }

if [ ! -x "$GODOT_BIN" ]; then
  mkdir -p "$GODOT_DIR"
  tmp="$(new_tmp)"
  curl -fsSL -o "$tmp/$ZIP" "$BASE/$ZIP"
  curl -fsSL -o "$tmp/SHA512-SUMS.txt" "$BASE/SHA512-SUMS.txt"
  (cd "$tmp" && grep " ${ZIP}\$" SHA512-SUMS.txt | sha512sum -c -)
  unzip -q -o "$tmp/$ZIP" -d "$GODOT_DIR"
  chmod +x "$GODOT_BIN"
fi

if [ ! -f "$ROOT/godot/addons/gut/gut_cmdln.gd" ]; then
  tmp="$(new_tmp)"
  curl -fsSL -o "$tmp/gut.tar.gz" "https://github.com/bitwes/Gut/archive/refs/tags/${GUT_VERSION}.tar.gz"
  tar -xzf "$tmp/gut.tar.gz" -C "$tmp"
  mkdir -p "$ROOT/godot/addons"
  rm -rf "$ROOT/godot/addons/gut"
  cp -r "$tmp"/Gut-*/addons/gut "$ROOT/godot/addons/gut"
fi

echo "Godot ${GODOT_VERSION} e GUT ${GUT_VERSION} pronti"

[ "$WITH_WRY" = "1" ] || exit 0

# --- godot-wry (opzionale) ---
# Toolchain: binari cargo/rustc reali, mai i proxy di rustup (che potrebbero scrivere in
# ~/.rustup). Si usa WRY_TOOLCHAIN_BIN se dato, altrimenti la toolchain stable già presente.
find_toolchain_bin() {
  if [ -n "${WRY_TOOLCHAIN_BIN:-}" ]; then echo "$WRY_TOOLCHAIN_BIN"; return; fi
  local c
  for c in "${RUSTUP_HOME:-$HOME/.rustup}"/toolchains/stable-*/bin; do
    [ -x "$c/cargo" ] && { echo "$c"; return; }
  done
  c="$(command -v cargo || true)"
  if [ -n "$c" ] && [ "$(basename "$(readlink -f "$c")")" = "cargo" ]; then dirname "$c"; fi
}

WRY_ADDON="$ROOT/godot/addons/godot_wry"
WRY_STAMP="$WRY_ADDON/.built-version"
if [ -f "$WRY_STAMP" ] && [ "$(cat "$WRY_STAMP")" = "$WRY_VERSION" ]; then
  echo "godot-wry ${WRY_VERSION:0:8} già installato"
  exit 0
fi

TC_BIN="$(find_toolchain_bin)"
if [ -z "$TC_BIN" ] || [ ! -x "$TC_BIN/cargo" ] || [ ! -x "$TC_BIN/rustc" ]; then
  echo "errore: serve una toolchain Rust (cargo e rustc) per compilare godot-wry." >&2
  echo "Lancia lo script nel container endstep-dev oppure indica la cartella bin con WRY_TOOLCHAIN_BIN." >&2
  exit 1
fi

WRY_SRC="$ROOT/tools/wry-src/godot_wry-${WRY_VERSION}"
if [ ! -f "$WRY_SRC/.complete" ]; then
  tmp="$(new_tmp)"
  curl -fsSL -o "$tmp/wry.tar.gz" "https://github.com/doceazedo/godot_wry/archive/${WRY_VERSION}.tar.gz"
  echo "${WRY_SHA256}  $tmp/wry.tar.gz" | sha256sum -c -
  tar -xzf "$tmp/wry.tar.gz" -C "$tmp"
  touch "$tmp/godot_wry-${WRY_VERSION}/.complete"
  mkdir -p "$ROOT/tools/wry-src"
  rm -rf "$WRY_SRC"
  mv "$tmp/godot_wry-${WRY_VERSION}" "$WRY_SRC"
fi

# Crate e build in tools/; RUSTUP_HOME in tools/ come rete di sicurezza (nessun proxy rustup nel PATH).
(cd "$WRY_SRC/rust" && \
  CARGO_HOME="$ROOT/tools/cargo-home" RUSTUP_HOME="$ROOT/tools/rustup-home" \
  RUSTC="$TC_BIN/rustc" PATH="$TC_BIN:/usr/local/bin:/usr/bin:/bin" \
  "$TC_BIN/cargo" build --release --locked)

tmp="$(new_tmp)"
# Solo il necessario: niente esempi (asset con UID duplicati che rallentano l'import).
mkdir -p "$tmp/godot_wry/bin/x86_64-unknown-linux-gnu"
cp "$WRY_SRC/godot/addons/godot_wry/WRY.gdextension" "$tmp/godot_wry/"
cp -r "$WRY_SRC/godot/addons/godot_wry/icons" "$tmp/godot_wry/"
cp "$WRY_SRC/LICENSE" "$tmp/godot_wry/"
cp "$WRY_SRC/rust/target/release/libgodot_wry.so" "$tmp/godot_wry/bin/x86_64-unknown-linux-gnu/"
echo "$WRY_VERSION" > "$tmp/godot_wry/.built-version"
mkdir -p "$ROOT/godot/addons"
rm -rf "$WRY_ADDON"
mv "$tmp/godot_wry" "$WRY_ADDON"
echo "godot-wry ${WRY_VERSION:0:8} pronto"
