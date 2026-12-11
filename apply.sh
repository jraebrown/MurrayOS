#!/usr/bin/env bash
set -Eeuo pipefail
export LC_ALL=C

BRAND="MurrayOS"
REPO_RAW="https://raw.githubusercontent.com/jraebrown/MurrayOS/murrayos/tools/boot/plymouth/murrayos"
USER_HOME=$(eval echo "~${SUDO_USER:-$USER}")
LOCAL_PLY="$USER_HOME/murrayos-assets/plymouth"
PLY_DIR="/usr/share/plymouth/themes/lordos"
BK_DIR="/var/backups/murrayos-live-$(date +%Y%m%d-%H%M%S)"

if [ "$(id -u)" -ne 0 ]; then
  echo "error: run with sudo"
  exit 1
fi
mkdir -p "$BK_DIR"

backup() {
  local f=$1
  [ -e "$f" ] || return 0
  mkdir -p "$BK_DIR$(dirname "$f")"
  cp -a --no-dereference "$f" "$BK_DIR$f"
}

is_png() {
  [ -f "$1" ] && [ "$(head -c 8 "$1" | od -An -tx1 | tr -d ' \n')" = "89504e470d0a1a0a" ]
}

echo "== 1. System identity & login banner"
if [ -f /etc/os-release ]; then
  backup /etc/os-release
  perl -i -pe 's/^PRETTY_NAME=.*/PRETTY_NAME="'"$BRAND"'"/' /etc/os-release
fi
if [ -f /etc/issue ]; then
  backup /etc/issue
  perl -i -pe 's/Debian GNU\/Linux|LordOS|PikaOS/'"$BRAND"'/g' /etc/issue
fi

echo "== 2. GRUB titles & safe quiet splash (preserves nouveau.modeset=0)"
mkdir -p /etc/default/grub.d
backup /etc/default/grub.d/99-murrayos.cfg
cat <<GRUBCFG > /etc/default/grub.d/99-murrayos.cfg
# MurrayOS cosmetic rebrand + quiet graphical boot
GRUB_DISTRIBUTOR="$BRAND"
GRUB_CMDLINE_LINUX_DEFAULT="\$GRUB_CMDLINE_LINUX_DEFAULT quiet splash loglevel=3 systemd.show_status=auto"
GRUBCFG

if [ -f /etc/grub.d/11_lordos_text ]; then
  backup /etc/grub.d/11_lordos_text
  perl -i -pe "s/(menuentry ')[^']+( \(text mode\)')/\${1}${BRAND}\${2}/" /etc/grub.d/11_lordos_text
fi

if [ -f /boot/refind_linux.conf ]; then
  echo "== 2b. rEFInd quiet splash flags"
  backup /boot/refind_linux.conf
  if ! grep -q 'quiet splash' /boot/refind_linux.conf; then
    perl -i -pe 'if ($. == 1) { s/"\s*$/ quiet splash loglevel=3 systemd.show_status=auto"/ }' /boot/refind_linux.conf
  fi
fi

echo "== 3. Plymouth theme & wordmarks"
MURRAY_PLY_DIR="/usr/share/plymouth/themes/murrayos"
TMP_PLY=$(mktemp -d)
trap 'rm -rf "$TMP_PLY"' EXIT

if [ -d "$PLY_DIR" ]; then
  if [ -f "$PLY_DIR/lordos.plymouth" ]; then
    backup "$PLY_DIR/lordos.plymouth"
    perl -i -pe 's/LordOS/'"$BRAND"'/g if /^(?:Name|Description)=/' "$PLY_DIR/lordos.plymouth"
  fi
  for img in wordmark.png wordmark@2x.png; do
    if [ -f "$LOCAL_PLY/$img" ] && is_png "$LOCAL_PLY/$img"; then
      src="$LOCAL_PLY/$img"
    else
      echo "  downloading $img from GitHub..."
      curl -fsSL "$REPO_RAW/$img" -o "$TMP_PLY/$img"
      if ! is_png "$TMP_PLY/$img"; then
        echo "error: downloaded $img is not a valid PNG"
        exit 1
      fi
      src="$TMP_PLY/$img"
    fi
    backup "$PLY_DIR/$img"
    install -m 644 "$src" "$PLY_DIR/$img"
    echo "  installed $PLY_DIR/$img"
  done
