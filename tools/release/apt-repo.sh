#!/bin/sh
# apt-repo.sh — the signed MurrayOS APT repository on lordos.org (docs/UPDATES.md, docs/RELEASING.md).
#
#   tools/release/apt-repo.sh build   <target> [--notes VERSION=SECTION]… [--rpi] [--catalog] <file.deb|file.dsc>…
#   tools/release/apt-repo.sh publish <target>
#   tools/release/apt-repo.sh verify  <target>
#   tools/release/apt-repo.sh rpi-fetch <target>     (only fetches and verifies the --rpi packages)
#
# <target> is "staging" (https://lordos.org/apt-staging, for tests) or "live" (https://lordos.org/apt,
# what every MurrayOS system reads). Both have one suite, "stable", component "main", for amd64 and arm64.
#
#   build    copies the published pool down from S3, adds the .debs, writes the indexes with Debian's
#            apt-ftparchive (in a debian:trixie container when this machine has none), the release notes
#            of each murrayos version from CHANGELOG.md (main/notes/ReleaseNotes), and signs Release
#            with the MurrayOS archive key: InRelease and Release.gpg. Then it checks the signatures.
#   publish  uploads the pool first, then the indexes, the signed files last; the archive keyring to
#            lordos.org/keys/ and murrayos.sources next to the repository; invalidates the CDN.
#   verify   downloads InRelease over https AND http (the Store's package engine has no TLS of its
#            own and reads https sources over http), checks the signature and every index hash.
#
# --rpi also adds the Raspberry Pi packages pinned in tools/release/rpi-mirror.list (rpi-eeprom and
# what it needs; arm64 only, under pool/rpi/), fetched from Raspberry Pi's archive and accepted only
# when Raspberry Pi's InRelease verifies with tools/release/raspberrypi-archive-keyring.pgp (its
# fingerprint checked), the index's SHA-256 matches InRelease, and the file's SHA-256 matches both
# the index and the pinned line. Verified files are kept in $WORKDIR/rpi-cache, so a pinned version
# can still be published after Raspberry Pi's archive has moved on (docs/UPDATES.md). Pinned source
# packages (MPL-2.0 kms++) go to pool/rpi/source/<letter>/<name>/, checked the same way against the
# signed Sources index, so their source is offered next to the binaries. Two more kinds of line, for the
# GPL sources of the Raspberry Pi image (docs/SOURCE-OFFER.md): "source-pool" pins an old source package
# that Raspberry Pi's signed index no longer lists but its pool still keeps (the .dsc by the SHA-256
# recorded in rpi-mirror.list, then every file by the .dsc's own Checksums-Sha256), and "tarball" pins an
# upstream tree by URL and SHA-256 (the MurrayOS Raspberry Pi kernel: Raspberry Pi's tree at the commit it was
# built from), published with the files of tools/rpi/kernel/<name>_<version>/ (exact .config, build script)
# in pool/rpi/source/<letter>/<name>/.
#
# --catalog also adds the curated apps of apt/catalog.json that MurrayOS mirrors (apt/README.md): it runs
# `apt/build.sh fetch`, which downloads every pinned vendor file, verifies it (pinned SHA-256, sigstore,
# a vendor's signed APT index) and builds MurrayOS's own packages from apt/recipes/ in debian:trixie
# containers (amd64 and arm64), keeping everything in $WORKDIR/catalog-cache. Those .debs go to
# pool/catalog/<letter>/<name>/ and into the indexes of their architectures, like pool/main. Apps whose
# vendor has its own signed APT repository ("delivery": "direct") are only checked, never mirrored: the
# user's system installs them from the vendor (docs/UPDATES.md, "Mirrored apps (catalog)").
#
# Source packages (docs/WPEWEBKIT.md, "Licence and the source next to the binaries"): a .dsc among the files is a
# Debian source package MurrayOS built (WPE WebKit's backport, version ~murrayos<n>+<m>). Every file its Checksums-Sha256
# names must be next to it with that SHA-256; they go, append-only, to pool/main/source/<prefix>/<source>/ and are
# indexed as deb-src in dists/stable/main/source/Sources (signed through Release like the rest). A .deb whose version
# ends in ~murrayos<n>+<m> (a Debian package MurrayOS rebuilt) is refused while its source's .dsc isn't in the pool, so
# such a binary is never published without its exact source. publish also writes murrayos-src.sources (a deb-src
# stanza, for `apt-get source`; MurrayOS systems don't get it, the murrayos package keeps installing murrayos.sources).
#
# Tests only: MURRAYOS_APT_OFFLINE=1 (no S3) with MURRAYOS_APT_TEST_KEYRING=<public keyring> and MURRAYOS_APT_GNUPGHOME
# holding that throwaway key builds a scratch tree (MURRAYOS_APT_DIR) signed by it; publish and verify refuse it.
#
# murrayos-hwdata (0.8.7, docs/BENCHMARK.md "Newer snapshots between releases"): the signed tested-hardware
# snapshot, an Architecture: all package (tools/iso/mkdeb-hwdata.sh) that murrayos depends on. It is added like any
# .deb, with a release or alone between releases (`build live murrayos-hwdata_<date>_all.deb`, docs/RELEASING.md),
# and only after its snapshot's Ed25519 signature verifies with tools/release/murrayos-release.pub.pem
# (MURRAYOS_HWDATA_PUB=<public.pem> names a throwaway test key, for the staging target only). A murrayos that
# depends on it is refused while the pool has no murrayos-hwdata.
#
# murrayos-rclone (0.8.8.5, docs/CLOUD.md 3.1): upstream rclone for Cloud and Connect to Server, one package per
# architecture from tools/iso/mkdeb-rclone.sh, added like any .deb with the release. A murrayos that depends on it
# is refused while the pool has none of its architecture.
#
# murrayos-disk-formats (0.8.7, docs/FILES.md): the Store's Disk Formats item, from tools/iso/mkdeb-diskformats.sh, one
# package per architecture, added like any .deb with the release. Its entry in apt/catalog.json has "section": "commercial".
#
# murrayos-studio-camera (docs/CAMERA-STUDIO-PLAN.md 11.2): the Store's MurrayOS Studio Camera card (assets/store/
# suggestions.json, studioCamera), from tools/iso/mkdeb-studiocamera.sh <folder> <arch>, one package per architecture,
# added like any .deb with the release; never inside the images.
#
# murrayos-web (0.8.8.8, docs/WEBAPPS.md): the MurrayOS Web Runtime, lord-web with WPE WebKit, from tools/iso/mkdeb-web.sh,
# one package per architecture built with that release's murrayos (it depends on that exact version), added like any .deb.
#
# murrayos-machines and murrayos-databases (0.8.9.6.3, docs/PACKAGES.md "Optional MurrayOS apps"): the optional apps' programs,
# one package per architecture from tools/iso/mkdeb-machines.sh and mkdeb-databases.sh, added like any .deb with the
# release. Each depends on the exact murrayos, and a murrayos that recommends them is refused while the pool has none of its
# version and architecture: without them, every system updated from 0.8.9.6.2 would lose Machines and Databases.
#
# murrayos-themes (0.8.9.6.3, docs/SIGNING.md "Package manifests"): Classic, Workspaces and Luna, an Architecture: all
# package (tools/iso/mkdeb-themes.sh) that murrayos recommends and that depends on that exact murrayos. It is added like any
# .deb, with a release or alone between releases as <version>+t<N> (docs/RELEASING.md, "murrayos-themes"), and only
# after its code manifest's Ed25519 signature verifies with tools/release/murrayos-release.pub.pem (MURRAYOS_THEMES_PUB
# names a throwaway test key, for the staging target only) and the pool holds the murrayos it depends on.
#
# --notes VERSION=SECTION takes the notes of murrayos VERSION from CHANGELOG.md section SECTION (for
# example 0.8.1~staging1=Unreleased). By default the section is "VERSION" or "VERSION-<suffix>".
#
# The private key lives ONLY on the maintainer's MurrayOS machine, next to the release key:
#   ~/.config/murrayos-release/apt-gnupg   (a GnuPG home, mode 0700; MURRAYOS_APT_GNUPGHOME overrides)
# Never copy it to a VM, a server or the repository. The public key is
# packaging/keys/murrayos-archive-keyring.gpg (shipped in the murrayos package) and the script refuses to
# sign with any other key. Uploads use only tools/web/deploy.sh's AWS profile, from
# ~/.aws/.murrayos-deploy-env (tools/web/aws-env.sh).
set -eu

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/tools/web/aws-env.sh"
murrayos_aws_env MURRAYOS_AWS_PROFILE MURRAYOS_S3_BUCKET MURRAYOS_CF_DISTRIBUTION
PROFILE=$MURRAYOS_AWS_PROFILE
BUCKET=$MURRAYOS_S3_BUCKET
DISTRIBUTION=$MURRAYOS_CF_DISTRIBUTION
SUITE=stable
ARCHES="amd64 arm64"
KEYRING=$ROOT/packaging/keys/murrayos-archive-keyring.gpg
if [ -n "${MURRAYOS_APT_TEST_KEYRING:-}" ]; then
    # a throwaway key for a local test tree only: never with S3, never for publish or verify
    [ -n "${MURRAYOS_APT_OFFLINE:-}" ] && [ "${1:-}" = build ] ||
        { echo "apt-repo.sh: MURRAYOS_APT_TEST_KEYRING is only for 'build' with MURRAYOS_APT_OFFLINE=1" >&2; exit 1; }
    KEYRING=$MURRAYOS_APT_TEST_KEYRING
