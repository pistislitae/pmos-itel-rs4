#!/usr/bin/env bash
# Produce a kernel bundle for the itel RS4 (S666LN).
#
#   ./scripts/fetch-bundle.sh prebuilt            # pinned public blob set
#   ./scripts/fetch-bundle.sh dump <dir>          # build from your own dump
#
# A bundle is the self-contained input for device/testing/linux-itel-s666ln and
# always contains kernel + modules from the *same* build:
#
#   Image.gz  dtb/*.dtb  dtbo.img  ramdisk/{modules.load,*.ko}
#   vendor_dlkm/{modules.load,*.ko}  kernel-headers/  META
#
# "dump" mode expects the images you extract from your own phone with mtkclient:
#   mtk r boot        boot.img
#   mtk r vendor_boot vendor_boot.img
#   mtk r vendor_dlkm vendor_dlkm.img
# (and optionally dtbo). Because both the GKI kernel and the modules come from
# your device, vermagic always matches — this is the only way to get a
# *bootable* postmarketOS image on this platform today.
set -euo pipefail

MODE="${1:-prebuilt}"
OUT="${OUT:-$PWD/bundles/current}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log() { printf '\033[1;34m==> %s\033[0m\n' "$*" >&2; }
die() { printf '\033[1;31m!!! %s\033[0m\n' "$*" >&2; exit 1; }

# Pinned public bundle (kernel + modules, see APKBUILD header for provenance)
PREBUILT_REPO="KimelaZX/device_itel_S666LN-kernel"
PREBUILT_COMMIT="f2ab8481ba4b4be82382026ddfc3903dfa608fd5"

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

extract_bootimg() {
	# Parse an Android boot image (header v0..v4) and dump kernel/ramdisk/dtb.
	# usage: extract_bootimg <boot.img> <outdir>
	python3 - "$1" "$2" <<'PY'
import os, struct, sys
src, outdir = sys.argv[1], sys.argv[2]
d = open(src, "rb").read(4096)
magic = d[:8]
os.makedirs(outdir, exist_ok=True)
if magic == b"ANDROID!":
    ksz, rsz, ssz, tagsz = struct.unpack("<4I", d[8:24])
    pagesize = struct.unpack("<I", d[36:40])[0]
    hver = struct.unpack("<I", d[40:44])[0]
    print(f"boot.img header v{hver} pagesize {pagesize} kernel {ksz}")
    data = open(src, "rb").read()
    off = max(pagesize, 4096)
    def put(name, size):
        global off
        if size:
            open(os.path.join(outdir, name), "wb").write(data[off:off + size])
        off += (size + pagesize - 1) // pagesize * pagesize
    put("kernel", ksz); put("ramdisk", rsz); put("second", ssz); put("tags", tagsz)
    print(sorted(os.listdir(outdir)))
elif magic == b"VNDRBOOT":
    hs = struct.unpack("<I", d[8:12])[0]
    pagesize = struct.unpack("<I", d[12])[0] if False else struct.unpack("<I", d[12:16])[0]
    vrsz = struct.unpack("<I", d[24:28])[0]
    dtbsz = struct.unpack("<I", d[2092:2096])[0] if hs >= 3 else 0
    print(f"vendor_boot.img header v{hs} pagesize {pagesize} vendor_ramdisk {vrsz} dtb {dtbsz}")
    data = open(src, "rb").read()
    off = (hs + pagesize - 1) // pagesize * pagesize
    open(os.path.join(outdir, "vendor_ramdisk"), "wb").write(data[off:off + vrsz])
    off += (vrsz + pagesize - 1) // pagesize * pagesize
    if dtbsz:
        open(os.path.join(outdir, "dtb"), "wb").write(data[off:off + dtbsz])
    print(sorted(os.listdir(outdir)))
else:
    sys.exit(f"unknown image magic {magic!r} (not an Android boot/vendor_boot image)")
PY
}

extract_modules() {
	# Pull *.ko out of an ext4/erofs vendor_dlkm image without root.
	# usage: extract_modules <vendor_dlkm.img> <outdir>
	local img="$1" outdir="$2"
	mkdir -p "$outdir"
	# ext4: debugfs (e2fsprogs) works unprivileged; erofs: fsck.erofs/7z fallback
	if debugfs -R "ls -p /lib/modules" "$img" >/dev/null 2>&1; then
		local modroot="/lib/modules"
		local kdir
		kdir="$(debugfs -R "ls -p $modroot" "$img" 2>/dev/null | awk -F/ '/^\/[0-9]+/ {print $6}' | head -1)"
		[ -n "$kdir" ] || die "no kernel dir in vendor_dlkm"
		log "vendor_dlkm kernel dir: $kdir"
		debugfs -R "rdump $modroot/$kdir $outdir" "$img" >/dev/null 2>&1 || \
			die "rdump failed"
		# flatten
		find "$outdir" -name '*.ko' -exec mv -t "$outdir" {} + 2>/dev/null || true
	elif command -v fsck.erofs >/dev/null 2>&1; then
		fsck.erofs --extract="$outdir" "$img" || die "erofs extract failed"
		find "$outdir" -name '*.ko' -exec mv -t "$outdir" {} + 2>/dev/null || true
	fi
	ls "$outdir" | grep -c '\.ko$' || true
}

