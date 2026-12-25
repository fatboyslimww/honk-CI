#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Prepare an ImmortalWrt v25.12.2 (Linux 6.12) checkout for the CMCC PZ-L8
# NSS build.
#
# The board support is not maintained as a fork here. It comes from
# mufeng05/openwrt-cmcc-pz-l8-nss at a pinned commit, applied by that project's
# board patch and NSS feed. The reference project targets OpenWrt v25.12.5;
# the few board-file hunks that differ on ImmortalWrt v25.12.2 (02_network and
# 11-ath11k-caldata) are updated below, and the QSDK NSS kernel patch is
# rebased to the 6.12.103 kernel that ImmortalWrt stable ships.
#
# On top of it this script adds what this repository needs:
#
#   * luci-app-homeproxy (immortalwrt/homeproxy, sing-box frontend)
#   * 256 MB pruning (no honk, zram, unused USB/automount/fs stack)
#   * Config/PZ-L8.txt, instead of the reference project's larger package set
#
# Usage:
#   GITHUB_WORKSPACE=/path/to/honk-CI WRT_CONFIG=PZ-L8 \
#     Scripts/apply-pz-l8.sh /path/to/openwrt
#
# The target tree must be immortalwrt/immortalwrt v25.12.2 (or the same
# commit). The reference board patch is tag-specific; a different source must
# be reviewed and deliberately bumped here.

set -euo pipefail

CONFIG_NAME="${WRT_CONFIG:-PZ-L8}"
if [ "$CONFIG_NAME" != "PZ-L8" ]; then
	echo "apply-pz-l8: WRT_CONFIG=${CONFIG_NAME:-<unset>} (PZ-L8 only) -> skipped"
	exit 0
fi

: "${GITHUB_WORKSPACE:?GITHUB_WORKSPACE must be set}"

TREE=${1:-"$GITHUB_WORKSPACE/openwrt"}
SRC_ROOT=$(cd "$(dirname "$0")/.." && pwd)
REF_DIR=${PZ_L8_REF_DIR:-"$GITHUB_WORKSPACE/pzl8-ref"}

PZ_REF_REPO=https://github.com/mufeng05/openwrt-cmcc-pz-l8-nss.git
PZ_REF_COMMIT=788ef90a59c9e1009507ba2d577738b71f9a1951
OPENWRT_EXPECTED_TAG=v25.12.2
OPENWRT_EXPECTED_COMMIT=4fc16f2985a358bd43bb522e43f05395fcbd6ed5
HOMEPROXY_REPO=https://github.com/immortalwrt/homeproxy.git
HOMEPROXY_COMMIT=fadaa676104f59ff6ace480a780a258d846d0aec

die() {
	echo "!! apply-pz-l8: $*" >&2
	exit 1
}

say() {
	echo "   $*"
}

[ -f "$TREE/rules.mk" ] || die "not an OpenWrt tree: $TREE"
[ -d "$TREE/.git" ] || die "$TREE is not a git checkout; the reference patch needs git apply"

OPENWRT_TAG=$(git -C "$TREE" describe --tags --exact-match 2>/dev/null || true)
OPENWRT_HEAD=$(git -C "$TREE" rev-parse HEAD)
if [ "$OPENWRT_TAG" != "$OPENWRT_EXPECTED_TAG" ] && [ "$OPENWRT_HEAD" != "$OPENWRT_EXPECTED_COMMIT" ]; then
	die "PZ-L8 support is pinned to ImmortalWrt $OPENWRT_EXPECTED_TAG (tree is ${OPENWRT_TAG:-$OPENWRT_HEAD})"
fi
grep -qx 'KERNEL_PATCHVER:=6.12' "$TREE/target/linux/qualcommax/Makefile" ||
	die "ImmortalWrt qualcommax is no longer on Linux 6.12"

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

