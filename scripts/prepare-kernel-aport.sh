#!/usr/bin/env bash
# Make the kernel aport buildable from a bundle.
#
#   ./scripts/prepare-kernel-aport.sh <bundle-dir>
#
# Packs <bundle-dir> as a deterministic tarball, places it next to the APKBUILD
# (abuild sources local files from $startdir) and pins the kernel version into
# the APKBUILD so the package metadata matches the payload.
set -euo pipefail

B="${1:?usage: $0 <bundle-dir>}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APORT="$REPO_ROOT/device/testing/linux-itel-s666ln"

[ -f "$B/META" ] || { echo "no META in $B (run fetch-bundle.sh first)"; exit 1; }
KVER="$(sed -n 's/^KERNEL_VERSION=//p' "$B/META")"
[ -n "$KVER" ] || { echo "KERNEL_VERSION missing"; exit 1; }

echo "==> packing $B"
tar -C "$(dirname "$B")" -cf - --sort=name --owner=0 --group=0 --numeric-owner \
    "$(basename "$B")" | gzip -9n > "$APORT/kernel-bundle.tar.gz"
ls -lh "$APORT/kernel-bundle.tar.gz"

# KERNEL_VERSION looks like 5.10.198-android12-9-00013-gabc-ab12345
# pkgver must be alnum + . _ +; keep the numeric part only.
PKGVER="$(printf '%s' "$KVER" | grep -o '^[0-9][0-9.]*' | sed 's/\.$//')"
echo "==> APKBUILD: pkgver=$PKGVER (kernel $KVER)"
sed -i "s/^pkgver=.*/pkgver=$PKGVER/" "$APORT/APKBUILD"
grep -q '^sha512sums="SKIP"' "$APORT/APKBUILD" || \
    sed -i 's/^sha512sums=.*/sha512sums="SKIP"/' "$APORT/APKBUILD"

echo "==> done: $APORT"