case "$MODE" in
prebuilt)
	log "Fetching pinned bundle $PREBUILT_REPO@$PREBUILT_COMMIT"
	rm -rf "$OUT"; mkdir -p "$OUT"
	tmp="$(mktemp -d)"
	curl -fsSL -o "$tmp/b.tar.gz" \
		"https://github.com/$PREBUILT_REPO/archive/$PREBUILT_COMMIT.tar.gz"
	tar -xzf "$tmp/b.tar.gz" -C "$tmp"
	src="$(find "$tmp" -maxdepth 1 -type d -name '*kernel-*' | head -1)"
	cp -a "$src"/Image.gz "$src"/dtb "$src"/dtbo.img "$OUT"/
	cp -a "$src"/ramdisk "$src"/vendor_dlkm "$OUT"/
	[ -d "$src/kernel-headers" ] && cp -a "$src"/kernel-headers "$OUT"/
	rm -rf "$tmp"
	ORIGIN="prebuilt:$PREBUILT_REPO@$PREBUILT_COMMIT"
	;;

dump)
	DUMP="${2:-}"
	[ -d "$DUMP" ] || die "usage: $0 dump <dir-with-boot/vendor_boot/vendor_dlkm>"
	log "Building bundle from local dump $DUMP"
	rm -rf "$OUT"; mkdir -p "$OUT"/dtb "$OUT"/ramdisk "$OUT"/vendor_dlkm
	[ -f "$DUMP/boot.img" ] || die "missing $DUMP/boot.img"
	extract_bootimg "$DUMP/boot.img" "$OUT/_boot"
	K="$(find "$OUT/_boot" -name 'kernel*' | head -1)"
	[ -n "$K" ] || die "no kernel in boot.img"
	# the payload may be raw Image or gzip/LZ4/zstd compressed
	case "$(head -c2 "$K" | od -An -tx1 | tr -d ' \n')" in
		1f8b) mv "$K" "$OUT/Image.gz";;
		*)   gzip -9 -c "$K" > "$OUT/Image.gz";;
	esac
	[ -f "$OUT/_boot/second" ] && cp "$OUT/_boot/second" "$OUT/dtb/mt6789.dtb"
	if [ -f "$DUMP/vendor_boot.img" ]; then
		extract_bootimg "$DUMP/vendor_boot.img" "$OUT/_vb"
		[ -s "$OUT/_vb/dtb" ] && cp "$OUT/_vb/dtb" "$OUT/dtb/mt6789.dtb"
	fi
	[ -f "$DUMP/dtbo.img" ] && cp "$DUMP/dtbo.img" "$OUT/"
	[ -f "$DUMP/vendor_dlkm.img" ] && extract_modules "$DUMP/vendor_dlkm.img" "$OUT/vendor_dlkm"
	# legacy: a directory of already-extracted ko files
	[ -d "$DUMP" ] && find "$DUMP" -maxdepth 1 -name '*.ko' -exec cp {} "$OUT/vendor_dlkm/" \;
	: > "$OUT/ramdisk/modules.load"; : > "$OUT/vendor_dlkm/modules.load"
	find "$OUT/vendor_dlkm" -maxdepth 1 -name '*.ko' -printf '%f\n' | sort >> "$OUT/vendor_dlkm/modules.load"
	[ -d "$DUMP/ramdisk" ] && cp -a "$DUMP"/ramdisk/. "$OUT"/ramdisk/
	rm -rf "$OUT"/_boot "$OUT"/_vb
	ORIGIN="dump:$DUMP"
	;;

*)
	die "unknown mode '$MODE' (prebuilt|dump)"
	;;
esac

# ---- META ------------------------------------------------------------------
UTS="$(strings -a "$OUT/Image.gz" | grep -m1 -o 'Linux version [0-9][^ ]*' | awk '{print $3}' || true)"
if [ -z "$UTS" ]; then
	gz="$(mktemp)"; gunzip -c "$OUT/Image.gz" > "$gz" 2>/dev/null || cp "$OUT/Image.gz" "$gz"
	UTS="$(strings -a "$gz" | grep -m1 -o 'Linux version [0-9][^ ]*' | awk '{print $3}' || true)"
	rm -f "$gz"
fi
[ -n "$UTS" ] || die "cannot determine kernel version from Image.gz"

VERMAGIC="$(for f in "$OUT"/ramdisk/*.ko "$OUT"/vendor_dlkm/*.ko; do
	[ -e "$f" ] || continue
	strings -a "$f" | grep -m1 '^vermagic=' | sed 's/^vermagic=//'
done | sort | uniq -c | sort -rn | head -1 | sed 's/^ *[0-9]* //')"

cat > "$OUT/META" <<EOF
KERNEL_VERSION=$UTS
MODULE_VERMAGIC=$VERMAGIC
ORIGIN=$ORIGIN
CREATED=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF
cat "$OUT/META"
log "Bundle ready: $OUT"
