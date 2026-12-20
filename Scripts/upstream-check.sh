#!/bin/sh
# SPDX-License-Identifier: MIT
#
# upstream-check.sh - does the upstream tree still look like the one our
# build-time edits assume?
#
# The firmware is built from ImmortalWrt stable v25.12.2, unmodified. Everything
# this repo changes is applied by Scripts/Handles.sh / Settings.sh at build time
# and is guarded by a pattern (a line we expect to find). When upstream renames
# or removes that line, the sed silently stops matching and the image is built
# with upstream's default instead of ours -- no error, just a different
# firmware.
#
# This script is the tripwire. Run it against a fresh clone:
#
#   upstream-check.sh /path/to/immortalwrt
#
# Exit 0 = every anchor found, 1 = something to fix, 2 = bad usage.

set -u
TREE="${1:-}"
[ -n "$TREE" ] || { echo "usage: $0 <upstream tree>" >&2; exit 2; }
[ -d "$TREE" ] || { echo "no such tree: $TREE" >&2; exit 2; }

fails=0
ok()   { printf '  %-58s %s\n' "$1" "ok"; }
bad()  { printf '  %-58s %s\n' "$1" "MISSING"; fails=$((fails + 1)); }
have() { grep -qE "$2" "$TREE/$1" 2>/dev/null; }

echo "== anchors used by Scripts/Handles.sh =="

# X86 GPU/DRM trim. ImmortalWrt v25.12.2 no longer ships video-support in the
# x86 Makefile, but still ships i915-firmware-dmc and kmod-drm-i915; Handles.sh
# trims those two. Older/other trees may also have video-support (optional).
if have target/linux/x86/Makefile 'DEFAULT_PACKAGES.*video-support'; then
	ok "x86 Makefile: video-support in DEFAULT_PACKAGES (optional)"
else
	ok "x86 Makefile: video-support absent (v25.12.2; nothing to trim)"
fi
if have target/linux/x86/Makefile 'i915-firmware-dmc'; then
	ok "x86 Makefile: i915-firmware-dmc"
else
	bad "x86 Makefile: i915-firmware-dmc"
