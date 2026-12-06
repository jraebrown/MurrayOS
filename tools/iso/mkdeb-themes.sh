#!/bin/sh
# mkdeb-themes.sh — builds murrayos-themes_<version>_all.deb: the official desktops Classic, Workspaces and Luna, apart
# from murrayos (0.8.9.6.3, approved by the maintainer on 2026-11-28; docs/SIGNING.md "Package manifests",
# docs/RELEASING.md "murrayos-themes").
#
#   tools/iso/mkdeb-themes.sh <output folder>      (from the repository root, after npm run build; needs dpkg-deb)
#
# Prints only the path of the package on standard output. Contents, nothing else:
#   /usr/lib/murrayos/themes/<id>/                       theme.json, theme.bundle.js and assets/, for each id in
#                                                      tools/iso/murrayos-themes.ids (themes/<id> pinned from
#                                                      MurrayOS-themes-official by tools/themes-sync.mjs, built by
#                                                      npm run build)
#   /usr/lib/murrayos/code-manifest.d/murrayos-themes.json the package's own code manifest (tools/code-manifest.mjs)
#   /usr/lib/murrayos/code-manifest.d/murrayos-themes.sig  its Ed25519 signature with the release key (tools/release/
#                                                      sign-code.sh, on the maintainer's MurrayOS)
#   /usr/share/doc/murrayos-themes/                      copyright, changelog
#
# lord-server checks the pair with the key compiled into it and uses it only for paths under themes/<id>/ of those ids
# (server/src/sec/codesig.c, a fixed table); Flow and the login screen stay in murrayos, so a desktop always starts
# without this package.
#
# Coupling: each theme bundle embeds the SDK, the runtime and every native app of the tree it was built from, so this
# package Depends on that exact murrayos (= <version in package.json>), and the manifest's "murrayos" must say the same
# (lord-server refuses its themes next to any other code-manifest.json). murrayos Recommends murrayos-themes.
# Version: murrayos's, or <murrayos>+t<N> for a rebuild of the same tree with newer themes between releases
# (THEMES_SERIAL=N when the manifest is written and signed: the version comes from the signed manifest itself).
#
# Upgrade from a murrayos that still had these themes (up to 0.8.9.6.2): Replaces and Breaks murrayos (<< <murrayos
# version>), so dpkg moves the files to this package in either unpack order and no file is ever owned twice.
#
# REQUIRE_SIGNED_CODE=1 (a release) refuses a missing signature and checks the staged pair with lord-server
# --check-code --require-signed next to the tree's signed code-manifest.json. CODE_CHECK_SERVER names a lord-server
# built for this host when server/build is another architecture's.
set -eu
OUTDIR=${1:?usage: mkdeb-themes.sh <output folder>}
M=code-manifest.d/murrayos-themes.json
SIG=code-manifest.d/murrayos-themes.sig
[ -f package.json ] && [ -d themes ] && [ -f tools/iso/murrayos-themes.ids ] || { echo "mkdeb-themes.sh: run from the repository root" >&2; exit 1; }
[ -d "$OUTDIR" ] || { echo "no such folder: $OUTDIR" >&2; exit 1; }
command -v dpkg-deb >/dev/null || { echo "missing dpkg-deb" >&2; exit 1; }
[ -f "$M" ] || { echo "missing $M (npm run build writes it)" >&2; exit 1; }
[ -f code-manifest.json ] || { echo "missing code-manifest.json (npm run build writes it)" >&2; exit 1; }
LV=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' package.json | head -1)
IDS=$(grep -v '^#' tools/iso/murrayos-themes.ids | tr -s ' \n' ' ')

# the manifest as tools/code-manifest.mjs writes it: one header field per line, one file per line
field() { sed -n "s/^  \"$1\": \"\\([^\"]*\\)\",\$/\\1/p" "$M"; }
[ "$(field package)" = murrayos-themes ] || { echo "$M: not murrayos-themes' manifest" >&2; exit 1; }
VERSION=$(field version)
[ "$(field murrayos)" = "$LV" ] || { echo "$M was built with MurrayOS $(field murrayos), package.json says $LV: npm run build" >&2; exit 1; }
case "$VERSION" in
    "$LV"|"$LV"+t[1-9]|"$LV"+t[1-9][0-9]) ;;
    *) echo "$M: version $VERSION is neither $LV nor $LV+t<N>" >&2; exit 1 ;;
esac
listed=$(sed -n 's/^    { "path": "\([^"]*\)".*/\1/p' "$M" | LC_ALL=C sort)
want=$(for id in $IDS; do echo "themes/$id/theme.bundle.js"; done | LC_ALL=C sort)
[ "$listed" = "$want" ] || { printf '%s lists\n%s\ninstead of\n%s\n' "$M" "$listed" "$want" >&2; exit 1; }
if [ "${REQUIRE_SIGNED_CODE:-0}" = 1 ]; then
    [ -f "$SIG" ] || { echo "missing $SIG: sign it on the maintainer's machine (tools/release/sign-code.sh)" >&2; exit 1; }
    [ -f code-manifest.sig ] || { echo "missing code-manifest.sig: sign the tree on the maintainer's machine (tools/release/sign-code.sh)" >&2; exit 1; }
elif [ ! -f "$SIG" ]; then
    echo "warning: $SIG missing: a development package (a release lord-server refuses its themes)" >&2
