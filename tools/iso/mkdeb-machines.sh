#!/bin/sh
# mkdeb-machines.sh — builds murrayos-machines_<version>_<arch>.deb: Machines' own programs and data, apart from murrayos
# (0.8.9.6.3, approved by the maintainer on 2026-11-29: Machines and Databases are optional MurrayOS apps; docs/PACKAGES.md
# "Optional MurrayOS apps", docs/RELEASING.md "Optional MurrayOS apps").
#
#   tools/iso/mkdeb-machines.sh <output folder>     (from the repository root, after make -C server; needs dpkg-deb)
#   DEB_ARCH=arm64 …                                 another architecture's server/build (tools/rpi/build-img.sh)
#
# Prints only the path of the package on standard output. Contents, the files tools/iso/mkdeb.sh installed for Machines
# until 0.8.9.6.2, nothing else:
#   /usr/lib/murrayos/bin/lord-vm, lord-vmdisplay      the supervisor of one machine and its display helper
#   /usr/lib/murrayos/bin/lord-vmunpack                a machine group's verified archive unpacked in its sandbox (Whonix)
#   /usr/lib/murrayos/bin/lord-pgpv                    the OpenPGP check of a system the person added, in its sandbox
#   /usr/lib/murrayos/bin/machines, /usr/bin/machines, /usr/bin/lordvm   Machines from the terminal, with its bash completion
#   /usr/lib/murrayos/lib/lord-vm-usb.so, murrayos-venus-shim.so            preloaded by lord-vm into a machine's QEMU
#   /usr/lib/murrayos/guest/murrayos-guest-tools-<arch>.iso                 the Guest Tools disc (its SHA-256 is lord-vm's)
#   /usr/lib/murrayos/guest/windows/murrayos-guest-win.exe                  the Windows guest tools (amd64)
#   /usr/lib/murrayos/firmware/murrayos-gvt-gop.rom                         the GVT-g GOP option ROM (amd64)
#   /usr/lib/murrayos/assets/machines/                 the download catalog, the makers' keys, the marks and symbols
#   /usr/lib/systemd/logind.conf.d/murrayos-machines.conf, /usr/lib/tmpfiles.d/murrayos-thp.conf
#   /usr/share/doc/murrayos-machines/                  copyright, changelog
#
# The Machines app itself (apps/machines) is in every desktop's bundle, verified with murrayos's code-manifest.json: this
# package carries no JavaScript, so it has no code manifest of its own. Without it the app is left out of the launcher
# and the Dock and offers this package from the Store (sdk/optionalapps.js). The root parts (lord-sessiond's machine
# scopes, the admin helper's closed vm-* and gpu-* actions, the firewall's murrayos:machines) stay in murrayos, under the
# same rules (AGENTS.md); an action that needs a file of this package refuses without it.
#
# Coupling: Depends murrayos (= <version in package.json>) (lord-vm and lord-server speak a protocol of the same tree);
# Replaces and Breaks murrayos (<< <version>), so dpkg moves the files from an older murrayos in either unpack order.
# murrayos Recommends murrayos-machines (the Store's update installs the Recommends a new version adds: a system that had
# Machines keeps it) and Breaks murrayos-machines (<< <version>). The images install no Recommends: a new system has none.
#
# Removing it: refused while a machine runs (prerm; the Store refuses first); then root's cache of downloaded installer
# images and checksum lists (/var/lib/murrayos/machines) and the kvm udev rule Machines wrote go too. Never the person's
# machines (~/Machines) or settings: they are theirs and come back with the package.
set -eu
OUTDIR=${1:?usage: mkdeb-machines.sh <output folder>}
[ -f package.json ] && [ -d server ] && [ -d assets/machines ] || { echo "mkdeb-machines.sh: run from the repository root" >&2; exit 1; }
[ -d "$OUTDIR" ] || { echo "no such folder: $OUTDIR" >&2; exit 1; }
command -v dpkg-deb >/dev/null || { echo "missing dpkg-deb" >&2; exit 1; }
VERSION=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' package.json | head -1)
ARCH=${DEB_ARCH:-$(dpkg --print-architecture)}
B=server/build
for b in lord-vm lord-vmdisplay lord-vmunpack lord-pgpv machines; do
    [ -x "$B/$b" ] || { echo "missing $B/$b (make -C server; lord-vmdisplay needs libsystemd-dev)" >&2; exit 1; }
done
[ -f "$B/murrayos-guest-tools.iso" ] || { echo "missing $B/murrayos-guest-tools.iso (make -C server)" >&2; exit 1; }
if [ "$ARCH" = amd64 ] && [ ! -f "$B/murrayos-guest-win.exe" ]; then
    case " ${ALLOW_MISSING:-} " in *" murrayos-guest-win.exe "*) echo "mkdeb-machines: leaving out murrayos-guest-win.exe (ALLOW_MISSING)" >&2 ;;
    *) echo "missing $B/murrayos-guest-win.exe (make -C server, with gcc-mingw-w64-x86-64-posix)" >&2; exit 1 ;; esac
