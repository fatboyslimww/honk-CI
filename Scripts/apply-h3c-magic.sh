#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Prepare a pinned FlyFish-go/H3C-Magic-NSS tree for the IPQ5018 H3C builds.
#
# The H3C Magic board support is not a small overlay on ImmortalWrt stable
# v25.12.2: it needs the stmmac + NSS dataplane, Linux 6.18, the H3C
# FIT/web-upgrade image builders, custom flash layouts and the NSS package
# feed. We therefore build from the pinned H3C tree, exactly like the PZ-L8
# workflow does, and only add this repository's package set here:
#
#   * HW-B  = h3c_magic-rc3000-v1
#   * NX54  = h3c_magic-nx54
#   * honk + luci-app-honk (kenzok8 packages, stock NSS core; NX54 only)
#   * luci-app-homeproxy (immortalwrt/homeproxy, sing-box frontend)
#   * v2ray-geoip/geosite, with geoip reduced to CN/private (NX54 honk)
#   * 256 MB safeguards (no zram; HW-B drops honk and unused USB/ext4 modules)
#   * kernel-layer Dae eBPF/TC/cgroup/namespace prerequisites (no userspace dae)
#   * HomeProxy sing-box feature-probe cache (avoids first-page RPC timeout)
#
# H3C-Magic-NSS is pinned to Linux 6.18: the stmmac + QSDK 14.0 NSS dataplane
# and H3C FIT/web-upgrade builders in this tree are tied to that kernel.  The
# normal ImmortalWrt targets use the v25.12.2 (Linux 6.12) tree instead.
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
grep -qx 'KERNEL_PATCHVER:=6.18' "$TREE/target/linux/qualcommax/Makefile" ||
	die "H3C-Magic-NSS must keep Linux 6.18 (target/linux/qualcommax/Makefile changed)"
grep -q 'kuncy7/nss-packages.git;ipq50xx-rebase' "$TREE/feeds.conf.default" ||
	die "H3C NSS feed (kuncy7/nss-packages@ipq50xx-rebase) is missing from feeds.conf.default"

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
# Feeds are installed as symlinks under package/feeds/<feed>/<pkg>, and
# OpenWrt's scan.awk gives feed entries precedence over package/<name>.  Drop
# both symlinks and directories (the old -type d filter skipped symlinks, so
# the feed's full 23 MiB v2ray-geodata shadowed our local CN/private copy).
find "$TREE/package/feeds" -maxdepth 2 \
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
if find "$TREE/package/feeds" -maxdepth 2 -name v2ray-geodata -print -quit 2>/dev/null | grep -q .; then
	die "v2ray-geodata feed symlink is still installed; local CN/private package would be shadowed"
fi

say "== H3C Magic: installing rootfs overlay (HomeProxy feature cache) =="
H3C_ROOTFS="$SRC_ROOT/device/h3c-magic/root"
[ -d "$H3C_ROOTFS" ] || die "missing H3C rootfs overlay: $H3C_ROOTFS"
mkdir -p "$TREE/files"
cp -a "$H3C_ROOTFS/." "$TREE/files/"
[ -f "$TREE/files/etc/homeproxy/scripts/singbox_features.uc" ] ||
	die "HomeProxy sing-box feature cache helper was not installed"
[ -f "$TREE/files/etc/uci-defaults/luci-homeproxy-features" ] ||
	die "HomeProxy feature-cache uci-defaults script was not installed"
chmod 0755 "$TREE/files/etc/uci-defaults/luci-homeproxy-features"
say "HomeProxy feature probe cached at boot; zram intentionally not installed"

#=============================================================================
# ath11k 256M profile: avoid costly high-order DMA allocations
#=============================================================================
# QCN6122 5 GHz firmware becomes ready late in boot, when the 256 MB DMA zone
# is fragmented into <=512 KiB blocks. ath11k_dp_link_desc_setup otherwise
# requests 4 MiB as two 2 MiB coherent DMA banks per radio, which fails with
# "page allocation failure: order:9" and leaves 5 GHz without a DP. After that
# is split, ath11k_nss_setup still requests 240 KiB (order-6) NSS TX descriptor
# chunks and fails in the same memory state. The patch uses 32 KiB (order-3)
# link-desc banks, 40 KiB descriptor-aligned NSS TX chunks, and
# __GFP_RETRY_MAYFAIL for the 256M DP/NSS allocations.
ATH11K_PATCH_DIR="$TREE/package/kernel/mac80211/patches/nss-extra/ath11k"
[ -d "$ATH11K_PATCH_DIR" ] ||
	die "missing ath11k nss-extra patch directory: $ATH11K_PATCH_DIR"
