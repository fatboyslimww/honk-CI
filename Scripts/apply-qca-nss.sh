#!/bin/bash
# SPDX-License-Identifier: MIT
#
# apply-qca-nss.sh - layer the Qualcomm NSS offload stack onto an
# immortalwrt/immortalwrt v25.12.2 (Linux 6.12) build tree.
#
# The official ImmortalWrt stable tree ships only the mainline qualcommax
# support (including qca-nss-dp / qca-ssdk), not the out-of-tree NSS core,
# ECM and firmware packages.  The QCA-NSS workflow therefore uses this overlay:
#
#   * qosmio/nss-packages@NSS-12.5-K6.x (QSDK 12.5, Linux 6.12 ready)
#   * the matching kernel-6.12 integration patches, adapted to the 6.12.103
#     kernel shipped with ImmortalWrt v25.12.2
#   * the IPQ807x / IPQ60xx NSS device-tree nodes
#   * qosmio/openwrt-ipq's mac80211/ath11k NSS Wi-Fi offload patches, adapted
#     to ImmortalWrt's mac80211 6.18.39 backports
#
# It is intentionally fail-hard: if an upstream anchor or patch context
# changes, the build stops here instead of silently producing an image with
# qca-nss-dp only and no working NSS driver.
#
# Usage (called by WRT-CORE when WRT_NSS_OVERLAY=true):
#   GITHUB_WORKSPACE=/path/to/honk-CI WRT_NSS_OVERLAY=true \
#     Scripts/apply-qca-nss.sh /path/to/immortalwrt

set -euo pipefail

: "${GITHUB_WORKSPACE:?GITHUB_WORKSPACE must be set}"

TREE=${1:-"$GITHUB_WORKSPACE/wrt"}
SRC_ROOT=$(cd "$(dirname "$0")/.." && pwd)
OVERLAY="$SRC_ROOT/device/qca-nss"

QOSMIO_NSS_FEED_REPO=https://github.com/qosmio/nss-packages.git
QOSMIO_NSS_FEED_BRANCH=NSS-12.5-K6.x
QOSMIO_NSS_FEED_COMMIT=0d970dbf0185e3f53709bd803e8a466598023c57
QOSMIO_IPQ_REPO=https://github.com/qosmio/openwrt-ipq.git
QOSMIO_IPQ_BRANCH=main-nss
QOSMIO_IPQ_COMMIT=92a2d104145c8d265851c4b388a41bd8e9c21cd9
NSS_DRIVER_VERSION="QSDK 12.5 (2024-11-13, d5ee67b)"
NSS_FIRMWARE_VERSION="12.5 Release 210"

die() {
	echo "!! apply-qca-nss: $*" >&2
	exit 1
}

say() {
	echo "   $*"
}

[ -f "$TREE/rules.mk" ] || die "not an OpenWrt tree: $TREE"
[ -d "$TREE/target/linux/qualcommax" ] || die "missing target/linux/qualcommax"
[ -d "$OVERLAY/patches-6.12" ] || die "missing overlay patches: $OVERLAY/patches-6.12"
[ -d "$OVERLAY/mac80211/patches/nss" ] || die "missing mac80211 NSS patches: $OVERLAY/mac80211/patches/nss"
[ -f "$OVERLAY/mac80211/mac80211-nss-integration.patch" ] ||
	die "missing mac80211 NSS integration patch"

grep -qx 'KERNEL_PATCHVER:=6.12' "$TREE/target/linux/qualcommax/Makefile" ||
	die "ImmortalWrt qualcommax is no longer on Linux 6.12; review the NSS patches"

if [ -f "$TREE/include/version.mk" ]; then
	grep -q 'VERSION_NUMBER.*25\.12\.2' "$TREE/include/version.mk" ||
		die "firmware tree is not ImmortalWrt v25.12.2"
fi

