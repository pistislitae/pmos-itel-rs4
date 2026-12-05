# postmarketOS for the itel RS4 — `itel S666LN` (MT6789 / Helio G99)

A from-scratch **postmarketOS port** for the itel RS4: device package, kernel
package, CI (GitHub Actions) that builds aarch64 packages, assembles the
Android-flavoured boot images the stock MediaTek bootloader expects, and boots
the result in QEMU so it can be verified **without owning the phone**.

| | |
|---|---|
| Device | itel RS4 — codename **`itel-s666ln`**, model `S666LN` |
| SoC | MediaTek **MT6789 / MT8781** — Helio G99 (Ultimate), 6 nm |
| CPU | 2× Cortex-A76 @ 2.2 GHz + 6× Cortex-A55 @ 2.0 GHz |
| GPU | Mali-G57 MC2 (Valhall r32p1) |
| RAM | 8 / 12 GB LPDDR4X-2133 |
| Storage | 128 / 256 GB UFS 2.2 |
| Display | 6.56" 720×1612 @ 120 Hz, 269 ppi — panels `ft8057s` (CTC), `td4160` (HKC) |
| Touch | Focaltech FT8057S / OmniVision TD4160 (SPI) |
| Battery | 5000 mAh Li-ion |
| Stock OS | Android 13, MediaTek **GKI 5.10** (`5.10.237-android12-9` in the shipped build) |
| Boot | A/B (`slotselect`), dynamic partitions in a 9.1 GB `super`, boot image **header v4** |

---

## Status (honest matrix)

| Area | State | Notes |
|---|---|---|
| Kernel packaging | ✅ done | vendor GKI 5.10, 404 modules, dtb/dtbo, headers |
| Boot image generation | ✅ done | `boot.img` + `vendor_boot.img`, header v4 via boot-deploy |
| QEMU boot of real payload | ✅ done | packaged `Image.gz` + initramfs reach userspace |
| Full pmOS in QEMU | ✅ CI job | upstream `qemu-aarch64` boots to login prompt |
| Module/kernel version match | ⚠️ blocked upstream | every public prebuilt set mixes kernel and module builds → **see below** |
| Display / touch / panel | ⚠️ WIP | needs the MTK DRM stack; panel modules are in the bundle |
| Modem / Wi-Fi / BT | ❌ not working | needs MIPC/connectivity blobs + halium-style glue |
| Camera | ❌ | MTK ISP6s, no open stack |

### The one real blocker: vermagic mismatch in the public blobs

MediaTek's GKI 5.10 is built with `CONFIG_MODVERSIONS=y`. The kernel only
accepts modules whose `vermagic` localversion matches its own. The public
prebuilt bundles for this device — including the ones linked in the original
request — are **inconsistent**, which `scripts/check-kernel-consistency.sh`
proves on every run:

| Source | Kernel image | Modules (`vermagic`) |
|---|---|---|
| `KimelaZX/device_itel_S666LN-kernel@hlcyn` | `5.10.257-KagamiChihiro` | `5.10.226-android12-9-02192-ga68300f5587f` (402) + `5.10.209` (2) |
| `KimelaZX/…@sixteen_vanilla` | `5.10.247-Mahiru` | `5.10.226-android12-9-02192` |
| `dns24/kernel_itel_s666ln@lineage-21` | `5.10.226-android12-9-g6c4796ecb77b` | `5.10.185-android12-9-g974216b5382c` |

Install such a set and the phone will hang before the rootfs: the UFS driver
(`ufs-mediatek-mod.ko`) is refused, so there is no `/dev/block/sd*` to mount.

**Fix (already wired into CI):** build the bundle from **your own phone's**
images, so kernel and modules always come from the same build:

```bash
# with the device in BROM mode (mtkclient)
mtk r boot        boot.img
mtk r vendor_boot vendor_boot.img
mtk r vendor_dlkm vendor_dlkm.img
mtk r dtbo        dtbo.img

./scripts/fetch-bundle.sh dump ./my-stock-dump
./scripts/check-kernel-consistency.sh bundles/current   # must print PASS
./scripts/prepare-kernel-aport.sh bundles/current
```

Then push the resulting `bundles/current/kernel-bundle.tar.gz` as a workflow
input / release asset and run the `build` workflow with
`bundle: artifact:<name>`. Everything else in this repo already handles it.

The other (slow, ~2–4 h, 250 GB) route is compiling the vendor tree itself —
references for that are listed in `device/testing/linux-itel-s666ln/APKBUILD`.

---

## Repository layout

