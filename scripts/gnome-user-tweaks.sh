#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "== Applying GNOME user-session tweaks..."

# 1. Restore saved extension dconf settings (Blur My Shell, Dash2Dock, Tiling Shell, etc.)
if [ -f "$SCRIPT_DIR/gnome-extensions.dconf" ]; then
  dconf load /org/gnome/shell/extensions/ < "$SCRIPT_DIR/gnome-extensions.dconf"
  echo "Loaded extension settings from gnome-extensions.dconf"
fi

# 2. Ensure lock screen stays awake for 5 minutes (300s) for Live Lock Screen
dconf write /org/gnome/shell/extensions/unblank/time 300

# 3. Enable all tracked extensions that are installed
if [ -f "$SCRIPT_DIR/gnome-extensions.txt" ]; then
  while IFS= read -r ext; do
    [ -n "$ext" ] || continue
    gnome-extensions enable "$ext" 2>/dev/null || echo "Note: $ext not installed yet (install via Extension Manager)"
  done < "$SCRIPT_DIR/gnome-extensions.txt"
fi

echo "== Done!"
