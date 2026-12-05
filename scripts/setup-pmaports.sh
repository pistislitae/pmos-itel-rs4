#!/usr/bin/env bash
# Clone pmaports and overlay this repository's device packages into it.
#
# pmbootstrap works on an "aports" tree; postmarketOS has no separate
# third-party aports registry that pmbootstrap can consume directly for
# devices, so the supported CI pattern is: clone pmaports, drop the packages
# in, build. This keeps the repo self-contained and lets us pin the pmaports
# commit that we validated against.
#
# Echoes the aports path on stdout.
set -euo pipefail

PMAPORTS_BRANCH="${PMAPORTS_BRANCH:-main}"
PMAPORTS_COMMIT="${PMAPORTS_COMMIT:-}"          # empty = branch tip
WORK="${WORK:-$HOME/.pmb}"
APORTS="$WORK/cache_git/pmaports"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log() { printf '\033[1;34m==> %s\033[0m\n' "$*" >&2; }

if [ ! -d "$APORTS/.git" ]; then
    log "Cloning pmaports ($PMAPORTS_BRANCH)"
    mkdir -p "$(dirname "$APORTS")"
    git clone -q --depth 1 --branch "$PMAPORTS_BRANCH" \
        https://gitlab.postmarketos.org/postmarketOS/pmaports.git "$APORTS"
else
    log "Reusing existing pmaports clone at $APORTS"
fi

# pmbootstrap 3.13 resolves the "upstream" remote of the aports tree and then
# reads channels.cfg from "<remote>/<branch>". It only recognises legacy mirror
# URLs (gitlab.nura.eco / gitlab.com), not the current canonical
# gitlab.postmarketos.org one. Register such a remote *and* make sure its
# remote-tracking ref exists, otherwise channels.cfg cannot be read.
if ! git -C "$APORTS" remote | grep -qx nura; then
    git -C "$APORTS" remote add nura https://gitlab.postmarketos.org/postmarketos/pmaports.git
fi
BRANCH="$(git -C "$APORTS" rev-parse --abbrev-ref HEAD)"
git -C "$APORTS" update-ref "refs/remotes/nura/$BRANCH" "$(git -C "$APORTS" rev-parse HEAD)"
git -C "$APORTS" symbolic-ref refs/remotes/nura/HEAD "refs/remotes/nura/$BRANCH" 2>/dev/null || \
    git -C "$APORTS" symbolic-ref refs/remotes/origin/HEAD "refs/remotes/origin/main" 2>/dev/null || true

if [ -n "$PMAPORTS_COMMIT" ]; then
    log "Checking out pinned pmaports commit $PMAPORTS_COMMIT"
    git -C "$APORTS" fetch -q --depth 1 origin "$PMAPORTS_COMMIT" || true
    git -C "$APORTS" checkout -q "$PMAPORTS_COMMIT"
fi
log "pmaports at $(git -C "$APORTS" rev-parse --short HEAD)"

log "Overlaying device/testing/* from $REPO_ROOT"
for pkg in "$REPO_ROOT"/device/testing/*/; do
    name="$(basename "$pkg")"
    rm -rf "$APORTS/device/testing/$name"
    cp -a "$pkg" "$APORTS/device/testing/$name"
    log "  + device/testing/$name"
done

# Downstream ports: postmarketOS 3.x keeps them in device/downstream. The
# packages work from either location; testing/ is used so they show up in the
# normal device picker for people running pmbootstrap locally.
cat > "$APORTS/device/testing/README.itel-rs4" <<'EOF'
This directory was overlaid by pistislitae/pmos-itel-rs4 CI.
Packages: device-itel-s666ln, linux-itel-s666ln
Do not edit in place - upstream is github.com/pistislitae/pmos-itel-rs4
EOF

echo "$APORTS"
