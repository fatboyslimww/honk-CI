# CMCC PZ-L8 NSS build

Target: `cmcc_pz-l8` (`qualcommax/ipq50xx`, IPQ5018 + QCA8337 + QCN6122,
256 MB RAM).

## Why this is a separate workflow

The regular `QCA-NSS` workflow builds ImmortalWrt stable `v25.12.2` plus the
`device/qca-nss/` + `qosmio/nss-packages` overlay. The PZ-L8 does have an
upstream `cmcc_pz-l8` device profile in that tree, but it describes the
external QCA8337 as a mainline DSA switch and does not carry this board's
required QSDK/NSS wiring. On this board the DSA CPU tag is not understood by
the NSS firmware, so packets are exceptioned to the host CPU instead of being
accelerated.

The working board integration is maintained by
`mufeng05/openwrt-cmcc-pz-l8-nss`, originally against OpenWrt v25.12.5. This
repository applies it to **ImmortalWrt stable v25.12.2 (Linux 6.12)**:

- QCA8337 driven by `qca-ssdk`/swconfig instead of DSA;
- QSDK 14.0 NSS drivers (2026-04-10, commit `d7ef98b1`), ECM and NSS firmware
  12.5;
- ath11k NSS wifili offload for the IPQ5018 + QCN6122 radios;
- the 256 MB pbuf and reserved-memory tuning measured on this board.

`Scripts/apply-pz-l8.sh` pins that project at
`788ef90a59c9e1009507ba2d577738b71f9a1951`. The script applies its board
patch to the `v25.12.2` tree, updates the two board-file anchors that differ
between OpenWrt v25.12.5 and ImmortalWrt v25.12.2 (`02_network` and
`11-ath11k-caldata`), rebases the `0960` NSS kernel patch to Linux 6.12.103,
copies the reference `openwrt/tree` + QSDK feed + rootfs overlay, and then
installs this repository's minimal HomeProxy config and prunes unused
USB/automount/filesystem modules. We do not carry a fork of either tree.

## Package set

The image is intentionally small:

| area | selection |
|---|---|
| forwarding | `kmod-qca-nss-drv`, `kmod-qca-nss-dp`, `kmod-qca-nss-ecm`, `kmod-qca-ssdk`, `nss-firmware-ipq50xx` |
| WiFi | `ath11k-firmware-ipq5018-qcn6122`, `ipq-wifi-cmcc_pz-l8` |
| proxy | `luci-app-homeproxy` + `sing-box` (honk, luci-app-honk, v2ray-geodata removed); DNS/TPROXY hijack gated on sing-box staying up; 1.14+ feeds also get `http_client` + local initial rule-sets |
| UI | `luci-light` + Bootstrap; no package-manager, Docker or UPnP |
| monitoring | `ip-full` for `nss-offload`'s `ip link show eth0` UP check |
| memory | no zram; `automount`, USB host/storage and ext4/vfat/exfat/ntfs3 modules pruned for the 256 MB/no-USB board |

There is no `dpd-fastpath`, `einat-ebpf`, `dpdfwd` or `router-*` package in this
image. Those belong to the X86/ROCKCHIP eBPF dataplane. On PZ-L8 the forwarding
plane is ECM → NSS. HomeProxy + sing-box is the only proxy frontend; honk and
its exclusive TC/NFQUEUE/geodata packages were removed for this 256 MB board,
so watch the image size if additional packages are enabled.

## 256 MB memory handling

- The board integration reserves the NSS/WiFi memory and uses the pbuf tuning
  from the reference project (`/etc/sysctl.d/30-pzl8-min-free.conf` plus the
  `nss-offload` init script).
- zram is intentionally not installed. `ipq5018.dtsi` keeps `usb@8af8800`
  disabled, so `Scripts/apply-pz-l8.sh` patches the `cmcc_pz-l8` device profile
  to drop target-default `automount` (which pulls USB storage and filesystem
  modules) and the USB host stack. This saves both kernel memory and flash.
- honk + luci-app-honk (and their v2ray-geodata / honk-only kernel dependencies)
  are not installed; HomeProxy + sing-box is the only proxy stack.
- HomeProxy's DNS/TPROXY hijack is enabled only after sing-box stays running,
  so a failed remote rule-set fetch at boot (the cache is in tmpfs) cannot
  leave stale hijack rules blackholing DNS and TCP. ImmortalWrt `v25.12.2`'s
  packages feed currently ships sing-box 1.12.25, which does not support the
  1.14+ `http_client`/`initial_path` fields, so `download_detour` remains; if
  the feed moves to 1.14+, the build-time helper switches automatically and
  also ships local initial rule-sets and migrates the bypass DNS rules to
  `evaluate` + `match_response`. On the current 1.12.25 feed the legacy DNS
  rules remain unchanged.
- The package set drops all unrelated daemons and proxy frontends.

## Flashing

The workflow publishes the same three useful image classes as the reference
project:

- `*-squashfs-sysupgrade.bin` — `sysupgrade -n` from an existing OpenWrt;
- `*-squashfs-factory.ubi` — forced `sysupgrade -n -F` from a vendor image;
- `*-uboot-recovery.fit` — the U-Boot web-recovery payload accepted by
  `192.168.10.10`;
- `*-uboot-recovery-116m.fit` — also writes the 110M partition table/MIBIB;
  only for converting a genuine A/B factory board, and riskier on power loss.

After HomeProxy/`sing-box` was added, the recovery FIT exceeds the historical
32 MiB U-Boot budget. All image size limits are intentionally ignored: the
workflow does not gate on the 32 MiB check and still publishes the larger
artifact; only use it if the installed U-Boot can load the image.

The uhttpd Web console listens on both HTTP(80) and HTTPS(443), with
`redirect_https=0`; `px5g-mbedtls` generates the self-signed certificate and
`libustream-openssl` (ImmortalWrt's default TLS provider) serves HTTPS.

Default LAN address: `192.168.10.1`.

## CI

- Workflow: `.github/workflows/PZ-L8.yml`
- Manual dispatch can set `TEST=true` for a config-only run.
- It is also triggered by `Auto-Clean` completion, like the other build
  pipelines.