fi
GNUPGHOME=${MURRAYOS_APT_GNUPGHOME:-$HOME/.config/murrayos-release/apt-gnupg}
WORKDIR=${MURRAYOS_APT_DIR:-$HOME/.local/share/murrayos-apt}
IMAGE=murrayos-apt-tools:trixie
RPI_LIST=$ROOT/tools/release/rpi-mirror.list
RPI_KEYRING=$ROOT/tools/release/raspberrypi-archive-keyring.pgp
RPI_KEY_FPR=CF8A1AF502A2AA2D763BAE7E82B129927FA3303E
RPI_ARCHIVE=${RPI_ARCHIVE:-http://archive.raspberrypi.com/debian}
RPI_POOL=https://archive.raspberrypi.com/debian
KERNEL_SRC=$ROOT/tools/rpi/kernel
export GNUPGHOME

die() { echo "apt-repo.sh: $*" >&2; exit 1; }
usage() { sed -n '3,7p' "$0" >&2; exit 2; }
aws() { command aws --profile "$PROFILE" "$@"; }

[ $# -ge 2 ] || usage
cmd=$1; target=$2; shift 2
case "$target" in
    staging) PREFIX=apt-staging ;;
    live) PREFIX=apt ;;
    *) die "target must be staging or live, not $target" ;;
esac
TREE=$WORKDIR/$target
URL=https://$BUCKET/$PREFIX

# apt-ftparchive and dpkg-deb: this machine's (a Debian build host) or a debian:trixie container's
debtool() {
    if command -v apt-ftparchive >/dev/null 2>&1 && command -v dpkg-deb >/dev/null 2>&1; then
        (cd "$TREE" && "$@")
        return
    fi
    command -v docker >/dev/null 2>&1 || die "needs apt-ftparchive and dpkg-deb (apt-utils, dpkg) or docker"
    if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
        printf 'FROM debian:trixie\nRUN apt-get update -q && apt-get install -y -q --no-install-recommends apt-utils dpkg-dev xz-utils && rm -rf /var/lib/apt/lists/*\n' |
            docker build -q -t "$IMAGE" - >/dev/null || die "could not build the $IMAGE container"
    fi
    docker run --rm -u "$(id -u):$(id -g)" -v "$TREE:/repo" -w /repo "$IMAGE" "$@"
}

# the fingerprint of the one key in packaging/keys/murrayos-archive-keyring.gpg
expected_fpr() {
    t=$(mktemp -d)
    GNUPGHOME=$t gpg --batch --quiet --import "$KEYRING" 2>/dev/null
    GNUPGHOME=$t gpg --batch --with-colons --list-keys | awk -F: '/^fpr/ { print $10; exit }'
    rm -rf "$t"
}

# Raspberry Pi's InRelease ($1) verified with RPI_KEYRING only, its signed text to $2: gpgv, or (a
# host without gpgv) gpg in an empty home holding just that key, requiring a valid signature
rpi_gpgv() {
    if command -v gpgv >/dev/null 2>&1; then
        gpgv --keyring "$RPI_KEYRING" --output "$2" "$1" 2>/dev/null
        return
    fi
    h=$(mktemp -d)
    GNUPGHOME=$h gpg --batch --quiet --import "$RPI_KEYRING" 2>/dev/null
    if GNUPGHOME=$h gpg --batch --status-fd 1 --verify "$1" 2>/dev/null | grep -q "^\[GNUPG:\] VALIDSIG $RPI_KEY_FPR "; then
        GNUPGHOME=$h gpg --batch --quiet --yes --output "$2" --decrypt "$1" 2>/dev/null
        r=$?
    else
        r=1
    fi
    rm -rf "$h"
    return $r
}

check_key() {
    [ -d "$GNUPGHOME" ] || die "no signing key in $GNUPGHOME (see docs/UPDATES.md, \"The keys\")"
    FPR=$(expected_fpr)
    [ -n "$FPR" ] || die "cannot read $KEYRING"
    gpg --batch --with-colons --list-secret-keys "$FPR" >/dev/null 2>&1 \
        || die "the secret key for $FPR (packaging/keys/murrayos-archive-keyring.gpg) is not in $GNUPGHOME"
}

# CHANGELOG.md section → deb822 "Notes" lines (one leading space, " ." for an empty line)
notes_for() {
    version=$1; section=$2
    if [ -z "$section" ]; then
        section=$(sed -n 's/^## \[\([^]]*\)\].*/\1/p' "$ROOT/CHANGELOG.md" |
            awk -v v="$version" '$0 == v || index($0, v "-") == 1 { print; exit }')
    fi
    [ -n "$section" ] || return 0
    # the release body without its fixed footer (downloads, verification and links)
    "$ROOT/tools/release/release-notes.sh" "$section" 2>/dev/null |
        awk '/^---$/ { cut = NR } { line[NR] = $0 } END { n = cut ? cut - 1 : NR; while (n > 0 && line[n] == "") n--; for (i = 1; i <= n; i++) print line[i] }' |
        sed -e 's/^$/./' -e 's/^/ /'
}

