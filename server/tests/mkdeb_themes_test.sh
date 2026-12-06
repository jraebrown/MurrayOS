#!/bin/sh
# mkdeb_themes_test.sh — the two packages of 0.8.9.6.3's split (docs/SIGNING.md "Package manifests"): murrayos from
# tools/iso/mkdeb.sh and murrayos-themes from tools/iso/mkdeb-themes.sh, built from this tree, then
#   - their file sets don't overlap, murrayos-themes holds only Classic, Workspaces, Luna and its own manifest, murrayos
#     keeps Flow and the login screen and no code-manifest.d;
#   - the control fields: murrayos-themes Depends on the exact murrayos and Replaces/Breaks the older ones, murrayos
#     Recommends murrayos-themes and Breaks the older ones;
#   - dpkg itself (unprivileged, in a scratch --root, maintainer scripts left out): upgrading from a murrayos that still had
#     the themes works in both unpack orders and leaves every file with one owner; removing murrayos-themes leaves Flow;
#     murrayos-themes alone is refused.
# Run from server/ (tests/run_suites.sh does). Exit 77 without dpkg-deb, the built tree or lord-server; 1 on a failure.
cd "$(dirname "$0")/../.." || exit 1
command -v dpkg-deb >/dev/null 2>&1 && command -v dpkg >/dev/null 2>&1 || { echo "needs dpkg-deb and dpkg"; exit 77; }
[ -x server/build/lord-server ] || { echo "needs server/build/lord-server"; exit 77; }
[ -f themes/default/theme.bundle.js ] && [ -f code-manifest.d/murrayos-themes.json ] || { echo "needs npm run build"; exit 77; }
T=$(mktemp -d "${TMPDIR:-/tmp}/mkdebthemes.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
R=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; R=1; }
check() { what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
LV=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' package.json | head -1)
IDS=$(grep -v '^#' tools/iso/murrayos-themes.ids)

# the helpers this machine didn't build are left out of murrayos on purpose: this test is about the themes
allow=$(sed -n '/^for h in lord-media/,/; do$/p' tools/iso/mkdeb.sh | grep -o 'lord[a-z0-9-]*:' | tr -d : |
        while read -r b; do [ -x "server/build/$b" ] || printf '%s ' "$b"; done)
ALLOW_MISSING="$allow" sh tools/iso/mkdeb.sh "$T/murrayos.deb" > "$T/mkdeb.log" 2>&1 || { tail -20 "$T/mkdeb.log"; bad "mkdeb.sh builds murrayos"; exit 1; }
TH=$(sh tools/iso/mkdeb-themes.sh "$T" 2> "$T/mkdeb-themes.log") || { cat "$T/mkdeb-themes.log"; bad "mkdeb-themes.sh builds murrayos-themes"; exit 1; }
ok "both packages built ($(basename "$TH"))"

files() { dpkg-deb -c "$1" | awk '{print $6}' | sed 's|^\./|/|' | grep -v '/$' | LC_ALL=C sort; }
files "$T/murrayos.deb" > "$T/core.list"
files "$TH" > "$T/themes.list"
check "no file is in both packages" test -z "$(LC_ALL=C comm -12 "$T/core.list" "$T/themes.list")"
outside=$(while read -r p; do
    case "$p" in
        /usr/share/doc/murrayos-themes/*|/usr/lib/murrayos/code-manifest.d/murrayos-themes.json|/usr/lib/murrayos/code-manifest.d/murrayos-themes.sig) continue ;;
    esac
    mine=0
    for id in $IDS; do case "$p" in "/usr/lib/murrayos/themes/$id/"*) mine=1 ;; esac; done
    [ $mine = 1 ] || echo "$p"
done < "$T/themes.list")
check "murrayos-themes holds only its themes, its manifest and its docs" test -z "$outside"
for id in $IDS; do
    check "murrayos-themes has $id" grep -qx "/usr/lib/murrayos/themes/$id/theme.bundle.js" "$T/themes.list"
    check "murrayos has no $id" eval "! grep -q '^/usr/lib/murrayos/themes/$id/' '$T/core.list'"
done
for id in default greeter; do check "murrayos keeps $id" grep -qx "/usr/lib/murrayos/themes/$id/theme.bundle.js" "$T/core.list"; done
check "murrayos has no code-manifest.d" eval "! grep -q '^/usr/lib/murrayos/code-manifest.d' '$T/core.list'"
check "murrayos has code-manifest.json" grep -qx /usr/lib/murrayos/code-manifest.json "$T/core.list"

f() { dpkg-deb -f "$1" "$2"; }
check "murrayos-themes: Architecture all" test "$(f "$TH" Architecture)" = all
check "murrayos-themes: Depends: murrayos (= $LV)" test "$(f "$TH" Depends)" = "murrayos (= $LV)"
check "murrayos-themes: Replaces: murrayos (<< $LV)" test "$(f "$TH" Replaces)" = "murrayos (<< $LV)"
check "murrayos-themes: Breaks: murrayos (<< $LV)" test "$(f "$TH" Breaks)" = "murrayos (<< $LV)"
check "murrayos: Recommends murrayos-themes" eval "f '$T/murrayos.deb' Recommends | grep -q '\\(^\\|, \\)murrayos-themes,'"
check "murrayos: Breaks murrayos-themes (<< $LV)" eval "f '$T/murrayos.deb' Breaks | grep -q 'murrayos-themes (<< $LV)'"
check "murrayos-themes: its manifest is the tree's" eval "dpkg-deb --fsys-tarfile '$TH' | tar -xO ./usr/lib/murrayos/code-manifest.d/murrayos-themes.json | cmp -s - code-manifest.d/murrayos-themes.json"

# ---- dpkg, unprivileged in a scratch root: the packages' files without their maintainer scripts ----
# murrayos as built, minus its scripts (they start services); an older murrayos that still had the themes (0.8.9.6.2 and
# before): the same files plus the themes, version 0.0.1
dpkg-deb -R "$T/murrayos.deb" "$T/new" || exit 1
rm -f "$T/new/DEBIAN/preinst" "$T/new/DEBIAN/postinst" "$T/new/DEBIAN/prerm" "$T/new/DEBIAN/postrm"
dpkg-deb --root-owner-group -Zgzip -z1 -b "$T/new" "$T/new.deb" >/dev/null || exit 1
dpkg-deb -x "$TH" "$T/new"
rm -rf "$T/new/usr/lib/murrayos/code-manifest.d" "$T/new/usr/share/doc/murrayos-themes"
sed -i "s/^Version: .*/Version: 0.0.1/; /^Breaks:/d; /^Recommends:/d" "$T/new/DEBIAN/control"
dpkg-deb --root-owner-group -Zgzip -z1 -b "$T/new" "$T/old.deb" >/dev/null || exit 1
rm -rf "$T/new"

root() {    # a fresh dpkg database in $T/root
    rm -rf "$T/root"
    mkdir -p "$T/root/var/lib/dpkg/updates" "$T/root/var/lib/dpkg/info"
    : > "$T/root/var/lib/dpkg/status"
}
dp() { dpkg --root="$T/root" --admindir="$T/root/var/lib/dpkg" --force-not-root --force-bad-path --force-depends --log=/dev/null "$@" >> "$T/dpkg.log" 2>&1; }
owners() {   # every file of murrayos-themes has exactly that one owner
    for p in $(grep '^/usr/lib/murrayos/themes/' "$T/themes.list"); do
        o=$(dpkg --root="$T/root" --admindir="$T/root/var/lib/dpkg" --force-not-root -S "$p" 2>/dev/null | sed 's/:.*//')
        [ "$o" = murrayos-themes ] || { echo "  $p: owned by '$o'"; return 1; }
    done
}

root
dp -i "$T/old.deb"
check "dpkg: the older murrayos (themes inside) installs" dp -s murrayos
check "dpkg: murrayos and murrayos-themes in one run over it" dp -i "$T/new.deb" "$TH"
check "dpkg: every theme file belongs to murrayos-themes alone" owners
check "dpkg: murrayos lists none of them" eval "! dpkg --root='$T/root' --admindir='$T/root/var/lib/dpkg' --force-not-root -L murrayos | grep -q '/themes/\\(classic\\|luna\\|workspaces\\)/'"

# one at a time: murrayos-themes can't go first (its Breaks keeps the older murrayos's files as they are; apt and the
# Store's engine put murrayos first, server/src/pkg/resolve.c), murrayos then murrayos-themes works
root
dp -i "$T/old.deb"
check "dpkg: murrayos-themes alone over the older murrayos is refused (Breaks)" eval "! dp -i '$TH'"
check "dpkg: and the older murrayos still owns its themes" eval "dpkg --root='$T/root' --admindir='$T/root/var/lib/dpkg' --force-not-root -S /usr/lib/murrayos/themes/classic/theme.bundle.js | grep -q '^murrayos:'"
check "dpkg: murrayos first" dp -i "$T/new.deb"
check "dpkg: Flow is there, the older murrayos's Classic is gone with it" eval "test -f '$T/root/usr/lib/murrayos/themes/default/theme.bundle.js' && test ! -e '$T/root/usr/lib/murrayos/themes/classic/theme.bundle.js'"
check "dpkg: then murrayos-themes" dp -i "$TH"
check "dpkg: one owner per file in that order too" owners

root
dp -i "$T/new.deb"
dp -i "$TH"
check "dpkg: murrayos-themes removed" dp -r murrayos-themes
check "dpkg: murrayos stays with Flow and the login screen" eval "test -f '$T/root/usr/lib/murrayos/themes/default/theme.bundle.js' && test -f '$T/root/usr/lib/murrayos/themes/greeter/theme.bundle.js' && test ! -e '$T/root/usr/lib/murrayos/themes/classic'"

root
check "dpkg: murrayos-themes alone is refused (Depends)" eval "! dpkg --root='$T/root' --admindir='$T/root/var/lib/dpkg' --force-not-root --force-bad-path --log=/dev/null -i '$TH' >> '$T/dpkg.log' 2>&1"

[ $R = 0 ] || tail -30 "$T/dpkg.log"
exit $R
