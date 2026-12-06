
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

echo "== 8. Installing APT post-invoke rebrand hook"
cat <<'EOF' > /usr/local/bin/murrayos-apt-hook
#!/usr/bin/env bash
needs_rebrand=0
if ! grep -q 'PRETTY_NAME="MurrayOS"' /etc/os-release 2>/dev/null; then
  needs_rebrand=1
fi
if [ -f /usr/share/plymouth/themes/lordos/lordos.plymouth ] && ! grep -q 'MurrayOS' /usr/share/plymouth/themes/lordos/lordos.plymouth 2>/dev/null; then
  needs_rebrand=1
fi
if [ "$needs_rebrand" -eq 1 ] && [ -x /usr/local/bin/murrayos-update ]; then
  echo "MurrayOS branding was overwritten by an update. Re-applying..."
  /usr/local/bin/murrayos-update
fi
exit 0
EOF
chmod +x /usr/local/bin/murrayos-apt-hook

cat <<'EOF' > /etc/apt/apt.conf.d/99-murrayos-rebrand
DPkg::Post-Invoke { "/usr/local/bin/murrayos-apt-hook"; };
EOF
