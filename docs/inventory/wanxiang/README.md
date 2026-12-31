# 万象（wanxiang）· 172.16.80.0/24

原 `talos-ii`，Talos 集群 `kubernetes`（172.16.87.0/24，API VIP `172.16.87.1:6443`）。
网关 UDM-Pro，上游接入光谷 `172.16.20.0/24`。
集群结构化记录见 [结构化清单](../../../wanxiang/inventory.yaml)。

## 机柜（Ubiquiti 免工具机柜，从上至下）

1. UAP-AC-Lite
2. UDM-Pro（主路由）
3. USW-Aggregation（8×10G SFP 交换机）
4. 设备组（左右）：`ms01-a` / `ms-r1`
5. 设备组（左右）：`ms01-b` / `ms01-c`

## 设备

- [UDM-Pro 主路由](udm-pro.md)
- [ms-r1 LAN 镜像节点](ms-r1.md)
- [ms01-a Talos 节点](ms01-a.md)
- [ms01-b Talos 节点](ms01-b.md)
- [ms01-c Talos 节点](ms01-c.md)
- [UAP-AC-Lite 与 USW-Aggregation](switching-and-wifi.md)

三台 MS-01 节点均运行 Talos `v1.13.12` / Kubernetes `v1.36.4`，BIOS 统一为 AMI `1.27`（2025-04-03）。

## MS-01 固件控制台与 AMT SOL

以下能力在 MS-01 原厂 BIOS `1.27` 上实测确认：

| 阶段 | AMT SOL 输出 | AMT SOL 输入 | 操作方式 |
| --- | --- | --- | --- |
| Front Page 与 BBS Menu | 无文本输出 | 导航键有效 | 使用 AMT KVM |
| BIOS Setup | 无文本输出 | 导航与退出键有效 | 使用 AMT KVM |
| EDK2 UEFI Shell | 完整文本输出 | 命令输入有效 | 支持双向 SOL |
| systemd-boot | 启动菜单可见 | 上下选择与退出有效 | 支持双向 SOL |

- 触发条件：MEBx 启用固件 SOL、AMT 处于 Admin Control Mode，设置一次性 `UseSOL=true` 与 `BIOSSetup=true`，先建立 SOL 会话再重启。
- 图形菜单限制：BIOS `1.27` 的 FormBrowser2 由含 Skia/GOP 的模块（`A2DF5376-C2ED-49C0-90FF-8B173B0FD066`）提供，无文本 Setup 切换开关，因此 BIOS 图形菜单统一走 KVM。
- 设备识别：AMT SOL 固定对应 PCI `00:16.3`（Linux 下通常为 `ttyS2`），不依赖易变的 `ttyS` 序号。三台节点当前内核参数均为默认 `console=tty0`，Talos 串口 console 留待下次 UKI schematic 滚动维护时统一开启。