# the pinned Raspberry Pi packages (rpi-mirror.list), verified, into $WORKDIR/rpi-cache; prints the paths
rpi_import() {
    cache=$WORKDIR/rpi-cache
    mkdir -p "$cache"
    t=$(mktemp -d)
    fpr=$(GNUPGHOME=$t gpg --batch --with-colons --show-keys "$RPI_KEYRING" 2>/dev/null | awk -F: '/^fpr/ { print $10; exit }')
    [ "$fpr" = "$RPI_KEY_FPR" ] || { rm -rf "$t"; die "$RPI_KEYRING has fingerprint $fpr, expected $RPI_KEY_FPR"; }
    have_index=0
    grep -v '^#' "$RPI_LIST" > "$t/list"
    while read -r name ver arch sum _; do
        [ -n "$name" ] || continue
        case "$arch" in source|source-pool|tarball) continue ;; esac   # rpi_src_import, rpi_tar_import
        case "$name$ver$arch" in *[!A-Za-z0-9.+~:_-]*) rm -rf "$t"; die "rpi-mirror.list: bad line for $name" ;; esac
        printf %s "$sum" | grep -Eq '^[0-9a-f]{64}$' || { rm -rf "$t"; die "rpi-mirror.list: bad sha256 for $name"; }
        f="$cache/${name}_${ver#*:}_$arch.deb"
        if [ -f "$f" ] && [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" = "$sum" ]; then echo "$f"; continue; fi
        # already in the published pool ($TREE, synced by build) with the pinned SHA-256: that copy
        case "$name" in lib?*) d=$(printf %s "$name" | cut -c1-4) ;; *) d=$(printf %s "$name" | cut -c1) ;; esac
        p="$TREE/pool/rpi/$d/$name/$(basename "$f")"
        if [ -f "$p" ] && [ "$(shasum -a 256 "$p" | cut -d' ' -f1)" = "$sum" ]; then cp "$p" "$f"; echo "$f"; continue; fi
        if [ "$have_index" = 0 ]; then
            curl -fsS -o "$t/InRelease" "$RPI_ARCHIVE/dists/trixie/InRelease" || die "cannot download Raspberry Pi's InRelease"
            rpi_gpgv "$t/InRelease" "$t/Release" || die "Raspberry Pi's InRelease does not verify with $RPI_KEYRING"
            want=$(awk '/^SHA256:/ { s = 1; next } /^[^ ]/ { s = 0 } s && $3 == "main/binary-arm64/Packages.gz" { print $1 }' "$t/Release")
            [ -n "$want" ] || die "Raspberry Pi's Release lists no main/binary-arm64/Packages.gz"
            curl -fsS -o "$t/Packages.gz" "$RPI_ARCHIVE/dists/trixie/main/binary-arm64/Packages.gz" || die "cannot download Raspberry Pi's index"
            [ "$(shasum -a 256 "$t/Packages.gz" | cut -d' ' -f1)" = "$want" ] || die "Raspberry Pi's Packages.gz does not match its InRelease"
            gzip -dc "$t/Packages.gz" > "$t/Packages"
            have_index=1
        fi
        # the stanza of exactly that package, version and architecture
        line=$(awk -v n="$name" -v v="$ver" -v a="$arch" 'BEGIN { RS = "" } {
            pn = pv = pa = ps = pf = ""; k = split($0, L, "\n")
            for (i = 1; i <= k; i++) {
                if (L[i] ~ /^Package: /) pn = substr(L[i], 10); else if (L[i] ~ /^Version: /) pv = substr(L[i], 10)
                else if (L[i] ~ /^Architecture: /) pa = substr(L[i], 15); else if (L[i] ~ /^SHA256: /) ps = substr(L[i], 9)
                else if (L[i] ~ /^Filename: /) pf = substr(L[i], 11)
            }
            if (pn == n && pv == v && pa == a) print ps, pf }' "$t/Packages")
        [ -n "$line" ] || die "$name $ver ($arch) is no longer in Raspberry Pi's archive and not in $cache: keep the cache or pin the new version"
        isum=${line%% *}; path=${line#* }
        [ "$isum" = "$sum" ] || die "$name $ver: Raspberry Pi's index says $isum, rpi-mirror.list pins $sum"
        case "$path" in pool/main/*.deb) ;; *) die "$name: unexpected Filename $path" ;; esac
        curl -fsS -o "$f.part" "$RPI_ARCHIVE/$path" || die "cannot download $path"
        [ "$(shasum -a 256 "$f.part" | cut -d' ' -f1)" = "$sum" ] || { rm -f "$f.part"; die "$path: SHA-256 does not match"; }
        mv "$f.part" "$f"
        echo "$f"
    done < "$t/list"
    rm -rf "$t"
}

# the pinned Raspberry Pi source packages, into $WORKDIR/rpi-cache/src/<name>/; prints those folders.
#   "source":      the .dsc (pinned SHA-256, also in Raspberry Pi's signed Sources index) and every file
#                  the index lists for it
#   "source-pool": a version the signed index no longer lists (Raspberry Pi keeps only the newest there,
#                  but the old files in its pool): the .dsc from the pool over https, accepted only with
#                  the pinned SHA-256, then every file it lists by the .dsc's own Checksums-Sha256
# A .dsc already in the cache (or in the published pool that build syncs) with the pinned SHA-256 needs
# neither: its files are checked against it, so a pinned version stays publishable after Raspberry Pi drops it.
rpi_src_import() {
    t=$(mktemp -d)
    fpr=$(GNUPGHOME=$t gpg --batch --with-colons --show-keys "$RPI_KEYRING" 2>/dev/null | awk -F: '/^fpr/ { print $10; exit }')
    [ "$fpr" = "$RPI_KEY_FPR" ] || { rm -rf "$t"; die "$RPI_KEYRING has fingerprint $fpr, expected $RPI_KEY_FPR"; }
    have_index=0
    grep -v '^#' "$RPI_LIST" | awk '$3 == "source" || $3 == "source-pool"' > "$t/list"
    while read -r name ver arch sum _; do
        [ -n "$name" ] || continue
        case "$name$ver" in *[!A-Za-z0-9.+~:_-]*) rm -rf "$t"; die "rpi-mirror.list: bad line for $name" ;; esac
        printf %s "$sum" | grep -Eq '^[0-9a-f]{64}$' || { rm -rf "$t"; die "rpi-mirror.list: bad sha256 for $name"; }
        dir=$WORKDIR/rpi-cache/src/$name
        dsc="$dir/${name}_${ver#*:}.dsc"
        mkdir -p "$dir"
        case "$name" in lib?*) path=pool/main/$(printf %s "$name" | cut -c1-4)/$name ;; *) path=pool/main/$(printf %s "$name" | cut -c1)/$name ;; esac
        base=$RPI_ARCHIVE
        pub=$TREE/pool/rpi/source/$(printf %s "$name" | cut -c1)/$name
        if [ -f "$dsc" ] && [ "$(shasum -a 256 "$dsc" | cut -d' ' -f1)" = "$sum" ]; then
            : # pinned .dsc already verified: its own checksums below
        elif [ -f "$pub/${dsc##*/}" ] && [ "$(shasum -a 256 "$pub/${dsc##*/}" | cut -d' ' -f1)" = "$sum" ]; then
            cp "$pub/${dsc##*/}" "$dsc"   # already published (the pool synced by build): that copy
        elif [ "$arch" = source-pool ]; then
            base=$RPI_POOL
            curl -fsS -o "$dsc.part" "$base/$path/$(basename "$dsc")" || die "cannot download $path/$(basename "$dsc")"
            [ "$(shasum -a 256 "$dsc.part" | cut -d' ' -f1)" = "$sum" ] || { rm -f "$dsc.part"; die "$path/$(basename "$dsc"): SHA-256 is not the pinned $sum"; }
            mv "$dsc.part" "$dsc"
        else
            if [ "$have_index" = 0 ]; then
                curl -fsS -o "$t/InRelease" "$RPI_ARCHIVE/dists/trixie/InRelease" || die "cannot download Raspberry Pi's InRelease"
                rpi_gpgv "$t/InRelease" "$t/Release" || die "Raspberry Pi's InRelease does not verify with $RPI_KEYRING"
                want=$(awk '/^SHA256:/ { s = 1; next } /^[^ ]/ { s = 0 } s && $3 == "main/source/Sources.gz" { print $1 }' "$t/Release")
                [ -n "$want" ] || die "Raspberry Pi's Release lists no main/source/Sources.gz"
                curl -fsS -o "$t/Sources.gz" "$RPI_ARCHIVE/dists/trixie/main/source/Sources.gz" || die "cannot download Raspberry Pi's Sources index"
                [ "$(shasum -a 256 "$t/Sources.gz" | cut -d' ' -f1)" = "$want" ] || die "Raspberry Pi's Sources.gz does not match its InRelease"
                gzip -dc "$t/Sources.gz" > "$t/Sources"
                have_index=1
            fi
            # "<directory>" then "<sha256> <file>" for each file of exactly that source package and version
            awk -v n="$name" -v v="$ver" 'BEGIN { RS = "" } {
                pn = pv = pd = ""; k = split($0, L, "\n"); c = 0
                for (i = 1; i <= k; i++) {
                    if (L[i] ~ /^Package: /) pn = substr(L[i], 10); else if (L[i] ~ /^Version: /) pv = substr(L[i], 10)
                    else if (L[i] ~ /^Directory: /) pd = substr(L[i], 12)
                    else if (L[i] ~ /^Checksums-Sha256:/) c = 1
                    else if (L[i] !~ /^ /) c = 0
                    else if (c) { split(L[i], F, " "); f[++m] = F[1] " " F[3] }
                }
                if (pn == n && pv == v) { print pd; for (j = 1; j <= m; j++) print f[j] }
                m = 0 }' "$t/Sources" > "$t/files"
            [ -s "$t/files" ] || die "source $name $ver is no longer in Raspberry Pi's signed index: pin it as source-pool (its .dsc's SHA-256) or pin the new version"
            [ "$(head -n 1 "$t/files")" = "$path" ] || die "$name: unexpected Directory $(head -n 1 "$t/files")"
            grep -qx "$sum $(basename "$dsc")" "$t/files" || die "source $name $ver: Raspberry Pi's index does not list the pinned .dsc ($sum)"
            curl -fsS -o "$dsc.part" "$RPI_ARCHIVE/$path/$(basename "$dsc")" || die "cannot download $path/$(basename "$dsc")"
            [ "$(shasum -a 256 "$dsc.part" | cut -d' ' -f1)" = "$sum" ] || { rm -f "$dsc.part"; die "$path/$(basename "$dsc"): SHA-256 does not match"; }
            mv "$dsc.part" "$dsc"
        fi
        # every file the (pinned) .dsc lists, by its Checksums-Sha256
        awk '/^Checksums-Sha256:/ { c = 1; next } /^[^ ]/ { c = 0 } c && NF == 3 { print $1, $3 }' "$dsc" > "$t/want"
        [ -s "$t/want" ] || die "$dsc lists no files"
        while read -r fsum file; do
            case "$file" in "$name"_*) ;; *) die "$name: unexpected file $file" ;; esac
            case "$file" in *[!A-Za-z0-9.+~_-]*) die "$name: unexpected file $file" ;; esac
            f="$dir/$file"
            if [ -f "$f" ] && [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" = "$fsum" ]; then continue; fi
            if [ -f "$pub/$file" ]; then cp "$pub/$file" "$f.part"
            else curl -fsS -o "$f.part" "$base/$path/$file" || die "cannot download $path/$file"; fi
            [ "$(shasum -a 256 "$f.part" | cut -d' ' -f1)" = "$fsum" ] || { rm -f "$f.part"; die "$path/$file: SHA-256 does not match"; }
            mv "$f.part" "$f"
        done < "$t/want"
        # only this version's files are published from this folder
        echo "$dir $(basename "$dsc") $(cut -d' ' -f2 "$t/want" | tr '\n' ' ')"
    done < "$t/list"
    rm -rf "$t"
}