```
.github/workflows/build.yml          full build: packages → boot images → QEMU
.github/workflows/flash-assets.yml   only boot.img / vendor_boot.img / dtbo.img
.github/workflows/validate.yml       lint, schema check, pin check
device/testing/linux-itel-s666ln/    kernel package (consumes a "bundle")
device/testing/device-itel-s666ln/   device package (deviceinfo, hook, cmdline)
scripts/fetch-bundle.sh              prebuilt | dump <dir>  → bundles/current
scripts/check-kernel-consistency.sh  vermagic gate
scripts/prepare-kernel-aport.sh      bundle → APKBUILD input
scripts/bootstrap-pmbootstrap.sh     Ubuntu runner → pmbootstrap 3.13
scripts/setup-pmaports.sh            pmaports clone + package overlay
scripts/qemu-boot-test.sh            boots *this* kernel+initramfs in QEMU
scripts/qemu-fullboot.sh             boots a whole pmOS in QEMU (login prompt)
scripts/flash.sh                     mtkclient / fastboot flasher
hw/                                  extracted vendor DTS facts (reference)
```

## Building locally

```bash
./scripts/fetch-bundle.sh prebuilt          # or: dump <your-images>
./scripts/check-kernel-consistency.sh bundles/current
./scripts/prepare-kernel-aport.sh bundles/current
./scripts/bootstrap-pmbootstrap.sh
APORTS="$(./scripts/setup-pmaports.sh | tail -1)"
sudo pmbootstrap -p "$APORTS" build --arch aarch64 linux-itel-s666ln device-itel-s666ln
sudo pmbootstrap -p "$APORTS" install --split --filesystem ext4 --ui console \
     --password 147147 --no-sshd --no-firewall
./scripts/qemu-boot-test.sh
```

`pmbootstrap` config keys used by CI (written by the bootstrap script):

```ini
device = itel-s666ln
ui = console
work = ~/.pmb
aports = ~/.pmb/cache_git/pmaports
```

## Flashing

```bash
./scripts/flash.sh mtk ./dist          # BROM mode, recommended
./scripts/flash.sh fastboot ./dist     # only with an unlocked LK
```

Partition targets (verified against the device's `fstab.mt6789`):

| Image | Partition | Notes |
|---|---|---|
| `boot.img` | `boot` | GKI `Image.gz` + `mt6789.dtb`, header v4 |
| `vendor_boot.img` | `vendor_boot` | initramfs + vendor cmdline |
| `dtbo.img` | `dtbo` | 2 panel overlays |
| `vbmeta.img` | `vbmeta` | flags `3` → verification disabled |
| rootfs | `userdata` | postmarketOS ext4 |

**Back up first**: `mtk r boot boot-stock.img` etc. — `scripts/flash.sh` does
this automatically into `./stock-backup/`.

## Hardware facts used by this port

Extracted from the vendor boot images (see `hw/`) rather than guessed:

* `mt6789.dtb` — `compatible = "mediatek,MT6789"`, bootargs
  `console=tty0 … firmware_class.path=/vendor/firmware`,
  `atag,videolfb-lcmname = "nt36672e_fhdp_dsi_vdo_60hz_jdi_dphy_drv"` (stock),
  UARTs at `0x11002000` (uart0) and `0x11003000` (uart1).
* `dtbo.img` — overlay with `panel1@0` = `ft8057s,hdp,dsi,vdo,dpt,ctc,120hz,s666ln`
  and `panel2@0` = `td4160,hdp,dsi,vdo,lce,hkc,120hz,s666ln`.
* `BoardConfig.mk` — `header v4`, `pagesize 4096`, `kernel base 0x3fff8000`,
  `tags/dtb offset 0x07c88000`, `boot/vendor_boot 64 MiB`, `dtbo 8 MiB`,
  `super 9126805504 B`, AVB enabled.
* Kernel module lists — `ramdisk/modules.load` (171) and
  `vendor_dlkm/modules.load` (177); 404 `.ko` shipped in total.

## Upstream work this depends on

* postmarketOS / pmaports (`main`), `pmbootstrap` 3.13, `boot-deploy`,
  `postmarketos-mkinitfs` 2.12.x
* Android boot header v4 support in boot-deploy (`vendor_boot.img` + `boot.img`)
* Vendor kernel blob set: `KimelaZX/device_itel_S666LN-kernel`
* Reference device trees: `Evolution-X-Devices/device_itel_S666LN` (bka),
  `lifeats666ln/device_itel_S666LN` (lineage-24.0)
* Kernel source references: `MillenniumOSS/android_kernel_common_android12-5.10`
  (`chihiro-main`), `rotteng749-lgtm/KagamiChihiro-Kernel`, `riza220201/kernel_itel_S666LN`
  (6.12 GKI), `t70-pro-multi-os/android_kernel_mediatek_mt6789`

## License

Packaging: MIT. The vendor kernel and modules keep their GPL-2.0-only /
proprietary-mediatek terms and are **not** redistributed here beyond the
upstream public blob set that CI downloads at build time.
