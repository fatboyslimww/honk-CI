# H3C Magic NSS: HW-B and NX54

Last updated: 2026-12-23

## Scope

This pipeline builds only two devices from the H3C Magic NSS tree:

| Hardware | Device name | RAM | Image slot |
|---|---|---|---|
| HW-B | `h3c_magic-rc3000-v1` | 256 MB | 40 MiB |
| NX54 | `h3c_magic-nx54` | 512 MB | 45.25 MiB |

HW-A (`rc3000-v2`), HW-C (`rc3000-v3`), HW-D (`nx30`) and the other boards in
`FlyFish-go/H3C-Magic-NSS` are intentionally not selected.

## Why this is a separate pipeline

The H3C board support is not a small patch on ImmortalWrt stable v25.12.2. It
uses the upstream `stmmac` Ethernet driver with the IPQ5018 NSS firmware, the H3C
FIT/web-upgrade image builders, the H3C two-slot flash layout and the
`kuncy7/nss-packages` feed. That is a different dataplane from the QSDK
`qca-nss-dp` / `qca-ssdk` stack used by the existing QCA-NSS images.

It is also the one target that intentionally keeps **Linux 6.18**: the
`stmmac + QSDK 14.0 NSS` dataplane and H3C board support in the pinned tree are
tied to that kernel. The config writes non-SNAPSHOT version metadata
(`ImmortalWrt 25.12.2`, code `h3c-magic-nss-6.18`).

The repository therefore follows the PZ-L8 model:

```
FlyFish-go/H3C-Magic-NSS@h3c-magic (pinned commit)
  + Config/H3C-MAGIC-NSS.txt
  + NX54: honk / luci-app-honk + HomeProxy + sing-box
  + HW-B: HomeProxy + sing-box + Dae kernel prerequisites (honk and v2ray-geodata removed)
  + v2ray-geoip / v2ray-geosite for NX54 (geoip reduced to CN/private)
  + 256 MB module pruning (no zram; no unused USB/ext4 stacks)
  + ath11k 256M: 32 KiB link-desc banks + 40 KiB NSS TX-desc chunks
```

`Scripts/apply-h3c-magic.sh` verifies the source commit, installs the packages,
patches the geoip dataset and writes the final `.config`. There is no long-lived
copy of the H3C tree in this repository.

## Package choices

- NSS driver: QSDK 14.0 (2026-07-29, commit `705629d`), from
  `kuncy7/nss-packages@ipq50xx-rebase`.
- NSS LOW memory profile and firmware `12.2-156`, matching upstream's `h3c`
  group. Firmware 12.5-210 leaks host payload buffers on these boards with
  high-retry Wi-Fi clients.
- `h3c-magic-defaults`, Chinese LuCI, Aurora, `luci-app-nss` and
  `luci-app-h3c-ports` come from the pinned H3C tree.
- `honk` + `luci-app-honk` come from `kenzok8/openwrt-honk` and are installed
  for NX54 only. The 256 MB HW-B device profile removes `honk`,
  `luci-app-honk`, `v2ray-geoip`, `v2ray-geosite` and the honk-only
  `kmod-nft-queue`/`kmod-nfnetlink-queue` packages, along with honk-only
  userspace dependencies (`curl`, `sqlite3`, `coreutils-stat`,
  `ucode-mod-socket`). `kmod-sched-core` / `kmod-sched-bpf` / `kmod-veth`
  remain installed on both devices for the Dae kernel prerequisites below.