# the pinned upstream trees ("tarball" lines: the MurrayOS Raspberry Pi kernel's source), into
# $WORKDIR/rpi-cache/src/<name>/: the tarball from its URL (https only), accepted only with the pinned
# SHA-256, as <name>_<upstream version>.orig.tar.gz, plus every file of tools/rpi/kernel/<name>_<version>/
# (the exact .config, the build script of that build, SOURCE). Prints "<folder> <files…>" like rpi_src_import.
rpi_tar_import() {
    t=$(mktemp -d)
    grep -v '^#' "$RPI_LIST" | awk '$3 == "tarball"' > "$t/list"
    while read -r name ver arch sum url _; do
        [ -n "$name" ] || continue
        case "$name$ver" in *[!A-Za-z0-9.+~:_-]*) rm -rf "$t"; die "rpi-mirror.list: bad line for $name" ;; esac
        printf %s "$sum" | grep -Eq '^[0-9a-f]{64}$' || { rm -rf "$t"; die "rpi-mirror.list: bad sha256 for $name"; }
        case "$url" in https://*) ;; *) rm -rf "$t"; die "rpi-mirror.list: $name: the tarball URL must be https" ;; esac
        extra=$KERNEL_SRC/${name}_$ver
        [ -d "$extra" ] || die "$name $ver: no $extra (the .config and build script of that build)"
        dir=$WORKDIR/rpi-cache/src/$name
        mkdir -p "$dir"
        tar=${name}_${ver%%-*}.orig.tar.gz
        f=$dir/$tar
        if ! { [ -f "$f" ] && [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" = "$sum" ]; }; then
            curl -fsSL -o "$f.part" "$url" || die "cannot download $url"
            [ "$(shasum -a 256 "$f.part" | cut -d' ' -f1)" = "$sum" ] || { rm -f "$f.part"; die "$url: SHA-256 is not the pinned $sum (keep $f from a previous fetch)"; }
            # and, uncompressed, exactly the commit's tree as `git archive` writes it (SOURCE's tar_sha256)
            tsum=$(sed -n 's/^tar_sha256=//p' "$extra/SOURCE" 2>/dev/null)
            if [ -n "$tsum" ] && [ "$(gzip -dc "$f.part" | shasum -a 256 | cut -d' ' -f1)" != "$tsum" ]; then
                rm -f "$f.part"; die "$url: the uncompressed tree is not $extra/SOURCE's tar_sha256"
            fi
            mv "$f.part" "$f"
        fi
        files=$tar
        for x in "$extra"/*; do
            b=${x##*/}
            case "$b" in *[!A-Za-z0-9.+~_-]*) die "$extra: unexpected file $b" ;; esac
            [ -f "$x" ] || continue
            cp "$x" "$dir/$b"
            files="$files $b"
        done
        echo "$dir $files"
    done < "$t/list"
    rm -rf "$t"
}

