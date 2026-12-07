#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

if [[ ! -d /opt/mesa-nouveau/lib/x86_64-linux-gnu ]]; then
  echo "error: /opt/mesa-nouveau not found; run scripts/build-mesa-nouveau.sh first" >&2
  exit 1
fi

sudo install -m 0755 "$SCRIPT_DIR/firefox" /usr/local/bin/firefox
echo "Installed /usr/local/bin/firefox."