[ -f "$ATH11K_PATCH_DIR/999-998-ath11k-pick-the-memory-profile-at-run-time.patch" ] ||
	die "ath11k runtime memory-profile patch is missing; DMA patch ordering is unsafe"
install -m 0644 "$SRC_ROOT/patches/h3c/ath11k-256m-dma.patch" \
	"$ATH11K_PATCH_DIR/999-999-ath11k-256m-dma.patch"
grep -Fq 'DP_LINK_DESC_COUNT_256M' \
	"$ATH11K_PATCH_DIR/999-999-ath11k-256m-dma.patch" ||
	die "ath11k 256M DMA patch was not installed"
grep -Fq 'max_alloc = 40 * 1024' \
	"$ATH11K_PATCH_DIR/999-999-ath11k-256m-dma.patch" ||
	die "ath11k 256M NSS TX descriptor chunking was not installed"
say "ath11k: 256M profile uses 32 KiB link-desc banks and 40 KiB NSS TX-desc chunks"

#=============================================================================
# Dae kernel-layer prerequisites (userspace dae is not bundled)
#=============================================================================
# BPF/BPF_SYSCALL/BPF_JIT, NET_SCHED/NET_CLS, NET_INGRESS/NET_EGRESS and
# DEBUG_INFO already come from the generic/qualcommax kernel configs. Add the
# non-KERNEL_* symbols required by dae and assert the base ones remain.
H3C_QCA_KCFG="$TREE/target/linux/qualcommax/config-6.18"
H3C_GENERIC_KCFG="$TREE/target/linux/generic/config-6.18"
[ -f "$H3C_QCA_KCFG" ] || die "missing qualcommax kernel config: $H3C_QCA_KCFG"
[ -f "$H3C_GENERIC_KCFG" ] || die "missing generic kernel config: $H3C_GENERIC_KCFG"

for sym in \
	CONFIG_NET_INGRESS=y \
	CONFIG_NET_EGRESS=y \
	CONFIG_DEBUG_INFO=y; do
	grep -qxF "$sym" "$H3C_QCA_KCFG" ||
		die "qualcommax kernel config lost Dae requirement: $sym"
done
for sym in \
	CONFIG_BPF=y \
	CONFIG_BPF_SYSCALL=y \
	CONFIG_BPF_JIT=y \
	CONFIG_NET_SCHED=y \
	CONFIG_NET_CLS=y; do
	grep -qxF "$sym" "$H3C_GENERIC_KCFG" ||
		die "generic kernel config lost Dae requirement: $sym"
done

python3 - "$H3C_QCA_KCFG" <<'PY'
import re
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    original = f.read()
text = original

for symbol in (
    "CONFIG_BPF_STREAM_PARSER",
    "CONFIG_KPROBE_EVENTS",
    "CONFIG_NET_CLS_ACT",
    "CONFIG_NETKIT",
):
    line = symbol + "=y"
    pattern = re.compile(r"(?m)^(?:# )?" + re.escape(symbol) + r"(?: is not set|=.*)$")
    if pattern.search(text):
        text = pattern.sub(line, text, count=1)
    else:
        if text and not text.endswith("\n"):
            text += "\n"
        text += line + "\n"

if text != original:
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    print("H3C kernel: Dae prerequisites added to qualcommax config-6.18")
else:
    print("H3C kernel: Dae prerequisites already present")
PY
say "kernel: Dae prerequisites ready (BPF/TC/clsact/cgroups/netns/kprobes/BTF/NETKIT + sched-core/sched-bpf/veth)"

#=============================================================================
# H3C HW-B (256 MB): remove honk and unused USB/ext4 kernel modules
#=============================================================================
# ipq5018.dtsi keeps usb@8af8800 disabled and neither H3C board has a USB
# port, yet the qualcommax target pulls kmod-usb3/dwc3 into every image and
# /etc/modules.d autoloads xhci-hcd and dwc3. HW-B is the 256 MB variant, so
# remove the USB host stack and the auto-loaded ext4 stack (rootfs/overlay are
# squashfs/UBIFS) from its per-device rootfs. It also removes honk plus its
# exclusive geo/NFQUEUE packages; the TC/BPF/veth modules stay for the Dae
# kernel prerequisites above, and NX54 remains the only honk target.
H3C_IMAGE_MK="$TREE/target/linux/qualcommax/image/ipq50xx.mk"
[ -f "$H3C_IMAGE_MK" ] || die "missing H3C image makefile: $H3C_IMAGE_MK"
python3 - "$H3C_IMAGE_MK" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()

