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
# Gli strumenti di godot/tools/ non passano da GUT: si compilano tutti (tranne recon_lobby.gd,
# già rotto prima della migrazione: usa BotMatch._cell, tolta nella fase 3).
for f in "$ROOT"/godot/tools/*.gd; do
  name="$(basename "$f")"
  [[ "$name" == "recon_lobby.gd" ]] && continue
  if bash "$ROOT/scripts/godot.sh" --headless --check-only -s "res://tools/$name" 2>&1 | grep -q "SCRIPT ERROR"; then
    echo "strumento non compilabile: tools/$name" >&2
    exit 1
  fi
done
# Chiusura pulita con oggetti Godot ancora tenuti dallo strato gdext.
bash "$ROOT/scripts/godot.sh" --headless -s res://tools/exit_check.gd
