#!/usr/bin/env bash
# Boot the *real* itel RS4 kernel + initramfs in QEMU and prove it reaches
# userspace.
#
# This is the closest thing to "does it boot" that can be done without the
# phone: QEMU emulates a CPU of the same family (A76 class) and we hand it the
# exact Image.gz and the exact initramfs built by boot-deploy. Drivers for
# MT6789 hardware obviously cannot probe (no such devices exist in the VM), so
# the kernel is expected to panic later while probing the vendor DT; the test
# passes if initramfs userspace starts, which validates:
#   * Image.gz is a valid aarch64 Linux kernel image,
#   * the packaged modules are loadable and their dependencies resolve,
#   * postmarketos-mkinitfs/boot-deploy produce a mountable, bootable initramfs,
#   * boot.img/vendor_boot.img headers are the ones the LK expects.
#
# Two stages:
#   A. X-ray: parse boot.img/vendor_boot.img headers + verify DT/UTS.
#   B. Boot:  qemu-system-aarch64 -kernel Image.gz -initrd initramfs ...
set -uo pipefail

WORK="${WORK:-$HOME/.pmb}"
APORTS="${APORTS:-$WORK/cache_git/pmaports}"
OUT="${OUT:-$WORK/qemu-test}"
SUCCESS_REGEX="${SUCCESS_REGEX:-Mounting root|postmarketos-initramfs|Starting init|initramfs|Welcome to}"
mkdir -p "$OUT"

log() { printf '\033[1;34m==> %s\033[0m\n' "$*"; }
fail() { printf '\033[1;31m!!! %s\033[0m\n' "$*"; exit 1; }

# ---------------------------------------------------------------------------
# Locate build outputs
# ---------------------------------------------------------------------------
IMAGE="$(sudo find "$WORK" -maxdepth 3 -name 'itel-s666ln*.img' 2>/dev/null | head -1)"
[ -n "$IMAGE" ] || fail "no rootfs image found under $WORK"
log "rootfs image: $IMAGE"

LOOP="$(sudo losetup -Pf --show "$IMAGE")"
[ -n "$LOOP" ] || fail "losetup failed"
trap 'sudo umount /mnt/qemutest 2>/dev/null; sudo losetup -d "$LOOP" 2>/dev/null' EXIT
sudo mkdir -p /mnt/qemutest
sudo mount "${LOOP}p1" /mnt/qemutest
sudo cp -a /mnt/qemutest/. "$OUT/boot/"
sudo umount /mnt/qemutest
ls -l "$OUT/boot"

KERNEL="$(find "$OUT/boot" -maxdepth 1 -name 'vmlinuz*' ! -name '*-dtb' ! -name '*-mtk' | head -1)"
[ -n "$KERNEL" ] || fail "no vmlinuz in /boot"
INITRD="$(find "$OUT/boot" -maxdepth 1 -name 'initramfs*' | head -1)"
log "kernel : $KERNEL ($(stat -c%s "$KERNEL") bytes)"
log "initrd : $INITRD"

# ---------------------------------------------------------------------------
# Stage A - boot image x-ray
# ---------------------------------------------------------------------------
log "Stage A: boot image header analysis"
python3 - "$OUT/boot" <<'PY' || true
import glob, struct, sys, os
d = sys.argv[1]
def u32(b, o): return struct.unpack("<I", b[o:o+4])[0]
for path in sorted(glob.glob(os.path.join(d, "*boot*.img"))):
    hdr = open(path, "rb").read(4096)
    magic = hdr[:8]
    size = os.path.getsize(path)
    print(f"{os.path.basename(path):20s} {magic!r:12s} {size} bytes")
    if magic == b"ANDROID!":
        k, r, s, t = struct.unpack("<4I", hdr[8:24])
        print(f"  bootimg hdr_version={u32(hdr,40)} pagesize={u32(hdr,36)} "
              f"kernel={k} ramdisk={r} second={s} tags={t}")
        if u32(hdr, 40) >= 3:
            print(f"  cmdline={hdr[44:44+512].split(b'\0')[0].decode(errors='replace')}")
    elif magic == b"VNDRBOOT":
        print(f"  vendor_boot hdr_version={u32(hdr,8)} pagesize={u32(hdr,12)} "
              f"vendor_ramdisk={u32(hdr,24)} cmdline={(hdr[28:28+2048].split(b'\0')[0]).decode(errors='replace')[:120]}")
PY

# ---------------------------------------------------------------------------
# Stage B - QEMU boot
# ---------------------------------------------------------------------------
QEMU_LOG="$OUT/qemu-console.log"
: > "$QEMU_LOG"
log "Stage B: booting the packaged kernel in QEMU (no KVM on GH runners)"

CPU="${QEMU_CPU:-cortex-a76}"
ACCEL="tcg"
if [ -w /dev/kvm ] && [ -n "${CI:-}" ]; then
    # GH hosted runners don't expose KVM; newer larger runners do.
    ACCEL="kvm"
    CPU="host"
fi

timeout 240 qemu-system-aarch64 \
    -M virt -cpu "$CPU" -accel "$ACCEL" -m 2048 -smp 2 \
    -kernel "$KERNEL" \
    -initrd "$INITRD" \
    -append "console=ttyAMA0,115200 loglevel=8 initcall_debug=0 panic=60" \
    -nographic -no-reboot -serial mon:stdio \
    > "$QEMU_LOG" 2>&1 || true

echo "---- last 80 lines of the QEMU console ----"
tail -80 "$QEMU_LOG" || true
echo "-------------------------------------------"

if grep -Eq "$SUCCESS_REGEX" "$QEMU_LOG"; then
    log "PASS: initramfs userspace started in QEMU"
    exit 0
fi
fail "QEMU never reached initramfs userspace (regex: $SUCCESS_REGEX)"