old = (
    "\tDEVICE_PACKAGES := ath11k-firmware-ipq5018-qcn6122 \\\n"
    "\t\tipq-wifi-h3c_magic-rc3000-v1 \\\n"
    "\t\tkmod-dsa-rtl8365mb\n"
    "endef\n"
    "TARGET_DEVICES += h3c_magic-rc3000-v1\n"
)
new = (
    "\t# HW-B (256 MB): HomeProxy only + Dae kernel prerequisites; honk and its\n"
    "\t# exclusive packages are removed, as are the unused USB host and ext4\n"
    "\t# stacks (no USB port; rootfs/overlay are squashfs/UBIFS).\n"
    "\tDEVICE_PACKAGES := ath11k-firmware-ipq5018-qcn6122 \\\n"
    "\t\tipq-wifi-h3c_magic-rc3000-v1 \\\n"
    "\t\tkmod-dsa-rtl8365mb \\\n"
    "\t\t-honk -luci-app-honk -v2ray-geoip -v2ray-geosite \\\n"
    "\t\t-coreutils -coreutils-stat -curl -libcurl4 \\\n"
    "\t\t-sqlite3-cli -libsqlite3-0 -ucode-mod-socket \\\n"
    "\t\t-kmod-nft-queue -kmod-nfnetlink-queue \\\n"
    "\t\t-kmod-usb3 -kmod-usb-dwc3 -kmod-usb-dwc3-qcom \\\n"
    "\t\t-kmod-usb-xhci-hcd -kmod-usb-roles -kmod-usb-core -kmod-usb-common \\\n"
    "\t\t-kmod-fs-ext4\n"
    "endef\n"
    "TARGET_DEVICES += h3c_magic-rc3000-v1\n"
)
old_prune_line = "\t\t-kmod-sched-core -kmod-sched-bpf -kmod-veth \\\n"
old_comment = (
    "\t# HW-B (256 MB): HomeProxy only; honk and its exclusive packages are\n"
    "\t# removed, as are the unused USB host and ext4 stacks (no USB port;\n"
    "\t# rootfs/overlay are squashfs/UBIFS).\n"
)
new_comment = (
    "\t# HW-B (256 MB): HomeProxy only + Dae kernel prerequisites; honk and its\n"
    "\t# exclusive packages are removed, as are the unused USB host and ext4\n"
    "\t# stacks (no USB port; rootfs/overlay are squashfs/UBIFS).\n"
)

if old in text:
    text = text.replace(old, new, 1)
    print("H3C image: HW-B honk/USB/ext4 pruning applied; Dae TC/BPF/veth retained")
elif old_prune_line in text:
    text = text.replace(old_prune_line, "", 1)
    text = text.replace(old_comment, new_comment, 1)
    print("H3C image: HW-B pruning updated to retain Dae TC/BPF/veth modules")
elif "-honk -luci-app-honk" in text and "-kmod-sched-core" not in text:
    print("H3C image: HW-B honk/USB/ext4 pruning already present (Dae modules retained)")
    raise SystemExit(0)
else:
    raise SystemExit("H3C image: h3c_magic-rc3000-v1 DEVICE_PACKAGES anchor not found")

open(path, "w", encoding="utf-8").write(text)
PY
say "HW-B: removed honk + honk-only nft-queue; retained Dae sched/BPF/veth; excluded USB/ext4 kmods"

# The stock v2ray-geoip package installs the global geoip.dat (23 MiB in the
# current v2fly release). NX54 (45.25 MiB rootfs slot) also carries honk-core;
# keep only the CN/private subset, which is what the shipped honk rules use.
# The package still installs it as /usr/share/v2ray/geoip.dat, so honk's
# `geoip: cn` lookup is unchanged. HW-B removes v2ray-geodata entirely.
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

#=============================================================================
# Honk low-memory defaults for small boards
#=============================================================================
# The descriptor-derived honk budget grows with RLIMIT_NOFILE.  With 65535
# descriptors honk budgets ~2700 active TCP flows, a 2048-entry connection
# pool and 1024 transient dials, which is far beyond what a 256 MB board can
# hold alongside the NSS/Wi-Fi stack.  Cap HW-B at 8192 and use one Tokio
# worker heap; NX54 (512 MB) keeps the upstream values.  The live UCI option
# honk.main.worker_threads can override the worker count when needed.
# HW-B no longer ships honk; this guard only applies if honk is installed
# manually on a 256 MB board. NX54 is the honk target in this build.
HONK_INIT="$TREE/package/honk/files/honk.init"
[ -f "$HONK_INIT" ] || die "honk init script missing"
python3 - "$HONK_INIT" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
if "honk_nofile=8192" in text:
    print("honk init: low-memory limits already present")
    raise SystemExit(0)

