# NUC11 硬件性能基线（带宽 / 算力 / PCIe）

[NUC11 推理概览](../../../inference/nuc11/README.md) · [NUC11 主机声明](../../../../hosts/personal/fixed/nuc11/configuration.nix) · [光谷设备库存](../README.md)

2026-12-16 至 2026-12-17（Asia/Shanghai）按 [`sybil-solutions/inference-optimisation-skill`](https://github.com/sybil-solutions/inference-optimisation-skill)（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）第 0 步与第 1 步方法论执行。在停止全部推理服务、独占 GPU 且宿主机空载的条件下，实测单卡 NVIDIA TITAN RTX 在 Intel NUC11 Extreme Kit（Beast Canyon）上的显存带宽、大矩阵 GEMM 算力与 PCIe 传输带宽。

所有数据均为模型无关、推理框架无关的底层硬件测量，用于后续理论天花板建模。公开文档不包含私有地址、序列号或运行凭据。

## 测量环境与固定条件

| 项目 | 实测环境 |
| --- | --- |
| 平台与 CPU | Intel NUC11 Extreme Kit（`NUC11BTMi7`），Intel Core i7-11700B（8 核 16 线程） |
| 宿主机内存 | 48 GiB DDR4 非 ECC，内核可用 `46.6 GiB`，无 swap，空载 `MemAvailable` 约 `41 GiB` |
| GPU | 单张 NVIDIA TITAN RTX（TU102，`sm_75`，24 GiB GDDR6，384-bit 总线，功耗上限 `280 W`） |
| 系统与驱动 | NixOS 26.05（`cachyos-latest-lto` 内核），NVIDIA 驱动 `595.112.07` |
| 测量锁定条件 | CPU governor 锁定 `performance`，GPU persistence mode 锁定 `Enabled`，空载 `load ~0.3`；测完恢复 `powersave` 与 `Disabled` |
| 架构边界 | Turing（`sm_75`）支持 FP16、INT8 与 INT4 Tensor Core，无原生 BF16 与 FP8 硬件算力单元 |

## 显存带宽实测

Decode 阶段受显存带宽约束。实测采用 `512 MiB` 缓冲的 `DtoD` 拷贝（单次读写流量 `1024 MiB`，按十进制 `GB/s` 计算）。

| 测试项 | 规格表标称 | 实测中位数 | 实测峰值（最小时延） | 负载遥测 |
| --- | ---: | ---: | ---: | --- |
| `DtoD` 512 MiB 拷贝（BIOS `Auto` / `x8`） | `672 GB/s`（`7,000 MHz`） | **`565.2 GB/s`**（`1.900 ms`） | `567.1 GB/s`（`1.894 ms`） | 核心 `1,350 MHz`，显存 **`6,500 MHz`**（CUDA P2），`19 °C`，`63.46 W` |
| `DtoD` 512 MiB 拷贝（BIOS `Forced X16` 后复测） | `672 GB/s`（`7,000 MHz`） | **`565.0 GB/s`** | — | 显存带宽无偏移 |

CUDA 计算负载会将 TITAN RTX 显存锁在 P2 状态的 `6,500 MHz`（对应物理理论上限 `624 GB/s`，而非规格表 `7,000 MHz` 对应的 `672 GB/s`）。后续理论天花板统一以实测 **`565.2 GB/s`** 作为带宽分母。

## 大矩阵 GEMM 算力实测

Prefill 阶段受计算能力与量化反量化效率共同约束。每档精度均测试 `4096³` 与 `8192³` 方阵并记录负载时钟、温度与功耗。

| 精度与算子 | 矩阵规模 | 实测中位数 | 实测峰值 | 负载遥测（时钟 / 温度 / 功耗） |
| --- | ---: | ---: | ---: | --- |
| FP16 输入、FP16 累加 Tensor Core | `4096³` | **`115.45 TFLOPS`**（`1.19 ms`） | `116.33 TFLOPS` | `1,890 MHz` / `24 °C` / `129.91 W` |
| FP16 输入、FP16 累加 Tensor Core | `8192³` | **`118.44 TFLOPS`**（`9.28 ms`） | `118.72 TFLOPS` | `1,815 MHz` / `33 °C` / `269.32 W` |
| FP16 输入、FP32 累加 Tensor Core | `4096³` | **`114.65 TFLOPS`**（`1.20 ms`） | `115.28 TFLOPS` | `1,815 MHz` / `27 °C` / `129.91 W` |
| FP16 输入、FP32 累加 Tensor Core | `8192³` | **`111.72 TFLOPS`**（`9.84 ms`） | `112.60 TFLOPS` | `1,845 MHz` / `34 °C` / `208.40 W` |
| FP32 SGEMM | `4096³` | **`16.30 TFLOPS`**（`8.43 ms`） | `16.67 TFLOPS` | `1,890 MHz` / `31 °C` / `277.27 W` |
| FP32 SGEMM | `8192³` | **`16.72 TFLOPS`**（`65.74 ms`） | `16.77 TFLOPS` | `1,875 MHz` / `42 °C` / `276.00 W` |

满载 `8192³` 下核心稳定在 `1,815–1,875 MHz`，未见热降频。按 `inference-optimisation-skill` 约定取 FP16 Tensor Core 实测峰值的 50% MFU，实用 Prefill 算力上限为 **`57.5 TFLOPS`**。

## PCIe 链路与 BIOS `Forced X16` 调优

2026-12-16 初始探测发现，即使副槽已移除 A2000，NUC11BT 早期 BIOS（`0062`）在默认 `Auto` 分叉模式下仍将主槽协商为 `PCIe Gen3 x8`（内核 `dmesg` 报告链路降级）。2026-12-17 将 BIOS 改为 `Forced X16` 后，采用同口径 `256 MiB` 锁页内存测试复测结果如下。

| 指标 | BIOS `Auto`（改动前） | BIOS `Forced X16`（改动后） | 变化 |
| --- | ---: | ---: | ---: |
| PCIe 链路协商（`nvidia-smi` / `lspci`） | `Gen3 x8`（存在降级告警） | **`Gen3 x16`**（满宽无告警） | `x8` 升至 `x16` |
| Pinned PCIe `H2D`（`256 MiB` 中位数） | `6.31 GB/s`（`42.53 ms`） | **`12.59 GB/s`** | `+99.5%` |
| Pinned PCIe `D2H`（`256 MiB` 中位数） | `6.59 GB/s`（`40.72 ms`） | **`13.17 GB/s`** | `+99.8%` |
| Strata 引擎实测 PCIe 探测 | `6.3 GB/s` | **`12.6 GB/s`** | `+100.0%` |
| 两块 NVMe 盘状态 | 正常 | 正常，不受分叉切换影响 | 无回归 |

带宽翻倍将 Strata `10,240` 个路由专家的启动预载耗时从约 `2.3 s` 缩至 `1.0–1.2 s`，并为后续大上下文 KV 换出与模型溢流测试打通通道。即便在 `12.6 GB/s` 下，PCIe 带宽仍仅约显存带宽（`565.2 GB/s`）的 `2.2%`，因此 MoE 模型在 24 GiB 显存内仍应优先保证热专家 100% 常驻。
