#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Prepare a pinned FlyFish-go/H3C-Magic-NSS tree for the IPQ5018 H3C builds.
#
# The H3C Magic board support is not a small overlay on VIKINGYFY/immortalwrt:
# it needs the stmmac + NSS dataplane, the H3C FIT/web-upgrade image builders,
# custom flash layouts and the NSS package feed. We therefore build from the
# upstream tree at a pinned commit, exactly like the PZ-L8 workflow does, and
# only add this repository's package set here:
#
#   * HW-B  = h3c_magic-rc3000-v1
#   * NX54  = h3c_magic-nx54
#   * luci-app-homeproxy (immortalwrt/homeproxy, sing-box-tiny frontend)
#   * zram swap and the usual 256 MB safeguards
#
# honk is intentionally not installed: honk-core + HomeProxy + full sing-box
# overflows both H3C slots (40 MiB HW-B / 45.25 MiB NX54). The H3C images keep
# HomeProxy with the smaller sing-box-tiny variant.
#
# Usage:
#   GITHUB_WORKSPACE=/path/to/honk-CI WRT_CONFIG=H3C-MAGIC-NSS \
#     Scripts/apply-h3c-magic.sh /path/to/H3C-Magic-NSS

set -euo pipefail

CONFIG_NAME="${WRT_CONFIG:-H3C-MAGIC-NSS}"
if [ "$CONFIG_NAME" != "H3C-MAGIC-NSS" ]; then
	echo "apply-h3c-magic: WRT_CONFIG=${CONFIG_NAME:-<unset>} (H3C-MAGIC-NSS only) -> skipped"
	exit 0
fi

: "${GITHUB_WORKSPACE:?GITHUB_WORKSPACE must be set}"

TREE=${1:-"$GITHUB_WORKSPACE/openwrt"}
SRC_ROOT=$(cd "$(dirname "$0")/.." && pwd)

H3C_REPO=https://github.com/FlyFish-go/H3C-Magic-NSS.git
H3C_COMMIT=1ccf836b4a649ea1170a9b492a5170d3b3cd4561
HOMEPROXY_REPO=https://github.com/immortalwrt/homeproxy.git
HOMEPROXY_COMMIT=fadaa676104f59ff6ace480a780a258d846d0aec

HOMEPROXY_DIR=${H3C_HOMEPROXY_DIR:-"$GITHUB_WORKSPACE/.h3c-homeproxy"}

die() {
	echo "!! apply-h3c-magic: $*" >&2
	exit 1
}

say() {
	echo "   $*"
}

fetch_pinned() {
	local repo=$1 rev=$2 dir=$3 label=$4
	local have=

	if [ ! -d "$dir/.git" ]; then
		mkdir -p "$dir"
		git -C "$dir" init -q
		git -C "$dir" remote add origin "$repo" 2>/dev/null || true
	fi
	have=$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)
	if [ "$have" != "$rev" ]; then
		# GitHub accepts fetching a reachable SHA in most cases. Fall back to
		# a normal fetch if the shallow-by-SHA request is rejected.
		git -C "$dir" fetch -q --depth=1 origin "$rev" ||
			git -C "$dir" fetch -q origin
		git -C "$dir" checkout -q --detach "$rev"
	fi
	have=$(git -C "$dir" rev-parse HEAD)
	[ "$have" = "$rev" ] || die "$label: expected $rev, got $have"
	say "$label @ $rev"
}

[ -f "$TREE/rules.mk" ] || die "not an OpenWrt tree: $TREE"
[ -d "$TREE/.git" ] || die "$TREE is not a git checkout"

have=$(git -C "$TREE" rev-parse HEAD)
[ "$have" = "$H3C_COMMIT" ] ||
	die "H3C source is at $have, expected pinned commit $H3C_COMMIT"

for f in \
	target/linux/qualcommax/image/ipq50xx.mk \
	target/linux/qualcommax/dts/ipq5018-magic-rc3000-v1.dts \
	target/linux/qualcommax/dts/ipq5018-magic-nx54.dts \
	package/h3c/h3c-magic-defaults/Makefile; do
	[ -f "$TREE/$f" ] || die "pinned H3C tree lost $f"
done
grep -q '^define Device/h3c_magic-rc3000-v1$' "$TREE/target/linux/qualcommax/image/ipq50xx.mk" ||
	die "HW-B/rc3000-v1 device profile missing"
grep -q '^define Device/h3c_magic-nx54$' "$TREE/target/linux/qualcommax/image/ipq50xx.mk" ||
	die "NX54 device profile missing"