old_local = (
    "start_service() {\n"
    "\tlocal enabled config_file ready_token ready_hash ready_runtime "
    "ready_api_enabled ready_api_listen ready_clash_api_listen "
    "ready_clash_api_secret_set old_ready_token drain_i\n"
)
new_local = old_local[:-1] + " mem_kb honk_nofile honk_workers\n"
if old_local not in text:
    raise SystemExit("honk init: start_service locals anchor not found")
text = text.replace(old_local, new_local, 1)

anchor = "\tprocd_open_instance main\n"
if anchor not in text:
    raise SystemExit("honk init: procd_open_instance anchor not found")
budget = """\t# H3C HW-B (256 MB): cap the descriptor-derived control-plane budget and
\t# Tokio worker heaps. NX54 (512 MB) keeps the upstream 65535 limit.
\tmem_kb=$(awk '/^MemTotal:/ {print $2; exit}' /proc/meminfo 2>/dev/null)
\thonk_nofile=65535
\tconfig_get honk_workers main worker_threads ''
\tcase "$honk_workers" in
\t\t''|*[!0-9]*|0) honk_workers= ;;
\tesac
\tcase "${mem_kb:-0}" in
\t\t''|*[!0-9]*) ;;
\t\t*)
\t\t\tif [ "$mem_kb" -le 300000 ]; then
\t\t\t\thonk_nofile=8192
\t\t\t\t[ -n "$honk_workers" ] || honk_workers=1
\t\t\tfi
\t\t\t;;
\tesac

"""
text = text.replace(anchor, budget + anchor, 1)

old_env = "\t# shellcheck disable=SC2086\n\tprocd_set_param env $ready_env\n"
new_env = (
    "\t[ -n \"$honk_workers\" ] && "
    "ready_env=\"$ready_env TOKIO_WORKER_THREADS=$honk_workers\"\n"
    + old_env
)
if old_env not in text:
    raise SystemExit("honk init: procd_set_param env anchor not found")
text = text.replace(old_env, new_env, 1)

old_limits = (
    "\t# 控制面预算按 nofile 推算：默认 4096 只给到约 160 条 TCP 流 / 168 个 UDP 会话，\n"
    "\t# 家用多设备很容易打满（README 已知限制）。拉高后 flow 预算跟着涨。\n"
    "\tprocd_set_param limits nofile=\"65535 65535\"\n"
)
new_limits = (
    "\t# Control-plane budgets derive from nofile. Small boards (<384 MB) are\n"
    "\t# capped at 8192 above; NX54 keeps the upstream 65535 budget.\n"
    "\tprocd_set_param limits nofile=\"$honk_nofile $honk_nofile\"\n"
)
if old_limits not in text:
    raise SystemExit("honk init: nofile limits anchor not found")
text = text.replace(old_limits, new_limits, 1)
open(path, "w", encoding="utf-8").write(text)
print("honk init: small-board guard nofile=8192/TOKIO_WORKER_THREADS=1, NX54 keeps 65535")
PY

HONK_CONFIG_DAE="$TREE/package/honk/files/config.dae"
[ -f "$HONK_CONFIG_DAE" ] || die "honk config.dae missing"
python3 - "$HONK_CONFIG_DAE" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
if "preconnect_node_count: 0" in text:
    print("honk config: low-memory global defaults already present")
    raise SystemExit(0)
anchor = "    bootstrap_resolver: '223.5.5.5:53'\n"
if anchor not in text:
    raise SystemExit("honk config: bootstrap_resolver anchor not found")
addition = (
    anchor
    + "    # H3C low-memory defaults: avoid the startup preconnect burst and\n"
    + "    # cap physical proxy dials at 32 (upstream defaults: auto / 64).\n"
    + "    preconnect_node_count: 0\n"
    + "    udp_warm_node_count: 0\n"
    + "    max_concurrent_dials: 32\n"
)
text = text.replace(anchor, addition, 1)
open(path, "w", encoding="utf-8").write(text)
print("honk config: preconnect=0, udp_warm=0, max_concurrent_dials=32")
PY
say "honk: NX54 preconnect=0, dials=32; dynamic 256 MB guard kept (nofile 8192, 1 worker)"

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
# H3C 的 uhttpd.config 已经打开 listen_https，这里做成幂等并确保
# redirect_https=0；Config/H3C-MAGIC-NSS.txt 已选择 px5g-mbedtls +
# libustream-mbedtls，首次启动会自动生成证书。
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

