#!/usr/bin/env bash
set -euo pipefail

echo "== Applying GNOME user-session tweaks..."
# Keep lock screen awake for 5 minutes (300s) for Live Lock Screen video loop
dconf write /org/gnome/shell/extensions/unblank/time 300

# Enable all tracked extensions that are installed
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ -f "$SCRIPT_DIR/gnome-extensions.txt" ]; then
  while IFS= read -r ext; do
    [ -n "$ext" ] || continue
    gnome-extensions enable "$ext" 2>/dev/null || echo "Note: $ext not installed yet (install via Extension Manager)"
  done < "$SCRIPT_DIR/gnome-extensions.txt"
fi
echo "== Done!"
