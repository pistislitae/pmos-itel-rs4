#!/usr/bin/env bash
# Boot a *complete* postmarketOS aarch64 system in QEMU — verification that
# does not need the itel RS4 at all.
#
# The RS4 port itself cannot be fully exercised in a VM (MT6789 drivers have no
# emulation), but this job proves that the toolchain, repos, initramfs, UEFI
# boot path and UI stack this repository builds against produce a system that
# boots to a login prompt — and gives a screenshot artefact.
#
# It builds the upstream `qemu-aarch64` device (same Alpine/pmaports tree, same
# mkinitfs/boot-deploy generation) with the kernel line this port targets.
set -uo pipefail

WORK="${WORK:-$HOME/.pmb}"
APORTS="${APORTS:-$WORK/cache_git/pmaports}"
UI="${UI:-console}"
IMG="${IMG:-$WORK/images/qemu-aarch64.img}"
LOG="${LOG:-/tmp/qemu-full-serial.log}"
SHOT="${SHOT:-/tmp/qemu-full-screen.png}"

log() { printf '\033[1;34m==> %s\033[0m\n' "$*"; }

log "Configure pmbootstrap for qemu-aarch64 ($UI)"
sudo pmbootstrap -y config device qemu-aarch64
sudo pmbootstrap -y config ui "$UI"
sudo pmbootstrap -y config kernel lts
sudo pmbootstrap -y config extra_space 2048

log "Install (builds device-qemu-aarch64 + kernel-lts, assembles disk image)"
set -o pipefail
sudo -E pmbootstrap -y install --filesystem ext4 --no-sshd --no-firewall \
    --password 147147 2>&1 | tee /tmp/qemu-full-install.log || true

log "Locate image"
FOUND="$(sudo find "$WORK" -name 'qemu-aarch64*.img' -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -1 | cut -d' ' -f2)"
[ -n "$FOUND" ] || { echo "no qemu image produced"; tail -80 /tmp/qemu-full-install.log; exit 1; }
log "image: $FOUND ($(stat -c%s "$FOUND") bytes)"

# ---- firmware (aarch64 UEFI) ------------------------------------------------
FW="/usr/share/AAVMF/AAVMF_CODE.fd"
[ -f "$FW" ] || FW="$(ls /usr/share/qemu-efi-aarch64/QEMU_EFI.fd 2>/dev/null | head -1)"
[ -f "$FW" ] || { echo "no aarch64 UEFI firmware found (apt install qemu-efi-aarch64)"; exit 1; }
cp "$FW" /tmp/AAVMF_CODE.fd
ls -l /tmp/AAVMF_CODE.fd

# ---- boot -------------------------------------------------------------------
ACCEL="-accel tcg"
CPU="cortex-a76"
if [ -w /dev/kvm ]; then ACCEL="-accel kvm"; CPU="host"; fi
log "booting (this takes 3-10 min on TCG)"

rm -f "$LOG" /tmp/mon.sock
qemu-system-aarch64 \
    -M virt -cpu "$CPU" $ACCEL -m 2048 -smp 2 \
    -drive if=pflash,format=raw,readonly=on,file=/tmp/AAVMF_CODE.fd \
    -drive if=virtio,format=raw,file="$FOUND" \
    -device virtio-gpu-pci -device virtio-keyboard -device virtio-tablet \
    -device virtio-net-pci,netdev=net0 -netdev user,id=net0 \
    -display none -vnc :0 \
    -serial "file:$LOG" \
    -monitor unix:/tmp/mon.sock,server,nowait \
    -no-reboot &
QPID=$!
log "qemu pid=$QPID"

booted=0
for i in $(seq 1 120); do          # up to 20 minutes
    sleep 10
    if ! kill -0 "$QPID" 2>/dev/null; then
        echo "qemu exited early (iteration $i)"; break
    fi
    if grep -Eq "login:|postmarketOS.*(login|edge)|Welcome to Alpine" "$LOG" 2>/dev/null; then
        booted=1; log "login prompt seen after ~$((i*10))s"; break
    fi
    printf '  [%3ds] %s\n' "$((i*10))" "$(tail -1 "$LOG" 2>/dev/null | tr -d '\r' | cut -c1-110)"
done

# screenshot through the QEMU monitor (best effort)
if [ -S /tmp/mon.sock ]; then
    printf 'screendump /tmp/qemu-screen.ppm\nquit\n' | \
        timeout 20 socat - UNIX-CONNECT:/tmp/mon.sock >/dev/null 2>&1 || true
    sleep 3
    if [ -f /tmp/qemu-screen.ppm ]; then
        (command -v convert >/dev/null && convert /tmp/qemu-screen.ppm "$SHOT") 2>/dev/null || \
        (command -v pnmtopng >/dev/null && pnmtopng /tmp/qemu-screen.ppm > "$SHOT") 2>/dev/null || \
        cp /tmp/qemu-screen.ppm "$SHOT.ppm"
        ls -l "$SHOT"* 2>/dev/null || true
    fi
fi
kill "$QPID" 2>/dev/null || true
wait "$QPID" 2>/dev/null || true

echo "================ serial tail ================"
tail -60 "$LOG" 2>/dev/null | tr -d '\r' || true
echo "============================================="

if [ "$booted" -eq 1 ]; then
    log "PASS: full postmarketOS system booted to a login prompt in QEMU"
    exit 0
fi
echo "FAIL: no login prompt within the timeout"
exit 1