say "== PZ-L8: fetching pinned reference trees =="
fetch_pinned "$PZ_REF_REPO" "$PZ_REF_COMMIT" "$REF_DIR" "mufeng05/openwrt-cmcc-pz-l8-nss"
fetch_pinned "$HOMEPROXY_REPO" "$HOMEPROXY_COMMIT" "$GITHUB_WORKSPACE/.pz-l8-homeproxy" "immortalwrt/homeproxy"

say "== PZ-L8: applying the reference NSS board patch (ImmortalWrt v25.12.2) =="
mkdir -p "$GITHUB_WORKSPACE/build-reports"
# The reference patch was written for OpenWrt v25.12.5.  Most hunks apply
# unchanged; only the two board files that gained new devices upstream differ.
# Apply with fuzz, assert that exactly those two rejects appeared, then patch
# them with the ImmortalWrt-specific text below.
REF_PATCH="$REF_DIR/openwrt/0001-cmcc-pz-l8-nss.patch"
[ -f "$REF_PATCH" ] || die "missing reference patch: $REF_PATCH"
set +e
patch -f -F 0 -p1 --no-backup-if-mismatch -d "$TREE" < "$REF_PATCH" > "$GITHUB_WORKSPACE/build-reports/pz-l8-patch.log" 2>&1
patch_rc=$?
set -e
say "reference patch exit=$patch_rc (expected non-zero for the two board files)"

REJECT_02="$TREE/target/linux/qualcommax/ipq50xx/base-files/etc/board.d/02_network.rej"
REJECT_CALDATA="$TREE/target/linux/qualcommax/ipq50xx/base-files/etc/hotplug.d/firmware/11-ath11k-caldata.rej"
unexpected=$(find "$TREE" -name '*.rej' \
	! -path "$REJECT_02" ! -path "$REJECT_CALDATA" -print)
[ -z "$unexpected" ] || {
	printf '%s\n' "$unexpected" >&2
	die "unexpected reference patch rejects (see build-reports/pz-l8-patch.log)"
}

python3 - "$TREE" <<'PY'
import os
import re
import sys

tree = sys.argv[1]

def fail(msg):
    raise SystemExit(f"apply-pz-l8: {msg}")

board_d = os.path.join(
    tree, "target/linux/qualcommax/ipq50xx/base-files/etc/board.d/02_network"
)
text = open(board_d, encoding="utf-8").read()
old = "\tcmcc,mr3000d-ci|\\\n\tcmcc,pz-l8|\\\n"
new = (
    "\tcmcc,pz-l8)\n"
    "\t\t# External QCA8337 driven by qca-ssdk/swconfig (device_id 1).\n"
    "\t\t# Two *untagged* CPU links, one per GMAC, so that the NSS\n"
    "\t\t# firmware sees plain Ethernet frames and can offload:\n"
    "\t\t#   vlan 1: switch ports 1 2 3 + 5 -> eth0 -> br-lan\n"
    "\t\t#   vlan 2: switch ports 4     + 6 -> eth1 -> wan\n"
    '\t\tucidef_add_switch "switch1" \\\n'
    '\t\t\t"5u@eth0" "1:lan:3" "2:lan:2" "3:lan:1" \\\n'
    '\t\t\t"6u@eth1" "4:wan"\n'
    "\t\t;;\n"
    "\tcmcc,mr3000d-ci|\\\n"
)
if "cmcc,pz-l8)" not in text:
    if old not in text:
        fail("02_network: cmcc,pz-l8 anchor not found")
    text = text.replace(old, new, 1)
    open(board_d, "w", encoding="utf-8").write(text)

