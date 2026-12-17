# CI layout (this repository)

Last updated: 2026-12-14

## Where the code comes from

| Layer | Source | Notes |
|---|---|---|
| Firmware | `VIKINGYFY/immortalwrt` | the upstream tree, unchanged. Branch decides the flavour (see below). |
| eBPF datapath | **this repository, `ebpf/`** | copied into `wrt/package/ebpf/` by `Scripts/Packages.sh`, for X86/ROCKCHIP only. |
| DPD source snapshot | `kwrum1/dpd-fw@c81b416db40b` (pinned) | `Scripts/Fetch-DPD.sh` copies `packaging/{router-dataplane,dpdfwd}/{src,files}`. This is the last `arm` snapshot compatible with the legacy TC/eBPF Makefiles; newer `arm` switched to `kmod-dpd-kmod`/`dpd-ctl`. |
| Board additions | **this repository, `device/nsy-g68-plus/`** | kernel/U-Boot DTS, defconfig and the 913 dwmac-rk patch, plus anchored `02_network` interface/MAC cases, copied into the cloned tree by `Scripts/apply-nsy-g68.sh` (ROCKCHIP only). |
| PZ-L8 NSS board tree | `mufeng05/openwrt-cmcc-pz-l8-nss` (pinned) | `Scripts/apply-pz-l8.sh` applies that project's `setup.sh` to `openwrt/openwrt@v25.12.5`, then installs this repository's minimal honk/zram config. |
| H3C Magic NSS board tree | `FlyFish-go/H3C-Magic-NSS@h3c-magic` (pinned) | Full OpenWrt main + `stmmac`/NSS tree. `Scripts/apply-h3c-magic.sh` verifies the pinned commit, installs honk + geo data, reduces geoip to CN/private and writes the two-device config. |
| Third-party packages | cloned by `Scripts/Packages.sh` | aurora theme, honk (upstream `kenzok8/openwrt-honk@main`; x86/RK additionally receive `patches/honk/honk-x86rk.patch`), `immortalwrt/homeproxy`, v2ray-geodata, partexp. The runtime `sing-box` package comes from the normal packages feed. |

There is no second copy of the datapath anywhere: the firmware repo is
upstream, and `ebpf/` here is the only place a `dpd_fastpath.bpf.c` change can
live. The `ci` workflow in **kwrum1/dpd-fw** compiles it on every change (~1 minute)
instead of finding out at the end of a 90-minute image build.

`einat-ebpf` is different: it is part of the DPD dataplane, so it is built and
published by **kwrum1/dpd-fw** (`einat/` + `.github/workflows/einat.yml`). That
workflow applies the p1/p2 datapath patches to a pinned `EHfive/einat-ebpf`
commit, runs the netns e2e (EIM, EIF/full cone, ICMP, 20 MB TCP), and only then
publishes the `einat-p2` release. This repository only downloads the binary
(`ebpf/einat-ebpf/Makefile` pins the URL and both sha256 values).

## Branches and what they mean

| Branch | Meaning | Built by |
|---|---|---|
| `owrt` | mainline tree, **PPE** flow offload (kernel flowtable) | EBPF-WRT-ALL, ROCKCHIP, MTK-ALL, RASPBERRYPI, QCA-PPE |
| `main` | Qualcomm **NSS firmware** variant (`qca-nss-drv`) | QCA-NSS |
| `v25.12.5` (`openwrt/openwrt`) | official OpenWrt stable tag used by the PZ-L8 NSS project | PZ-L8 |
| `h3c-magic` (`FlyFish-go/H3C-Magic-NSS`) | OpenWrt main + IPQ5018 `stmmac`/NSS and H3C board support | H3C-MAGIC-NSS |

## Workflows

