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
  + honk / luci-app-honk
  + luci-app-homeproxy + sing-box
  + v2ray-geoip / v2ray-geosite (geoip reduced to CN/private)
  + zram-swap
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
- `honk` + `luci-app-honk` come from `kenzok8/openwrt-honk`.
- `luci-app-homeproxy` comes from `immortalwrt/homeproxy`; its runtime
  `sing-box` package comes from the H3C tree's normal packages feed. Both honk
  and HomeProxy are installed, but only one transparent-proxy frontend should
  be enabled at a time. HomeProxy's `singbox_get_features` RPC is patched to
  cache only the sing-box version/build tags (keyed by the executable
  identity), while keeping the kernel-module checks live. A first-boot
  uci-defaults script primes the cache, so opening the HomeProxy page does not
  execute the ~54 MiB `sing-box` binary inside a 20 s LuCI RPC batch. The
  client view also passes the `network.Hosts` instance directly to
  `fwtool.addIPOption()` / `addMACOption()`, matching the
  `getIPHints()` / `getMACHints()` API added in OpenWrt LuCI `cd9cb55ac8`, and
  normalizes raw host maps from older LuCI builds into the same interface, so
  `hosts.getIPHints is not a function` cannot recur across LuCI generations.
  After a sysupgrade, hard-refresh the browser (Ctrl+F5) or open LuCI in a
  private window if the old HomeProxy `client.js` is still cached.
  The node import path uses the imported `ui.hideModal()` instead of the
  removed `L.ui` shortcut. Image size limits are intentionally ignored for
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
- Honk memory hardening on the 256 MB HW-B: the packaged init script is patched
  to lower `RLIMIT_NOFILE` to 8192 (the descriptor-derived control-plane budget
  then allows roughly 330 active TCP flows, 992 pooled connections and 368 UDP
  endpoints, with elastic borrowing) and to set `TOKIO_WORKER_THREADS=1` so
  there is only one worker allocator heap. The shipped `config.dae` disables
  the startup preconnect burst (`preconnect_node_count: 0`,
  `udp_warm_node_count: 0`) and caps `max_concurrent_dials` at 32. NX54 (512 MB)
  keeps the upstream 65535 descriptor limit and default worker count. The UCI
  option `honk.main.worker_threads` can override the worker count.
- `zram-swap` (lzo) is enabled through `device/h3c-magic/root/`: 128 MiB on the
  256 MB HW-B and 256 MiB on the 512 MB NX54, with `vm.swappiness=100` and
  `vm.page-cluster=0`. It is an OOM safety net, not a substitute for RAM.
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

Do not enable honk and HomeProxy/sing-box at the same time; `sing-box` is a
~54 MiB Go binary and the H3C image only has enough RAM for one proxy core.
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

## CI trigger

`H3C-MAGIC-NSS.yml` is deliberately **manual-only** at first. Do not add the
`Auto-Clean` `workflow_run` trigger until the first image has been validated on
real HW-B and NX54 hardware.