caldata = os.path.join(
    tree,
    "target/linux/qualcommax/ipq50xx/base-files/etc/hotplug.d/firmware/11-ath11k-caldata",
)
text = open(caldata, encoding="utf-8").read()
inserts = {
    '"ath11k/IPQ5018/hw1.0/cal-ahb-c000000.wifi.bin")':
        "\tcmcc,pz-l8)\n"
        '\t\tcaldata_extract "0:art" 0x1000 0x20000\n'
        "\t\tath11k_patch_mac $(mtd_get_mac_binary 0:art 0xc) 0\n"
        "\t\tath11k_remove_regdomain\n"
        "\t\tath11k_set_macflag\n"
        "\t\t;;\n",
    '"ath11k/QCN6122/hw1.0/cal-ahb-b00a040.wifi.bin")':
        "\tcmcc,pz-l8)\n"
        '\t\tcaldata_extract "0:art" 0x26800 0x20000\n'
        "\t\tath11k_patch_mac $(mtd_get_mac_binary 0:art 0x12) 0\n"
        "\t\tath11k_remove_regdomain\n"
        "\t\tath11k_set_macflag\n"
        "\t\t;;\n",
}
for header, block in inserts.items():
    idx = text.find(header)
    if idx < 0:
        fail(f"11-ath11k-caldata: firmware header missing: {header}")
    case_anchor = '\tcase "$board" in\n'
    case_idx = text.find(case_anchor, idx)
    if case_idx < 0:
        fail(f"11-ath11k-caldata: board case anchor missing after {header}")
    esac_idx = text.find("esac", case_idx)
    if esac_idx < 0:
        fail(f"11-ath11k-caldata: esac missing after {header}")
    if "\tcmcc,pz-l8)" in text[case_idx:esac_idx]:
        continue
    insert_at = case_idx + len(case_anchor)
    text = text[:insert_at] + block + text[insert_at:]
open(caldata, "w", encoding="utf-8").write(text)

if "ucidef_add_switch \"switch1\"" not in open(board_d).read():
    fail("02_network: PZ-L8 switch mapping was not installed")
if open(caldata).read().count("\tcmcc,pz-l8)") != 2:
    fail("11-ath11k-caldata: expected two PZ-L8 calibration cases")
PY

find "$TREE" -name '*.rej' -delete
find "$TREE" -name '*.orig' -delete
say "reference patch applied and ImmortalWrt board anchors fixed"

say "== PZ-L8: copying reference tree files and NSS feed =="
cp -a "$REF_DIR/openwrt/tree/." "$TREE/"

# PZ-L8 is a 256 MB board without USB: ipq5018.dtsi keeps usb@8af8800
# disabled. Drop the target-default USB host stack and automount; automount
# also pulls USB storage and ext4/exfat/vfat/ntfs3 kernel modules that this
# NAND/UBI router does not use.
PZ_IMAGE_MK="$TREE/target/linux/qualcommax/image/ipq50xx.mk"
[ -f "$PZ_IMAGE_MK" ] || die "missing PZ-L8 image makefile: $PZ_IMAGE_MK"
python3 - "$PZ_IMAGE_MK" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()

marker = "# 256 MB board without USB: ipq5018.dtsi keeps usb@8af8800 disabled"
if marker in text and "-automount" in text:
    print("PZ-L8 image: USB/automount/fs pruning already present")
    raise SystemExit(0)

old = """define Device/cmcc_pz-l8
\t$(call Device/FitImageLzma)
\t$(call Device/UbiFit)
\tDEVICE_VENDOR := CMCC
\tDEVICE_MODEL := PZ-L8
\tDEVICE_DTS_CONFIG := config@mp02.1
\tSOC := ipq5018
\tBLOCKSIZE := 128k
\tPAGESIZE := 2048
\tIMAGE_SIZE := 59392k
\tNAND_SIZE := 128m
endef
TARGET_DEVICES += cmcc_pz-l8
"""
new = """define Device/cmcc_pz-l8
\t$(call Device/FitImageLzma)
\t$(call Device/UbiFit)
\tDEVICE_VENDOR := CMCC
\tDEVICE_MODEL := PZ-L8
\tDEVICE_DTS_CONFIG := config@mp02.1
\tSOC := ipq5018
\tBLOCKSIZE := 128k
\tPAGESIZE := 2048
\tIMAGE_SIZE := 59392k
\tNAND_SIZE := 128m
\t# 256 MB board without USB: ipq5018.dtsi keeps usb@8af8800 disabled.
\t# Drop the USB host/storage stack and automount (which also pulls the
\t# ext4/exfat/vfat/ntfs3 modules) to save RAM and flash.
\tDEVICE_PACKAGES := -automount \\
\t\t-kmod-usb3 -kmod-usb-dwc3 -kmod-usb-dwc3-qcom \\
\t\t-kmod-usb-xhci-hcd -kmod-usb-roles -kmod-usb-core -kmod-usb-common \\
\t\t-kmod-usb-storage -kmod-usb-storage-extras -kmod-usb-storage-uas \\
\t\t-kmod-fs-ext4 -kmod-fs-exfat -kmod-fs-vfat -kmod-fs-ntfs3
endef
TARGET_DEVICES += cmcc_pz-l8
"""
if old not in text:
    raise SystemExit("PZ-L8 image: cmcc_pz-l8 DEVICE_PACKAGES anchor not found")

