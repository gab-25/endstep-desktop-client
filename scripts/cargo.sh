#!/usr/bin/env bash
# Esegue cargo sul workspace rust/ con la cache dei crate dentro tools/ (non in ~/.cargo).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export CARGO_HOME="$ROOT/tools/cargo-home"
cmd="$1"; shift
exec cargo "$cmd" --manifest-path "$ROOT/rust/Cargo.toml" "$@"