# a murrayos-hwdata package (in $TREE/incoming): Architecture all, and its snapshot signed with the release key
check_hwdata() {
    [ "$2" = all ] || die "$1: murrayos-hwdata must be Architecture: all, not $2"
    pub=$ROOT/tools/release/murrayos-release.pub.pem
    if [ -n "${MURRAYOS_HWDATA_PUB:-}" ]; then
        [ "$target" = staging ] || die "MURRAYOS_HWDATA_PUB (a test key) is only for the staging target"
        pub=$MURRAYOS_HWDATA_PUB
    fi
    command -v openssl >/dev/null 2>&1 || die "openssl is needed to check the snapshot of $1"
    t=$(mktemp -d)
    debtool dpkg-deb --fsys-tarfile "$1" | tar -x -C "$t" -f - || { rm -rf "$t"; die "cannot read $1"; }
    h=$t/usr/lib/murrayos/assets/hwreport
    [ -f "$h/snapshot.json" ] && [ -f "$h/snapshot.json.sig" ] || { rm -rf "$t"; die "$1 has no signed snapshot (tools/release/sign-hwsnapshot.sh)"; }
    { base64 -d < "$h/snapshot.json.sig" > "$t/sig.bin" || base64 -D < "$h/snapshot.json.sig" > "$t/sig.bin"; } 2>/dev/null
    openssl pkeyutl -verify -pubin -inkey "$pub" -rawin -in "$h/snapshot.json" -sigfile "$t/sig.bin" >/dev/null 2>&1 ||
        { rm -rf "$t"; die "$1: the snapshot's signature does not verify with $pub"; }
    rm -rf "$t"
    echo "  $1: snapshot signature verified"
}

# a murrayos-themes package (in $TREE/incoming): Architecture all, its code manifest signed with the release key, and
# Depends on one exact murrayos
check_themes() {
    [ "$2" = all ] || die "$1: murrayos-themes must be Architecture: all, not $2"
    case "$(debtool dpkg-deb -f "$1" Depends)" in
        "murrayos (= "*")") ;;
        *) die "$1: murrayos-themes must depend on one exact murrayos (tools/iso/mkdeb-themes.sh)" ;;
    esac
    pub=$ROOT/tools/release/murrayos-release.pub.pem
    if [ -n "${MURRAYOS_THEMES_PUB:-}" ]; then
        [ "$target" = staging ] || die "MURRAYOS_THEMES_PUB (a test key) is only for the staging target"
        pub=$MURRAYOS_THEMES_PUB
    fi
    command -v openssl >/dev/null 2>&1 || die "openssl is needed to check the code manifest of $1"
    t=$(mktemp -d)
    debtool dpkg-deb --fsys-tarfile "$1" | tar -x -C "$t" -f - || { rm -rf "$t"; die "cannot read $1"; }
    h=$t/usr/lib/murrayos/code-manifest.d
    [ -f "$h/murrayos-themes.json" ] && [ -f "$h/murrayos-themes.sig" ] || { rm -rf "$t"; die "$1 has no signed code manifest (tools/release/sign-code.sh)"; }
    { base64 -d < "$h/murrayos-themes.sig" > "$t/sig.bin" || base64 -D < "$h/murrayos-themes.sig" > "$t/sig.bin"; } 2>/dev/null
    openssl pkeyutl -verify -pubin -inkey "$pub" -rawin -in "$h/murrayos-themes.json" -sigfile "$t/sig.bin" >/dev/null 2>&1 ||
        { rm -rf "$t"; die "$1: its code manifest's signature does not verify with $pub"; }
    rm -rf "$t"
    echo "  $1: code manifest signature verified"
}

# is this package one of the mirrored Raspberry Pi packages? (they go to pool/rpi, arm64 index only)
is_rpi_pkg() { grep -v '^#' "$RPI_LIST" | awk -v n="$1" '$1 == n { f = 1 } END { exit !f }'; }

# the pool folder letter(s) of a source package, as Debian's: lib<x> for lib*, else the first letter
src_prefix() { case "$1" in lib?*) printf %s "$1" | cut -c1-4 ;; *) printf %s "$1" | cut -c1 ;; esac; }

