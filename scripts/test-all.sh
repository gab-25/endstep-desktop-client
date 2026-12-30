#!/usr/bin/env bash
# Build del core Rust, test Rust, clippy, import del progetto Godot e suite GUT completa.
# Si ferma al primo errore.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bash "$ROOT/scripts/build-rust.sh"
bash "$ROOT/scripts/cargo.sh" test
bash "$ROOT/scripts/cargo.sh" clippy --all-targets -- -D warnings
bash "$ROOT/scripts/godot.sh" --headless --import
bash "$ROOT/scripts/godot.sh" --headless --audio-driver Dummy -s addons/gut/gut_cmdln.gd -gexit
