
echo "== 7. Installing murrayos-update helper"
cat <<'EOF' > /usr/local/bin/murrayos-update
#!/usr/bin/env bash
set -euo pipefail
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
curl -fsSL https://murrayos.jraebrown.com -o "$tmp"
sudo bash "$tmp"
EOF
chmod +x /usr/local/bin/murrayos-update