- Dae kernel-layer preparation (the userspace `dae` package is intentionally
  not bundled): the Linux 6.18 kernel enables `BPF`, `BPF_SYSCALL`, `BPF_JIT`,
  `BPF_STREAM_PARSER`, `CGROUPS`, `CGROUP_BPF`, `NAMESPACES`, `NET_NS`,
  `KALLSYMS`, `KPROBES`, `KPROBE_EVENTS`, `BPF_EVENTS`, `NET_INGRESS`, `NET_EGRESS`,
  `NET_CLS_ACT`, `NETKIT`, `DEBUG_INFO` and `DEBUG_INFO_BTF` (with
  `DEBUG_INFO_REDUCED` disabled). `kmod-sched-core` provides
  `NET_SCH_INGRESS`/`NET_CLS_ACT`, `kmod-sched-bpf` provides
  `NET_CLS_BPF`/`NET_ACT_BPF`, and `kmod-veth` provides the `veth` fallback;
  `NETKIT=y` lets dae use its preferred netkit `dae0`/`dae0peer` pair on Linux
  6.18, falling back to veth if needed.
- `luci-app-homeproxy` comes from `immortalwrt/homeproxy`; its runtime
  `sing-box` package comes from the H3C tree's normal packages feed. NX54 has
  both honk and HomeProxy, but only one transparent-proxy frontend should be
  enabled there; HW-B only has HomeProxy. HomeProxy's
  `singbox_get_features` RPC is patched to cache only the sing-box
  version/build tags (keyed by the executable identity), while keeping the
  kernel-module checks live. A first-boot uci-defaults script primes the
  cache, so opening the HomeProxy page does not
  execute the ~54 MiB `sing-box` binary inside a 20 s LuCI RPC batch. The
  client view also passes the `network.Hosts` instance directly to
  `fwtool.addIPOption()` / `addMACOption()`, matching the
  `getIPHints()` / `getMACHints()` API added in OpenWrt LuCI `cd9cb55ac8`, and
  normalizes raw host maps from older LuCI builds into the same interface, so
  `hosts.getIPHints is not a function` cannot recur across LuCI generations.
  After a sysupgrade, hard-refresh the browser (Ctrl+F5) or open LuCI in a
  private window if the old HomeProxy `client.js` is still cached.
  The node import path uses the imported `ui.hideModal()` instead of the
  removed `L.ui` shortcut. Remote rule-sets are generated with
  `http_client: { detour: ... }` instead of the sing-box 1.14-deprecated
  `download_detour` option, so the client no longer logs the deprecation
  warning on start. The built-in `geoip-cn`, `geosite-cn` and `geosite-noncn`
  rule-sets are installed under `/etc/homeproxy/ruleset/` and referenced via
  `initial_path`, so a failed remote fetch no longer FATALs sing-box at boot;
  the remote URL still refreshes them in the background. DNS/TPROXY hijack is
  activated only after sing-box stays running, so a startup crash loop cannot
  blackhole DNS and TCP. The built-in bypass DNS rules are also migrated from
  the sing-box 1.14-deprecated legacy address filter fields and per-rule
  `strategy` action option to `evaluate` + `match_response` + `respond`, so
  the client starts without DNS deprecation warnings. Image size limits are
  intentionally ignored for
  these builds, so the combined image may exceed the stock 40/45.25 MiB slots;
  only flash it on a layout with enough room (see the upstream large-partition
  instructions).
- `ucode-mod-math` is selected explicitly and added to HomeProxy's
  `LUCI_DEPENDS`. HomeProxy's `generate_client.uc` imports `isnan` from
  `'math'`, but current OpenWrt main's `luci-base` no longer pulls that module;
  without it, starting HomeProxy fails with
  `Syntax error: Unable to resolve path for module 'math'`.
- `v2ray-geoip` is patched to install `geoip-only-cn-private.dat` (~236 KiB) as
  `/usr/share/v2ray/geoip.dat`. The full global file is ~23 MiB; the shipped
  honk rules only ask for `geoip:cn`, so the smaller subset saves both image
  space and a >20 MiB startup read in `honk-core`. OpenWrt installs feeds as
  symlinks under `package/feeds/<feed>/<package>`, and `scan.awk` gives feed
  entries precedence over `package/<name>`; the build script therefore removes
  those symlinks before installing the pinned package and the workflow asserts
  that the full `geoip.dat` is neither downloaded nor present in `build_dir`.