text = text.replace(old, new, 1)
open(path, "w", encoding="utf-8").write(text)
print("PZ-L8 image: USB host/storage, automount and fs modules excluded")
PY
say "PZ-L8: removed automount and unused USB/ext4/vfat/exfat/ntfs3 kmods"

# Rebase the one reference kernel patch whose context changed in Linux
# 6.12.103 (the bridge helper prototype lost its const qualifier).
P960="$TREE/target/linux/qualcommax/patches-6.12/0960-qca-nss-ecm-support-CORE.patch"
[ -f "$P960" ] || die "missing reference NSS kernel patch: $P960"
python3 - "$P960" <<'PY'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
text = text.replace(
    "@@ -2345,4 +2345,6 @@",
    "@@ -2315,4 +2315,6 @@",
)
text = text.replace(
    "struct nd_msg *br_is_nd_neigh_msg(const struct sk_buff *skb, struct nd_msg *m);",
    "struct nd_msg *br_is_nd_neigh_msg(struct sk_buff *skb, struct nd_msg *m);",
)
if "br_is_nd_neigh_msg(struct sk_buff *skb" not in text:
    raise SystemExit("apply-pz-l8: 0960 br_private.h context was not updated")
open(path, "w", encoding="utf-8").write(text)
PY

FEEDS="$TREE/feeds.conf"
[ -f "$FEEDS" ] || cp "$TREE/feeds.conf.default" "$FEEDS"
grep -q '^src-link pzl8 ' "$FEEDS" ||
	printf 'src-link pzl8 %s\n' "$REF_DIR/feed" >> "$FEEDS"
grep -q "^src-link pzl8 ${REF_DIR}/feed$" "$FEEDS" ||
	die "pzl8 feed was not registered in $FEEDS"

say "== PZ-L8: updating and installing feeds =="
( cd "$TREE" && { ./scripts/feeds update -a || { echo "feeds update failed, retrying"; sleep 15; ./scripts/feeds update -a; }; } && ./scripts/feeds install -a )

# Feed patches must land after `feeds update`, which recreates the feed dirs.
if [ -d "$REF_DIR/openwrt/feeds" ]; then
	cp -a "$REF_DIR/openwrt/feeds/." "$TREE/feeds/"
fi

say "== PZ-L8: installing the reference rootfs overlay =="
install -d "$TREE/files"
cp -a "$REF_DIR/files/." "$TREE/files/"
find "$TREE/files/etc/uci-defaults" -type f -exec chmod 0755 {} + 2>/dev/null || true
find "$TREE/files/etc/init.d" -type f -exec chmod 0755 {} + 2>/dev/null || true
find "$TREE/files/usr/libexec/rpcd" -type f -exec chmod 0755 {} + 2>/dev/null || true

