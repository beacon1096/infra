# NUC9 硬件性能基线（带宽 / 算力 / PCIe / 存储）

[NUC9 推理概览](../../../inference/nuc9/README.md) · [NUC9 主机声明](../../../../hosts/personal/nuc9/configuration.nix) · [移动设备库存](../README.md)

2026-12-17（Asia/Shanghai）按 [`sybil-solutions/inference-optimisation-skill`](https://github.com/sybil-solutions/inference-optimisation-skill)（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）第 0 步与第 1 步方法论执行。在停止全部推理服务、独占 GPU 且宿主机空载的条件下，实测单卡 NVIDIA RTX A2000 12GB（开启 GPU ECC）在 Intel NUC9 vPro（`NUC9VXQNX`）上的显存带宽、大矩阵 GEMM 算力、PCIe 传输带宽、宿主机 ECC 内存拷贝与 NVMe 顺序读写。

所有数据均为模型无关、推理框架无关的底层硬件测量，用于后续理论天花板建模。公开文档不包含私有地址、序列号或运行凭据。

## 测量环境与固定条件

| 项目 | 实测环境 |
| --- | --- |
| 平台与 CPU | Intel NUC9 vPro（`NUC9VXQNX`，支持 Intel vPro AMT），Intel Xeon E-2286M（Coffee Lake-H，8 核 16 线程，支持 AVX2 与 FMA，无 AVX-512） |
| 宿主机内存 | 64 GiB DDR4-2666 ECC（`mc0: 65,536 MiB`，EDAC 驱动经内核补丁 `ie31200-cflh-3e20` 启用，内核可用约 `62.5 GiB`，空载 `MemAvailable` 约 `60 GiB`，另配 `15.6 GiB` zram） |
| GPU | 单张 NVIDIA RTX A2000 12GB（GA106，`sm_86`，Ampere，192-bit GDDR6，硬件功耗上限 `70.00 W`，VBIOS `94.06.32.00.18`） |
| GPU ECC 与可用显存 | GPU ECC 开启（面向无人值守低维护部署）。物理总显存 `12,288 MiB`，ECC 扣除 `774 MiB` 后上报 `11,514 MiB`，驱动保留 `371 MiB`，实测可用空闲显存 **`11,132 MiB`（`10.87 GiB`）** |
| 存储 | 致态（ZHITAI）Ti600 1 TB NVMe（PCH `PCIe Gen3 x4`，QLC 无 DRAM 缓存，UEFI GPT 与 Btrfs zstd 压缩子卷） |
| 系统与驱动 | NixOS 26.05（`7.3.5-cachyos-lto` 内核），NVIDIA 开源内核模块驱动 `595.112.07` |
| 测量锁定条件 | CPU governor 锁定 `performance`，GPU persistence mode 锁定 `Enabled`，功耗上限 `70.00 W`，GPU 与内存 ECC 均开启且实测全程 `0 CE / 0 UE`。测完恢复 `powersave` 与 `Disabled` |
| 架构边界 | Ampere（`sm_86`）支持全速 FP16 与 BF16（FP32 累加）Tensor Core，无原生 FP8 与 FP4 硬件算力单元 |

## 显存带宽与 PCIe 链路实测

Decode 阶段受显存带宽约束。当模型超出 `10.87 GiB` 显存需要按专家或 KV 流式换入时，PCIe 带宽决定单次未命中的传输代价。以下带宽均按十进制 `GB/s` 计算。

| 测试项 | 规格表标称 | 实测中位数 | 实测峰值（最小时延） | 负载遥测 |
| --- | ---: | ---: | ---: | --- |
| GPU `DtoD` 512 MiB 拷贝（总流量 `1,024 MiB`） | `288 GB/s`（`6,001 MHz`） | **`225.2 GB/s`**（`4.769 ms`） | `226.5 GB/s`（`4.740 ms`） | 核心 `1,200 MHz`，显存 **`5,701 MHz`**（CUDA P2），`38 °C`，`15.05 W` |
| Pinned PCIe `H2D`（`256 MiB`） | `PCIe Gen3 x16`（约 `15.75 GB/s`） | **`13.08 GB/s`**（`20.52 ms`） | `13.14 GB/s`（`20.42 ms`） | 满宽 `Gen3 x16`（BAR1 `256 MiB`），核心 `1,935 MHz`，`36.23 W` |
| Pinned PCIe `D2H`（`256 MiB`） | `PCIe Gen3 x16`（约 `15.75 GB/s`） | **`13.03 GB/s`**（`20.60 ms`） | `13.09 GB/s`（`20.51 ms`） | 同上，Strata 启动实测 `H2D` 为 `13.1 GB/s` |

两项物理结论直接约束后续模型部署。

1. CUDA 计算负载会将 RTX A2000 显存锁在 P2 状态的 `5,701 MHz`，叠加 GPU ECC 校验开销后，实测有效带宽为 **`225.2 GB/s`**，比规格表 `288 GB/s` 低 `21.8%`。所有理论天花板均以实测 **`225.2 GB/s`** 为分母。
2. NUC9 主槽已直接协商为满速 **`PCIe Gen3 x16`**（实测 `13.08 / 13.03 GB/s`），无需进入 BIOS 修改通道拆分。即便满速 `x16`，PCIe 带宽仍仅约显存带宽的 `5.8%`，热点专家仍须尽量驻留显存。

## 大矩阵 GEMM 算力实测

Prefill 阶段受计算能力与功耗墙共同约束。每档精度均测试 `4096³` 与 `8192³` 方阵并同步采集时钟、温度与功耗。

| 精度与算子 | 矩阵规模 | 实测中位数 | 实测峰值 | 负载遥测（时钟 / 温度 / 功耗） |
| --- | --- | ---: | ---: | --- |
| BF16 输入、FP32 累加 Tensor Core | `4096³` | `37.51 TFLOPS`（`3.66 ms`） | `47.87 TFLOPS` | `1,492 MHz` / `42 °C` / `47.51 W` |
| BF16 输入、FP32 累加 Tensor Core | `8192³` | **`38.70 TFLOPS`**（`28.41 ms`） | `38.73 TFLOPS` | `1,477 MHz` / `45 °C` / **`69.03 W`** |
| FP16 输入、FP32 累加 Tensor Core | `4096³` | `36.37 TFLOPS`（`3.78 ms`） | `48.00 TFLOPS` | `1,440 MHz` / `40 °C` / `45.79 W` |
| FP16 输入、FP32 累加 Tensor Core | `8192³` | **`38.38 TFLOPS`**（`28.65 ms`） | `38.52 TFLOPS` | `1,470 MHz` / `45 °C` / **`68.74 W`** |
| FP16 输入、FP16 累加 Tensor Core | `4096³` | `31.40 TFLOPS`（`4.38 ms`） | `38.37 TFLOPS` | `1,342 MHz` / `41 °C` / `41.47 W` |
| FP16 输入、FP16 累加 Tensor Core | `8192³` | `35.04 TFLOPS`（`31.38 ms`） | `35.22 TFLOPS` | `1,395 MHz` / `44 °C` / **`69.20 W`** |
| FP32 SGEMM | `4096³` | `5.27 TFLOPS`（`26.06 ms`） | `5.31 TFLOPS` | `1,252 MHz` / `43 °C` / `63.72 W` |
| FP32 SGEMM | `8192³` | `5.97 TFLOPS`（`184.08 ms`） | `5.99 TFLOPS` | `1,380 MHz` / `47 °C` / **`69.29 W`** |

INT8 输入 INT32 累加测试在该驱动与 cuBLAS 路径下返回 `CUDA/cuBLAS error 15` 而跳过。

`8192³` 持续负载在约 `69 W` 处撞上 `70.00 W` 功耗墙，RTX A2000 在工作站卡上提供全速 BF16/FP16-FP32 累加 Tensor Core，稳态中位数约 **`38.5 TFLOPS`**。按 `inference-optimisation-skill` 约定取实测稳态算力的 50% MFU，实用持续 Prefill 算力上限为 **`19.25 TFLOPS`**。

## 宿主机内存、存储与散热边界

| 项目 | 实测值 | 工程约束 |
| --- | ---: | --- |
| DDR4-2666 ECC 单线程拷贝（`256 MiB`） | `29.00 GB/s`（`18.51 ms`） | CPU 侧冷专家或 PLE 查表可利用宿主机内存，不走 NVMe |
| DDR4-2666 ECC 8 线程拷贝（`8 × 64 MiB`） | **`31.82 GB/s`**（`33.75 ms`） | 64 GiB 容量可容纳完整主干、PLE 表与锁页 KV 缓存 |
| 致态 Ti600 1 TB `O_DIRECT` 顺序读写（`1 GiB`） | 读 **`2.8 GB/s`** / 写 **`2.1 GB/s`** | QLC 无 DRAM 盘，禁止把推理提示词缓存或 PLE 持续读写落盘，必须强制走主机内存 |
| 单槽涡轮散热稳态（持续 `65 W` 负载超 4 分钟） | GPU 稳定 **`86 至 88 °C`** | 核心频率从 `1,492 至 1,680 MHz` 降至 `1,260 至 1,400 MHz`，主要影响 32K 以上 Prefill，显存频率保持 `5,701 MHz` 不变 |

基于 `2.8 GB/s` 顺序读，冷启动读取约 `15.5 GB` 主干加 `11.5 GB` PLE 表的纯磁盘物理下界约为 `9.6 s`。命中 Linux 页缓存的热启动下界约为 `1 至 2 s`。