say "== H3C Magic: fetching pinned package sources =="
fetch_pinned "$HOMEPROXY_REPO" "$HOMEPROXY_COMMIT" "$HOMEPROXY_DIR" "immortalwrt/homeproxy"

say "== H3C Magic: installing HomeProxy =="
find "$TREE/package/feeds" -maxdepth 2 -type d \
	\( -name homeproxy \) \
	-exec rm -rf {} + 2>/dev/null || true
rm -rf "$TREE/package/homeproxy"
install -d "$TREE/package/homeproxy"
find "$HOMEPROXY_DIR" -mindepth 1 -maxdepth 1 \
	! -name .git -exec cp -a {} "$TREE/package/homeproxy/" \;

# Keep the repository's SSID/key/LAN convention without replacing the H3C
# board defaults wholesale. The upstream package only applies these values on
# a fresh configuration, and U-Boot environment overrides still win.
DEFAULTS="$TREE/package/h3c/h3c-magic-defaults/files/etc/board.d/99_h3c_magic_defaults"
[ -f "$DEFAULTS" ] || die "h3c-magic-defaults board.d script missing"

sed_escape() {
	printf '%s' "$1" | sed 's/[\/\\&|]/\\&/g'
}

SSID_BASE=${WRT_SSID:-OWRT}
WIFI_KEY=${WRT_WORD:-12345678}
LAN_IP=${WRT_IP:-192.168.10.1}
SSID_ESC=$(sed_escape "$SSID_BASE")
KEY_ESC=$(sed_escape "$WIFI_KEY")
IP_ESC=$(sed_escape "$LAN_IP")

grep -q 'ucidef_set_wireless "2g" "OpenWrt"' "$DEFAULTS" ||
	die "h3c-magic-defaults: 2g wireless anchor moved"
grep -q 'ucidef_set_wireless "5g" "OpenWrt-5G"' "$DEFAULTS" ||
	die "h3c-magic-defaults: 5g wireless anchor moved"
grep -q 'ucidef_set_interface "lan" ipaddr "192.168.10.1"' "$DEFAULTS" ||
	die "h3c-magic-defaults: LAN address anchor moved"

sed -i \
	-e "s/ucidef_set_wireless \"2g\" \"OpenWrt\"/ucidef_set_wireless \"2g\" \"${SSID_ESC}\"/" \
	-e "s/ucidef_set_wireless \"5g\" \"OpenWrt-5G\"/ucidef_set_wireless \"5g\" \"${SSID_ESC}-5G\"/" \
	-e "s/ucidef_set_wireless \"2g\" \"${SSID_ESC}\" \"psk2\" \"12345678\"/ucidef_set_wireless \"2g\" \"${SSID_ESC}\" \"psk2\" \"${KEY_ESC}\"/" \
	-e "s/ucidef_set_wireless \"5g\" \"${SSID_ESC}-5G\" \"psk2\" \"12345678\"/ucidef_set_wireless \"5g\" \"${SSID_ESC}-5G\" \"psk2\" \"${KEY_ESC}\"/" \
	-e "s/ucidef_set_interface \"lan\" ipaddr \"192.168.10.1\"/ucidef_set_interface \"lan\" ipaddr \"${IP_ESC}\"/" \
	"$DEFAULTS"

say "== H3C Magic: resolving the two-device config =="
install -m 0644 "$SRC_ROOT/Config/H3C-MAGIC-NSS.txt" "$TREE/.config"
if [ -n "${WRT_PACKAGE:-}" ]; then
	printf '%s\n' "$WRT_PACKAGE" >> "$TREE/.config"
fi

JOBS=$(nproc 2>/dev/null || echo 2)
make -C "$TREE" defconfig -j"$JOBS"
bash "$SRC_ROOT/Scripts/verify-h3c-magic-config.sh" "$TREE/.config"

mkdir -p "$GITHUB_WORKSPACE/build-reports"
cat > "$GITHUB_WORKSPACE/build-reports/h3c-magic-sources.txt" <<EOF
source_repo    FlyFish-go/H3C-Magic-NSS
source_branch  h3c-magic
source_commit  $H3C_COMMIT
homeproxy      immortalwrt/homeproxy
homeproxy_commit $HOMEPROXY_COMMIT
sing_box       sing-box-tiny
devices        h3c_magic-rc3000-v1 h3c_magic-nx54
EOF

if [ -n "${GITHUB_ENV:-}" ]; then
	{
		echo "H3C_SOURCE_COMMIT=$H3C_COMMIT"
		echo "H3C_HOMEPROXY_COMMIT=$HOMEPROXY_COMMIT"
	} >> "$GITHUB_ENV"
fi

echo "apply-h3c-magic: ready"
