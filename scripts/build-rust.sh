#!/usr/bin/env bash
# Costruisce l'estensione gdext (rust/crates/endstep-gd) e la copia in godot/bin/linux/.
# Uso: scripts/build-rust.sh [--release]
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
profile=debug
args=()
if [[ "${1:-}" == "--release" ]]; then
  profile=release
  args=(--release)
fi
bash "$ROOT/scripts/cargo.sh" build -p endstep-gd "${args[@]}"
mkdir -p "$ROOT/godot/bin/linux"
cp "$ROOT/rust/target/$profile/libendstep_gd.so" "$ROOT/godot/bin/linux/libendstep_gd.so"