# one source package (.dsc) into pool/main/source/<prefix>/<source>/: the .dsc and every file its
# Checksums-Sha256 names, each found next to it with exactly that size and SHA-256; append-only
add_source() {
    dsc=$1; d=$(dirname "$dsc"); b=$(basename "$dsc")
    src=$(awk '/^Source:/ { print $2; exit }' "$dsc")
    ver=$(awk '/^Version:/ { print $2; exit }' "$dsc")
    printf %s "$src" | grep -Eq '^[a-z0-9][a-z0-9.+-]+$' || die "$b: bad Source: $src"
    printf %s "$ver" | grep -Eq '^[0-9A-Za-z.+~:-]+$' || die "$b: bad Version: $ver"
    [ "$b" = "${src}_${ver#*:}.dsc" ] || die "$b: the file name doesn't match Source $src and Version $ver"
    dest=pool/main/source/$(src_prefix "$src")/$src
    files=$(awk '/^Checksums-Sha256:/ { s = 1; next } /^[^ ]/ { s = 0 } s && NF == 3 { print $1, $2, $3 }' "$dsc")
    [ -n "$files" ] || die "$b has no Checksums-Sha256"
    echo "$files" | while read -r sum size f; do
        case "$f" in */*|.*|'') die "$b names a bad file: $f" ;; esac
        [ -f "$d/$f" ] || die "$b: $f is not next to it"
        [ "$(wc -c < "$d/$f" | tr -d ' ')" = "$size" ] || die "$b: $f has the wrong size"
        [ "$(shasum -a 256 "$d/$f" | cut -d' ' -f1)" = "$sum" ] || die "$b: $f does not match its SHA-256"
    done || exit 1
    mkdir -p "$TREE/$dest"
    # every collision first, so a refused source package leaves nothing half copied
    for f in "$b" $(echo "$files" | awk '{ print $3 }'); do
        if [ -f "$TREE/$dest/$f" ] && ! cmp -s "$d/$f" "$TREE/$dest/$f"; then
            die "$dest/$f is already published with different contents: a version is never replaced (bump it)"
        fi
    done
    for f in "$b" $(echo "$files" | awk '{ print $3 }'); do
        cp "$d/$f" "$TREE/$dest/$f"
        echo "  $dest/$f"
    done
}

# the deb-src stanza of this target (murrayos-src.sources)
src_sources() {
    printf '%s\n' "# MurrayOS's source packages (docs/WPEWEBKIT.md): the exact source of the Debian packages MurrayOS rebuilds," \
        "# for apt-get source. Optional: copy it to /etc/apt/sources.list.d/ to use it." \
        "Types: deb-src" "URIs: $URL" "Suites: $SUITE" "Components: main" "Signed-By: /usr/share/keyrings/murrayos-archive-keyring.gpg"
}

do_build() {
    NOTES_MAP=""; RPI=0; CATALOG=0; cats=
    while [ $# -gt 0 ]; do
        case "$1" in
            --notes) [ $# -ge 2 ] || die "--notes needs VERSION=SECTION"; NOTES_MAP="$NOTES_MAP $2"; shift ;;
            --notes=*) NOTES_MAP="$NOTES_MAP ${1#*=}" ;;
            --rpi) RPI=1 ;;
            --catalog) CATALOG=1 ;;
            -*) die "unknown option $1" ;;
            *) break ;;
        esac
        shift
    done
    check_key
    mkdir -p "$TREE/pool/main"
    # the pool is append-only: start from what is published (old versions stay installable; a pinned
    # Raspberry Pi package already published is taken from there when the cache doesn't have it)
    if [ -z "${MURRAYOS_APT_OFFLINE:-}" ]; then
        aws s3 sync "s3://$BUCKET/$PREFIX/pool" "$TREE/pool" --only-show-errors || die "could not read s3://$BUCKET/$PREFIX/pool"
    fi
    if [ "$RPI" = 1 ]; then
        rpis=$(rpi_import) || exit 1
        echo "  Raspberry Pi packages verified: $(echo "$rpis" | wc -l | tr -d ' ')"
        # shellcheck disable=SC2086
        set -- "$@" $rpis
    fi
    if [ "$CATALOG" = 1 ]; then
        cats=$(MURRAYOS_APT_DIR=$WORKDIR "$ROOT/apt/build.sh" fetch) || die "apt/build.sh fetch failed"
        echo "  catalog packages verified: $(echo "$cats" | grep -c .)"
        # shellcheck disable=SC2086
        set -- "$@" $cats
        cats=" $(echo $cats) "
    fi
    for deb in "$@"; do
        [ -f "$deb" ] || die "no such file: $deb"
        case "$deb" in *.dsc) add_source "$deb"; continue ;; esac
        mkdir -p "$TREE/incoming"
        cp "$deb" "$TREE/incoming/"
        b=$(basename "$deb")
        name=$(debtool dpkg-deb -f "incoming/$b" Package)
        ver=$(debtool dpkg-deb -f "incoming/$b" Version)
        arch=$(debtool dpkg-deb -f "incoming/$b" Architecture)
        case "$name" in lib?*) dir=$(printf %s "$name" | cut -c1-4) ;; *) dir=$(printf %s "$name" | cut -c1) ;; esac
        comp=main
        is_rpi_pkg "$name" && comp=rpi
        case "$cats" in *" $deb "*) comp=catalog ;; esac
        [ "$name" = murrayos-hwdata ] && check_hwdata "incoming/$b" "$arch"
        [ "$name" = murrayos-themes ] && check_themes "incoming/$b" "$arch"
        dest="pool/$comp/$dir/$name/${name}_${ver#*:}_$arch.deb"
        if [ -f "$TREE/$dest" ] && ! cmp -s "$TREE/incoming/$b" "$TREE/$dest"; then
            die "$dest is already published with different contents: a version is never replaced (bump it)"
        fi
        mkdir -p "$(dirname "$TREE/$dest")"
        mv "$TREE/incoming/$b" "$TREE/$dest"
        echo "  $dest"
    done
    rm -rf "$TREE/incoming"
    # a Debian package MurrayOS rebuilt (~murrayos<n>+<m>) only with its exact source in the pool
    for d in $(find "$TREE/pool/main" "$TREE/pool/catalog" -path "$TREE/pool/main/source" -prune -o -name '*~murrayos*+*.deb' -print 2>/dev/null | sed "s#^$TREE/##"); do
        src=$(debtool dpkg-deb -f "$d" Source)
        sver=$(printf %s "$src" | sed -n 's/.*(\(.*\)).*/\1/p')
        src=${src%% *}
        [ -n "$src" ] || src=$(debtool dpkg-deb -f "$d" Package)
        [ -n "$sver" ] || sver=$(debtool dpkg-deb -f "$d" Version)
        dsc=pool/main/source/$(src_prefix "$src")/$src/${src}_${sver#*:}.dsc
        [ -f "$TREE/$dsc" ] || die "$d is a MurrayOS rebuild of Debian's $src $sver and $dsc is not in the pool: add the .dsc"
    done
    # every murrayos that depends on murrayos-hwdata needs one in the pool, or no system could install it
    if [ -z "$(find "$TREE/pool/main/l/murrayos-hwdata" -name 'murrayos-hwdata_*_all.deb' 2>/dev/null | head -n 1)" ]; then
        for d in $(find "$TREE/pool/main/l/murrayos" -name 'murrayos_*.deb' 2>/dev/null | sed "s#^$TREE/##"); do
            case "$(debtool dpkg-deb -f "$d" Depends)" in
                *murrayos-hwdata*) die "$d depends on murrayos-hwdata and the pool has none: add tools/iso/mkdeb-hwdata.sh's package" ;;
            esac
        done
    fi
    # (0.8.9.6.3) every murrayos-themes needs the exact murrayos it depends on in the pool, for each architecture it has
    for d in $(find "$TREE/pool/main/l/murrayos-themes" -name 'murrayos-themes_*_all.deb' 2>/dev/null | sed "s#^$TREE/##"); do
        lv=$(debtool dpkg-deb -f "$d" Depends | sed -n 's/^murrayos (= \(.*\))$/\1/p')
        [ -n "$(find "$TREE/pool/main/l/murrayos" -name "murrayos_${lv#*:}_*.deb" 2>/dev/null | head -n 1)" ] \
            || die "$d depends on murrayos $lv and the pool has none: add that release's murrayos first"
    done
    # (0.8.9.6.3) the optional apps' packages: each needs its exact murrayos in the pool, and a murrayos that recommends them needs
    # them of its own version and architecture (an update installs them as new Recommends; docs/RELEASING.md)
    for p in murrayos-machines murrayos-databases; do
        for d in $(find "$TREE/pool/main/l/$p" -name "${p}_*.deb" 2>/dev/null | sed "s#^$TREE/##"); do
            lv=$(debtool dpkg-deb -f "$d" Depends | sed -n 's/^murrayos (= \([^)]*\)).*/\1/p')
            a=$(debtool dpkg-deb -f "$d" Architecture)
            [ -n "$lv" ] || die "$d must depend on one exact murrayos (tools/iso/mkdeb-${p#murrayos-}.sh)"
            [ -n "$(find "$TREE/pool/main/l/murrayos" -name "murrayos_${lv#*:}_$a.deb" 2>/dev/null | head -n 1)" ] \
                || die "$d depends on murrayos $lv and the pool has none for $a: add that release's murrayos first"
        done
        for d in $(find "$TREE/pool/main/l/murrayos" -name 'murrayos_*.deb' 2>/dev/null | sed "s#^$TREE/##"); do
            case ", $(debtool dpkg-deb -f "$d" Recommends), " in *", $p, "*) ;; *) continue ;; esac
            v=$(debtool dpkg-deb -f "$d" Version)
            a=$(debtool dpkg-deb -f "$d" Architecture)
            [ -f "$TREE/pool/main/l/$p/${p}_${v#*:}_$a.deb" ] \
                || die "$d recommends $p and the pool has no ${p}_${v#*:}_$a.deb: add tools/iso/mkdeb-${p#murrayos-}.sh's package"
        done
    done
    # (0.8.8.5) and on murrayos-rclone of its own architecture (tools/iso/mkdeb-rclone.sh)
    for d in $(find "$TREE/pool/main/l/murrayos" -name 'murrayos_*.deb' 2>/dev/null | sed "s#^$TREE/##"); do
        case "$(debtool dpkg-deb -f "$d" Depends)" in
            *murrayos-rclone*)
                a=$(debtool dpkg-deb -f "$d" Architecture)
                [ -n "$(find "$TREE/pool/main/l/murrayos-rclone" -name "murrayos-rclone_*_$a.deb" 2>/dev/null | head -n 1)" ] \
                    || die "$d depends on murrayos-rclone and the pool has none for $a: add tools/iso/mkdeb-rclone.sh's package" ;;
        esac
    done
    # the sources of the mirrored copyleft packages and of the MurrayOS Pi kernel, next to them and
    # unindexed (append-only too)
    if [ "$RPI" = 1 ]; then
        srcs=$(mktemp)
        { rpi_src_import; rpi_tar_import; } > "$srcs"
        while read -r d files; do
            name=$(basename "$d")
            dest="pool/rpi/source/$(printf %s "$name" | cut -c1)/$name"
            mkdir -p "$TREE/$dest"
            for b in $files; do
                f=$d/$b
                if [ -f "$TREE/$dest/$b" ] && ! cmp -s "$f" "$TREE/$dest/$b"; then
                    die "$dest/$b is already published with different contents"
                fi
                cp "$f" "$TREE/$dest/"
                echo "  $dest/$b"
            done
        done < "$srcs"
        rm -f "$srcs"
    fi

    D=dists/$SUITE
    rm -rf "${TREE:?}/dists"
    for a in $ARCHES; do
        mkdir -p "$TREE/$D/main/binary-$a"
        debtool apt-ftparchive --arch "$a" packages pool/main > "$TREE/$D/main/binary-$a/Packages"
        # the Raspberry Pi packages (pool/rpi) only in the arm64 index: "all" packages would show up on PCs
        if [ "$a" = arm64 ] && [ -d "$TREE/pool/rpi" ]; then
            debtool apt-ftparchive --arch "$a" packages pool/rpi >> "$TREE/$D/main/binary-$a/Packages"
        fi
        # the mirrored catalog apps (pool/catalog), for each architecture like pool/main
        if [ -d "$TREE/pool/catalog" ]; then
            debtool apt-ftparchive --arch "$a" packages pool/catalog >> "$TREE/$D/main/binary-$a/Packages"
        fi
        xz -9 -k -f "$TREE/$D/main/binary-$a/Packages"
        gzip -9 -n -k -f "$TREE/$D/main/binary-$a/Packages"
        printf 'Archive: %s\nOrigin: MurrayOS\nLabel: MurrayOS\nComponent: main\nArchitecture: %s\n' "$SUITE" "$a" > "$TREE/$D/main/binary-$a/Release"
    done

    # the source packages (deb-src): main/source/Sources, signed through Release with the rest
    if [ -d "$TREE/pool/main/source" ]; then
        mkdir -p "$TREE/$D/main/source"
        debtool apt-ftparchive sources pool/main/source > "$TREE/$D/main/source/Sources"
        xz -9 -k -f "$TREE/$D/main/source/Sources"
        gzip -9 -n -k -f "$TREE/$D/main/source/Sources"
        printf 'Archive: %s\nOrigin: MurrayOS\nLabel: MurrayOS\nComponent: main\nArchitecture: source\n' "$SUITE" > "$TREE/$D/main/source/Release"
        echo "  source packages: $(grep -c '^Package:' "$TREE/$D/main/source/Sources")"
    fi

    # release notes of every murrayos version in the pool (Store → Updates shows the candidate's)
    mkdir -p "$TREE/$D/main/notes"
    : > "$TREE/$D/main/notes/ReleaseNotes"
    versions=$(awk '/^Package: murrayos$/ { p = 1; next } /^Package:/ { p = 0 } p && /^Version:/ { print $2 }' "$TREE"/$D/main/binary-*/Packages | sort -u)
    for v in $versions; do
        section=""
        for m in $NOTES_MAP; do [ "${m%%=*}" = "$v" ] && section=${m#*=}; done
        body=$(notes_for "$v" "$section")
        [ -n "$body" ] || { echo "  (no CHANGELOG section for murrayos $v: no release notes)"; continue; }
        printf 'Package: murrayos\nVersion: %s\nNotes:\n%s\n\n' "$v" "$body" >> "$TREE/$D/main/notes/ReleaseNotes"
        echo "  notes for murrayos $v"
    done
    xz -9 -k -f "$TREE/$D/main/notes/ReleaseNotes"

    # the Store's banner (Store → Discover): apt/featured/featured.json and apt/featured/banner.png,
    # edited in the repository and signed here with the indexes (the engine reads them only from this
    # repository, docs/UPDATES.md "The Store's banner")
    rm -rf "$TREE/$D/main/featured"
    if [ -f "$ROOT/apt/featured/featured.json" ]; then
        python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); assert isinstance(d,dict) and d.get("schema")==1' "$ROOT/apt/featured/featured.json" ||
            die "apt/featured/featured.json is not a schema 1 JSON object"
        [ "$(wc -c < "$ROOT/apt/featured/featured.json")" -le 65536 ] || die "apt/featured/featured.json is over 64 KB"
        mkdir -p "$TREE/$D/main/featured"
        cp "$ROOT/apt/featured/featured.json" "$TREE/$D/main/featured/Featured"
        if [ -f "$ROOT/apt/featured/banner.png" ]; then
            [ "$(head -c 8 "$ROOT/apt/featured/banner.png" | od -An -tx1 | tr -d ' \n')" = 89504e470d0a1a0a ] || die "apt/featured/banner.png is not a PNG"
            [ "$(wc -c < "$ROOT/apt/featured/banner.png")" -le 2097152 ] || die "apt/featured/banner.png is over 2 MB"
            cp "$ROOT/apt/featured/banner.png" "$TREE/$D/main/featured/Banner"
        fi
        echo "  featured banner: $(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("catalog") or d.get("package") or "?")' "$ROOT/apt/featured/featured.json")"
    fi

    debtool apt-ftparchive \
        -o APT::FTPArchive::Release::Origin=MurrayOS \
        -o APT::FTPArchive::Release::Label=MurrayOS \
        -o APT::FTPArchive::Release::Suite="$SUITE" \
        -o APT::FTPArchive::Release::Codename="$SUITE" \
        -o APT::FTPArchive::Release::Architectures="$ARCHES" \
        -o APT::FTPArchive::Release::Components=main \
        -o APT::FTPArchive::Release::Description="MurrayOS updates for Debian 13 (trixie)" \
        -o APT::FTPArchive::Release::Patterns::=ReleaseNotes -o APT::FTPArchive::Release::Patterns::=ReleaseNotes.xz \
        -o APT::FTPArchive::Release::Patterns::=Featured -o APT::FTPArchive::Release::Patterns::=Banner \
        release "$D" > "$TREE/Release.new"
    mv "$TREE/Release.new" "$TREE/$D/Release"

    # sign on this machine (the key never leaves it): clear-signed InRelease and detached Release.gpg
    gpg --batch --yes --local-user "$FPR" --digest-algo SHA512 --clearsign -o "$TREE/$D/InRelease" "$TREE/$D/Release"
    gpg --batch --yes --local-user "$FPR" --digest-algo SHA512 --armor --detach-sign -o "$TREE/$D/Release.gpg" "$TREE/$D/Release"
    check_signatures "$TREE/$D/InRelease" "$TREE/$D/Release" "$TREE/$D/Release.gpg"
    echo "built $TREE ($(find "$TREE/pool" -name '*.deb' | wc -l | tr -d ' ') packages); publish with: $0 publish $target"
}

# the signatures against the public keyring that the murrayos package ships (not the signing home)
check_signatures() {
    t=$(mktemp -d)
    GNUPGHOME=$t gpg --batch --quiet --import "$KEYRING" 2>/dev/null
    GNUPGHOME=$t gpg --batch --quiet --verify "$1" 2>/dev/null || { rm -rf "$t"; die "InRelease does not verify with $KEYRING"; }
    GNUPGHOME=$t gpg --batch --quiet --verify "$3" "$2" 2>/dev/null || { rm -rf "$t"; die "Release.gpg does not verify with $KEYRING"; }
    rm -rf "$t"
    echo "  signatures verified with packaging/keys/murrayos-archive-keyring.gpg"
}

do_publish() {
    [ -f "$TREE/dists/$SUITE/InRelease" ] || die "nothing built in $TREE: run $0 build $target first"
    check_signatures "$TREE/dists/$SUITE/InRelease" "$TREE/dists/$SUITE/Release" "$TREE/dists/$SUITE/Release.gpg"
    # 1. packages (never change once published), 2. indexes, 3. the signed files that point at them
    aws s3 sync "$TREE/pool" "s3://$BUCKET/$PREFIX/pool" --cache-control "public, max-age=31536000, immutable" \
        --exclude "rpi/source/*" --exclude "main/source/*" --content-type application/vnd.debian.binary-package --only-show-errors
    if [ -d "$TREE/pool/main/source" ]; then
        aws s3 sync "$TREE/pool/main/source" "s3://$BUCKET/$PREFIX/pool/main/source" --cache-control "public, max-age=31536000, immutable" \
            --exclude "*" --include "*.dsc" --content-type "text/plain; charset=utf-8" --only-show-errors
        aws s3 sync "$TREE/pool/main/source" "s3://$BUCKET/$PREFIX/pool/main/source" --cache-control "public, max-age=31536000, immutable" \
            --exclude "*.dsc" --content-type application/octet-stream --only-show-errors
    fi
    if [ -d "$TREE/pool/rpi/source" ]; then
        aws s3 sync "$TREE/pool/rpi/source" "s3://$BUCKET/$PREFIX/pool/rpi/source" --cache-control "public, max-age=31536000, immutable" \
            --exclude "*" --include "*.dsc" --include "*/config-*" --include "*.diff" --include "*.sh" --include "*/SOURCE" \
            --content-type "text/plain; charset=utf-8" --only-show-errors
        aws s3 sync "$TREE/pool/rpi/source" "s3://$BUCKET/$PREFIX/pool/rpi/source" --cache-control "public, max-age=31536000, immutable" \
            --exclude "*.dsc" --exclude "*/config-*" --exclude "*.diff" --exclude "*.sh" --exclude "*/SOURCE" \
            --content-type application/octet-stream --only-show-errors
    fi
    aws s3 sync "$TREE/dists" "s3://$BUCKET/$PREFIX/dists" --delete --cache-control "no-cache" \
        --exclude "*/InRelease" --exclude "*/Release" --exclude "*/Release.gpg" --only-show-errors
    for f in Release Release.gpg InRelease; do
        aws s3 cp "$TREE/dists/$SUITE/$f" "s3://$BUCKET/$PREFIX/dists/$SUITE/$f" --cache-control "no-cache" \
            --content-type "text/plain; charset=utf-8" --only-show-errors
    done
    # the sources file of this target (live: byte for byte the one the package installs)
    sed "s#^URIs: https://lordos.org/apt\$#URIs: $URL#" "$ROOT/packaging/apt/murrayos.sources" > "$TREE/murrayos.sources"
    aws s3 cp "$TREE/murrayos.sources" "s3://$BUCKET/$PREFIX/murrayos.sources" --cache-control "no-cache" \
        --content-type "text/plain; charset=utf-8" --only-show-errors
    # deb-src for whoever wants `apt-get source` (not installed on MurrayOS systems; the Store's engine reads deb only)
    if [ -f "$TREE/dists/$SUITE/main/source/Sources" ]; then
        src_sources > "$TREE/murrayos-src.sources"
        aws s3 cp "$TREE/murrayos-src.sources" "s3://$BUCKET/$PREFIX/murrayos-src.sources" --cache-control "no-cache" \
            --content-type "text/plain; charset=utf-8" --only-show-errors
    fi
    aws s3 cp "$KEYRING" "s3://$BUCKET/keys/murrayos-archive-keyring.gpg" --cache-control "no-cache" \
        --content-type application/pgp-keys --only-show-errors
    aws s3 cp "${KEYRING%.gpg}.asc" "s3://$BUCKET/keys/murrayos-archive-keyring.asc" --cache-control "no-cache" \
        --content-type "text/plain; charset=utf-8" --only-show-errors
    id=$(aws cloudfront create-invalidation --distribution-id "$DISTRIBUTION" \
        --paths "/$PREFIX/dists/*" "/$PREFIX/murrayos.sources" "/$PREFIX/murrayos-src.sources" "/keys/*" --query Invalidation.Id --output text)
    echo "published $URL (invalidation $id); check it with: $0 verify $target"
}

do_verify() {
    t=$(mktemp -d)
    trap 'rm -rf "$t"' EXIT
    GNUPGHOME=$t gpg --batch --quiet --import "$KEYRING" 2>/dev/null
    for scheme in https http; do
        u=$scheme://$BUCKET/$PREFIX/dists/$SUITE
        code=$(curl -s -o "$t/InRelease.$scheme" -w '%{http_code}' "$u/InRelease")
        [ "$code" = 200 ] || die "$u/InRelease: HTTP $code (http must be served as is, not redirected: docs/UPDATES.md)"
        GNUPGHOME=$t gpg --batch --quiet --verify "$t/InRelease.$scheme" 2>/dev/null || die "$u/InRelease: bad signature"
        echo "  $u/InRelease: signature good"
    done
    cmp -s "$t/InRelease.https" "$t/InRelease.http" || die "http and https serve different InRelease files (CDN cache? try again in a minute)"
    GNUPGHOME=$t gpg --batch --quiet --decrypt "$t/InRelease.https" 2>/dev/null > "$t/Release"
    awk '/^SHA256:/ { s = 1; next } /^[^ ]/ { s = 0 } s { print $1, $3 }' "$t/Release" | while read -r sum path; do
        case "$path" in */Release) continue ;; esac
        curl -fsS -o "$t/f" "http://$BUCKET/$PREFIX/dists/$SUITE/$path" || die "missing $path"
        got=$(shasum -a 256 "$t/f" | cut -d' ' -f1)
        [ "$got" = "$sum" ] || die "$path: SHA-256 does not match InRelease"
    done
    echo "  every index matches InRelease"
    curl -fsS "http://$BUCKET/$PREFIX/dists/$SUITE/main/binary-amd64/Packages" | awk '/^Package:|^Version:|^Architecture:/' | paste - - - | sed 's/^/  /'
    curl -fsS "http://$BUCKET/$PREFIX/dists/$SUITE/main/binary-arm64/Packages" | awk '/^Package:|^Version:|^Architecture:/' | paste - - - | sed 's/^/  /'
    echo "verified $URL"
}

case "$cmd" in
    build) do_build "$@" ;;
    publish) do_publish ;;
    verify) do_verify ;;
    rpi-fetch) rpi_import; rpi_src_import; rpi_tar_import ;;   # only fetch and verify the pinned Raspberry Pi packages and sources
    *) usage ;;
esac