| Workflow | Configs | Source | Purpose |
|---|---|---|---|
| `EBPF-WRT-ALL` | X86 | `@owrt` | the x86 eBPF image (datapath from `ebpf/`) |
| `QCA-PPE` | IPQ60XX / IPQ807X (wifi yes/no) | `@owrt` | **PPE** variant |
| `QCA-NSS` | IPQ60XX / IPQ807X (same four configs) | `@main` | **NSS firmware** variant |
| `PZ-L8` | PZ-L8 | official OpenWrt `v25.12.5` + pinned NSS board support | NSS image with honk, HomeProxy, luci-light and zram |
| `H3C-MAGIC-NSS` | HW-B `h3c_magic-rc3000-v1` + NX54 `h3c_magic-nx54` | pinned `FlyFish-go/H3C-Magic-NSS@h3c-magic` | IPQ5018 `stmmac` + NSS image, honk, HomeProxy, CN/private geoip, zram |
| `MTK-ALL` | MEDIATEK-WIFI-YES/NO | `@owrt` | MediaTek |
| `RASPBERRYPI` | RASPBERRYPI-3 / -4 / -5 | `@owrt` | Raspberry Pi 3/4/5 (bcm27xx), stock package set |
| `ROCKCHIP` | ROCKCHIP | `@owrt` (selectable when dispatched by hand) | the Rockchip eBPF image (same stack as X86), including the out-of-tree NSY G68-PLUS board support |
| `WRT-TEST` | one config, by hand | `owrt` or `main` | reproduce a single build |

Automation, restored to the upstream shape (the H3C pipeline stays manual until
hardware validation):

| Workflow | When | What |
|---|---|---|
| `Auto-Clean` | twice a week, Monday and Thursday 20:00 UTC (Tuesday and Friday 04:00 Beijing), or manual | trigger the regular build pipelines; delete releases/tags/artifacts/runs only inside the 48-hour window after each anchored 14-day boundary. Manual dispatch forces cleanup |
| `Cache-Clean` | Sundays 20:00 UTC, or manual | `gh cache delete --all` |
| `EBPF-WRT-ALL` / `ROCKCHIP` / `QCA-PPE` / `QCA-NSS` / `MTK-ALL` / `RASPBERRYPI` / `PZ-L8` | on `Auto-Clean` completion, or manual | the images |
| `H3C-MAGIC-NSS` | manual only until hardware validation | HW-B + NX54 images |
| `WRT-TEST` | manual only | one config |

A push alone never starts a build: a scheduled build always pins the source commit
it cloned, and the release records it.

## What each build records

Every release carries `provenance-<CONFIG>.txt`:

```
config / source / branch / commit / commit_full / commit_date / target
kernel / dpd_abi / bpf_object sha256+size / dpd_src_tree sha256
clang / libbpf / built_at
```

That is what makes "which datapath is in this image" answerable without
rebuilding it.

## Housekeeping rules

* Do not re-add the `flow_offloading -> 0` edit outside the X86/ROCKCHIP block
  in `Scripts/Handles.sh`: IPQ/MTK acceleration *is* the flowtable. The script
  asserts this at build time and prints `offload: <CONFIG> keeps ...`.
* Do not point a regular workflow back at a fork of immortalwrt: the firmware
  source is upstream, the datapath is `ebpf/`. The NSS exceptions are the
  explicitly pinned PZ-L8 and H3C trees, each with its own apply script.
* Out-of-tree boards stay in `device/<board>/` and are wired in by an anchored,
  fail-hard script (`Scripts/apply-nsy-g68.sh`). Do not copy them into the
  upstream tree as a permanent fork, and do not weaken the version guards when
  upstream bumps Rockchip 6.18 / U-Boot 2026.10 without re-checking the DTS.
  Network ports and MAC assignment must stay a case added to upstream
  `02_network`; do not install a second board.d script that inherits `eth0`.
* Third-party clones live in `Scripts/Packages.sh` and must be listed in
  `Scripts/verify-packages.sh` so a package that silently drops out is noticed.
  PZ-L8 and H3C also pin HomeProxy in their own apply scripts.