#=============================================================================
# LuCI status overview: keep working with Aurora's SPA router
#=============================================================================
# OpenWrt LuCI commit a59ba55425 moved the template helper's itemlist lookup to
# a `statusUI` global initialized in the same inline script that calls
# `ui.instantiateView('status/index')`. Aurora's router extracts the view class
# from that script and does not replay it during same-document navigation, so
# `statusUI` stays null and 30_network.js / 60_wifi.js fail while rendering with
# "Cannot read properties of null (reading 'itemlist')".
#
# Implement the small itemlist helper locally in the template and drop the
# `statusUI` dependency; the helper script is replayed by the router and uses
# only the global `E` factory.
STATUS_UT="$TREE/feeds/luci/modules/luci-mod-status/ucode/template/admin_status/index.ut"
if [ ! -f "$STATUS_UT" ]; then
	STATUS_UT=$(find "$TREE/feeds" -type f \
		-path '*/luci-mod-status/ucode/template/admin_status/index.ut' \
		-print -quit 2>/dev/null || true)
fi
[ -n "$STATUS_UT" ] && [ -f "$STATUS_UT" ] ||
	die "missing LuCI status template (luci-mod-status/admin_status/index.ut)"

python3 - "$STATUS_UT" <<'PY'
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    text = f.read()

if "statusUI" not in text:
    print("luci status overview: no statusUI dependency, already compatible")
    raise SystemExit(0)

helper = """function statusItemlist(node, items, separators)
{
\tvar children = [];

\tif (!Array.isArray(separators))
\t\tseparators = [separators ?? E('br')];

\tfor (var i = 0; i < items.length; i += 2) {
\t\tif (items[i + 1] !== null && items[i + 1] !== undefined) {
\t\t\tvar sep = separators[(i / 2) % separators.length];

\t\t\tchildren.push(E('span', { class: 'nowrap' }, [
\t\t\t\titems[i] ? E('strong', items[i] + ': ') : '',
\t\t\t\titems[i + 1]
\t\t\t]));

\t\t\tif ((i + 2) < items.length)
\t\t\t\tchildren.push(sep && typeof sep.cloneNode === 'function' ? sep.cloneNode(true) : sep);
\t\t}
\t}

\twhile (node.firstChild)
\t\tnode.removeChild(node.firstChild);

\tfor (var j = 0; j < children.length; j++) {
\t\tvar child = children[j];

\t\tif (child && typeof child === 'object' && 'nodeType' in child)
\t\t\tnode.appendChild(child);
\t\telse if (child !== null && child !== undefined)
\t\t\tnode.appendChild(document.createTextNode(String(child)));
\t}

\treturn node;
}
"""

if "let statusUI = null;" not in text:
    raise SystemExit("luci status overview: expected 'let statusUI = null;' anchor not found")
if "statusUI = ui;" not in text:
    raise SystemExit("luci status overview: expected 'statusUI = ui;' anchor not found")
if text.count("statusUI.itemlist") != 2:
    raise SystemExit("luci status overview: expected two statusUI.itemlist calls")

text = text.replace("let statusUI = null;\n\n", helper + "\n", 1)
text = text.replace("statusUI.itemlist", "statusItemlist")
text = text.replace("\t\tstatusUI = ui;\n", "", 1)
if "statusUI" in text:
    raise SystemExit("luci status overview: unpatched statusUI reference remains")

with open(path, "w", encoding="utf-8") as f:
    f.write(text)
print("luci status overview: removed statusUI dependency for Aurora SPA navigation")
PY
say "luci: status overview template is Aurora SPA-router safe"

#=============================================================================
# HomeProxy: cache sing-box feature detection
#=============================================================================
# HomeProxy's client/node/server views block on luci.homeproxy.singbox_get_features.
# That handler starts `/usr/bin/sing-box version` on every call. sing-box is a
# ~54 MiB Go executable, so a cold start on a 256 MiB router can monopolize the
# batched LuCI RPC long enough to hit the 20 s XHR timeout. Cache only the
# version/build tags (keyed by the executable identity), keep the live kernel
# module checks, and prime the cache from uci-defaults on first boot.
HOMEPROXY_RPC="$TREE/package/homeproxy/root/usr/share/rpcd/ucode/luci.homeproxy"
[ -f "$HOMEPROXY_RPC" ] ||
	die "missing HomeProxy rpcd ucode: $HOMEPROXY_RPC"

