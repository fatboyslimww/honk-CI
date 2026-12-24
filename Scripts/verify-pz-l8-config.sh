#!/bin/bash
# Fail fast if the PZ-L8 seed loses the NSS, HomeProxy or 256 MB pieces it needs.
set -euo pipefail

CONFIG=${1:-.config}
[ -f "$CONFIG" ] || {
	echo "!! verify-pz-l8: missing $CONFIG" >&2
	exit 1
}

missing=0
require() {
	if grep -qx "$1=y" "$CONFIG"; then
		echo "  ok    $1"
	else
		echo "  MISS  $1" >&2
		missing=1
	fi
}

for sym in \
	CONFIG_TARGET_qualcommax_ipq50xx_DEVICE_cmcc_pz-l8 \
	CONFIG_PACKAGE_kmod-qca-nss-drv \
	CONFIG_PACKAGE_kmod-qca-nss-dp \
	CONFIG_PACKAGE_kmod-qca-nss-ecm \
	CONFIG_PACKAGE_kmod-qca-ssdk \
	CONFIG_PACKAGE_nss-firmware-ipq50xx \
	CONFIG_NSS_FIRMWARE_VERSION_12_5 \
	CONFIG_NSS_DRV_VIRT_IF_ENABLE \
	CONFIG_NSS_DRV_IPV6_ENABLE \
	CONFIG_NSS_DRV_WIFIOFFLOAD_ENABLE \
	CONFIG_PACKAGE_ath11k-firmware-ipq5018-qcn6122 \
	CONFIG_PACKAGE_ipq-wifi-cmcc_pz-l8 \
	CONFIG_PACKAGE_luci-app-homeproxy \
	CONFIG_PACKAGE_sing-box \
	CONFIG_PACKAGE_kmod-nft-tproxy \
	CONFIG_PACKAGE_ip-full \
	CONFIG_PACKAGE_luci-light \
	CONFIG_PACKAGE_uhttpd \
	CONFIG_PACKAGE_uhttpd-mod-ubus \
	CONFIG_PACKAGE_libustream-openssl \
	CONFIG_PACKAGE_px5g-mbedtls
do
	require "$sym"
done

# The eBPF/DPD dataplane belongs to X86/ROCKCHIP. It must not leak into the
# NSS firmware, where ECM/NSS owns the forwarding path.
for pkg in dpd-fastpath einat-ebpf dpdfwd router-acl router-qos router-dataplane; do
	if grep -qx "CONFIG_PACKAGE_${pkg}=y" "$CONFIG"; then
		echo "  LEAK  CONFIG_PACKAGE_${pkg}=y" >&2
		missing=1
	fi
done

# The 256 MB board has no USB port and no zram. The cmcc_pz-l8 device profile
# drops the target defaults and automount, which would otherwise pull the USB
# host/storage and filesystem modules.
for pkg in \
	honk luci-app-honk v2ray-geoip v2ray-geosite \
	coreutils-stat sqlite3-cli ucode-mod-socket \
	kmod-nft-queue kmod-nfnetlink-queue kmod-sched-core kmod-sched-bpf kmod-veth \
	kmod-zram zram-swap automount \
	kmod-usb3 kmod-usb-dwc3 kmod-usb-dwc3-qcom \
	kmod-usb-xhci-hcd kmod-usb-roles kmod-usb-core kmod-usb-common \
	kmod-usb-storage kmod-usb-storage-extras kmod-usb-storage-uas \
	kmod-fs-ext4 kmod-fs-exfat kmod-fs-vfat kmod-fs-ntfs3 ntfs3-mount; do
	if grep -Eq "^CONFIG_PACKAGE_${pkg}=[ym]$" "$CONFIG"; then
		echo "  LEAK  package ${pkg} enabled" >&2
		missing=1
	fi
done

[ "$missing" = 0 ] || {
	echo "!! verify-pz-l8: required PZ-L8/NSS/HomeProxy/memory symbols are missing" >&2
	exit 1
}

echo "verify-pz-l8: NSS + HomeProxy, no honk/zram/unused-USB config OK"