say "== QCA-NSS: installing kernel integration patches (Linux 6.12) =="
PATCH_DST="$TREE/target/linux/qualcommax/patches-6.12"
mkdir -p "$PATCH_DST"
patches=0
for patch in "$OVERLAY"/patches-6.12/*.patch; do
	[ -f "$patch" ] || die "no NSS kernel patches found in $OVERLAY/patches-6.12"
	name=$(basename "$patch")
	if [ -e "$PATCH_DST/$name" ]; then
		die "patch collision: $PATCH_DST/$name already exists"
	fi
	install -m 0644 "$patch" "$PATCH_DST/$name"
	patches=$((patches + 1))
done
say "installed $patches NSS kernel patches into target/linux/qualcommax/patches-6.12"

say "== QCA-NSS: installing kernel support files and DTSI =="
mkdir -p "$TREE/target/linux/qualcommax/files"
cp -a "$OVERLAY/files/." "$TREE/target/linux/qualcommax/files/"

# The NSS kernel patches add new Kconfig symbols that OpenWrt's package-config
# pass cannot know about before the kernel patches are applied.  Record their
# values in the target kernel config so non-interactive syncconfig never
# stops at "(NEW)" prompts.
KCFG="$TREE/target/linux/qualcommax/config-6.12"
[ -f "$KCFG" ] || die "missing target kernel config: $KCFG"
python3 - "$KCFG" <<'PY'
import re
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
settings = {
    "CONFIG_SKB_RECYCLER": "CONFIG_SKB_RECYCLER=y",
    "CONFIG_SKB_RECYCLER_MULTI_CPU": "CONFIG_SKB_RECYCLER_MULTI_CPU=y",
    "CONFIG_SKB_RECYCLER_PREALLOC": "# CONFIG_SKB_RECYCLER_PREALLOC is not set",
    "CONFIG_SKB_RECYCLE_MAX_PREALLOC_SKBS": "CONFIG_SKB_RECYCLE_MAX_PREALLOC_SKBS=16384",
    "CONFIG_SKB_RECYCLE_SIZE": "CONFIG_SKB_RECYCLE_SIZE=2304",
    "CONFIG_ALLOC_SKB_PAGE_FRAG_DISABLE": "# CONFIG_ALLOC_SKB_PAGE_FRAG_DISABLE is not set",
    "CONFIG_NF_CONNTRACK_DSCPREMARK_EXT": "CONFIG_NF_CONNTRACK_DSCPREMARK_EXT=y",
}
lines = text.splitlines()
for sym, line in settings.items():
    pat = re.compile(rf"^(# )?{re.escape(sym)}(=| is not set)$")
    lines = [l for l in lines if not pat.match(l)]
    lines.append(line)
open(path, "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
say "kernel config: recorded SKB_RECYCLER + NF_CONNTRACK_DSCPREMARK_EXT values"

DTS_DIR="$TREE/target/linux/qualcommax/files/arch/arm64/boot/dts/qcom"
mkdir -p "$DTS_DIR"
install -m 0644 "$OVERLAY/dtsi/ipq8074-nss.dtsi" "$DTS_DIR/ipq8074-nss.dtsi"
install -m 0644 "$OVERLAY/dtsi/ipq6018-nss.dtsi" "$DTS_DIR/ipq6018-nss.dtsi"

# Add the NSS nodes to every IPQ807x / IPQ60xx board DTS in the tree.  The
# official ImmortalWrt board files are split differently from qosmio's tree
# (some include a shared .dtsi, some include the SoC .dtsi directly), so
# resolve the include graph instead of hard-coding a board list.
python3 - "$DTS_DIR" <<'PY'
import os
import re
import sys

qcom = sys.argv[1]

def local_includes(path, seen=None):
    """Collect include names reachable from path (local files + external names)."""
    if seen is None:
        seen = set()
    if path in seen:
        return set()
    seen.add(path)
    try:
        text = open(path, encoding="utf-8", errors="ignore").read()
    except OSError:
        return set()
    out = set()
    for name in re.findall(r'^\s*#include\s+"([^"]+)"', text, re.M):
        out.add(name)
        child = os.path.join(qcom, name)
        if os.path.isfile(child):
            out |= local_includes(child, seen)
    return out

def soc_of(names):
    for n in names:
        base = os.path.basename(n)
        if base.startswith(("ipq8074", "ipq8174", "ipq8071", "ipq8072")) or base == "ipq807x.dtsi":
            return "ipq8074"
        if base.startswith(("ipq6018", "ipq6000", "ipq6010")) or base == "ipq60xx.dtsi":
            return "ipq6018"
    return None

dts_files = sorted(f for f in os.listdir(qcom) if f.endswith(".dts"))
local_dts = set(dts_files)

def includes_another_dts(fn):
    names = local_includes(os.path.join(qcom, fn))
    return any(n in local_dts and n != fn for n in names)

changed = 0
for fn in dts_files:
    path = os.path.join(qcom, fn)
    text = open(path, encoding="utf-8", errors="ignore").read()
    if "-nss.dtsi" in text:
        continue
    soc = soc_of(local_includes(path))
    if soc is None:
        continue
    # A stock image .dts often includes the non-stock board .dts (for example
    # ipq8071-ax3600-stock.dts -> ipq8071-ax3600.dts).  Annotate the included
    # board file only, so the NSS nodes are not included twice in one build.
    if includes_another_dts(fn):
        continue
    include_line = f'#include "{soc}-nss.dtsi"\n'
    lines = text.splitlines(keepends=True)
    insert_at = 0
    for i, line in enumerate(lines):
        if re.match(r'^\s*#include\s+"', line):
            insert_at = i + 1
    lines.insert(insert_at, include_line)
    with open(path, "w", encoding="utf-8") as f:
        f.writelines(lines)
    changed += 1

if changed == 0:
    raise SystemExit("apply-qca-nss: no IPQ807x/IPQ60xx board DTS files found to annotate")
print(f"   annotated {changed} board DTS files with NSS include")
PY

say "== QCA-NSS: installing mac80211/ath11k WiFi NSS offload =="
MAC80211_DIR="$TREE/package/kernel/mac80211"
[ -f "$MAC80211_DIR/Makefile" ] || die "missing mac80211 Makefile: $MAC80211_DIR/Makefile"
[ -f "$MAC80211_DIR/ath.mk" ] || die "missing mac80211 ath.mk: $MAC80211_DIR/ath.mk"

if grep -q '^NSS_PATCH:= subsys ath10k ath11k$' "$MAC80211_DIR/Makefile" &&
   grep -q 'config ATH11K_NSS_SUPPORT' "$MAC80211_DIR/ath.mk"; then
	say "mac80211 NSS Makefile integration already present"
else
	patch -p1 -d "$TREE" < "$OVERLAY/mac80211/mac80211-nss-integration.patch"
	grep -q '^NSS_PATCH:= subsys ath10k ath11k$' "$MAC80211_DIR/Makefile" ||
		die "mac80211 Makefile NSS integration did not apply"
	grep -q 'config ATH11K_NSS_SUPPORT' "$MAC80211_DIR/ath.mk" ||
		die "mac80211 ath.mk NSS integration did not apply"
fi

NSS_PATCH_DST="$MAC80211_DIR/patches/nss"
if [ -d "$NSS_PATCH_DST" ] &&
   [ ! -f "$NSS_PATCH_DST/subsys/199-001-mac80211-add-nss-support.patch" ]; then
	die "unexpected existing mac80211 patches/nss directory"
fi
mkdir -p "$NSS_PATCH_DST"
cp -a "$OVERLAY/mac80211/patches/nss/." "$NSS_PATCH_DST/"

mkdir -p "$MAC80211_DIR/files"
cp -a "$OVERLAY/mac80211/files/." "$MAC80211_DIR/files/"
chmod 0755 "$MAC80211_DIR/files/qca-nss-pbuf.init" "$MAC80211_DIR/files/nss_diag.sh"
chmod 0644 "$MAC80211_DIR/files/pbuf.uci" "$MAC80211_DIR/files/disable_mesh_chksum_ath11k.hotplug"

wifi_nss_patches=$(find "$NSS_PATCH_DST" -type f -name '*.patch' | wc -l | tr -d ' ')
[ "$wifi_nss_patches" -ge 98 ] ||
	die "incomplete mac80211 NSS patch set ($wifi_nss_patches patches)"
for required in \
	subsys/199-001-mac80211-add-nss-support.patch \
	ath11k/199-002-ath11k_nss-add-nss-driver-interface.patch \
	ath11k/199-003-ath11k-add-nss-support.patch \
	ath11k/068-ath11k-add-rx-histogram-stats.patch \
	ath11k/999-900-bss-transition-handling.patch; do
	[ -f "$NSS_PATCH_DST/$required" ] ||
		die "missing mac80211 NSS patch: $required"
done
say "installed $wifi_nss_patches mac80211/ath11k NSS patches into package/kernel/mac80211/patches/nss"

say "== QCA-NSS: registering qosmio/nss-packages feed =="
FEEDS="$TREE/feeds.conf"
[ -f "$FEEDS" ] || cp "$TREE/feeds.conf.default" "$FEEDS"
if ! grep -q '^src-git nss_packages ' "$FEEDS"; then
	printf 'src-git nss_packages %s^%s\n' \
		"$QOSMIO_NSS_FEED_REPO" "$QOSMIO_NSS_FEED_COMMIT" >> "$FEEDS"
fi
grep -q "^src-git nss_packages ${QOSMIO_NSS_FEED_REPO}\^${QOSMIO_NSS_FEED_COMMIT}$" "$FEEDS" ||
	die "nss_packages feed was not pinned to $QOSMIO_NSS_FEED_COMMIT"
say "nss_packages <- $QOSMIO_NSS_FEED_REPO@$QOSMIO_NSS_FEED_COMMIT"

mkdir -p "$GITHUB_WORKSPACE/build-reports"
cat > "$GITHUB_WORKSPACE/build-reports/qca-nss-sources.txt" <<EOF
firmware_source   immortalwrt/immortalwrt
firmware_ref      v25.12.2
nss_feed          $QOSMIO_NSS_FEED_REPO
nss_feed_branch   $QOSMIO_NSS_FEED_BRANCH
nss_feed_commit   $QOSMIO_NSS_FEED_COMMIT
nss_driver        $NSS_DRIVER_VERSION
nss_firmware      $NSS_FIRMWARE_VERSION
kernel_patches    device/qca-nss/patches-6.12 ($patches patches)
wifi_nss_source   $QOSMIO_IPQ_REPO
wifi_nss_branch   $QOSMIO_IPQ_BRANCH
wifi_nss_commit   $QOSMIO_IPQ_COMMIT
wifi_nss_patches  device/qca-nss/mac80211/patches/nss ($wifi_nss_patches patches)
EOF

if [ -n "${GITHUB_ENV:-}" ]; then
	{
		echo "QCA_NSS_FEED_COMMIT=$QOSMIO_NSS_FEED_COMMIT"
		echo "QCA_NSS_DRIVER=$NSS_DRIVER_VERSION"
	} >> "$GITHUB_ENV"
fi

echo "apply-qca-nss: ready"
