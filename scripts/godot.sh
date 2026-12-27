#!/usr/bin/env bash
# Esegue il binario Godot pinnato sul progetto in godot/.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_VERSION="$(grep -m1 '^GODOT_VERSION=' "$ROOT/scripts/get-godot.sh" | cut -d'"' -f2)"
# Dati utente di Godot dentro tools/ (gitignorato), non in ~/.local
export XDG_DATA_HOME="$ROOT/tools/xdg/data" XDG_CONFIG_HOME="$ROOT/tools/xdg/config" XDG_CACHE_HOME="$ROOT/tools/xdg/cache"
exec "$ROOT/tools/godot/Godot_v${GODOT_VERSION}_linux.x86_64" --path "$ROOT/godot" "$@"