- Honk memory hardening: the packaged init script retains the dynamic
  small-board guard (`RLIMIT_NOFILE=8192`, one Tokio worker) if honk is
  installed manually, while NX54 (512 MB) keeps the upstream 65535 descriptor
  limit and default worker count. The shipped `config.dae` disables the startup
  preconnect burst (`preconnect_node_count: 0`, `udp_warm_node_count: 0`) and
  caps `max_concurrent_dials` at 32. The UCI option
  `honk.main.worker_threads` can override the worker count. HW-B no longer
  ships honk at all.
- zram is intentionally not installed: it did not materially help the 256 MB
  HomeProxy workload. Instead, the 256 MB HW-B device profile removes the
  target-default USB host stack (`kmod-usb3`, `kmod-usb-dwc3`,
  `kmod-usb-dwc3-qcom`, `kmod-usb-xhci-hcd`, `kmod-usb-roles`,
  `kmod-usb-core`, `kmod-usb-common`) and the auto-loaded `kmod-fs-ext4`.
  `ipq5018.dtsi` keeps `usb@8af8800` disabled and the rootfs/overlay are
  squashfs/UBIFS, so these modules had no hardware or filesystem consumer.
  Note that `usbcore` and `usb-common` are built into the kernel; this removes
  the loadable xHCI/DWC3 modules and their auto-load hooks, not the built-in
  USB core. NX54 (512 MB) keeps its default module set, including honk.
- 5 GHz Wi-Fi bring-up on 256 MB HW-B: `ath11k` selects its 256M runtime
  profile from the managed RAM (<384 MB). The upstream profile still built
  the WBM idle-link pool as 32768 descriptors per radio (4 MiB) in two 2 MiB
  `dma_alloc_coherent` banks (order 9). QCN6122 firmware becomes ready about
  45 s after boot, when the DMA zone is fragmented into <=512 KiB blocks; the
  allocation then failed with `page allocation failure: order:9` and
  `ath11k b00a040.wifi: failed to init DP: -12`, intermittently leaving the
  5 GHz SSID absent. After that pool is split, the next step in
  `ath11k_nss_setup` allocates NSS TX descriptor memory in 240 KiB chunks
  (order 6), which is still a costly high-order allocation and fails with
  `memory allocation for tx desc of size 327760 failed` / `NSS SOC
  Initialization Failed :-22` in the same fragmented state.
  `patches/h3c/ath11k-256m-dma.patch` caps the WBM link-desc pool at 8192
  descriptors, allocates it in 32 KiB (order-3) banks, and splits the NSS TX
  descriptor pool into descriptor-aligned 40 KiB chunks. The 256M DP ring,
  link-desc and NSS TX allocations also pass `__GFP_RETRY_MAYFAIL` so
  reclaim/compaction can retry instead of giving up after one pass.
  The link-desc reduction saves 3 MiB per radio (6 MiB for both radios); the
  NSS chunks fit the message's 32 primary + 64 additional segment slots
  (26 primary slots for a one-pool radio; 50 slots for a two-pool radio).
  `CONFIG_ATH11K_NSS_MEM_PROFILE_256M=y` also enables the tree's 256M NSS
  host-TX/CE allocation reductions; the runtime guard keeps NX54 (512 MB,
  1G profile) on the normal allocations.
- Web console: `uhttpd` listens on both HTTP(80) and HTTPS(443), with
  `redirect_https=0`. `px5g-mbedtls` + `libustream-mbedtls` generate the
  self-signed `/etc/uhttpd.crt` / `/etc/uhttpd.key` on first boot.
- LuCI status overview: `Scripts/apply-h3c-magic.sh` patches
  `luci-mod-status`'s `admin_status/index.ut` to drop the `statusUI` global
  introduced by OpenWrt LuCI `a59ba55425`. Aurora's SPA router extracts the
  `ui.instantiateView('status/index')` script as a view class without running
  it, so `statusUI` stayed null after client-side navigation and the Network /
  Wireless status includes failed with
  `Cannot read properties of null (reading 'itemlist')`.