fi
found_mk=0
for mk in "$TREE"/target/linux/x86/image/*.mk; do
	[ -f "$mk" ] || continue
	grep -q 'kmod-drm-i915' "$mk" && found_mk=1
done
[ "$found_mk" = 1 ] && ok "x86 image/*.mk: kmod-drm-i915" || bad "x86 image/*.mk: kmod-drm-i915"

# x86 subtarget kernel config: v25.12.2 uses 6.12; Handles.sh only appends the
# 6.18 ACPI/EC fallback on a 6.18 tree.
x86_cfg=
for v in 6.12 6.18; do
	if [ -f "$TREE/target/linux/x86/64/config-$v" ]; then
		x86_cfg="target/linux/x86/64/config-$v"
		break
	fi
done
if [ -n "$x86_cfg" ] && have "$x86_cfg" '^CONFIG_ACPI=y$'; then
	ok "$x86_cfg: CONFIG_ACPI=y"
else
	bad "x86 64/config-6.12|6.18: CONFIG_ACPI=y"
fi

# firewall4: the line we flip on the eBPF targets. Its *value* differs by
# ImmortalWrt v25.12.2 names it 001-firewall4-add-support-for-fullcone-nat.patch
# (VIKINGYFY called it 002-default-enable-fullcone.patch). What must never
# disappear is the flow_offloading lines themselves, because Handles.sh flips
# them and the offload guard reports them.
F4=
for cand in "$TREE"/package/network/config/firewall4/patches/00[12]-*.patch; do
	[ -f "$cand" ] || continue
	if grep -q 'flow_offloading' "$cand" 2>/dev/null; then
		F4=${cand#"$TREE"/}
		break
	fi
done
if [ -n "$F4" ] && have "$F4" '^\+[[:space:]]*option[[:space:]]+flow_offloading[[:space:]]+[01]'; then
	val=$(grep -oE 'option[[:space:]]+flow_offloading[[:space:]]+[01]' "$TREE/$F4" 2>/dev/null | head -1 | awk '{print $NF}')
	ok "firewall4 patch ($F4): flow_offloading $val"
else
	bad "firewall4 patch: flow_offloading (line absent)"
fi
if [ -n "$F4" ] && have "$F4" '^\+[[:space:]]*option[[:space:]]+flow_offloading_hw[[:space:]]+[01]'; then
	val=$(grep -oE 'option[[:space:]]+flow_offloading_hw[[:space:]]+[01]' "$TREE/$F4" 2>/dev/null | head -1 | awk '{print $NF}')
	ok "firewall4 patch: flow_offloading_hw $val"
else
	bad "firewall4 patch: flow_offloading_hw (line absent)"
fi

# target.mk: kmod-nft-offload removal + odhcpd handover.
have include/target.mk '^[[:space:]]*kmod-nft-offload' \
	&& ok "include/target.mk: kmod-nft-offload" \
	|| bad "include/target.mk: kmod-nft-offload"
have include/target.mk '^[[:space:]]*odhcpd-ipv6only' \
	&& ok "include/target.mk: odhcpd-ipv6only" \
	|| bad "include/target.mk: odhcpd-ipv6only"

# dnsmasq/odhcpd handover.
have package/network/services/dnsmasq/files/dhcp.conf '^config[[:space:]]+dhcp[[:space:]]+lan$' \
	&& ok "dnsmasq dhcp.conf: config dhcp lan" \
	|| bad "dnsmasq dhcp.conf: config dhcp lan"
have package/network/services/odhcpd/files/odhcpd.defaults 'dhcp\.odhcpd\.maindhcp=' \
	&& ok "odhcpd.defaults: maindhcp" \
	|| bad "odhcpd.defaults: maindhcp"

# hostapd support symbols: qualcommbe builds flip these to
# "default y if TARGET_qualcommbe" (kmod-ath12k depends on all three and the
# MU-EDCA patch needs CONFIG_IEEE80211AX). Upstream must still have them as
# "default n", otherwise Handles.sh would be rewriting something that changed.
for sym in DRIVER_11AC_SUPPORT DRIVER_11AX_SUPPORT DRIVER_11BE_SUPPORT; do
	if have package/network/services/hostapd/Config.in "^config ${sym}$" &&
		grep -A3 "^config ${sym}$" "$TREE/package/network/services/hostapd/Config.in" 2>/dev/null | grep -qE '^[[:space:]]*default n$'; then
		ok "hostapd Config.in: $sym default n"
	else
		bad "hostapd Config.in: $sym default n"
	fi
done

echo "== anchors used by Scripts/apply-nsy-g68.sh =="

# Version guards in the board script.
have target/linux/rockchip/Makefile '^KERNEL_PATCHVER:=6\.12$' \
	&& ok "rockchip Makefile: KERNEL_PATCHVER 6.12" \
	|| bad "rockchip Makefile: KERNEL_PATCHVER 6.12"
have package/boot/uboot-rockchip/Makefile '^PKG_VERSION:=2025\.10$' \
	&& ok "uboot-rockchip Makefile: PKG_VERSION 2025.10" \
	|| bad "uboot-rockchip Makefile: PKG_VERSION 2025.10"

# Makefile insertion anchors.
have package/boot/uboot-rockchip/Makefile '^define U-Boot/nanopi-r5c-rk3568$' \
	&& ok "uboot-rockchip Makefile: nanopi-r5c-rk3568 block" \
	|| bad "uboot-rockchip Makefile: nanopi-r5c-rk3568 block"
have package/boot/uboot-rockchip/Makefile '^  mrkaio-m68s-rk3568 \\$' \
	&& ok "uboot-rockchip Makefile: mrkaio-m68s-rk3568 target" \
	|| bad "uboot-rockchip Makefile: mrkaio-m68s-rk3568 target"
# Handles.sh's ROCKCHIP U-Boot fallback only runs when uboot-rockchip itself
# consumes UBOOT_IMAGE (the 2026.10 regression); U-Boot 2025.10 does not.
if grep -q 'UBOOT_IMAGE' "$TREE/package/boot/uboot-rockchip/Makefile" 2>/dev/null; then
	ok "uboot-rockchip Makefile: UBOOT_IMAGE present (fallback conditional)"
else
	ok "uboot-rockchip Makefile: no UBOOT_IMAGE (2025.10; fallback skipped)"
fi
have package/boot/uboot-rockchip/Makefile '^define U-Boot/Default$' \
	&& ok "uboot-rockchip Makefile: U-Boot/Default block" \
	|| bad "uboot-rockchip Makefile: U-Boot/Default block"
have package/boot/uboot-rockchip/Makefile '^  UENV:=default$' \
	&& ok "uboot-rockchip Makefile: UENV anchor" \
	|| bad "uboot-rockchip Makefile: UENV anchor"
have target/linux/rockchip/image/armv8.mk '^define Device/rk3568$' \
	&& ok "rockchip armv8.mk: Device/rk3568 template" \
	|| bad "rockchip armv8.mk: Device/rk3568 template"

# 02_network function and first-case anchors.
NETWORK_BD=target/linux/rockchip/armv8/base-files/etc/board.d/02_network
have "$NETWORK_BD" '^rockchip_setup_interfaces\(\)$' \
	&& ok "rockchip 02_network: setup_interfaces" \
	|| bad "rockchip 02_network: setup_interfaces"
have "$NETWORK_BD" '^rockchip_setup_macs\(\)$' \
	&& ok "rockchip 02_network: setup_macs" \
	|| bad "rockchip 02_network: setup_macs"
have "$NETWORK_BD" '^[[:space:]]+9tripod,x3568-v4\|\\$' \
	&& ok "rockchip 02_network: interface case anchor" \
	|| bad "rockchip 02_network: interface case anchor"
have "$NETWORK_BD" '^[[:space:]]+ariaboard,photonicat2\|\\$' \
	&& ok "rockchip 02_network: MAC case anchor" \
	|| bad "rockchip 02_network: MAC case anchor"

echo "== ImmortalWrt stable baseline =="

have include/version.mk 'VERSION_NUMBER.*25\.12\.2' \
	&& ok "include/version.mk: ImmortalWrt 25.12.2" \
	|| bad "include/version.mk: ImmortalWrt 25.12.2"
have target/linux/qualcommax/Makefile '^KERNEL_PATCHVER:=6\.12$' \
	&& ok "qualcommax Makefile: KERNEL_PATCHVER 6.12" \
	|| bad "qualcommax Makefile: KERNEL_PATCHVER 6.12"
have package/kernel/qca-nss-dp/Makefile 'KernelPackage/qca-nss-dp' \
	&& ok "package/kernel/qca-nss-dp" \
	|| bad "package/kernel/qca-nss-dp"
have package/kernel/qca-ssdk/Makefile 'KernelPackage/qca-ssdk' \
	&& ok "package/kernel/qca-ssdk" \
	|| bad "package/kernel/qca-ssdk"

echo
if [ "$fails" = 0 ]; then
	echo "RESULT: upstream still matches every build-time anchor"
	exit 0
fi
echo "RESULT: $fails anchor(s) missing -- Scripts/Handles.sh needs updating before the next build"
exit 1