python3 - "$HOMEPROXY_RPC" <<'PY'
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    text = f.read()

if "getSingBoxFeatures" in text:
    print("homeproxy: sing-box feature cache already wired")
    raise SystemExit(0)

old_import = "import { access, error, lstat, popen, readfile, writefile } from 'fs';\n"
new_import = old_import + \
    "import { getSingBoxFeatures } from '/etc/homeproxy/scripts/singbox_features.uc';\n"
if old_import not in text:
    raise SystemExit("homeproxy: expected fs import anchor not found")

old_block = """\tsingbox_get_features: {
\t\tcall: function() {
\t\t\tlet features = {};

\t\t\tconst fd = popen('/usr/bin/sing-box version');
\t\t\tif (fd) {
\t\t\t\tfor (let line = fd.read('line'); length(line); line = fd.read('line')) {
\t\t\t\t\tif (match(trim(line), /^sing-box version (.*)/))
\t\t\t\t\t\tfeatures.version = match(trim(line), /^sing-box version (.*)/)[1];

\t\t\t\t\tlet tags = match(trim(line), /^Tags: (.*)/);
\t\t\t\t\tif (tags)
\t\t\t\t\t\tfor (let i in split(tags[1], ','))
\t\t\t\t\t\t\tfeatures[i] = true;
\t\t\t\t}

\t\t\t\tfd.close();
\t\t\t}

\t\t\tfeatures.hp_has_ip_full = access('/usr/libexec/ip-full');
\t\t\tfeatures.hp_has_tcp_brutal = hasKernelModule('brutal.ko');
\t\t\tfeatures.hp_has_tproxy = hasKernelModule('nft_tproxy.ko') || access('/etc/modules.d/nft-tproxy');
\t\t\tfeatures.hp_has_tun = hasKernelModule('tun.ko') || access('/etc/modules.d/30-tun');

\t\t\treturn features;
\t\t}
\t},
"""

new_block = """\tsingbox_get_features: {
\t\tcall: function() {
\t\t\tlet features = getSingBoxFeatures();

\t\t\tfeatures.hp_has_ip_full = access('/usr/libexec/ip-full');
\t\t\tfeatures.hp_has_tcp_brutal = hasKernelModule('brutal.ko');
\t\t\tfeatures.hp_has_tproxy = hasKernelModule('nft_tproxy.ko') || access('/etc/modules.d/nft-tproxy');
\t\t\tfeatures.hp_has_tun = hasKernelModule('tun.ko') || access('/etc/modules.d/30-tun');

\t\t\treturn features;
\t\t}
\t},
"""

if old_block not in text:
    raise SystemExit("homeproxy: expected singbox_get_features block not found")

text = text.replace(old_import, new_import, 1)
text = text.replace(old_block, new_block, 1)
with open(path, "w", encoding="utf-8") as f:
    f.write(text)
print("homeproxy: sing-box version/tag probe cached")
PY
say "homeproxy: sing-box feature probe cached (boot-primed)"

#=============================================================================
# HomeProxy: declare the ucode math module it imports
#=============================================================================
# HomeProxy's generate_client.uc imports `isnan` from 'math', but upstream
# luci-app-homeproxy does not list ucode-mod-math in LUCI_DEPENDS and current
# OpenWrt main luci-base no longer pulls it. Without it, enabling HomeProxy
# fails to start with:
#   Syntax error: Unable to resolve path for module 'math'
HOMEPROXY_MK="$TREE/package/homeproxy/Makefile"
[ -f "$HOMEPROXY_MK" ] || die "missing HomeProxy Makefile: $HOMEPROXY_MK"

python3 - "$HOMEPROXY_MK" <<'PY'
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    text = f.read()

old = "\t+ucode-mod-digest\n"
new = "\t+ucode-mod-digest \\\n\t+ucode-mod-math\n"

if "\t+ucode-mod-math\n" in text:
    print("homeproxy: ucode-mod-math dependency already declared")
    raise SystemExit(0)
if old not in text:
    raise SystemExit("homeproxy: expected +ucode-mod-digest anchor not found")

text = text.replace(old, new, 1)
with open(path, "w", encoding="utf-8") as f:
    f.write(text)
print("homeproxy: added ucode-mod-math dependency")
PY
say "homeproxy: ucode-mod-math dependency declared for generate_client.uc"

