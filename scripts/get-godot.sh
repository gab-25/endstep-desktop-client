#!/usr/bin/env bash
# Scarica in tools/ il binario Godot pinnato (con verifica SHA512) e vende GUT
# in godot/addons/gut e godot-wry (spike webview) in godot/addons/godot_wry. Idempotente.
set -euo pipefail

GODOT_VERSION="4.8-stable"
GUT_VERSION="v9.7.1"
WRY_VERSION="b1783bbd610a630b2f315dd66251f8b7a5ced445" # master del 2026-05-09

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_DIR="$ROOT/tools/godot"
GODOT_BIN="$GODOT_DIR/Godot_v${GODOT_VERSION}_linux.x86_64"
BASE="https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}"
ZIP="Godot_v${GODOT_VERSION}_linux.x86_64.zip"

if [ ! -x "$GODOT_BIN" ]; then
  mkdir -p "$GODOT_DIR"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL -o "$tmp/$ZIP" "$BASE/$ZIP"
  curl -fsSL -o "$tmp/SHA512-SUMS.txt" "$BASE/SHA512-SUMS.txt"
  (cd "$tmp" && grep " ${ZIP}\$" SHA512-SUMS.txt | sha512sum -c -)
  unzip -q -o "$tmp/$ZIP" -d "$GODOT_DIR"
  chmod +x "$GODOT_BIN"
fi

if [ ! -f "$ROOT/godot/addons/gut/gut_cmdln.gd" ]; then
  tmp2="$(mktemp -d)"
  trap 'rm -rf "$tmp2"' EXIT
  curl -fsSL -o "$tmp2/gut.tar.gz" "https://github.com/bitwes/Gut/archive/refs/tags/${GUT_VERSION}.tar.gz"
  tar -xzf "$tmp2/gut.tar.gz" -C "$tmp2"
  mkdir -p "$ROOT/godot/addons"
  rm -rf "$ROOT/godot/addons/gut"
  cp -r "$tmp2"/Gut-*/addons/gut "$ROOT/godot/addons/gut"
fi

# godot-wry: la release v1.0.2 su Linux va in panic ("GTK has not been initialized", corretto
# in master dalla PR #79, non ancora rilasciato). Si compila quindi la libreria Linux da un
# commit pinnato di master, con sorgenti, crate e build dentro tools/.
if [ ! -f "$ROOT/godot/addons/godot_wry/bin/x86_64-unknown-linux-gnu/libgodot_wry.so" ]; then
  WRY_SRC="$ROOT/tools/wry-src/godot_wry-${WRY_VERSION}"
  if [ ! -d "$WRY_SRC" ]; then
    mkdir -p "$ROOT/tools/wry-src"
    curl -fsSL "https://github.com/doceazedo/godot_wry/archive/${WRY_VERSION}.tar.gz" | tar -xz -C "$ROOT/tools/wry-src"
  fi
  (cd "$WRY_SRC/rust" && CARGO_HOME="$ROOT/tools/cargo-home" PATH="$HOME/.cargo/bin:$PATH" cargo build --release --locked)
  rm -rf "$ROOT/godot/addons/godot_wry"
  cp -r "$WRY_SRC/godot/addons/godot_wry" "$ROOT/godot/addons/godot_wry"
  mkdir -p "$ROOT/godot/addons/godot_wry/bin/x86_64-unknown-linux-gnu"
  cp "$WRY_SRC/rust/target/release/libgodot_wry.so" "$ROOT/godot/addons/godot_wry/bin/x86_64-unknown-linux-gnu/"
fi

echo "Godot ${GODOT_VERSION}, GUT ${GUT_VERSION} e godot-wry ${WRY_VERSION:0:8} pronti"
