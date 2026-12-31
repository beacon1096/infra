# MS-01 `ms01-a`

Talos 控制面节点 `ms01-a`。

## 硬件信息

| 项目 | 实机核验（2026-12-31） |
| --- | --- |
| 机型 | Micro Computer (HK) Venus Series（MS-01） |
| BIOS | AMI `1.27`（2025-04-03，2026-12-31 自 `AHWSA.1.22` 升级） |
| CPU | Intel Core i9-12900H，14 核 20 线程 |
| 内存 | 64 GB：Micron/Crucial `CT64G56C46S5.M16B1` 单条（5600 MT/s，Talos 可见约 62.5 GiB） |
| 系统盘 | KIOXIA `KXG80ZN84T09` NVMe 4096 GB（序列号 `62RA100GKDA6`，Dell 固件 `11304103`，CPU Slot 1 `0000:01:00.0` PCIe 4.0 x4，双组 ASPM 已关闭） |
| 网卡 | Intel X710 双口 10GbE SFP+、I226-V 与 I226-LM 2.5GbE、MediaTek MT7922 Wi-Fi 6 |
| 显示 | Intel Alder Lake-P 核显 |

两口 X710 配为 `bond0`，承载 VLAN 87。2026-12-31 将系统盘由 PCH Slot 3（`0000:58:00.0` PCIe 3.0 x2）迁至 CPU Slot 1 并将固件由 `11304101` 升至 Dell `W92KP` `11304103`，修复此前高写负载下的主控锁死问题。

## 系统

Talos `v1.13.12` / Kubernetes `v1.36.4`，Secure Boot 与 TPM2 LUKS 解封已启用。

## 网络位置

管理地址 `172.16.87.201`，带外地址 `172.16.81.1`。

## 访问

Talos 不开放 SSH，通过 `talosctl` 管理。AMT SOL 对应 PCI `00:16.3`（`ttyS2`），当前内核仅启用 `console=tty0`；固件阶段控制台能力见 [万象集群索引](README.md#ms-01-固件控制台与-amt-sol)。