else
  echo "  installing standalone MurrayOS Plymouth theme to $MURRAY_PLY_DIR..."
  mkdir -p "$MURRAY_PLY_DIR"
  for f in "bullet.png" "bullet@2x.png" "cap-end.png" "cap-end@2x.png" "cap-start.png" "cap-start@2x.png" "crown.png" "crown@2x.png" "entry.png" "entry@2x.png" "fill.png" "fill@2x.png" "glow.png" "glow@2x.png" "lock.png" "lock@2x.png" "murrayos.plymouth" "murrayos.script" "track.png" "track@2x.png" "wordmark.png" "wordmark@2x.png"; do
    echo "  downloading $f..."
    curl -fsSL "$REPO_RAW/$f" -o "$TMP_PLY/$f"
    if [ "${f##*.}" = "png" ] && ! is_png "$TMP_PLY/$f"; then
      echo "error: downloaded $f is not a valid PNG"
      exit 1
    fi
    install -m 644 "$TMP_PLY/$f" "$MURRAY_PLY_DIR/$f"
  done
  if [ -f "$MURRAY_PLY_DIR/murrayos.plymouth" ]; then
    perl -i -pe "s|^ImageDir=.*|ImageDir=$MURRAY_PLY_DIR|; s|^ScriptFile=.*|ScriptFile=$MURRAY_PLY_DIR/murrayos.script|" "$MURRAY_PLY_DIR/murrayos.plymouth"
  fi
fi

echo "== 4. GTK theme display labels"
for theme in /usr/share/themes/LordOS/index.theme /usr/share/themes/LordOS-dark/index.theme; do
  if [ -f "$theme" ]; then
    backup "$theme"
    perl -i -pe 's/LordOS/'"$BRAND"'/g if /^(?:Name|Comment)=/' "$theme"
  fi
done

echo "== 5. Uncompiled UI text (locales & help)"
if [ -d /usr/lib/lordos/assets/locales ]; then
  while IFS= read -r -d '' f; do
    backup "$f"
    BRAND="$BRAND" perl -i -ne '
      if (/^(\s*"(?:[^"\\]|\\.)*"\s*:\s*)(.*)$/s) {
        my ($k,$v) = ($1, $2);
        if ($k =~ /espHasLordOS/) { print$_; next; }
        $v =~ s/(?<![A-Za-z0-9_\/.~])LordOS(?![A-Za-z0-9_\/]|-[A-Za-z0-9]|\.[a-z])/$ENV{BRAND}/g;
        print $k,$v;
      } else { print $_; }
    ' "$f"
  done < <(find /usr/lib/lordos/assets/locales -type f -name '*.json' -exec grep -lZ 'LordOS' {} + 2>/dev/null || true)
fi