fi
STRIP=strip
if [ "$ARCH" = arm64 ] && [ "$(dpkg --print-architecture)" != arm64 ]; then
    STRIP=aarch64-linux-gnu-strip
    command -v "$STRIP" > /dev/null || { echo "missing $STRIP (binutils-aarch64-linux-gnu)" >&2; exit 1; }
fi

EPOCH=${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct 2>/dev/null || date +%s)}
RFC=$(LC_ALL=C date -u -R -d "@$EPOCH" 2>/dev/null || LC_ALL=C date -u -j -r "$EPOCH" '+%a, %d %b %Y %H:%M:%S +0000')
STAMP=$(TZ=UTC date -u -d "@$EPOCH" +%Y%m%d%H%M.%S 2>/dev/null || TZ=UTC date -u -j -r "$EPOCH" +%Y%m%d%H%M.%S)

PKG=$(mktemp -d)
trap 'rm -rf "$PKG"' EXIT
L="$PKG/usr/lib/murrayos"
D="$PKG/usr/share/doc/murrayos-machines"
install -d "$L/bin" "$L/lib" "$L/guest" "$L/assets" "$PKG/usr/bin" "$PKG/usr/share/bash-completion/completions" "$D" "$PKG/DEBIAN"
# lord-vm supervises one machine, lord-vmdisplay carries its picture and input (docs/VIRTUALIZATION.md, "Phase 1
# implementation"); lord-vmunpack (approved 2026-11-23) and lord-pgpv (approved 2026-11-22) are started only by them and
# by lord-server, from this folder. QEMU and passt aren't dependencies: Machines asks for them (Requirements).
for b in lord-vm lord-vmdisplay lord-vmunpack lord-pgpv; do
    install -m 755 "$B/$b" "$L/bin/$b"
    "$STRIP" --strip-unneeded "$L/bin/$b" 2>/dev/null || true
done
# Machines from the terminal: next to lord-vm, which it runs (/proc/self/exe); its texts are murrayos's (../assets/locales)
install -m 755 "$B/machines" "$L/bin/machines"
"$STRIP" --strip-unneeded "$L/bin/machines" 2>/dev/null || true
ln -s ../lib/murrayos/bin/machines "$PKG/usr/bin/machines"
ln -s ../lib/murrayos/bin/machines "$PKG/usr/bin/lordvm"
install -m 644 packaging/bash-completion/machines "$PKG/usr/share/bash-completion/completions/machines"
ln -s machines "$PKG/usr/share/bash-completion/completions/lordvm"
# preloaded by lord-vm into the QEMU of a machine with USB devices (lord-vm-usb.so, AGENTS.md "Machines' USB devices") or
# Vulkan (murrayos-venus-shim.so); root's, 644, at these fixed paths only
for so in lord-vm-usb.so murrayos-venus-shim.so; do
    [ -f "$B/$so" ] || continue
    install -m 644 "$B/$so" "$L/lib/$so"
    "$STRIP" --strip-unneeded "$L/lib/$so" 2>/dev/null || true
done
# the Guest Tools disc: lord-vm attaches it only if its SHA-256 is the one compiled into it (the same make built both),
# so it's copied as it is. murrayos-guest itself stays in murrayos: MurrayOS as a Machines guest runs it.
install -m 644 "$B/murrayos-guest-tools.iso" "$L/guest/murrayos-guest-tools-$ARCH.iso"
if [ -f "$B/murrayos-guest-win.exe" ]; then
    install -d "$L/guest/windows"
    install -m 644 "$B/murrayos-guest-win.exe" "$L/guest/windows/murrayos-guest-win.exe"
fi
# MurrayOS's own GOP option ROM for Intel GVT-g vGPUs, the reproducible build committed in firmware/gvt-gop/prebuilt
if [ "$ARCH" = amd64 ]; then
    (cd firmware/gvt-gop/prebuilt && sha256sum -c --quiet SHA256SUMS) || { echo "firmware/gvt-gop/prebuilt: the ROM doesn't match its SHA256SUMS" >&2; exit 1; }
    install -d "$L/firmware"
    install -m 644 firmware/gvt-gop/prebuilt/murrayos-gvt-gop.rom "$L/firmware/murrayos-gvt-gop.rom"