## Honk OOM diagnostics

On NX54 do not enable honk and HomeProxy/sing-box at the same time; `sing-box`
is a ~54 MiB Go binary and the H3C image only has enough RAM for one proxy core.
HW-B no longer ships honk, so HomeProxy is its only proxy frontend.
The kenzok8 `honk-core` build uses the system allocator (the `jemalloc` Cargo
feature is not enabled), which is the upstream choice for small devices where
the RSS high-water mark matters more than throughput. `GOMEMLIMIT` has no
effect because `honk-core` is Rust, not Go.

If honk still hits OOM, collect the following on the router before changing
more settings:

```sh
free -m
cat /proc/swaps
dmesg | grep -iE 'oom|out of memory|killed process'
logread | grep -iE 'honk|oom|out of memory|killed'
ps w | grep -E 'honk|sing-box'
pid=$(pidof honk-core)
[ -n "$pid" ] && grep -E 'VmRSS|VmSize|VmSwap|Threads' /proc/$pid/status
```

The main startup consumer fixed in this build is the full 23 MiB GeoIP file
that `honk-core` reads into memory before indexing it. Further optional
reductions, in order of impact, are:

1. Run only one proxy core (honk **or** HomeProxy/sing-box).
2. Keep `TOKIO_WORKER_THREADS=1` on HW-B; use
   `uci set honk.main.worker_threads='2'` if CPU throughput becomes a problem.
3. Reduce `max_concurrent_dials` below 32 if many subscriptions/probe targets
   are configured.
4. Disable NFQUEUE UDP staging only after an A/B test: it requests an 8 MiB
   socket buffer and has an 8 MiB ingest budget, but the package rewrites
   `nfqueue_enable` in several maintenance paths, so this requires patching
   `honk/files/control.sh` and `maintenance.sh` as well as `config.dae`.

### ath11k `firmware-2.bin` log

`procd: Could not find firmware /lib/firmware/ath11k/IPQ5018/hw1.0/firmware-2.bin`
is expected noise with the IPQ5018 split firmware package. The kernel ath11k
driver probes the optional API2 `firmware-2.bin` first, and falls back to API1
when it is absent. The image contains the actual split firmware
(`q6_fw.mdt`, `m3_fw.mdt` and `board-2.bin` under both
`ath11k/IPQ5018/hw1.0/` and `ath11k/QCN6122/hw1.0/`). Do not create a fake
`firmware-2.bin` symlink; if Wi-Fi actually fails to come up, check
`logread | grep -iE 'ath11k|qcn6122|wlan'` and `wifi status` for the real
firmware error.

## Flashing

Follow the upstream H3C-Magic-NSS instructions:

- HW-B requires `FlyFish-go/IPQ50XX-Uboot` and a spare system slot.
- NX54 can be installed from the stock web UI with `factory-nx54.bin`, or from
  the NX54 test U-Boot rescue page with `factory.ubi`.
- Keep the other system slot with the stock firmware until the new image has
  been validated.

The default LAN address is `192.168.10.1`. This repository's build sets the
Wi-Fi SSID/key from the workflow (`WRT_SSID` / `WRT_WORD`), while the upstream
U-Boot environment overrides still take precedence.

## Hardware validation

- **2026-12-25 — HW-B (`h3c_magic-rc3000-v1`)**: flashed
  `dpd-fw-wrt-H3C-MAGIC-NSS-26.12.24-20.19.04` (source commit `f1b3dca`).
  2.4 GHz and 5 GHz SSIDs both come up consistently on real hardware, and
  the intermittent 5 GHz bring-up failure / `ath11k` NSS DMA allocation
  errors are gone. NX54 validation is still pending.

## CI trigger

`H3C-MAGIC-NSS.yml` is deliberately **manual-only** for now. HW-B has passed
real-hardware validation (above), but NX54 has not yet; do not add the
`Auto-Clean` `workflow_run` trigger until both devices have been validated.