#=============================================================================
# HomeProxy: LuCI API compatibility
#=============================================================================
# OpenWrt LuCI cd9cb55ac8 changed tools/firewall.js to build choices through
# hosts.getIPHints()/getMACHints(). HomeProxy was still passing the raw
# data[2].hosts map, which now fails with:
#   TypeError: hosts.getIPHints is not a function or its return value is not iterable
# network.getHostHints() already returns a network.Hosts instance; pass it
# through unchanged. Keep a small adapter for older LuCI builds that still
# return a raw map so fwtool works on either generation.
HOMEPROXY_CLIENT="$TREE/package/homeproxy/htdocs/luci-static/resources/view/homeproxy/client.js"
[ -f "$HOMEPROXY_CLIENT" ] ||
	die "missing HomeProxy client view: $HOMEPROXY_CLIENT"

python3 - "$HOMEPROXY_CLIENT" <<'PY'
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    text = f.read()

old = "\t\t    hosts = data[2]?.hosts;\n"
new = """\t\t    hosts = data[2];

\t\t/* Newer LuCI returns a network.Hosts instance; older LuCI builds
\t\t * return the raw host map directly. Normalize either input so both
\t\t * the old and new fwtool APIs can enumerate host hints. */
\t\tif (typeof hosts?.getIPHints != 'function') {
\t\t\tconst rawHosts = hosts?.hosts || hosts || {};
\t\t\tconst compatibleHosts = {};

\t\t\tfor (const mac in rawHosts)
\t\t\t\tcompatibleHosts[mac] = rawHosts[mac];

\t\t\tObject.defineProperties(compatibleHosts, {
\t\t\t\tgetIPHints: {
\t\t\t\t\tvalue: function(family) {
\t\t\t\t\t\tconst rv = [];

\t\t\t\t\t\tfor (const [fam, key, oldkey] of [['ipv4', 'ipaddrs', 'ipv4'], ['ipv6', 'ip6addrs', 'ipv6']]) {
\t\t\t\t\t\t\tconst hints = {};

\t\t\t\t\t\t\tif (family && family != fam)
\t\t\t\t\t\t\t\tcontinue;

\t\t\t\t\t\t\tfor (const mac in rawHosts)
\t\t\t\t\t\t\t\tfor (const addr of L.toArray(rawHosts[mac][key] || rawHosts[mac][oldkey]))
\t\t\t\t\t\t\t\t\thints[addr] = rawHosts[mac].name || mac;

\t\t\t\t\t\t\tfor (const addr of L.sortedKeys(hints, null, 'addr'))
\t\t\t\t\t\t\t\trv.push([addr, hints[addr]]);
\t\t\t\t\t\t}

\t\t\t\t\t\treturn rv;
\t\t\t\t\t}
\t\t\t\t},
\t\t\t\tgetMACHints: {
\t\t\t\t\tvalue: function(preferIp6) {
\t\t\t\t\t\tconst rv = [];

\t\t\t\t\t\tfor (const mac in rawHosts) {
\t\t\t\t\t\t\tconst hint = rawHosts[mac].name ||
\t\t\t\t\t\t\t\tL.toArray(rawHosts[mac][preferIp6 ? 'ip6addrs' : 'ipaddrs'] || rawHosts[mac][preferIp6 ? 'ipv6' : 'ipv4'])[0] ||
\t\t\t\t\t\t\t\tL.toArray(rawHosts[mac][preferIp6 ? 'ipaddrs' : 'ip6addrs'] || rawHosts[mac][preferIp6 ? 'ipv4' : 'ipv6'])[0];

\t\t\t\t\t\t\trv.push([mac, hint]);
\t\t\t\t\t\t}

\t\t\t\t\t\treturn rv.sort((a, b) => L.naturalCompare(a[0], b[0]));
\t\t\t\t\t}
\t\t\t\t}
\t\t\t});

\t\t\thosts = compatibleHosts;
\t\t}
"""

if new in text and old not in text:
    print("homeproxy: network.Hosts already passed to fwtool")
    raise SystemExit(0)
if old not in text:
    raise SystemExit("homeproxy: expected hosts = data[2]?.hosts anchor not found")

text = text.replace(old, new, 1)
with open(path, "w", encoding="utf-8") as f:
    f.write(text)
print("homeproxy: network.Hosts instance passed to fwtool")
PY
say "homeproxy: client view uses the network.Hosts API expected by fwtool"

# The node import view still used the removed L.ui shortcut. Use the ui class
# imported by the view instead; otherwise importing subscription nodes throws
# "Cannot read properties of undefined (reading 'hideModal')".
HOMEPROXY_NODE="$TREE/package/homeproxy/htdocs/luci-static/resources/view/homeproxy/node.js"
[ -f "$HOMEPROXY_NODE" ] ||
	die "missing HomeProxy node view: $HOMEPROXY_NODE"

