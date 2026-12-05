#!/usr/bin/env bash
# Environment bootstrap shared by every workflow in this repository.
#
# GitHub's ubuntu runners are Debian/Ubuntu, while pmbootstrap 3.x expects
# apk-tools (Alpine) on the host to bootstrap its own chroots. Instead of
# pulling an Alpine container (which would break the `sudo / chroot / losetup`
# dance), we install a static apk binary from the Alpine CDN — no Debian
# packages of apk-tools are required and nothing touches the runner's
# dpkg database.
#
# Usage: source scripts/bootstrap-pmbootstrap.sh  (or run it directly)
set -euo pipefail

PMB_REF="${PMB_REF:-3.13.0}"   # git tag (note: no leading "v" upstream)
PMAPORTS_BRANCH="${PMAPORTS_BRANCH:-main}"
WORK="${WORK:-$HOME/.pmb}"

log() { printf '\033[1;34m==> %s\033[0m\n' "$*"; }

log "Installing build dependencies"
sudo apt-get update -qq
# pmbootstrap needs: git, kpartx, losetup, openssl, ps, tar, chroot, sh
# (procps/util-linux/kpartx) — install one by one so a single missing package
# name on a given runner image never aborts the job.
for pkg in bzip2 ccache device-tree-compiler git kpartx util-linux procps \
           libarchive-tools mtools openssl tar unzip xz-utils zstd \
           python3 python3-pip python3-venv qemu-system-arm qemu-utils \
           e2fsprogs dosfstools android-sdk-libsparse-utils shellcheck socat \
           imagemagick qemu-efi-aarch64 cpio; do
    sudo apt-get install -y -qq --no-install-recommends "$pkg" \
        || echo "WARN: could not install $pkg (continuing)"
done
for bin in git losetup kpartx openssl ps tar chroot; do
    command -v "$bin" >/dev/null || echo "WARN: required host binary missing: $bin"
done

log "Installing static apk-tools from the Alpine CDN"
if ! command -v apk.static >/dev/null 2>&1; then
    tmp="$(mktemp -d)"
    idx="https://dl-cdn.alpinelinux.org/alpine/edge/main/x86_64/"
    apkfile="$(curl -fsSL "$idx" | grep -o 'apk-tools-static-[0-9][^"<]*\.apk' | head -1)"
    curl -fsSL -o "$tmp/$apkfile" "$idx$apkfile"
    tar -xzf "$tmp/$apkfile" -C "$tmp"
    sudo install -m755 "$tmp/sbin/apk.static" /usr/local/bin/apk.static
    rm -rf "$tmp"
fi
sudo ln -sf /usr/local/bin/apk.static /usr/local/bin/apk
apk --version

log "Installing pmbootstrap $PMB_REF into a venv"
if ! command -v pmbootstrap >/dev/null 2>&1; then
    python3 -m venv "$HOME/.pmbootstrap-venv"
    # pmbootstrap is published on PyPI but lags behind; the git tag is the
    # authoritative source.
    "$HOME/.pmbootstrap-venv/bin/pip" install -q --upgrade pip
    "$HOME/.pmbootstrap-venv/bin/pip" install -q \
        "git+https://gitlab.postmarketos.org/postMarketOS/pmbootstrap.git@${PMB_REF}" || {
            echo "WARN: pmbootstrap ref $PMB_REF unavailable, using default branch"
            "$HOME/.pmbootstrap-venv/bin/pip" install -q \
                "git+https://gitlab.postmarketos.org/postMarketOS/pmbootstrap.git"
        }
    sudo ln -sf "$HOME/.pmbootstrap-venv/bin/pmbootstrap" /usr/local/bin/pmbootstrap
fi
pmbootstrap --version

log "Writing non-interactive pmbootstrap config"
mkdir -p "$HOME/.config"
cat > "$HOME/.config/pmbootstrap_v3.cfg" <<CFG
[pmbootstrap]
aports = $WORK/cache_git/pmaports
build_default_device_arch = False
build_pkgs_on_install = False
ccache_size = 2G
device = itel-s666ln
extra_packages = none
extra_space = 2048
jobs = $(nproc)

keymap =
locale = en_US.UTF-8
qemu_redir_stdio = False
ssh_keys = False
sudo_timer = False
timezone = Asia/Jakarta
ui = console
ui_extras = False
user = user
work = $WORK
[mirrors]
alpine = http://dl-cdn.alpinelinux.org/alpine/
pmaports = http://mirror.postmarketos.org/postmarketos/
systemd = http://mirror.postmarketos.org/postmarketos/extra-repos/systemd/
CFG

log "pmbootstrap status"
pmbootstrap -q status || true
log "bootstrap done"
