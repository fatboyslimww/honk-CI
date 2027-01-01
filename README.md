# DPD-FW-WRT

在 [VIKINGYFY/OpenWRT-CI](https://github.com/VIKINGYFY/OpenWRT-CI) 基础上做的
ImmortalWrt 云编译：常规目标统一使用上游 ImmortalWrt 最新稳定版
`immortalwrt/immortalwrt@v25.12.2`（Linux 6.12），本仓库只加 eBPF 数据面
（`ebpf/`）、少量构建期改动和 X86/RK 的专属 UI/插件。
**NSS 目标**：`QCA-NSS` 在同一稳定树上叠加 `device/qca-nss/` 与
`qosmio/nss-packages`（QSDK 12.5），并移植 `qosmio/openwrt-ipq` 的
mac80211/ath11k Wi-Fi NSS 卸载补丁；`PZ-L8` 使用稳定树 + `mufeng05` 的
QSDK 14.0 板级/NSS 支持；`H3C-MAGIC-NSS` 则固定使用 Linux 6.18 的
`FlyFish-go/H3C-Magic-NSS` 树，以保证 `stmmac + NSS` 数据面生效。

数据面本身（DPD、einat、honk p1 core）在 **[kwrum1/dpd-fw](https://github.com/kwrum1/dpd-fw)**
编译发布，本仓库只下载产物。

除 `PZ-L8` 与 `H3C-MAGIC-NSS` 的 256 MB HW-B（仅 **HomeProxy + sing-box**）
外，其余设备镜像都带 **honk** 和 **HomeProxy（sing-box）** 两套代理前端；
同时安装时不要同时启用透明代理，按需二选一。构建过程已忽略镜像大小限制，
超限镜像会保留并发布。Web 控制台（uhttpd/LuCI）同时支持 HTTP(80) 与
HTTPS(443)，首次启动自动生成自签证书。

## 型号

| 工作流 | 配置 | 源码 | 数据面 | 说明 |
|---|---|---|---|---|
| `EBPF-WRT-ALL` | `X86` | `immortalwrt/immortalwrt@v25.12.2` | DPD TC/eBPF + einat + honk p1 core | 专属 UI（`luci-app-ebpf`）、ACL/QoS/多 WAN 等插件 |
| `QCA-PPE` | `IPQ60XX` / `IPQ807X`（WIFI-YES/NO） | `immortalwrt/immortalwrt@v25.12.2` | 内核 flowtable / PPE | 原版包、原版 honk |
| `QCA-NSS` | 同上四个配置 | `immortalwrt/immortalwrt@v25.12.2` + NSS overlay | `qca-nss-drv` / ECM（QSDK 12.5）+ Wi-Fi NSS | 内核 6.12 补丁 + `qosmio/nss-packages` + mac80211/ath11k Wi-Fi NSS 卸载补丁；NSS 驱动与 Wi-Fi 卸载生效 |
| `PZ-L8` | `PZ-L8` | `immortalwrt/immortalwrt@v25.12.2` + `mufeng05` NSS | QSDK 14.0 NSS / ECM | 板级支持来自 `mufeng05/openwrt-cmcc-pz-l8-nss`；HomeProxy + sing-box + luci-light，已移除 honk；无 zram，裁剪未使用 USB/automount/ext4 等模块 |
| `H3C-MAGIC-NSS` | `H3C-MAGIC-NSS` | `FlyFish-go/H3C-Magic-NSS`（固定 commit，Linux 6.18） | stmmac + QSDK 14.0 NSS / ECM | HW-B `h3c_magic-rc3000-v1`（仅 HomeProxy，已移除 honk）+ NX54 `h3c_magic-nx54`（honk + HomeProxy + 精简 geo）；无 zram，HW-B 裁剪未使用 USB 与 ext4 模块；内核层已准备 Dae 所需 BPF/TC/cgroup/netns 能力（不打包用户态 dae）；**目前仅手动触发** |
| `MTK-ALL` | `MEDIATEK`（WIFI-YES/NO） | `immortalwrt/immortalwrt@v25.12.2` | 原版 | 原版包、原版 honk |
| `RASPBERRYPI` | `RASPBERRYPI-3` / `-4` / `-5` | `immortalwrt/immortalwrt@v25.12.2` | 原版 | 原版包、原版 honk；手动运行时可单选型号 |
| `ROCKCHIP` | `ROCKCHIP` | `immortalwrt/immortalwrt@v25.12.2` | DPD TC/eBPF + einat + honk p1 core | 与 X86 同一套 eBPF 栈；Linux 6.12 + U-Boot 2025.10；含 NSY G68-PLUS |
| `WRT-TEST` | 任选 | `immortalwrt/immortalwrt@v25.12.2` | 按配置 | 手动单型号/只出 `.config` |

ROCKCHIP 构建在上游 armv8 设备之外额外加入了 **NSY G68-PLUS**
（RK3568 + RTL8367S DSA 交换机）。板级 DTS、U-Boot defconfig、内核补丁，
以及上游 `02_network` 中的网口/MAC 映射，都放在 `device/nsy-g68-plus/`，
由 `Scripts/apply-nsy-g68.sh` 在构建期以锚点方式接入上游树；只对
`WRT_CONFIG=ROCKCHIP` 生效，锚点缺失会直接失败。

**PZ-L8** 是独立的 NSS 构建，不走 `WRT-CORE`：CMCC PZ-L8（IPQ5018 +
QCA8337 + QCN6122）的板级、QSDK NSS 驱动和 256 MB pbuf 调优来自
`mufeng05/openwrt-cmcc-pz-l8-nss`。工作流把 ImmortalWrt `v25.12.2` 与该
项目的固定 commit 一起使用，并只保留 `luci-app-homeproxy` / `sing-box`、
LuCI 轻量组件和必要的 NSS/WiFi 包；不安装 honk 和 zram，并移除无 USB 硬件
对应的 USB 主机/存储、automount 与无关文件系统模块。
具体取舍见 `docs/pz-l8.md`。

**H3C-MAGIC-NSS** 也是独立构建，但数据面是上游 `stmmac` + IPQ5018 NSS
（不是 QSDK 的 `qca-nss-dp`/`qca-ssdk`），所以不能塞进现有 QCA-NSS 矩阵。
工作流固定 `FlyFish-go/H3C-Magic-NSS` 的 `h3c-magic` 提交，只选 HW-B
（`h3c_magic-rc3000-v1`）和 NX54（`h3c_magic-nx54`），并由
`Scripts/apply-h3c-magic.sh` 为 NX54 加入 honk + HomeProxy + CN/private 版
geoip；256 MB HW-B 移除 honk、luci-app-honk、v2ray-geodata 及 honk 独占的
NFQUEUE 模块，仅保留 HomeProxy，并裁剪未使用的 USB 主机控制器和 ext4；
同时为运行 Dae 准备内核层：启用 BPF/BPF_STREAM_PARSER、TC/clsact、
cgroup/cgroup-BPF、netns、kprobes、BTF、NETKIT 以及
sched-core/sched-bpf/veth 模块（不打包用户态 dae），并启用 ath11k 256M
NSS 分配配置，把 WBM link 描述符
池改为 32 KiB banks、NSS TX 描述符池改为 40 KiB chunks 并启用回收重试，
避免 QCN6122 5 GHz 启动时出现高阶连续内存分配失败。
该树按用户要求保留 **Linux 6.18**（`stmmac` + QSDK 14.0 NSS 数据面依赖它），
并写入非 SNAPSHOT 的版本信息（ImmortalWrt 25.12.2 / `h3c-magic-nss-6.18`）。
具体取舍见 `docs/h3c-magic-nss.md`。H3C HW-B 已于 2026-12-25 实机验证通过
（2.4G/5G Wi-Fi 正常）；NX54 仍待验证，该工作流目前只保留
`workflow_dispatch`，不接 `Auto-Clean`。镜像大小限制已忽略，代理与
HTTP/HTTPS Web 控制台同时启用。

IPQ53XX / IPQ95XX 的配置保留但不在矩阵里：稳定版 `v25.12.2` 上
`kmod-ath12k` 的依赖仍未满足，镜像组装会失败。

## 发布形式

- 每个平台一个 release，tag 为 `dpd-fw-wrt-<CONFIG>-<构建时间>`，例如
  `dpd-fw-wrt-X86-26.11.10-06.12.01`。
- 固件文件名同样以 `dpd-fw-wrt-` 开头，带目标、wifi 变体和时间：
  `dpd-fw-wrt-immortalwrt-x86-64-generic-squashfs-combined-none-26.11.10-06.12.01.img.gz`。
- 每个 release 附带 `provenance-<CONFIG>.txt`：源码提交、配置、内核、clang/libbpf；
  X86/ROCKCHIP 另含 eBPF ABI、BPF 对象哈希与源码树哈希、einat 资产名。

## 触发

| 方式 | 行为 |
|---|---|
| 定时 | `Auto-Clean` 每周二、周五 04:00（北京时间）触发常规构建（含 `PZ-L8`；暂不含 `H3C-MAGIC-NSS`）。每两周一次的 48 小时清理窗口内会同时清空旧 release/tag/artifacts/运行记录；其余定时运行只构建、不清理 |
| 手动 | Actions → 选工作流 → Run workflow；`WRT-TEST` 可只出配置（`TEST=true`） |
| 手动（暂定） | Actions → `H3C-MAGIC-NSS` → Run workflow；HW-B 已验证，NX54 验证通过后再接入 `Auto-Clean` |
| 检查类 CI | 全部在 `kwrum1/dpd-fw`：`ci`（编译 BPF/dpdctl）、`upstream`（补丁锚点）、`sdk`（出四个 apk）、`einat`、`honk-core` |

## 目录

```
Config/              各型号的 defconfig 片段
device/              非上游设备的板级/运行期文件（NSY G68-PLUS、QCA-NSS、H3C HomeProxy cache）
ebpf/                数据面包（X86/ROCKCHIP 专用）：router-dataplane、einat-ebpf、LuCI
patches/honk/        X86/RK 的 honk 包源码补丁（core 由 dpd-fw 构建）
Scripts/             Packages.sh / Handles.sh / Settings.sh / apply-qca-nss.sh /
                     apply-pz-l8.sh / apply-h3c-magic.sh
.github/workflows/   薄工作流 + 公用核心 WRT-CORE.yml
```

## 维护

- honk：`X86/ROCKCHIP` 用上游包 + `patches/honk/honk-x86rk.patch` + `kwrum1/dpd-fw` 的
  `core-p1`；`IPQ/MTK` 和 `H3C-MAGIC-NSS` 用原版。补丁只带本项目改动的那部分，
  上游漂移会在 `Packages.sh` 直接报错。
- HomeProxy：`Scripts/Packages.sh` 从 `immortalwrt/homeproxy` 拉 `luci-app-homeproxy`，
  PZ-L8 / H3C 在各自 apply 脚本里按 commit 固定；运行时核心 `sing-box`
  来自各源码树的 packages feed。三个安装路径都会用
  `Scripts/singbox-version.sh` 检测 sing-box 版本：`>= 1.14` 时由
  `Scripts/patch-homeproxy-singbox.sh` 把已弃用的 remote rule-set
  `download_detour` 改为 `http_client: { detour: ... }`，并把
  `geoip-cn` / `geosite-cn` / `geosite-noncn` 由
  `Scripts/fetch-homeproxy-rulesets.sh` 按 commit/哈希固定下载到
  `/etc/homeproxy/ruleset/` 作为 `initial_path`；ImmortalWrt `v25.12.2`
  当前 feed 的 sing-box 1.12.25 不支持这些字段，会保持 `download_detour`。
  sing-box 1.14+ 下，`bypass_mainland_china` 的内置 DNS 规则也会从已弃用的
  legacy address filter / DNS action `strategy` 迁移为 `evaluate` +
  `match_response` + `respond`。
  `Scripts/patch-homeproxy-init.sh` 对所有版本生效，确保只有 sing-box
  稳定运行后才启用 DNS/TPROXY 劫持，避免启动崩溃循环时黑洞 DNS/TCP。
- einat：二进制来自 `kwrum1/dpd-fw` 的 `einat-p2` release，哈希写死在
  `ebpf/einat-ebpf/Makefile`；返回码/回归由 dpd-fw 的 `einat` 工作流保证。
- DPD 数据面源码由 `Scripts/Fetch-DPD.sh` 固定到 `c81b416db40b`：这是
  `dpd-fw` 切到 `kmod-dpd-kmod` / `dpd-ctl` 之前最后一个与当前 TC/eBPF
  Makefile 兼容的 `arm` 快照；迁移数据面之前不要把 `DPD_REF` 改回 `arm`。
- 构建缓存包含 `.ccache`、`staging_dir/host*`、`staging_dir/tool*`；离线/弱网环境
  可把 `dl/` 里已有的源码包保留下来，`make download` 会直接复用、不再下载。
