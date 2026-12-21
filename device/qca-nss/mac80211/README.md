# mac80211 / ath11k Wi-Fi NSS offload overlay

Source: `qosmio/openwrt-ipq@main-nss` commit
`92a2d104145c8d265851c4b388a41bd8e9c21cd9`.

`Scripts/apply-qca-nss.sh` installs:

- `patches/nss/{subsys,ath10k,ath11k}/`: the NSS Wi-Fi offload patch set,
  applied by `package/kernel/mac80211/Makefile` only when
  `CONFIG_ATH11K_NSS_SUPPORT=y`.
- `files/`: `qca-nss-pbuf.init`, `pbuf.uci`, `nss_diag.sh` and the ath11k mesh
  checksum hotplug, installed into the `kmod-ath11k` package.
- `mac80211-nss-integration.patch`: wires the patch set, config symbols and
  `qca-nss-pbuf` files into ImmortalWrt v25.12.2's `package/kernel/mac80211`.

Adaptations for ImmortalWrt v25.12.2 (`mac80211 6.18.39` backports):

- `subsys/300-ath11k-nss-mesh-offload-support.patch`: rebased the final
  `include/net/mac80211.h` hunk line number (qosmio's 6.18.26 source had more
  lines before the appended mesh declarations).
- `ath11k/068-ath11k-add-rx-histogram-stats.patch`: rebased the
  `HAL_RX_MPDU_START` hunk to 6.18.39's `ath11k_hal_rx_mpduinfo_get_peerid()`
  call site.
- `ath11k/999-900-bss-transition-handling.patch`: rebased the
  `ath11k_dp_rx_h_find_peer()` and `HAL_RX_MPDU_START` hunks to 6.18.39
  (the source no longer has the `if (rxcb->peer_id)` guard and uses the
  direct `ppdu_info->peer_id = ...` assignment).

The QCA-NSS config enables the 512 MB ath11k memory profile by default for the
shared IPQ60xx/IPQ807x WIFI-YES images; `CONFIG_NSS_DRV_WIFIOFFLOAD_ENABLE` and
`CONFIG_NSS_DRV_WIFI_EXT_VDEV_ENABLE` are selected in
`Config/GENERAL-NSS-WIFI.txt`.
