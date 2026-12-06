#!/bin/sh
# make-auto-disk.sh — a small ISO labelled MURRAYOSAUTO with murrayos-auto.conf in it, for the live ISO's
# unattended install (docs/UNATTENDED.md). Attach it to a virtual machine as a second CD drive.
#
#   tools/iso/make-auto-disk.sh murrayos-auto.conf murrayos-auto.iso
#
# Needs xorriso (or genisoimage). It checks nothing in the file: lord-autoinstall does, on the machine.
set -eu
CONF=${1:?usage: make-auto-disk.sh murrayos-auto.conf out.iso}
OUT=${2:?usage: make-auto-disk.sh murrayos-auto.conf out.iso}
[ -f "$CONF" ] || { echo "make-auto-disk.sh: no file $CONF" >&2; exit 1; }
[ "$(wc -c < "$CONF")" -le 16384 ] || { echo "make-auto-disk.sh: $CONF is over 16384 bytes" >&2; exit 1; }
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
cp "$CONF" "$D/murrayos-auto.conf"
chmod 644 "$D/murrayos-auto.conf"
if command -v xorriso > /dev/null; then
    xorriso -as mkisofs -quiet -V MURRAYOSAUTO -J -r -o "$OUT" "$D"
elif command -v genisoimage > /dev/null; then
    genisoimage -quiet -V MURRAYOSAUTO -J -r -o "$OUT" "$D"
else
    echo "make-auto-disk.sh: needs xorriso or genisoimage" >&2; exit 1
fi
echo "$OUT"
