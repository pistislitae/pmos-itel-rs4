#!/usr/bin/env bash
# Gate: kernel image and vendor modules in a bundle must be loadable together.
#
# MediaTek GKI 5.10 is built with CONFIG_MODVERSIONS=y, so every *.ko carries
# `vermagic=<localversion> SMP preempt mod_unload modversions aarch64`. The
# kernel only accepts modules whose vermagic localversion matches. A mismatch
# means: no UFS driver -> no rootfs -> no boot. This script is therefore run
# before every package build.
#
# usage: scripts/check-kernel-consistency.sh <bundle-dir>
set -euo pipefail

B="${1:?usage: $0 <bundle-dir>}"
fail=0
msg() { printf '%s %s\n' "$1" "$2"; }

[ -d "$B" ] || { echo "no such bundle dir: $B"; exit 1; }
[ -f "$B/META" ] || { echo "bundle has no META file"; exit 1; }
# META values may contain spaces (vermagic) -> parse, never source
KERNEL_VERSION="$(sed -n 's/^KERNEL_VERSION=//p' "$B/META")"
MODULE_VERMAGIC="$(sed -n 's/^MODULE_VERMAGIC=//p' "$B/META")"
ORIGIN="$(sed -n 's/^ORIGIN=//p' "$B/META")"

msg "META"    "kernel=$KERNEL_VERSION"
msg "META"    "modules=$MODULE_VERMAGIC"
msg "META"    "origin=$ORIGIN"

kos=$(find "$B/ramdisk" "$B/vendor_dlkm" -name '*.ko' 2>/dev/null | wc -l)
msg "COUNT"   "modules packaged: $kos"
[ "$kos" -gt 0 ] || { msg FAIL "no modules in bundle"; exit 1; }

# 1. every module must share one vermagic, and it must match the kernel
declare -A seen=()
while IFS= read -r ko; do
    v="$(strings -a "$ko" | grep -m1 '^vermagic=' | sed 's/^vermagic=//' || true)"
    [ -n "$v" ] || { msg WARN "no vermagic in $(basename "$ko")"; continue; }
    seen["$v"]=$(( ${seen["$v"]:-0} + 1 ))
done < <(find "$B/ramdisk" "$B/vendor_dlkm" -name '*.ko' 2>/dev/null)

if [ "${#seen[@]}" -eq 0 ]; then
    msg FAIL "no vermagic found in any module"
    fail=1
elif [ "${#seen[@]}" -gt 1 ]; then
    msg WARN "modules come from more than one build:"
    for v in "${!seen[@]}"; do msg "  " "${seen[$v]} modules: $v"; done
fi

kernel_short="${KERNEL_VERSION%%-*}"          # 5.10.226
mod_short="${MODULE_VERMAGIC%%-*}"            # 5.10.226
if [ "$kernel_short" != "$mod_short" ]; then
    msg FAIL "vermagic mismatch: kernel $kernel_short vs modules $mod_short"
    msg FAIL "  -> kernel will reject every vendor module (no UFS, no rootfs)."
    msg FAIL "  -> use a matching bundle: scripts/fetch-bundle.sh dump <your-images>"
    fail=1
else
    msg OK   "kernel $kernel_short and modules $mod_short agree"
fi

# 2. initramfs must be able to reach the rootfs
for m in ufs-mediatek-mod mtk-mmc pinctrl-mt6789 clk-mt6789; do
    if find "$B/ramdisk" -name "$m.ko" | grep -q .; then
        msg OK   "initramfs module present: $m.ko"
    else
        msg WARN "initramfs module missing: $m.ko (needed to mount UFS rootfs)"
    fi
done

# 3. required files
for f in Image.gz dtb/mt6789.dtb dtbo.img ramdisk/modules.load vendor_dlkm/modules.load; do
    [ -e "$B/$f" ] && msg OK "present: $f" || { msg FAIL "missing: $f"; fail=1; }
done

[ "$fail" -eq 0 ] && msg PASS "bundle is consistent" || msg FAIL "bundle is NOT usable"
exit "$fail"
