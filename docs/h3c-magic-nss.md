# H3C Magic NSS: HW-B and NX54

Last updated: 2026-12-20

## Scope

This pipeline builds only two devices from the H3C Magic NSS tree:

| Hardware | Device name | RAM | Image slot |
|---|---|---|---|
| HW-B | `h3c_magic-rc3000-v1` | 256 MB | 40 MiB |
| NX54 | `h3c_magic-nx54` | 512 MB | 45.25 MiB |

HW-A (`rc3000-v2`), HW-C (`rc3000-v3`), HW-D (`nx30`) and the other boards in
`FlyFish-go/H3C-Magic-NSS` are intentionally not selected.

## Why this is a separate pipeline

The H3C board support is not a small patch on `VIKINGYFY/immortalwrt`. It uses
the upstream `stmmac` Ethernet driver with the IPQ5018 NSS firmware, the H3C
FIT/web-upgrade image builders, the H3C two-slot flash layout and the
`kuncy7/nss-packages` feed. That is a different dataplane from the QSDK
`qca-nss-dp` / `qca-ssdk` stack used by the existing QCA-NSS images.

The repository therefore follows the PZ-L8 model:

```
FlyFish-go/H3C-Magic-NSS@h3c-magic (pinned commit)
  + Config/H3C-MAGIC-NSS.txt
  + luci-app-homeproxy + sing-box-tiny
  + zram-swap
```

`Scripts/apply-h3c-magic.sh` verifies the source commit, installs HomeProxy and
writes the final `.config`. There is no long-lived copy of the H3C tree in this
repository.

## Package choices

- NSS LOW memory profile and firmware `12.2-156`, matching upstream's `h3c`
  group. Firmware 12.5-210 leaks host payload buffers on these boards with
  high-retry Wi-Fi clients.
- `h3c-magic-defaults`, Chinese LuCI, Aurora, `luci-app-nss` and
  `luci-app-h3c-ports` come from the pinned H3C tree.
- `luci-app-homeproxy` comes from `immortalwrt/homeproxy`; its runtime
  core is `sing-box-tiny` from the H3C tree's normal packages feed. The image
  slots are only 40 MiB (HW-B) and 45.25 MiB (NX54); installing honk plus
  HomeProxy and the full `sing-box` produced 48.9 / 50.8 MiB images and failed
  the size check. The H3C images therefore ship only HomeProxy with
  `sing-box-tiny`. Do not re-add honk or full `sing-box` without rechecking the
  slot limits or moving to a larger single-system partition.
- `zram-swap` (64 MiB, lzo) is kept as an OOM safety net. It is not a substitute
  for RAM on the 256 MB HW-B.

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
