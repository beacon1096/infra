# MS-01 `ms01-b`

Talos 控制面节点 `ms01-b`。

## 硬件信息

| 项目 | 实机核验（2026-12-31） |
| --- | --- |
| 机型 | Micro Computer (HK) Venus Series（MS-01） |
| BIOS | AMI `1.27`（2025-04-03，2026-11-24 自 `AHWSA.1.22` 升级） |
| CPU | Intel Core i9-12900H，14 核 20 线程 |
| 内存 | 32 GB：Micron/Crucial `CT24G56C46S5.M8C1` 24 GB + Samsung `M425R1GB4BB0-CWMOD` 8 GB（5600 MT/s，Talos 可见约 31.1 GiB） |
| 系统盘 | KIOXIA `KXG80ZN84T09` NVMe 4096 GB（HP 固件 `HP01AP40`，CPU Slot 1 `0000:05:00.0` PCIe 4.0 x4，双组 ASPM 已关闭） |
| 网卡 | Intel X710 双口 10GbE SFP+、I226-V 与 I226-LM 2.5GbE、MediaTek MT7922 Wi-Fi 6 |
| 显示 | Intel Iris Xe 核显 + Intel Arc Pro B50 独显（`0000:03:00.0`） |

两口 X710 配为 `bond0`，承载 VLAN 87。因本机内存为 32 GB，Nix CI runner（`nix-check-runner`、`nix-collector`）通过节点反亲和避开本节点调度。

## 系统

Talos `v1.13.12` / Kubernetes `v1.36.4`，Secure Boot 与 TPM2 LUKS 解封已启用。

## 网络位置

管理地址 `172.16.87.202`，带外地址 `172.16.81.2`。

## 访问

Talos 不开放 SSH，通过 `talosctl` 管理。AMT SOL 对应 PCI `00:16.3`（`ttyS2`），当前默认启动项仅启用 `console=tty0`；固件阶段控制台能力见 [万象集群索引](README.md#ms-01-固件控制台与-amt-sol)。
