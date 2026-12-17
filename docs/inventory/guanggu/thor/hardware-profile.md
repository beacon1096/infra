# Thor 硬件性能基线（带宽 / 算力 / 存储）

[Thor 系统与固件](system.md) ·
[Thor 温控记录](lzc-thermal.md) ·
[Thor 推理与模型实验](../../../inference/thor/README.md)

2026-12-13（Asia/Shanghai）按 [inference-optimisation-skill](https://github.com/sybil-solutions/inference-optimisation-skill)（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）第 0 步与第 1 步方法论执行：在**停止全部推理服务、独占 GPU、无其他计算任务**的空载宿主机上，实测单台 Jetson AGX Thor T5000（SM110）的硬件物理拓扑、统一内存带宽、多精度大矩阵 GEMM 算力（对照 `120W` 与 `MAXN` 两档功耗配置）、CPU 内存带宽及 NVMe `O_DIRECT` 存储底子。

所有数据均为模型无关、推理框架无关的底层硬件测量，用于后续 `THEORY.md` 理论天花板计算；公开文档不包含私有地址、序列号或运行凭据。

---

## 测量环境与固定条件

| 项目 | 实测环境 |
| --- | --- |
| 设备 | Jetson AGX Thor T5000，GPU PCI 设备 `NVIDIA GB10B [10de:2b00]` |
| 系统与内核 | NixOS 26.05，`Linux 6.8.12`（aarch64）；`hardware.nvidia-jetpack.maxClock = false` |
| 驱动与 CUDA | NVIDIA Driver `595.78`，驱动报告 CUDA `13.2` |
| 微基准工具链 | 一次性容器 `thor-sglang:dflash2`：`nvcc 13.0`（`-O3 -arch=sm_110a`）、`PyTorch 2.13.0+cu130`、`FlashInfer 0.6.17` |
| 散热控制 | 宿主机 `thor-fan-control.service` 运行中（`<Max-P>` 曲线：30–70 °C 线性 80→180 PWM，>80 °C 升至 225–255） |
| 电源档位基线 | 默认 `nvpmodel` **`ID=1 (120W)`**（`GPU_PG_MASK=64`，`GPU MAX_FREQ=1,386 MHz`，`EMC MAX_FREQ=4,266 MHz`，`CPU MAX_FREQ=2,601 MHz`，调频器 `schedutil`） |
| 电源档位对照 | 临时切换 `nvpmodel` **`ID=0 (MAXN)`**（`GPU_PG_MASK=64`，`GPU MAX_FREQ=1,575 MHz` 硬件上限，`EMC=4,266 MHz`），测完立即恢复至 `ID=1 (120W)` |
| 隔离与清理 | 压测前优雅停止 `thor-tensorfold.service`，确认零容器运行、`MemAvailable=119 GiB`、GPU `26 °C` / `5.1 W`；测完清理全部临时文件并恢复服务 |

---

## 一、CUDA 物理拓扑实读（`cudaGetDeviceProperties`）

| 属性 | 实测值 | 说明 |
| --- | --- | --- |
| Compute Capability | **`11.0`**（`sm_110` / `sm_110a`） | 数据中心系 Blackwell 流水线（支持 `tcgen05`、TMEM、完整 TMA） |
| `multiProcessorCount` | **`20` SMs** | 实际激活 20 个 SM（2,560 CUDA 核）；`120W` 与 `MAXN` 的 `GPU_PG_MASK` 均为 `64`，激活 SM 数一致 |
| `maxThreadsPerMultiProcessor` | `1,536` | 每 SM 65,536 个 32-bit 寄存器，warp size 32 |
| `sharedMemPerMultiprocessor` | **`228.0 KiB`**（233,472 B） | 单 block opt-in 上限 `227.0 KiB`（232,448 B） |
| `l2CacheSize` | **`32.00 MiB`**（33,554,432 B） | 相对 20 SM 规模而言 L2 极大，直接决定 `4096³` 与 `8192³` 的 L2 命中分水岭 |
| `totalGlobalMem` | **`122.86 GiB`**（131,917,815,808 B） | 统一内存：`integrated=1`、`unifiedAddressing=1`、`managedMemory=1`、`concurrentManagedAccess=1` |
| `memoryBusWidth` / `memoryClockRate` | `256 bit` / **`4,266 MHz`** | LPDDR5X-8533 理论带宽 **`273.02 GB/s`**（十进制 GB/s） |
| `asyncEngineCount` | `2` | — |

---

## 二、统一内存带宽实测（GPU 与 CPU）

Decode 阶段为纯内存带宽受限，实测带宽是计算 tok/s 天花板的唯一物理分母。以下带宽均采用十进制 `GB/s`（`1 GB = 10⁹ bytes`），预热 5 轮后取 15 轮 CUDA Event 中位数与最小值。

### 1. GPU 内存带宽（`cudaMalloc`，`120W` 与 `MAXN` 完全一致）

| 测试项 | 缓冲规模 | 传输字节 | `120W` 中位（最小耗时峰值） | `MAXN` 中位 | 占 273.02 GB/s 标称比 |
| --- | ---: | ---: | ---: | ---: | ---: |
| L2 驻留：`cudaMemcpyDtoD` | 8 MiB | 16 MiB | `859.5 GB/s`（870.9） | — | L2 Cache（32 MiB 内） |
| L2 驻留：Copy (RW) kernel | 8 MiB | 16 MiB | `820.5 GB/s`（870.9） | — | L2 Cache |
| **只读流式 `RO kernel`（权重读取口径）** | **1024 MiB** | **1024 MiB** | **`269.38 GB/s`**（269.54） | **`269.54 GB/s`** | **98.7%** |
| **只读流式 `RO kernel`（权重读取口径）** | **4096 MiB** | **4096 MiB** | **`269.08 GB/s`**（269.29） | **`269.11 GB/s`** | **98.6%** |
| `cudaMemcpyDtoD` | 1024 MiB | 2048 MiB | `261.32 GB/s`（261.62） | `261.19 GB/s` | 95.7% |
| `cudaMemcpyDtoD` | 4096 MiB | 8192 MiB | `261.31 GB/s`（261.48） | `261.22 GB/s` | 95.7% |
| Copy kernel (RW) | 4096 MiB | 8192 MiB | `248.65 GB/s`（249.01） | `248.58 GB/s` | 91.1% |
| Triad kernel (`a + s*b`) | 3×1024 MiB | 3072 MiB | `254.39 GB/s`（254.92） | `254.28 GB/s` | 93.2% |

### 2. 统一内存分配方式对 GPU 带宽的影响（1024 MiB）

| 分配方式 | `RO kernel` 中位 | `Copy (RW)` 中位 | 相对 `cudaMalloc` RO 变化 |
| --- | ---: | ---: | ---: |
| `cudaMalloc` | **`269.38 GB/s`** | `251.12 GB/s` | 基线 |
| `cudaMallocManaged` | `260.18 GB/s` | `242.37 GB/s` | **−3.4%** |
| `cudaHostAlloc` (`Mapped` Pinned) | **`237.55 GB/s`** | `242.84 GB/s` | **−11.8%** |

> **工程含义**：Thor 的 LPDDR5X 内存控制器效率极高，纯权重读取可达 **269 GB/s（98.6% 理论峰）**，在 `THEORY.md` 中建议以 **`260–269 GB/s`** 作为 GPU Decode 带宽基准（`120W` 与 `MAXN` 无差异）。但把高频访问的权重或 KV 放进 `cudaHostAlloc` 映射页会直接损失 ~12% 带宽，应优先使用 `cudaMalloc`。

### 3. CPU 统一内存带宽（14 核 Neoverse-V3AE，1 GiB 缓冲）

OpenMP 预热 2 轮后取 5 轮中位数（`g++ -O3 -fopenmp`）：

| 线程数 | Copy (RW) | Triad | 备注 |
| ---: | ---: | ---: | --- |
| 1 线程 | `33.69 GB/s` | `27.19 GB/s` | — |
| 4 线程 | `101.87 GB/s` | `89.65 GB/s` | — |
| 8 线程 | `196.44 GB/s` | `178.49 GB/s` | — |
| **14 线程** | **`224.86 GB/s`** | **`224.32 GB/s`** | 吃到 LPDDR5X 总线标称的 **82.4%** |

*(注：同轮测试的标量累加 `RO` 循环因未开启 `-ffast-math` 受浮点串行依赖链限制仅测得 119.2 GB/s，不代表 CPU 只读上限；Copy/Triad 已自动向量化，反映真实 CPU 内存带宽上限约 **225 GB/s**。)*

---

## 三、大矩阵 GEMM 实测算力（`120W` vs `MAXN`）

Prefill 阶段为计算受限（并受 L2/带宽屋顶线影响）。每档精度均测 **`4096³`**（`0.137 TFLOP`，输入矩阵较易驻留 32 MiB L2）与 **`8192³`**（`1.100 TFLOP`，持续运行 **5 秒以上**，每 0.25 s 同步采集 `bpmp/debug/clk/gpu_gpc0/rate`、`nvidia-smi` 瞬时功耗与 GPU 温度）。

### 1. `4096³` 方阵（短突发 / L2 友好）

| 精度与后端 | `120W` 中位 / 峰值 (TFLOPS) | `MAXN` 中位 / 峰值 (TFLOPS) | `MAXN` 相对 `120W`（中位） |
| --- | ---: | ---: | ---: |
| FP32（关 TF32） | `5.41` / `5.44` | `6.16` / `6.19` | **+13.9%**（精确跟随频率 +13.6%） |
| TF32 | `59.53` / `64.73` | `61.62` / `67.08` | +3.5% |
| FP16（cuBLAS） | `165.31` / `169.51` | `171.36` / `177.87` | +3.7% |
| BF16（cuBLAS） | `164.72` / `167.71` | `171.80` / `178.21` | +4.3% |
| FP8 E4M3（`torch._scaled_mm`） | `307.27` / `314.65` | `325.71` / `333.64` | +6.0% |
| MXFP8（FlashInfer CUTLASS，默认未调） | `228.06` / `234.79` | `213.23` / `219.15` | −6.5% |
| MXFP8（FlashInfer cuDNN，默认未调） | `208.21` / `220.66` | `204.23` / `217.96` | −1.9% |
| NVFP4（FlashInfer CUTLASS, autotuned） | `352.29` / `359.08` | `360.24` / `366.50` | +2.3% |
| **NVFP4（FlashInfer cuDNN, autotuned）** | **`395.07` / `406.07`** | **`407.26` / `420.00`** | **+3.1%** |

### 2. `8192³` 方阵（持续 5 秒稳态负载 + 频率/功耗/温控遥测）

| 精度与后端 | `120W` 中位 / 峰值 / p90 (TF) | `120W` 频率 / 功耗(中位,峰) / 最高温 | `MAXN` 中位 / 峰值 / p90 (TF) | `MAXN` 频率 / 功耗(中位,峰) / 最高温 | `MAXN` 中位变化 |
| --- | ---: | --- | ---: | --- | ---: |
| FP32（关 TF32） | `5.61` / `5.62` / `5.61` | `1386 MHz` · `47.7 / 48.1 W` · `35 °C` | `6.38` / `6.39` / `6.38` | `1575 MHz` · `54.5 / 54.8 W` · `42 °C` | **+13.7%** |
| TF32 | `42.71` / `45.33` / `41.04` | `1386 MHz` · `68.6 / 75.4 W` · `41 °C` | `41.29` / `42.90` / `39.64` | `1575 MHz` · `66.3 / 72.4 W` · `47 °C` | −3.3% |
| FP16（cuBLAS） | `118.89` / `123.56` / `115.33` | `1386 MHz` · `101.9 / 117.9 W` · `54 °C` | `117.32` / `122.78` / `113.67` | `1575 MHz` · `110.1 / 114.5 W` · `60 °C` | −1.3% |
| BF16（cuBLAS） | `118.63` / `123.18` / `115.39` | `1386 MHz` · `92.0 / 103.5 W` · `53 °C` | `117.29` / `122.15` / `113.92` | `1575 MHz` · `97.6 / 104.4 W` · `57 °C` | −1.1% |
| **FP8 E4M3（`torch._scaled_mm`）** | **`375.51` / `379.42` / `372.73`** | `1386 MHz` · `175.2 / 184.5 W` · `71 °C` | **`380.46` / `385.03` / `358.25`** | `1575 MHz` · `184.7 / 191.2 W` · `74 °C` | **+1.3%** |
| MXFP8（FlashInfer CUTLASS） | `118.18` / `118.64` / `113.08` | `1386 MHz` · `64.3 / 68.9 W` · `52 °C` | `113.83` / `118.48` / `111.12` | `1575 MHz` · `66.3 / 70.6 W` · `56 °C` | −3.7% |
| MXFP8（FlashInfer cuDNN） | `313.55` / `341.31` / `288.65` | `1386 MHz` · `146.1 / 185.5 W` · `67 °C` | `320.01` / `338.26` / `292.17` | `1575 MHz` · `174.0 / 193.4 W` · `72 °C` | +2.1% |
| NVFP4（FlashInfer CUTLASS, tuned） | `349.00` / `354.39` / `345.10` | `1386 MHz` · `103.2 / 112.6 W` · `52 °C` | `348.05` / `357.61` / `336.53` | `1575 MHz` · `105.2 / 114.5 W` · `60 °C` | −0.3% |
| **NVFP4（FlashInfer cuDNN, tuned）** | **`540.17` / `571.49` / `493.80`** | `1386 MHz` · `129.9 / 167.6 W` · `61 °C` | **`545.44` / `610.08` / `494.41`** | `1575 MHz` · `127.4 / 174.3 W` · `69 °C` | **+1.0%** *(峰值 +6.8%)* |

*(兼容性实证：在 FlashInfer `0.6.17` + SM110 下，`mm_mxfp8` 的 `trtllm` 后端以及 `mm_fp4` 的 `trtllm`、`cute-dsl` 后端均明确报 `BackendSupportedError: ... with capability 110`，只有 `cudnn` 与 `cutlass` 可运行。)*

### GEMM 关键发现（修正规格表直觉）

1. **`tcgen05` 的低精度算力真实兑现，但强依赖后端内核选择**：
   - 在 `120W`（`1,386 MHz`）下，实测 **`FP8` 达到 `375.5 TFLOPS`（`379.4 TF` 峰，达到 `1,386 MHz` 理论 Dense 峰 `454 TF` 的 83.5%）**，**`NVFP4`（cuDNN tuned）达到 `540.2 TFLOPS`（`571.5 TF` 峰；`MAXN` 下峰 `610.1 TF`）**——显著高于 DGX Spark GB10 公开实测的 ~208 TF FP8 / ~500 TF Dense FP4。
   - 但在完全相同的 `8192³` 矩阵上，后端差距极大：MXFP8 的 cuDNN (`313.6 TF`) 是 CUTLASS 默认 (`118.2 TF`) 的 **2.65×**；NVFP4 的 cuDNN (`540.2 TF`) 是 CUTLASS (`349.0 TF`) 的 **1.55×**。
2. **大矩阵 `BF16/FP16` 明显受 32 MiB L2 容量与 269 GB/s 带宽屋顶线拖累**：
   - `4096³` BF16 单个矩阵 32 MiB，可跑 **`165–172 TFLOPS`**；到了 `8192³`（单矩阵 128 MiB = 4× L2），cuBLAS BF16/FP16 掉到 **`118 TFLOPS`** 且功耗仅 ~92–110 W，说明此时瓶颈在 L2 miss 后的主存搬运而非核心频率。
   - **对推理的直接推论**：Prefill 线性层用 **FP8 / NVFP4** 不仅省一半/四分之三权重字节，实际算力更是 BF16 (`8192³`) 的 **3.2×（FP8）至 4.6×（NVFP4）**。
3. **日常没必要强切 `MAXN`（`1,575 MHz`）**：
   - `120W` → `MAXN` 将 GPU 目标频率拉高 +13.6%，但实测：
     - **Decode 带宽完全不变**（`269.1 vs 269.1 GB/s`，EMC 同为 `4,266 MHz`）；
     - **持续 `8192³` 重负载中位算力几乎持平**（BF16 −1.1%、FP8 +1.3%、NVFP4 +1.0%），仅有 L2 驻留的 `4096³` 提升 +3%–6% 及纯标量 FP32 提升 +13.7%；
     - 代价是稳态功耗升高 +5–10 W、温度升高 +3–8 °C（FP8 瞬时功耗读数达 ~191 W，74 °C）。
   - 因此日常生产保持 **`120W` 档位** 是最优能效与稳定性平衡点。*(注：`nvidia-smi` 在持续 FP8/FP4 压测中出现 170–193 W 的瞬时功耗读数，属于驱动侧实时采样，不能等同于整机墙上平均功耗；整个压测期间 `thor-fan-control` 将 GPU 最高温压在 74 °C 以内，未见热降频。)*

---

## 四、NVMe 存储 `O_DIRECT` 实测

测试对象：内置 `Lexar SSD ARES PRO 1TB`（Longsys NM990，**DRAM-less**），PCIe 协商链路 **`Gen5 ×4`（`32 GT/s ×4`）**，文件系统 `ext4`。测试直接对磁盘上已有的 `4.86 GiB` 只读 safetensors 文件执行 `O_DIRECT` `pread`（完全绕过 Linux 页缓存，不产生写入磨损）。

### 1. 顺序读（决定模型冷启动磁盘下界）

| 块大小 | 1 线程 | 4 线程 | 8 线程 |
| --- | ---: | ---: | ---: |
| `1 MiB`（读 4 GiB） | `3.79 GB/s` | `8.27 GB/s` | **`8.69 GB/s`** |
| `4 MiB`（读 4 GiB） | `5.23 GB/s` | `6.92 GB/s` | `7.21 GB/s` |

> **冷启动物理下界**：读取 100 GB 权重文件，多线程 `O_DIRECT`/eager 读取的纯磁盘下界约 **11.5 秒**（单线程约 **19 秒**）。若实际启动需要 70–90 秒以上，大头不在磁盘读而在权重重排/转换、JIT 编译或 mmap 缺页开销。

### 2. 随机读（决定 PLE/Engram 或冷专家 NVMe 流式卸载天花板）

每档跨全文件（4.86 GiB）持续随机读 3 秒：

| 块大小 | 典型场景代理 | QD=1（IOPS / 带宽 / 平均延迟） | QD=16（IOPS / 带宽 / 平均延迟） | QD=64（IOPS / 带宽 / 平均延迟） |
| --- | --- | --- | --- | --- |
| **`4 KiB`** | 稀疏 PLE/Engram 单行查找 | `11.8K IOPS` · `48 MB/s` · **`84.7 µs`** | `169.5K IOPS` · `0.69 GB/s` · `94.4 µs` | `225.1K IOPS` · **`0.92 GB/s`** · `284.4 µs` |
| **`64 KiB`** | 小专家块 / 分片读取 | `7.5K IOPS` · `0.49 GB/s` · `134.1 µs` | `59.3K IOPS` · `3.89 GB/s` · `269.7 µs` | `72.0K IOPS` · **`4.72 GB/s`** · `888.8 µs` |
| **`256 KiB`** | MoE 冷专家整块流式加载 | `4.9K IOPS` · `1.30 GB/s` · `202.3 µs` | `22.2K IOPS` · `5.81 GB/s` · `722.2 µs` | `23.5K IOPS` · **`6.17 GB/s`** · `2,718.8 µs` |

> **工程边界**：
> - 本盘虽走 PCIe 5.0 ×4，但 `256 KiB` 随机读极限仅 **`6.17 GB/s`**（仅为统一内存 `269 GB/s` 的 **2.3%**）；若某超大模型每 token 需从 NVMe 流式读取 `0.5 GB` 冷专家，单磁盘吞吐就把 Decode 死死压在 `~12 tok/s` 以内。
> - 本测试跨度仅为 `4.86 GiB`；由于 NM990 为 **DRAM-less** 方案（依赖 HMB 缓存 FTL 映射表），当随机读跨度扩大到 `100+ GiB` 的超大 Engram 文件时，HMB 命中率会进一步下降，4 KiB 随机延迟可能高于此处的 `84.7 µs`。

---

## 五、供 `ceiling.py` / `THEORY.md` 复用的 Thor 设备参数摘要（默认 `120W` 档位）

```json
{
  "device": "Jetson AGX Thor T5000 (SM110, 20 SMs, 120W @ 1386 MHz, EMC 4266 MHz)",
  "skill_revision": "fda968e7fc1996aa23c67139c755fe541c9d4be0",
  "usable_unified_memory_gib": 122.86,
  "l2_cache_mib": 32.0,
  "gpu_bandwidth_gbs_ro": 269.1,
  "gpu_bandwidth_gbs_dtod": 261.3,
  "gpu_bandwidth_gbs_copy": 248.7,
  "cpu_bandwidth_gbs_14t": 224.9,
  "peak_tflops_bf16_4k": 164.7,
  "peak_tflops_bf16_8k": 118.6,
  "peak_tflops_fp8_8k": 375.5,
  "peak_tflops_nvfp4_8k": 540.2,
  "nvme_seq_read_gbs": 8.69,
  "nvme_rand256k_read_gbs": 6.17,
  "nvme_rand4k_qd1_us": 84.7
}
```