fi
# the download catalog root reads (vm-image-get), the makers' keys it pins, the marks and symbols the app draws
cp -r assets/machines "$L/assets/"
install -d "$L/assets/machines/keys"
install -m 644 packaging/keys/machines/*.asc "$L/assets/machines/keys/"
# a shutdown waits up to 45 s for running machines to be saved (docs/VIRTUALIZATION.md 6.1); shared memory gets 2 MB pages
# where it asks for them (3.7.2)
install -D -m 644 packaging/systemd/logind-murrayos-machines.conf "$PKG/usr/lib/systemd/logind.conf.d/murrayos-machines.conf"
install -D -m 644 packaging/systemd/tmpfiles-murrayos-thp.conf "$PKG/usr/lib/tmpfiles.d/murrayos-thp.conf"

cat > "$D/copyright" <<'C'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: MurrayOS
Source: https://github.com/jraebrown/MurrayOS

Files: *
Copyright: 2026 iPERFEX and the LordOS contributors
License: Expat
 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:
 .
 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.
 .
 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
Comment: usr/lib/murrayos/assets/machines/keys holds the public OpenPGP keys the
 systems' makers publish (packaging/keys/machines), as they publish them.
C
printf 'murrayos-machines (%s) trixie; urgency=medium\n\n  * Machines for MurrayOS %s, built by tools/iso/mkdeb-machines.sh.\n\n -- MurrayOS <lord.basex@gmail.com>  %s\n' \
    "$VERSION" "$VERSION" "$RFC" | gzip -9n > "$D/changelog.gz"

cat > "$PKG/DEBIAN/postinst" <<'C'
#!/bin/sh
set -e
# the shutdown delay and the shared memory pages now, not at the next boot (what migrations 010 and 011 did for murrayos)
if [ "$1" = configure ] && [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
    systemctl reload systemd-logind >/dev/null 2>&1 || true
    command -v systemd-tmpfiles >/dev/null 2>&1 && { systemd-tmpfiles --create /usr/lib/tmpfiles.d/murrayos-thp.conf >/dev/null 2>&1 || true; }
fi
exit 0
C
cat > "$PKG/DEBIAN/prerm" <<'C'
#!/bin/sh
set -e
# removing Machines never stops a running machine: shut it down in Machines first (the Store says so before it asks)
if [ "$1" = remove ] && command -v pgrep >/dev/null 2>&1 && pgrep -x lord-vm >/dev/null 2>&1; then
    echo "murrayos-machines: a virtual machine is running; shut it down in Machines before removing it" >&2
    exit 1
fi
exit 0
C
cat > "$PKG/DEBIAN/postrm" <<'C'
#!/bin/sh
set -e
# root's own Machines files: the installer images and checksum lists it downloaded for the person (vm-image-get), and the
# udev rule vm-kvm wrote, only while it says what MurrayOS writes. Never the person's machines or settings: they are theirs.
if [ "$1" = remove ] || [ "$1" = purge ]; then
    rm -rf /var/lib/murrayos/machines
    R=/etc/udev/rules.d/71-murrayos-kvm.rules
    if [ -f "$R" ] && head -n 1 "$R" | grep -qx '# MurrayOS Machines (vm-kvm): /dev/kvm is the kvm group.s, and keeps the access list Machines gives it.'; then
        rm -f "$R"
        command -v udevadm >/dev/null 2>&1 && { udevadm control --reload >/dev/null 2>&1 || true; }
    fi
    if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then systemctl reload systemd-logind >/dev/null 2>&1 || true; fi
fi
exit 0
C
chmod 755 "$PKG/DEBIAN/postinst" "$PKG/DEBIAN/prerm" "$PKG/DEBIAN/postrm"
find "$PKG/usr" -type d -exec chmod 755 {} +
find "$PKG/usr/share" "$PKG/usr/lib/murrayos/assets" "$PKG/usr/lib/murrayos/guest" "$PKG/usr/lib/murrayos/lib" "$PKG/usr/lib/systemd" "$PKG/usr/lib/tmpfiles.d" -type f -exec chmod 644 {} +
[ -d "$L/firmware" ] && find "$L/firmware" -type f -exec chmod 644 {} +
(cd "$PKG" && find usr -type f | LC_ALL=C sort | xargs md5sum) > "$PKG/DEBIAN/md5sums"
SIZE=$(du -sk "$PKG/usr" | awk '{print $1}')
cat > "$PKG/DEBIAN/control" <<C
Package: murrayos-machines
Version: $VERSION
Architecture: $ARCH
Maintainer: MurrayOS <lord.basex@gmail.com>
Installed-Size: $SIZE
Depends: murrayos (= $VERSION), libc6 (>= 2.38), libsystemd0
Replaces: murrayos (<< $VERSION)
Breaks: murrayos (<< $VERSION)
Section: admin
Priority: optional
Homepage: https://github.com/jraebrown/MurrayOS
Description: Machines for MurrayOS: other operating systems in windows
 The programs of MurrayOS's Machines app: lord-vm, which supervises each virtual
 machine in its own sandbox, lord-vmdisplay, which carries its picture, sound
 and input, the machines command, the guest tools discs and the download
 catalog. QEMU is installed by Machines itself when a machine first needs it.
 The app is part of the MurrayOS desktop; without this package it offers it from
 the Store. Removing it keeps the machines in the Machines folder.
C
chmod 644 "$PKG/DEBIAN/control" "$PKG/DEBIAN/md5sums"
chmod 755 "$PKG" "$PKG/DEBIAN"
find "$PKG" -exec env TZ=UTC touch -h -t "$STAMP" {} +
OUT="$OUTDIR/murrayos-machines_${VERSION}_$ARCH.deb"
SOURCE_DATE_EPOCH=$EPOCH dpkg-deb --root-owner-group -Zxz --build "$PKG" "$OUT" >/dev/null
echo "$OUT"
