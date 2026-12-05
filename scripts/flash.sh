#!/usr/bin/env bash
# Flash a postmarketOS build onto the itel RS4 (S666LN, MT6789).
#
#   mtkclient (recommended, BROM mode — works with a locked bootloader):
#       ./scripts/flash.sh mtk ./dist
#   fastboot (only if your LK is unlocked):
#       ./scripts/flash.sh fastboot ./dist
#
# Expected files in <dist>:
#   boot.img  vendor_boot.img  dtbo.img  [vbmeta.img]  [rootfs.img]
#
# Partition map (from the stock fstab/BoardConfig of the device tree):
#   boot        -> GKI kernel + dtb      (header v4, 64 MiB)
#   vendor_boot -> initramfs + cmdline   (header v4, 64 MiB)
#   dtbo        -> overlays (2 panels)   (8 MiB)
#   vbmeta      -> verification flags    (must be disabled for a custom boot)
#   super       -> dynamic partitions (system, product, vendor, vendor_dlkm…)
#   userdata    -> postmarketOS rootfs
set -euo pipefail

MODE="${1:-mtk}"
DIST="${2:-./dist}"
BACKUP_DIR="${BACKUP_DIR:-./stock-backup}"

log() { printf '\033[1;34m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31m!!! %s\033[0m\n' "$*" >&2; exit 1; }

[ -d "$DIST" ] || die "no such directory: $DIST"
for f in boot.img vendor_boot.img dtbo.img; do
    [ -f "$DIST/$f" ] || die "missing $DIST/$f"
done

case "$MODE" in
mtk)
    command -v mtk >/dev/null || die "mtkclient not found (pip install mtkclient)"
    log "1/6 backup of the stock partitions -> $BACKUP_DIR"
    mkdir -p "$BACKUP_DIR"
    for p in boot vendor_boot dtbo vbmeta; do
        [ -f "$BACKUP_DIR/$p.img" ] || mtk r "$p" "$BACKUP_DIR/$p.img" || true
    done

    log "2/6 disabling AVB (vbmeta with verification + verification-disabled flags)"
    if [ -f "$DIST/vbmeta.img" ]; then
        mtk w vbmeta "$DIST/vbmeta.img"
    elif command -v avbtool >/dev/null; then
        avbtool make_vbmeta_image --flags 3 --padding_size 4096 --output /tmp/vbmeta.img
        mtk w vbmeta /tmp/vbmeta.img
    else
        log "avbtool missing — install android-tools / avbtool"
    fi

    log "3/6 dtbo";        mtk w dtbo "$DIST/dtbo.img"
    log "4/6 kernel";      mtk w boot "$DIST/boot.img"
    log "5/6 initramfs";   mtk w vendor_boot "$DIST/vendor_boot.img"
    if [ -f "$DIST/rootfs.img" ]; then
        log "6/6 rootfs -> userdata"; mtk w userdata "$DIST/rootfs.img"
    else
        log "6/6 no rootfs.img, keeping existing userdata"
    fi
    ;;
fastboot)
    command -v fastboot >/dev/null || die "fastboot not found"
    log "unlocking-check"; fastboot getvar unlocked 2>&1 || true
    log "flashing vbmeta (disabled-verification)"
    [ -f "$DIST/vbmeta.img" ] && fastboot flash vbmeta "$DIST/vbmeta.img" || true
    fastboot flash dtbo        "$DIST/dtbo.img"
    fastboot flash boot        "$DIST/boot.img"
    fastboot flash vendor_boot "$DIST/vendor_boot.img"
    if [ -f "$DIST/rootfs.img" ]; then fastboot flash userdata "$DIST/rootfs.img"; fi
    fastboot reboot
    ;;
*)
    die "usage: $0 [mtk|fastboot] [dist-dir]"
    ;;
esac

cat <<'EOF'

Done. First boot notes for the itel RS4:
  * The panel driver is loaded from the initramfs hook; expect ~20-60 s of a
    black screen on the very first boot while UFS+ext4 are checked.
  * If the device boots straight back into Android, the vbmeta write did not
    take: re-run with `mtk w vbmeta` and make sure you answered "yes" to the
    BROM unlock prompt.
  * Serial console: /dev/ttyS0, 115200 8N1 (needs the USB-UART pads on the
    board; the phone has no exposed UART).
  * Restore Android: ./scripts/flash.sh restore (uses $BACKUP_DIR)
EOF