# Keep the workflow's SSID/key convention while preserving the reference
# project's MAC-suffix behaviour on first boot.
WIRELESS="$TREE/files/etc/config/wireless"
WIFI_UCI="$TREE/files/etc/uci-defaults/97-pzl8-wifi-ssid"
SSID_BASE=${WRT_SSID:-OWRT}
WIFI_KEY=${WRT_WORD:-12345678}
sed_escape() {
	printf '%s' "$1" | sed 's/[\/\\&|]/\\&/g'
}
SSID_ESC=$(sed_escape "$SSID_BASE")
KEY_ESC=$(sed_escape "$WIFI_KEY")
if [ -f "$WIRELESS" ]; then
	sed -i \
		-e "s/option ssid 'PZ-L8-2G'/option ssid '${SSID_ESC}-2G'/" \
		-e "s/option ssid 'PZ-L8-5G'/option ssid '${SSID_ESC}-5G'/" \
		-e "s/option key 'pzl8test2026'/option key '${KEY_ESC}'/g" \
		"$WIRELESS"
fi
if [ -f "$WIFI_UCI" ]; then
	sed -i \
		-e "s/PZ-L8-2G/${SSID_ESC}-2G/g" \
		-e "s/PZ-L8-5G/${SSID_ESC}-5G/g" \
		"$WIFI_UCI"
fi

say "== PZ-L8: installing HomeProxy package =="
install -d "$TREE/package/homeproxy"
find "$GITHUB_WORKSPACE/.pz-l8-homeproxy" -mindepth 1 -maxdepth 1 \
	! -name .git -exec cp -a {} "$TREE/package/homeproxy/" \;

# sing-box 1.14.0 deprecates remote rule-set `download_detour` in favour of
# `http_client` and adds local `initial_path`; ImmortalWrt v25.12.2's feed
# still ships sing-box 1.12.25, so the helper switches on the detected version.
SINGBOX_VERSION=$(bash "$SRC_ROOT/Scripts/singbox-version.sh" "$TREE") ||
	die "failed to detect sing-box version"
bash "$SRC_ROOT/Scripts/patch-homeproxy-singbox.sh" \
	"$TREE/package/homeproxy" "$SINGBOX_VERSION" ||
	die "HomeProxy sing-box config patch failed"

# Prevent a failed remote rule-set fetch (tmpfs cache is empty at boot) from
# crash-looping sing-box while DNS/TPROXY hijack rules remain active.
bash "$SRC_ROOT/Scripts/patch-homeproxy-init.sh" "$TREE/package/homeproxy" ||
	die "HomeProxy startup readiness gate failed"
if bash "$SRC_ROOT/Scripts/singbox-version.sh" --modern "$SINGBOX_VERSION"; then
	HOMEPROXY_RULESET_MODE="http_client detour + local initial_path"
	HOMEPROXY_DNS_MODE="evaluate + match_response (no legacy address filter/strategy)"
	bash "$SRC_ROOT/Scripts/fetch-homeproxy-rulesets.sh" \
		"$TREE/package/homeproxy/root/etc/homeproxy/ruleset" ||
		die "failed to install HomeProxy initial rule-sets"
	say "homeproxy: sing-box $SINGBOX_VERSION: http_client detour + local initial rule-sets"
else
	HOMEPROXY_RULESET_MODE="legacy download_detour (sing-box $SINGBOX_VERSION < 1.14)"
	HOMEPROXY_DNS_MODE="legacy address filter + strategy (sing-box $SINGBOX_VERSION < 1.14)"
	say "homeproxy: sing-box $SINGBOX_VERSION: keeping legacy download_detour; hijack gated on sing-box"
fi
say "homeproxy: DNS rules: $HOMEPROXY_DNS_MODE"
say "homeproxy: DNS/TPROXY hijack activates only after sing-box stays running"

#=============================================================================
# Ignore image size limits: keep oversized images, only warn in the log.
#=============================================================================
IMAGE_CMDS="$TREE/include/image-commands.mk"
if [ -f "$IMAGE_CMDS" ]; then
	python3 - "$IMAGE_CMDS" <<'PY'
import re
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
m = re.search(r"define Build/check-size\n.*?\nendef", text, re.S)
if not m:
    print("image-commands.mk: Build/check-size not found; size limits unchanged")
else:
    block = m.group(0)
    if "rm -f $@;" in block:
        block = block.replace("rm -f $@;", ":;")
        text = text[:m.start()] + block + text[m.end():]
        open(path, "w", encoding="utf-8").write(text)
        print("image-commands.mk: image size limits disabled (oversized images kept)")
    else:
        print("image-commands.mk: image size limits already disabled")
