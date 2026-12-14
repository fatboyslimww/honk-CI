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
#   * honk + luci-app-honk (kenzok8 packages, stock NSS core)
#   * luci-app-homeproxy (immortalwrt/homeproxy, sing-box frontend)
#   * v2ray-geoip/geosite, with geoip reduced to CN/private to fit the slots
#   * zram swap and the usual 256 MB safeguards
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
HONK_REPO=https://github.com/kenzok8/openwrt-honk.git
HONK_COMMIT=8fbcf0317dfcb56270281523196eb6b7f3d6897c
HOMEPROXY_REPO=https://github.com/immortalwrt/homeproxy.git
HOMEPROXY_COMMIT=fadaa676104f59ff6ace480a780a258d846d0aec
WALL_REPO=https://github.com/kenzok8/wall.git
WALL_COMMIT=0ed7b5dfccc61c4f7dc76f215bde867f5d8a1a3d

HONK_DIR=${H3C_HONK_DIR:-"$GITHUB_WORKSPACE/.h3c-honk"}
HOMEPROXY_DIR=${H3C_HOMEPROXY_DIR:-"$GITHUB_WORKSPACE/.h3c-homeproxy"}
WALL_DIR=${H3C_WALL_DIR:-"$GITHUB_WORKSPACE/.h3c-wall"}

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
fetch_pinned "$HONK_REPO" "$HONK_COMMIT" "$HONK_DIR" "kenzok8/openwrt-honk"
fetch_pinned "$HOMEPROXY_REPO" "$HOMEPROXY_COMMIT" "$HOMEPROXY_DIR" "immortalwrt/homeproxy"
fetch_pinned "$WALL_REPO" "$WALL_COMMIT" "$WALL_DIR" "kenzok8/wall"

say "== H3C Magic: installing honk, HomeProxy and geo data packages =="
find "$TREE/package/feeds" -maxdepth 2 -type d \
	\( -name honk -o -name luci-app-honk -o -name homeproxy -o -name v2ray-geodata \) \
	-exec rm -rf {} + 2>/dev/null || true
rm -rf "$TREE/package/honk" "$TREE/package/luci-app-honk" \
	"$TREE/package/v2ray-geodata" "$TREE/package/homeproxy"
install -d "$TREE/package/honk" "$TREE/package/luci-app-honk" \
	"$TREE/package/v2ray-geodata" "$TREE/package/homeproxy"
cp -a "$HONK_DIR/honk/." "$TREE/package/honk/"
cp -a "$HONK_DIR/luci-app-honk/." "$TREE/package/luci-app-honk/"
find "$HOMEPROXY_DIR" -mindepth 1 -maxdepth 1 \
	! -name .git -exec cp -a {} "$TREE/package/homeproxy/" \;
cp -a "$WALL_DIR/v2ray-geodata/." "$TREE/package/v2ray-geodata/"

# The stock v2ray-geoip package installs the global geoip.dat (23 MiB in the
# current v2fly release). The HW-B rootfs slot is 40 MiB and the image also
# has to carry honk-core; keep only the CN/private subset, which is what the
# shipped honk rules use. The package still installs it as /usr/share/v2ray/
# geoip.dat, so honk's `geoip: cn` lookup is unchanged.
GEO_MAKEFILE="$TREE/package/v2ray-geodata/Makefile"
[ -f "$GEO_MAKEFILE" ] || die "v2ray-geodata Makefile missing"
python3 - "$GEO_MAKEFILE" <<'PY'
import re
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()

old_geoip_file = "GEOIP_FILE:=geoip.dat.$(GEOIP_VER)"
new_geoip_file = "GEOIP_FILE:=geoip-only-cn-private.dat.$(GEOIP_VER)"
if old_geoip_file not in text:
    raise SystemExit("v2ray-geodata: GEOIP_FILE line not found")
text = text.replace(old_geoip_file, new_geoip_file, 1)

start = text.find("define Download/geoip")
end = text.find("endef", start)
if start < 0 or end < 0:
    raise SystemExit("v2ray-geodata: Download/geoip block not found")

block = text[start:end]
required = [
    "URL_FILE:=geoip.dat",
    "HASH:=abfb82e23d03573848fd58c2504813a95ad409abec6e2b234f287a69bae54579",
]
for item in required:
    if item not in block:
        raise SystemExit(f"v2ray-geodata: expected line moved: {item}")

block = block.replace(
    "URL_FILE:=geoip.dat",
    "URL_FILE:=geoip-only-cn-private.dat",
)
block = re.sub(
    r"^[ \t]*HASH:=.*$",
    "  HASH:=8d7156bb28f76e26eed184e39cf3f87e27300f0844086e998f448bb681ed62ba",
    block,
    count=1,
    flags=re.MULTILINE,
)
open(path, "w", encoding="utf-8").write(text[:start] + block + text[end:])
PY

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
honk           kenzok8/openwrt-honk
honk_commit    $HONK_COMMIT
homeproxy      immortalwrt/homeproxy
homeproxy_commit $HOMEPROXY_COMMIT
v2ray_geodata  kenzok8/wall
geo_commit     $WALL_COMMIT
geoip_dataset  geoip-only-cn-private
devices        h3c_magic-rc3000-v1 h3c_magic-nx54
EOF

if [ -n "${GITHUB_ENV:-}" ]; then
	{
		echo "H3C_SOURCE_COMMIT=$H3C_COMMIT"
		echo "H3C_HONK_COMMIT=$HONK_COMMIT"
		echo "H3C_HOMEPROXY_COMMIT=$HOMEPROXY_COMMIT"
		echo "H3C_WALL_COMMIT=$WALL_COMMIT"
	} >> "$GITHUB_ENV"
fi

echo "apply-h3c-magic: ready"