fi

EPOCH=${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct 2>/dev/null || date +%s)}
RFC=$(LC_ALL=C date -u -R -d "@$EPOCH" 2>/dev/null || LC_ALL=C date -u -j -r "$EPOCH" '+%a, %d %b %Y %H:%M:%S +0000')
STAMP=$(TZ=UTC date -u -d "@$EPOCH" +%Y%m%d%H%M.%S 2>/dev/null || TZ=UTC date -u -j -r "$EPOCH" +%Y%m%d%H%M.%S)

PKG=$(mktemp -d)
CHK=$(mktemp -d)
trap 'rm -rf "$PKG" "$CHK"' EXIT
L="$PKG/usr/lib/murrayos"
D="$PKG/usr/share/doc/murrayos-themes"
install -d "$L/themes" "$L/code-manifest.d" "$D" "$PKG/DEBIAN"
# the same files tools/iso/mkdeb.sh installed for these themes until 0.8.9.6.2
for id in $IDS; do
    [ -f "themes/$id/theme.json" ] && [ -f "themes/$id/theme.bundle.js" ] || { echo "themes/$id is not built (npm run build)" >&2; exit 1; }
    install -d "$L/themes/$id"
    install -m 644 "themes/$id/theme.json" "themes/$id/theme.bundle.js" "$L/themes/$id/"
    [ -d "themes/$id/assets" ] && cp -r "themes/$id/assets" "$L/themes/$id/"
done
install -m 644 "$M" "$L/code-manifest.d/murrayos-themes.json"
[ -f "$SIG" ] && install -m 644 "$SIG" "$L/code-manifest.d/murrayos-themes.sig"

# lord-server checks the staged package the way a session will, next to this tree's code-manifest.json (the coupling)
cp -a "$L/." "$CHK/"
install -m 644 code-manifest.json "$CHK/code-manifest.json"
[ -f code-manifest.sig ] && install -m 644 code-manifest.sig "$CHK/code-manifest.sig"
REQ=""
[ "${REQUIRE_SIGNED_CODE:-0}" = 1 ] && REQ=--require-signed
"${CODE_CHECK_SERVER:-server/build/lord-server}" --check-code "$CHK" --package murrayos-themes $REQ > "$PKG/code-check.log" 2>&1 || {
    tail -20 "$PKG/code-check.log" >&2; echo "the staged murrayos-themes does not match its manifest" >&2; exit 1; }
tail -1 "$PKG/code-check.log" >&2; rm -f "$PKG/code-check.log"

cat > "$D/copyright" <<'C'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: MurrayOS
Source: https://github.com/jraebrown/MurrayOS

Files: *
Copyright: 2026 iPERFEX and the LordOS contributors
License: Expat
Comment: The themes' sources come from https://github.com/lordbasex/LordOS-themes-official
 (pinned in MurrayOS's themes/upstream.json). Each theme.bundle.js also contains
 MurrayOS's SDK and native apps, React and the other libraries listed in
 /usr/share/doc/murrayos/copyright, under the licences given there.
 .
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
C
printf 'murrayos-themes (%s) trixie; urgency=medium\n\n  * The official desktops Classic, Workspaces and Luna for MurrayOS %s, built by tools/iso/mkdeb-themes.sh.\n\n -- MurrayOS <lord.basex@gmail.com>  %s\n' \
    "$VERSION" "$LV" "$RFC" | gzip -9n > "$D/changelog.gz"
find "$PKG/usr" -type d -exec chmod 755 {} +
find "$PKG/usr" -type f -exec chmod 644 {} +
(cd "$PKG" && find usr -type f | LC_ALL=C sort | xargs md5sum) > "$PKG/DEBIAN/md5sums"
SIZE=$(du -sk "$PKG/usr" | awk '{print $1}')
cat > "$PKG/DEBIAN/control" <<C
Package: murrayos-themes
Version: $VERSION
Architecture: all
Maintainer: MurrayOS <lord.basex@gmail.com>
Installed-Size: $SIZE
Depends: murrayos (= $LV)
Replaces: murrayos (<< $LV)
Breaks: murrayos (<< $LV)
Section: x11
Priority: optional
Homepage: https://github.com/jraebrown/MurrayOS
Description: official MurrayOS desktops: Classic, Workspaces and Luna
 The MurrayOS desktops besides Flow: Classic (a centered taskbar with a start
 menu), Workspaces (activities with their own apps, tiling per display) and
 Luna (a tribute to the desktops of 2001). MurrayOS checks every one against this
 package's code manifest, signed with the MurrayOS release key, before it runs.
 Flow and the login screen are part of the murrayos package, so MurrayOS always
 starts without this one. Updated through the MurrayOS repository, also between
 MurrayOS releases.
C
chmod 644 "$PKG/DEBIAN/control" "$PKG/DEBIAN/md5sums"
chmod 755 "$PKG/DEBIAN"
find "$PKG" -exec env TZ=UTC touch -h -t "$STAMP" {} +
OUT="$OUTDIR/murrayos-themes_${VERSION}_all.deb"
SOURCE_DATE_EPOCH=$EPOCH dpkg-deb --root-owner-group -Zxz --build "$PKG" "$OUT" >/dev/null
echo "$OUT"