if [ -d /usr/lib/lordos/assets/help ]; then
  while IFS= read -r -d '' f; do
    backup "$f"
    BRAND="$BRAND" perl -i -ne '
      our $fence;
      if (/^\s*(?:```|~~~)/) { $fence = !$fence; print $_; next; }
      if ($fence) { print $_; next; }
      my @p = split /(`[^`\n]*`)/, $_, -1;
      for my $i (0 .. $#p) {
        $p[$i] =~ s/(?<![A-Za-z0-9_\/.~])LordOS(?![A-Za-z0-9_\/]|-[A-Za-z0-9]|\.[a-z])/$ENV{BRAND}/g unless $p[$i] =~ /^`/;
      }
      print join("", @p);
    ' "$f"
  done < <(find /usr/lib/lordos/assets/help -type f -name '*.md' -exec grep -lZ 'LordOS' {} + 2>/dev/null || true)
fi

echo "== 6. Rebuilding GRUB & initramfs"
if command -v plymouth-set-default-theme >/dev/null 2>&1; then
  if [ -d "$PLY_DIR" ]; then
    plymouth-set-default-theme lordos
  elif [ -f "/usr/share/plymouth/themes/murrayos/murrayos.plymouth" ]; then
    plymouth-set-default-theme murrayos
  fi
fi
command -v update-grub >/dev/null 2>&1 && update-grub
update-initramfs -u -k all

echo "== 7. Installing murrayos-update helper"
cat <<'HELPER' > /usr/local/bin/murrayos-update
#!/usr/bin/env bash
set -euo pipefail
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
ts=$(date +%s)
curl -fsSL "https://murrayos.jraebrown.com?t=$ts" -o "$tmp"
sudo bash "$tmp"
HELPER
chmod +x /usr/local/bin/murrayos-update

echo "== 8. Installing APT post-invoke rebrand hook"
cat <<'HOOK' > /usr/local/bin/murrayos-apt-hook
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
HOOK
chmod +x /usr/local/bin/murrayos-apt-hook

cat <<'APTCONF' > /etc/apt/apt.conf.d/99-murrayos-rebrand
DPkg::Post-Invoke { "/usr/local/bin/murrayos-apt-hook"; };
APTCONF


if [ -f /usr/share/gnome-shell/gnome-shell-theme.gresource ]; then
  echo "== GDM3 MurrayOS logo & deep purple theme"
  mkdir -p /usr/local/share/murrayos
  curl -fsSL "https://raw.githubusercontent.com/jraebrown/MurrayOS/murrayos/docs/brand/png/logo-horizontal-dark-400.png" -o /usr/local/share/murrayos/gdm-logo.png
  chmod 644 /usr/local/share/murrayos/gdm-logo.png

  if [ -f /etc/gdm3/greeter.dconf-defaults ]; then
    backup /etc/gdm3/greeter.dconf-defaults
    perl -i -pe "s|^#?\s*logo=.*|logo='/usr/local/share/murrayos/gdm-logo.png'|" /etc/gdm3/greeter.dconf-defaults
    if ! grep -q "gdm-logo.png" /etc/gdm3/greeter.dconf-defaults; then
      printf "\n[org/gnome/login-screen]\nlogo='/usr/local/share/murrayos/gdm-logo.png'\n" >> /etc/gdm3/greeter.dconf-defaults
    fi
    dconf update 2>/dev/null || true
  fi

  GST=/usr/share/gnome-shell/gnome-shell-theme.gresource
  if command -v glib-compile-resources >/dev/null 2>&1 && ! grep -q "MurrayOS deep purple GDM background" "$GST" 2>/dev/null; then
    cp -n "$GST" "${GST}.orig"
    TMP_GDM=$(mktemp -d)
    for r in $(gresource list "$GST"); do
      rel="${r#/org/gnome/shell/theme/}"
      mkdir -p "$TMP_GDM/$(dirname "$rel")"
      gresource extract "$GST" "$r" > "$TMP_GDM/$rel"
    done
    for css in "$TMP_GDM"/*.css; do
      [ -f "$css" ] || continue
      cat >> "$css" <<'GDMCSS'

/* MurrayOS deep purple GDM background */
#lockDialogGroup {
  background-color: #160b24 !important;
  background-gradient-direction: vertical !important;
  background-gradient-start: #26133d !important;
  background-gradient-end: #10071c !important;
}
.login-dialog {
  background-color: transparent !important;
}
GDMCSS
    done
    {
      echo '<?xml version="1.0" encoding="UTF-8"?>'
      echo '<gresources>'
      echo '  <gresource prefix="/org/gnome/shell/theme">'
      for r in $(gresource list "$GST"); do
        echo "    <file>${r#/org/gnome/shell/theme/}</file>"
      done
      echo '  </gresource>'
      echo '</gresources>'
    } > "$TMP_GDM/gnome-shell-theme.gresource.xml"
    glib-compile-resources --sourcedir="$TMP_GDM" --target="$TMP_GDM/gnome-shell-theme.gresource" "$TMP_GDM/gnome-shell-theme.gresource.xml"
    cp "$TMP_GDM/gnome-shell-theme.gresource" "$GST"
    rm -rf "$TMP_GDM"
  fi
fi


echo "== MurrayOS performance, zram, boot & Chrome optimizations"

# 1. Mask/disable slow or redundant boot services
systemctl mask NetworkManager-wait-online.service iio-sensor-proxy.service 2>/dev/null || true
systemctl disable --now blueman-mechanism.service 2>/dev/null || true
if systemctl list-unit-files docker.socket >/dev/null 2>&1; then
  systemctl disable docker.service containerd.service 2>/dev/null || true
  systemctl enable docker.socket 2>/dev/null || true
fi

# 2. Drop obsolete parallel-port printer modules
if [ -f /etc/default/cups ]; then
  sed -i 's/^LOAD_LP_MODULE=yes/LOAD_LP_MODULE=no/' /etc/default/cups || true
fi
rm -f /etc/modules-load.d/cups-filters.conf

# 3. Shorten rEFInd boot menu timeout to 3s
if [ -f /boot/efi/EFI/refind/refind.conf ]; then
  sed -i 's/^timeout .*/timeout 3/' /boot/efi/EFI/refind/refind.conf || true
fi

# 4. Configure zram (50% RAM, zstd, priority 100) and sysctl tuning
cat > /etc/systemd/zram-generator.conf <<'ZRAM'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
swap-priority = 100
ZRAM

cat > /etc/sysctl.d/99-swappiness.conf <<'SYSCTL'
vm.swappiness=60
vm.page-cluster=0
SYSCTL
sysctl -p /etc/sysctl.d/99-swappiness.conf >/dev/null 2>&1 || true

# 5. Per-user GNOME/Chrome optimizations (safe when run as root or via APT hook)
for u_home in /home/*; do
  [ -d "$u_home" ] || continue
  u_name=$(basename "$u_home")
  id "$u_name" >/dev/null 2>&1 || continue

  # Mute leftover Mint/Warpinator autostart apps in GNOME
  mkdir -p "$u_home/.config/autostart"
  for app in mintreport mintupdate mintwelcome warpinator-autostart; do
    if [ -f "/etc/xdg/autostart/${app}.desktop" ] && [ ! -f "$u_home/.config/autostart/${app}.desktop" ]; then
      cp "/etc/xdg/autostart/${app}.desktop" "$u_home/.config/autostart/"
      echo "Hidden=true" >> "$u_home/.config/autostart/${app}.desktop"
    fi
  done
  chown -R "$u_name:$u_name" "$u_home/.config/autostart"

  # Chrome Wayland + GL + RAM-backed disk cache (.desktop override)
  if [ -f /usr/share/applications/google-chrome.desktop ]; then
    mkdir -p "$u_home/.local/share/applications"
    cp /usr/share/applications/google-chrome.desktop "$u_home/.local/share/applications/google-chrome.desktop"
    sed -i 's|Exec=/usr/bin/google-chrome-stable|Exec=/usr/bin/google-chrome-stable --ozone-platform-hint=auto --use-gl=angle --use-angle=gl --disk-cache-dir=/dev/shm/chrome-cache --disk-cache-size=536870912|g' "$u_home/.local/share/applications/google-chrome.desktop"
    chown -R "$u_name:$u_name" "$u_home/.local/share/applications"
  fi
done

echo "== Done! Backups saved in: $BK_DIR"
