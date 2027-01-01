#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Fail fast if the resolved H3C Magic NSS config loses the two devices, the
# NSS/stmmac plumbing, honk or the 256 MB safeguards.

set -euo pipefail

CFG=${1:?usage: verify-h3c-magic-config.sh <path-to-.config>}
[ -f "$CFG" ] || {
	echo "!! verify-h3c-magic-config: $CFG not found" >&2
	exit 1
}

fail=0

require() {
	grep -qxF "$1" "$CFG" || {
		echo "!! verify-h3c-magic-config: missing $1" >&2
		fail=1
	}
}

forbid() {
	if grep -qxF "$1" "$CFG"; then
		echo "!! verify-h3c-magic-config: forbidden $1" >&2
		fail=1
	fi
}

for sym in \
	CONFIG_TARGET_qualcommax=y \
	CONFIG_TARGET_qualcommax_ipq50xx=y \
	CONFIG_TARGET_MULTI_PROFILE=y \
	CONFIG_TARGET_PER_DEVICE_ROOTFS=y \
	CONFIG_TARGET_DEVICE_qualcommax_ipq50xx_DEVICE_h3c_magic-rc3000-v1=y \
	CONFIG_TARGET_DEVICE_qualcommax_ipq50xx_DEVICE_h3c_magic-nx54=y \
	CONFIG_NSS_MEM_PROFILE_LOW=y \
	CONFIG_NSS_FIRMWARE_VERSION_12_2=y \
	CONFIG_ATH11K_NSS_SUPPORT=y \
	CONFIG_ATH11K_NSS_MEM_PROFILE_256M=y \
	CONFIG_PACKAGE_nss-tools-dwmac=y \
	CONFIG_PACKAGE_nss-firmware=y \
	CONFIG_PACKAGE_h3c-magic-defaults=y \
	CONFIG_PACKAGE_luci=y \
	CONFIG_PACKAGE_luci-app-nss=y \
	CONFIG_PACKAGE_luci-app-h3c-ports=y \
	CONFIG_PACKAGE_wpad-basic-mbedtls=y \
	CONFIG_PACKAGE_honk=y \
	CONFIG_PACKAGE_luci-app-honk=y \
	CONFIG_PACKAGE_luci-app-homeproxy=y \
	CONFIG_PACKAGE_sing-box=y \
	CONFIG_PACKAGE_ucode-mod-math=y \
	CONFIG_PACKAGE_v2ray-geoip=y \
	CONFIG_PACKAGE_v2ray-geosite=y \
	CONFIG_PACKAGE_kmod-nft-tproxy=y \
	CONFIG_PACKAGE_kmod-nft-queue=y \
	CONFIG_PACKAGE_kmod-sched-core=y \
	CONFIG_PACKAGE_kmod-sched-bpf=y \
	CONFIG_PACKAGE_kmod-veth=y \
	CONFIG_KERNEL_NAMESPACES=y \
	CONFIG_KERNEL_NET_NS=y \
	CONFIG_KERNEL_CGROUPS=y \
	CONFIG_KERNEL_CGROUP_BPF=y \
	CONFIG_KERNEL_KALLSYMS=y \
	CONFIG_KERNEL_KPROBES=y \
	CONFIG_KERNEL_BPF_EVENTS=y \
	CONFIG_KERNEL_DEBUG_INFO=y \
	CONFIG_KERNEL_DEBUG_INFO_BTF=y \
	'# CONFIG_KERNEL_DEBUG_INFO_REDUCED is not set' \
	CONFIG_KERNEL_XDP_SOCKETS=y \
	CONFIG_PACKAGE_uhttpd=y \
	CONFIG_PACKAGE_uhttpd-mod-ubus=y \
	CONFIG_PACKAGE_libustream-mbedtls=y \
	CONFIG_PACKAGE_px5g-mbedtls=y \
	CONFIG_IMAGEOPT=y \
	CONFIG_VERSIONOPT=y \
	CONFIG_VERSION_DIST=\"ImmortalWrt\" \
	CONFIG_VERSION_NUMBER=\"25.12.2\" \
	CONFIG_VERSION_CODE=\"h3c-magic-nss-6.18\"; do
	require "$sym"
done

# The H3C NSS image must not carry the X86/ROCKCHIP DPD stack, and the upstream
# firmware-updater points at FlyFish's release line, not this repository.
for sym in \
	CONFIG_PACKAGE_dpd-fastpath=y \
	CONFIG_PACKAGE_einat-ebpf=y \
	CONFIG_PACKAGE_h3c-update=y \
	CONFIG_PACKAGE_luci-app-h3c-update=y; do
	forbid "$sym"
done

for pkg in kmod-zram zram-swap; do
	if grep -Eq "^CONFIG_PACKAGE_${pkg}=[ym]$" "$CFG"; then
		echo "!! verify-h3c-magic-config: forbidden package $pkg" >&2
		fail=1
	fi
done

for dev in h3c_magic-rc3000-v2 h3c_magic-rc3000-v3 h3c_magic-nx30; do
	if grep -qxF "CONFIG_TARGET_DEVICE_qualcommax_ipq50xx_DEVICE_${dev}=y" "$CFG"; then
		echo "!! verify-h3c-magic-config: unexpected device ${dev} selected" >&2
		fail=1
	fi
done

if [ "$fail" != 0 ]; then
	echo "verify-h3c-magic-config: FAILED" >&2
	exit 1
fi

echo "verify-h3c-magic-config: HW-B + NX54, NSS 12.2/LOW, honk + homeproxy, Dae kernel prereqs, no zram OK"