python3 - "$HOMEPROXY_NODE" <<'PY'
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    text = f.read()

old = "\t\t\t\t\t\t\t\t\t.then(L.ui.hideModal)\n"
new = "\t\t\t\t\t\t\t\t\t.then(() => ui.hideModal())\n"

if new in text and old not in text:
    print("homeproxy: node view already uses ui.hideModal")
    raise SystemExit(0)
if old not in text:
    raise SystemExit("homeproxy: expected .then(L.ui.hideModal) anchor not found")

text = text.replace(old, new, 1)
with open(path, "w", encoding="utf-8") as f:
    f.write(text)
print("homeproxy: replaced removed L.ui shortcut in node import")
PY
say "homeproxy: node view uses the ui class instead of removed L.ui"

#=============================================================================
# HomeProxy: version-aware rule-set config + startup readiness gate
#=============================================================================
# sing-box 1.14.0 deprecates the remote rule-set `download_detour` option in
# favour of `http_client: { detour: ... }` and adds local `initial_path`.
# Older feeds (sing-box < 1.14) must keep `download_detour`, so the patch
# helper switches on the detected sing-box version.
SINGBOX_VERSION=$(bash "$SRC_ROOT/Scripts/singbox-version.sh" "$TREE") ||
	die "failed to detect sing-box version"
bash "$SRC_ROOT/Scripts/patch-homeproxy-singbox.sh" \
	"$TREE/package/homeproxy" "$SINGBOX_VERSION" ||
	die "HomeProxy sing-box config patch failed"

# Keep HomeProxy able to start when the proxy or network is unavailable:
# sing-box performs a synchronous initial remote rule-set fetch when the
# tmpfs cache is empty and FATALs if it fails. With sing-box 1.14+ ship local
# initial rule-sets, and only activate DNS/TPROXY hijack after sing-box stays
# running. Older feeds keep download_detour but still get the startup gate.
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
kernel         Linux 6.18
nss_driver     QSDK 14.0 (2026-07-29, 705629d)
nss_firmware   12.2 Release 156 (LOW profile)
honk           kenzok8/openwrt-honk
honk_commit    $HONK_COMMIT
homeproxy      immortalwrt/homeproxy
homeproxy_commit $HOMEPROXY_COMMIT
homeproxy_features cached sing-box version/tags in /etc/homeproxy, primed by uci-defaults
homeproxy_luci_api network.Hosts passed to fwtool; node import uses ui.hideModal
homeproxy_ucode ucode-mod-math explicitly selected for generate_client.uc
singbox_version $SINGBOX_VERSION
homeproxy_singbox $HOMEPROXY_RULESET_MODE
homeproxy_dns_rules $HOMEPROXY_DNS_MODE
homeproxy_startup DNS/TPROXY hijack activates only after sing-box stays running
v2ray_geodata  kenzok8/wall
geo_commit     $WALL_COMMIT
geoip_dataset  geoip-only-cn-private (~236 KiB; local override active, feed symlink removed)
ath11k_256m    link-desc 32 KiB banks and NSS TX-desc 40 KiB chunks; NSS 256M alloc profile enabled
honk_lowmem    NX54 honk: preconnect=0, max_concurrent_dials=32; HW-B removes honk
zram           removed (not installed)
hw_b_plugins   honk + luci-app-honk + v2ray-geodata + curl/sqlite3/coreutils + nft-queue/nfnetlink-queue removed
hw_b_modules    USB host stack (xhci-hcd/dwc3) + ext4 kernel modules excluded
dae_kernel      BPF/TC/clsact/cgroup/namespaces/kprobes/BTF/NETKIT/veth ready (userspace dae not bundled)
devices        h3c_magic-rc3000-v1 h3c_magic-nx54
EOF

if [ -n "${GITHUB_ENV:-}" ]; then
	{
		echo "H3C_SOURCE_COMMIT=$H3C_COMMIT"
		echo "H3C_HONK_COMMIT=$HONK_COMMIT"
		echo "H3C_HOMEPROXY_COMMIT=$HOMEPROXY_COMMIT"
		echo "H3C_SINGBOX_VERSION=$SINGBOX_VERSION"
		echo "H3C_HOMEPROXY_RULESET_MODE=$HOMEPROXY_RULESET_MODE"
		echo "H3C_HOMEPROXY_DNS_MODE=$HOMEPROXY_DNS_MODE"
		echo "H3C_WALL_COMMIT=$WALL_COMMIT"
	} >> "$GITHUB_ENV"
fi

echo "apply-h3c-magic: ready"
