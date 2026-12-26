#!/usr/bin/env bash
# Crea (se manca) il container distrobox `endstep-dev` con le dipendenze di
# sistema necessarie per compilare l'app Tauri su Linux. Idempotente.
# Rust è preso dalla home condivisa (~/.cargo), non viene installato nel container.
set -euo pipefail

NAME="endstep-dev"
IMAGE="registry.fedoraproject.org/fedora:45"

if ! distrobox list --no-color 2>/dev/null | awk -F'|' '{gsub(/ /, "", $2); print $2}' | grep -qx "$NAME"; then
  distrobox create --name "$NAME" --image "$IMAGE" --yes
fi

distrobox enter "$NAME" -- sudo dnf install -y \
  webkit2gtk4.1-devel openssl-devel curl wget file \
  libappindicator-gtk3-devel librsvg2-devel libxdo-devel \
  gcc gcc-c++ make rpm-build nodejs npm patchelf \
  gstreamer1-plugins-base gstreamer1-plugins-good gstreamer1-plugins-bad-free
