# Upstream model: no fork to merge

Last updated: 2026-12-20

## Short answer

The firmware is built from **ImmortalWrt's latest stable tag** for every
non-H3C target:

```
immortalwrt/immortalwrt@v25.12.2   (Linux 6.12; X86, ROCKCHIP, MTK, QCA-PPE,
                                    QCA-NSS, RASPBERRYPI, PZ-L8, WRT-TEST)
```

The NSS builds keep the full NSS driver stack instead of falling back to
`qca-nss-dp` only:

```
immortalwrt/immortalwrt@v25.12.2 + device/qca-nss/ + qosmio/nss-packages   (QCA-NSS)
immortalwrt/immortalwrt@v25.12.2 + mufeng05/openwrt-cmcc-pz-l8-nss         (PZ-L8)
FlyFish-go/H3C-Magic-NSS@h3c-magic (pinned, Linux 6.18)                    (H3C HW-B + NX54)
```

H3C-MAGIC-NSS is the one deliberate exception to ImmortalWrt stable: its
`stmmac + QSDK 14.0 NSS` dataplane and H3C FIT/web-upgrade image builders are
tied to Linux 6.18, so it stays on the pinned 6.18 tree and writes non-SNAPSHOT
version metadata (`ImmortalWrt 25.12.2` / `h3c-magic-nss-6.18`).

The regular firmware is cloned fresh in every build (`WRT_REPO` in the
workflow); the two board-specific exceptions (PZ-L8 / H3C) pin external trees.
There is no branch of ours in any of those repositories to keep in sync, and
therefore no upstream merge.

What this repository contributes is **additive**, plus a few scripted edits:

| Kind | Where | Merge burden |
|---|---|---|
| eBPF datapath packages (8 dirs) | this repo, `ebpf/` | none - upstream has no such packages; copied into `package/` at build time |
| Third-party packages (aurora, honk, homeproxy, v2ray-geodata, partexp) | cloned in `Scripts/Packages.sh`; PZ-L8/H3C pin homeproxy in their apply scripts | none for WRT-CORE; bump the pin for PZ-L8/H3C |
| H3C Magic NSS board tree (stmmac + NSS, H3C FIT/web upgrade) | pinned `FlyFish-go/H3C-Magic-NSS@h3c-magic` clone | bump the pin in `Scripts/apply-h3c-magic.sh` and re-run `Scripts/verify-h3c-magic-config.sh` |
| QCA-NSS overlay (NSS kernel patches + DTS + `qosmio/nss-packages`) | `device/qca-nss/`, `Scripts/apply-qca-nss.sh` | pinned to Linux 6.12 / qosmio NSS-12.5-K6.x; bump in one place |
| PZ-L8 NSS board support | `Scripts/apply-pz-l8.sh` + pinned `mufeng05/openwrt-cmcc-pz-l8-nss` | bump the pin and re-check the two ImmortalWrt board-file anchors |
| Edits to upstream files (x86 GPU trim, firewall4 offload default, target.mk, dnsmasq/odhcpd handover, Rockchip U-Boot image selection) | `Scripts/Handles.sh`, `Scripts/Settings.sh` | pattern-anchored `sed`, checked by `Scripts/upstream-check.sh` |
| Build config | `Config/{X86,ROCKCHIP,GENERAL,...}.txt` | none; they are `.config` fragments, not source |

`kwrum1/immortalwrt@mydist` (the old dev mirror) is **not used by any
workflow** any more. It can be archived or deleted.

## Why not a patch file for everything

The datapath is new files, so a patch would have to be an "add these 78 files"
patch - a copy with extra steps. Packaging it as `ebpf/` (a local feed) is the
same thing with a simpler failure mode: a missing package is a build error, not
a fuzzily-applied hunk.

The edits that *do* touch upstream files stay as anchored `sed` rather than
`.patch` hunks on purpose: a unified diff breaks on every upstream context
change (line numbers, neighbouring comments), while an anchored sed keeps
working and - with `Scripts/upstream-check.sh` - fails loudly when the anchor
itself is gone. That is the property that makes "follow upstream" cheap: bump the branch,
run `Scripts/upstream-check.sh`, and only look at the anchors that changed.

The one binary we ship that is not built from our own sources is `einat`.
It is part of the DPD dataplane, so its source build lives in **kwrum1/dpd-fw**
(`einat/`): that workflow clones `EHfive/einat-ebpf` at a pinned commit, applies
`einat/patches/einat-perf.py` (p1) and `einat/patches/einat-perf-p2.py` (p2) --
both anchored, both fail loudly on drift -- runs the netns e2e
(`einat/tests/einat-e2e-nat.sh`), and only then publishes the `einat-p2`
release. This repository only pins the URL and the two sha256 values in
`ebpf/einat-ebpf/Makefile`. Upstream drift is handled in dpd-fw the same way:
bump the pin, fix the anchor, run the job.

## Following upstream

1. Upstream publishes a new stable ImmortalWrt tag; bump
   `WRT_BRANCH` / `OPENWRT_REF` from `v25.12.2` in the workflows and
   `Scripts/apply-pz-l8.sh`.
2. `Scripts/upstream-check.sh` re-verifies every anchor:
   ```
   sh Scripts/upstream-check.sh <fresh clone>
   ```
3. If it reports a missing anchor, update the matching block in
   `Scripts/Handles.sh` (or `Settings.sh`) and re-run the check.
4. Build pipelines (`EBPF-WRT-ALL`, `QCA-PPE`, `QCA-NSS`, `MTK-ALL`,
   `RASPBERRYPI`, `ROCKCHIP`) clone the pinned stable tag; each release's
   `provenance-<CONFIG>.txt` records the exact commit.
5. `H3C-MAGIC-NSS` is pinned separately: bump `H3C_COMMIT` in both
   `.github/workflows/H3C-MAGIC-NSS.yml` and `Scripts/apply-h3c-magic.sh`,
   then re-run the config-only job before the next image build.
6. QCA-NSS pins `qosmio/nss-packages` in `Scripts/apply-qca-nss.sh`; bump that
   commit together with `device/qca-nss/patches-6.12/` when the kernel moves.
7. The DPD source snapshot is pinned in `Scripts/Fetch-DPD.sh` to
   `c81b416db40bfd9704d077044e6157a8fc98a219`, the last `dpd-fw@arm` commit
   matching this repository's TC/eBPF package Makefiles. Do not bump it to
   `arm` without first migrating the dataplane packages to `kmod-dpd-kmod` /
   `dpd-ctl`.

## What "our source" means now

| Question | Answer |
|---|---|
| Is the OS from my tree? | No. It is upstream `immortalwrt/immortalwrt@v25.12.2` (or the pinned H3C 6.18 tree), cloned per build. |
| Where does the eBPF code live? | this repo's `ebpf/` (copied to `package/ebpf/`), built only for X86/ROCKCHIP |
| Do I have to merge upstream? | No. The only thing that can drift is the anchor list; `Scripts/upstream-check.sh` watches it. |
| How do I know which datapath a release has? | `provenance-<CONFIG>.txt`: firmware commit + `ebpf_abi` + `ebpf_object` sha256 + `ebpf_src_tree` sha256 |
