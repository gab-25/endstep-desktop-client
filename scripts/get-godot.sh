#!/usr/bin/env bash
# Scarica in tools/ il binario Godot pinnato (con verifica SHA512) e vende GUT
# in godot/addons/gut. Idempotente.
set -euo pipefail

GODOT_VERSION="4.8-stable"
GUT_VERSION="v9.7.1"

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

echo "Godot ${GODOT_VERSION} e GUT ${GUT_VERSION} pronti"
