#!/bin/sh
# itel RS4 (S666LN) initramfs hook
#
# The MTK GKI kernel reports the display panel through a MediaTek-specific
# "cmdq/drm" stack and has no simpledrm; the panel driver modules must be
# loaded before the boot splash can hand over to the display manager.
# Both panel flavours shipped on this device are covered:
#   * ft8057s — CTC panel, DSI video mode, 120 Hz (panel1@0 in dtbo.img)
#   * td4160  — HKC panel, DSI video mode, 120 Hz (panel2@0 in dtbo.img)

modprobe mtk_disp_notify 2>/dev/null || true
modprobe mediatek-drm 2>/dev/null || true
modprobe mtk_panel_ext 2>/dev/null || true
modprobe ft8057s_hdp_dsi_vdo_dpt_ctc_120hz_s666ln 2>/dev/null || true
modprobe td4160_hdp_dsi_vdo_lce_hkc_120hz_s666ln 2>/dev/null || true

# touchscreen (SPI)
modprobe focaltech_ft8057s_spi 2>/dev/null || true
modprobe omnivision_td4160 2>/dev/null || true

exit 0
