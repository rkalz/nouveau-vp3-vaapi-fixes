#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

if [[ ! -d /opt/mesa-nouveau/lib/x86_64-linux-gnu ]]; then
  echo "error: /opt/mesa-nouveau not found; run scripts/build-mesa-nouveau.sh first" >&2
  exit 1
fi

sudo install -m 0755 "$SCRIPT_DIR/firefox" /usr/local/bin/firefox
sudo install -m 0755 "$SCRIPT_DIR/google-chrome-stable" /usr/local/bin/google-chrome-stable
sudo ln -sf google-chrome-stable /usr/local/bin/google-chrome

if [[ -f /usr/share/applications/google-chrome.desktop ]]; then
  mkdir -p "$HOME/.local/share/applications"
  sed 's|/usr/bin/google-chrome-stable|/usr/local/bin/google-chrome-stable|g' \
    /usr/share/applications/google-chrome.desktop \
    > "$HOME/.local/share/applications/google-chrome.desktop"
  chmod 0644 "$HOME/.local/share/applications/google-chrome.desktop"
  echo "Installed desktop override: $HOME/.local/share/applications/google-chrome.desktop"
fi

echo "Installed /usr/local/bin/firefox and /usr/local/bin/google-chrome-stable (-> google-chrome)."