PY
else
	die "missing $IMAGE_CMDS; cannot disable image size limits"
fi

#=============================================================================
# Web console: listen on both HTTP(80) and HTTPS(443)
#=============================================================================
# uhttpd 默认只开 HTTP；取消 listen_https 注释并保持 redirect_https=0。
# Config/PZ-L8.txt 已选择 px5g-mbedtls + libustream-openssl，首次启动会
# 自动生成 /etc/uhttpd.crt 和 /etc/uhttpd.key。
UHTTPD_CFG="$TREE/package/network/services/uhttpd/files/uhttpd.config"
if [ -f "$UHTTPD_CFG" ]; then
	python3 - "$UHTTPD_CFG" <<'PY'
import re
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
text = re.sub(r"(?m)^(\s*)#\s*(list\s+listen_https\s+)", r"\1\2", text)
text = re.sub(r"(?m)^(\s*option\s+redirect_https\s+)[01]\s*$", r"\g<1>0", text)
open(path, "w", encoding="utf-8").write(text)
checks = [
    r"(?m)^\s*list\s+listen_http\s+0\.0\.0\.0:80\s*$",
    r"(?m)^\s*list\s+listen_https\s+0\.0\.0\.0:443\s*$",
]
missing = [c for c in checks if not re.search(c, text)]
if missing:
    raise SystemExit("uhttpd config missing listeners: " + ", ".join(missing))
print("uhttpd: HTTP(80) + HTTPS(443) listeners enabled")
PY
	say "uhttpd: HTTP(80) + HTTPS(443) listeners enabled"
else
	die "missing $UHTTPD_CFG; cannot enable uhttpd HTTPS"
fi

say "== PZ-L8: resolving the minimal config =="
install -m 0644 "$SRC_ROOT/Config/PZ-L8.txt" "$TREE/.config"
if [ -n "${WRT_PACKAGE:-}" ]; then
	printf '%s\n' "$WRT_PACKAGE" >> "$TREE/.config"
fi

JOBS=$(nproc 2>/dev/null || echo 2)
make -C "$TREE" defconfig -j"$JOBS"
bash "$SRC_ROOT/Scripts/verify-pz-l8-config.sh" "$TREE/.config"

cat > "$GITHUB_WORKSPACE/build-reports/pz-l8-sources.txt" <<EOF
firmware       immortalwrt/immortalwrt
firmware_tag   v25.12.2
firmware_commit $OPENWRT_HEAD
pz_l8_ref      mufeng05/openwrt-cmcc-pz-l8-nss
pz_l8_commit   $PZ_REF_COMMIT
homeproxy      immortalwrt/homeproxy
homeproxy_commit $HOMEPROXY_COMMIT
singbox_version $SINGBOX_VERSION
homeproxy_singbox $HOMEPROXY_RULESET_MODE
homeproxy_dns_rules $HOMEPROXY_DNS_MODE
homeproxy_startup DNS/TPROXY hijack activates only after sing-box stays running
proxy          HomeProxy + sing-box (honk removed)
memory_prune   honk/v2ray-geodata/zram/USB/automount/fs modules excluded
nss_driver     QSDK 14.0 (2026-04-10, d7ef98b1)
nss_firmware   12.5 Release 210
EOF

if [ -n "${GITHUB_ENV:-}" ]; then
	{
		echo "PZ_L8_REF_COMMIT=$PZ_REF_COMMIT"
		echo "HOMEPROXY_COMMIT=$HOMEPROXY_COMMIT"
		echo "HOMEPROXY_SINGBOX_VERSION=$SINGBOX_VERSION"
		echo "HOMEPROXY_RULESET_MODE=$HOMEPROXY_RULESET_MODE"
		echo "HOMEPROXY_DNS_MODE=$HOMEPROXY_DNS_MODE"
	} >> "$GITHUB_ENV"
fi

echo "apply-pz-l8: ready"
