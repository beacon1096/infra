# Qwen3.8-Flash-Next on AGX Thor T5000 (`sm_110`) — 理论天花板与检查点分析

[Thor 推理概览](../README.md) ·
[Thor 硬件基线](../../../inventory/guanggu/thor/hardware-profile.md) ·
[历史文档归档](../legacy/model/qwen3.8-flash-next/original.md)

> **方法论与版本**：`sybil-solutions/inference-optimisation-skill`（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）
> **硬件实测基线**：[hardware-profile.md](../../../inventory/guanggu/thor/hardware-profile.md)（日常默认档位 `120W`）
> **当前盘上检查点**：`azampatti/Qwen3.8-Flash-Next-125B-A5B-INT4-AutoRound`（rev `1464274120d3`，`model_type: qwen4_exp_text`）

---

## 1. 硬件物理常数（Thor `120W` 实测）

| 参数 | 实测值 | 说明 |
| --- | ---: | --- |
| 架构 / 计算单元 | `GB10B` (`sm_110`)，20 SM | `tcgen05` + TMEM，L2 = `32.00 MiB` |
| GPU 权重只读带宽（4 GiB `cudaMalloc`） | **`269.08 GB/s`** | 理论 `273.02 GB/s` 的 **98.6%**；`Managed` −3.4%、`Pinned` −11.8% |
| GPU 读写带宽（Triad / Copy-RW） | **`254.39 GB/s`** | 用于 GDN recurrent state 读+写 |
| GEMM 稳态算力（`8192³`, `120W`） | **NVFP4 `540.2` TF**（cuDNN）/ `349.0` TF（CUTLASS）<br>**FP8 E4M3 `375.5` TF**（cuBLAS）<br>**MXFP8 `313.6` TF**（cuDNN）/ `118.2` TF（CUTLASS）<br>**BF16 `118.6` TF**（`4096³` = **`164.7` TF**） | 脊点（Ridge Point）：<br>BF16 `612` / FP8 `1,395` / NVFP4 `2,008` FLOP/B |
| 统一内存可用预算 | **`110.86 GiB`** | 总量 `122.86 GiB` − `12 GiB` 内存护栏红线 |
| NVMe 顺序读（`O_DIRECT`, 1 MiB 8T / 1T） | **`8.69 GB/s`** / `3.79 GB/s` | PCIe 5.0 ×4 DRAM-less NVMe |
| NVMe 随机 4 KiB 读延迟（QD1 / QD64） | **`84.7 µs`** / `225K IOPS` | 决定冷态 PLE mmap 缺页开销 |

> `MAXN` 相对 `120W` 显存带宽 **+0%**、FP8/NVFP4 稳态算力仅 **+1.0%–1.3%**，功耗却高 5–10 W、温度高 3–8 °C，因此所有天花板锚定 `120W`。

---

## 2. 检查点精确结构与字节清点

### 2.1 当前盘上检查点性质（5-Expert 剪枝版 A5B vs 原版 10-Expert A6B）

盘上现有检查点（源自懒猫微服应用商店参考配置）为 **`azampatti/Qwen3.8-Flash-Next-125B-A5B-INT4-AutoRound`**：
- **架构**：48 层 = **36 层 GDN 线性注意力** + **12 层 QSA 稀疏全注意力**（`indexer_budget = 2048`，`num_kv_heads = 2`，`head_dim = 256`）+ 1 层全注意力 MoE MTP + 1 张 `51B` 参数 PLE/Engram n-gram 表。
- **路由专家剪枝**：512 个专家，**`num_experts_per_tok = 5`**（原版为 `10`；作者通过冻结其余权重、仅对 `shared_expert` 做 KL 自蒸馏修复）。作者自测：Tool Use 保持 `91`（原版 `91–92`），通用能力分 `51.8 → 46.6–47.6`，单 token 线性激活参数 `~6.23B → ~5.05B`（模型卡口径 `6.0B → 4.8B`）。
- **PLE 表（`ple-table/`，`49 GB`）**：FP8 n-gram 嵌入表以 **NVMe `mmap` 按需读取**，不常驻 GPU 权重池；每 token 仅触碰 `16 行 × 160 B = 2.56 KB`。

### 2.2 精确权重字节分布（Root 70 个 Safetensors = `75.151 GB` / `69.989 GiB`）

| 模块 | Root 精度与体积 | 每步读取（`c=1`） | 盘上 `fast-fp8/` / 运行时优化 |
| --- | --- | ---: | --- |
| `routed_experts`（48×512, 120.8B） | GPTQ INT4 g128（`62.757 GB`） | `0.613 GB`（`5/512`） | 实际有效 `4.156 bpw`（含 F16 scale） |
| `gdn_linear_attn`（36 层） | FP8 E4M3（`2.097 GB`） | `2.097 GB` | 每步全读 |
| `hc_residual`（48 层 Hyper-Connection） | **BF16（`1.281 GB`）** | **`1.281 GB`** | 盘上 `fast-fp8/model-hc-fp8.safetensors` 为 FP8 **`0.601 GB`**（每步省 `0.680 GB`） |
| `full_qsa_attn`（12 层 + indexer） | FP8 E4M3（`0.637 GB`） | `0.637 GB` | 每步全读 |
| `shared_expert`（48 层） | FP8 E4M3（`0.472 GB`） | `0.472 GB` | 每步全读 |
| `router` + `ple_engram`（GPU 侧） | BF16（`0.192 GB`） | `0.192 GB` | 每步全读 |
| **`lm_head`**（`248320 × 2560`） | **GPTQ INT4 g128（`0.330 GB`）** | **`0.330 GB`** | 比 FP8（`0.64 GB`）快 2×、比 BF16（`1.27 GB`）快 4× |
| `mtp`（1 层 MoE + 全注意力） | **BF16（`5.214 GB`）** | 仅 draft 时读 `~0.56 GB`/步 | 盘上 `fast-fp8/model_extra_tensors.safetensors` 为 FP8 `2.61 GB`；`TensorFold v1.4.2` 支持 `TF_FLASHNEXT_MTP_WEIGHTS=mxfp8` 实时重编码省 `2.42 GiB` |
| `embed_tokens` + `vision` | BF16（`1.271 + 0.898 GB`） | 文本 decode 不全扫 | `embed` 单行查表 5 KB；`vision` 开启需另留 `2.00 GiB` workspace |
| **Target 稠密主干合计** | **Root `4.679 GB`** / **`hc-fp8` `3.999 GB`** | `4.679` / `3.999 GB` | 单流下稠密主干是路由专家读量的 **7.6×** |

### 2.3 动态状态字节（与线上 TensorFold 日志核对一致）

- **FP8 KV Cache**：线上实测 **`1,056 B/token/layer`**（`2 kv_heads × 256 dim × 2(K,V) × 1B + 32B scales`）。
  - 12 层 target + 1 层 MTP = `13,728 B/tok` → **262K 占 `3.352 GiB`**（BF16 KV 为 `6.500 GiB`）。
  - **QSA 稀疏读取效应**：full-attention 单步 decode KV 读取被 **`indexer_budget = 2048` 封顶**（仅 `0.026 GB`）；随上下文 `S` 线性增长的仅是轻量 **QSA Indexer 扫描**（128K 仅 `0.20 GB`、256K 仅 `0.40 GB`）。
- **GDN Recurrent State（36 层，FP32）**：
  - 单序列常驻 `113.25 MiB`（`0.119 GB`），每步 decode 读+写 `0.238 GB/seq`（`~0.93 ms/seq`）。
  - 历史数值对照已证明 BF16 state 在 1K–2K 内导致晚期层 `rel-L2 = 0.324`、top-1 翻转 14%–18%，**保持 FP32 为默认约束**。

---

## 3. Decode 理论天花板（120W，`269.08 GB/s` RO / `254.39 GB/s` RW）

### 3.1 无投机解码（Target-Only）：并发扩展与量化/未剪枝方案对比

> 并发 `c` 时独立均匀路由专家并集上界：$E_{\text{unique}}(c) = 512 \times (1 - (1 - k/512)^c)$。表中为 `单流 / 聚合 tok/s（单步总字节）`。

| 量化与检查点方案 | 上下文 | `c=1` | `c=2` | `c=4` | `c=8` |
| --- | ---: | ---: | ---: | ---: | ---: |
| **当前盘上 Root**<br>INT4-AR A5B (`k=5`, BF16 HC, INT4 head) | `0K`<br>`32K`<br>`128K`<br>`256K` | **45.9** / 45.9 (`5.85 GB`)<br>45.3 / 45.3 (`5.92 GB`)<br>44.2 / 44.2 (`6.08 GB`)<br>42.8 / 42.8 (`6.28 GB`) | 40.1 / **80.2** (`6.68 GB`)<br>39.2 / 78.4 (`6.83 GB`)<br>37.6 / 75.1 (`7.14 GB`)<br>35.6 / 71.1 (`7.54 GB`) | 32.1 / **128.4** (`8.33 GB`)<br>31.0 / 123.9 (`8.64 GB`)<br>29.0 / 115.8 (`9.24 GB`)<br>26.6 / 106.6 (`10.05 GB`) | 23.1 / **184.6** (`11.56 GB`)<br>21.9 / 175.4 (`12.17 GB`)<br>20.0 / 159.7 (`13.38 GB`)<br>17.8 / 142.6 (`14.99 GB`) |
| **当前盘上 + `fast-fp8`**<br>INT4-AR A5B (`k=5`, **FP8 HC**, INT4 head) | `0K`<br>`128K`<br>`256K` | **51.9** / 51.9 (`5.17 GB`)<br>49.7 / 49.7 (`5.40 GB`)<br>48.0 / 48.0 (`5.60 GB`) | 44.6 / **89.3** (`6.00 GB`)<br>41.5 / 83.0 (`6.46 GB`)<br>39.1 / 78.2 (`6.86 GB`) | 34.9 / **139.7** (`7.65 GB`)<br>31.2 / 125.0 (`8.56 GB`)<br>28.6 / 114.3 (`9.37 GB`) | 24.5 / **196.0** (`10.88 GB`)<br>21.0 / 168.1 (`12.70 GB`)<br>18.7 / 149.4 (`14.31 GB`) |
| **未剪枝 NVFP4（A6B）**<br>`RadixArk` (`k=10`, BF16 HC, FP8 head) | `0K`<br>`128K`<br>`256K` | **39.1** / 39.1 (`6.87 GB`)<br>37.8 / 37.8 (`7.10 GB`)<br>36.8 / 36.8 (`7.30 GB`) | 31.9 / 63.9 (`8.40 GB`)<br>30.3 / 60.6 (`8.85 GB`)<br>29.0 / 58.0 (`9.26 GB`) | 23.5 / 94.1 (`11.38 GB`)<br>21.8 / 87.2 (`12.29 GB`)<br>20.5 / 81.9 (`13.09 GB`) | 15.7 / 125.5 (`17.05 GB`)<br>14.2 / 113.5 (`18.87 GB`)<br>13.1 / 104.6 (`20.48 GB`) |
| **未剪枝 routed-EXL3 (~3.06 bpw)**<br>A6B (`k=10`, FP8 HC, INT4 head) | `0K`<br>`128K`<br>`256K` | **49.2** / 49.2 (`5.46 GB`)<br>47.2 / 47.2 (`5.69 GB`)<br>45.6 / 45.6 (`5.89 GB`) | 40.8 / 81.6 (`6.57 GB`)<br>38.2 / 76.3 (`7.02 GB`)<br>36.1 / 72.2 (`7.43 GB`) | 30.6 / 122.4 (`8.74 GB`)<br>27.7 / 110.9 (`9.65 GB`)<br>25.6 / 102.4 (`10.45 GB`) | 20.7 / 165.7 (`12.89 GB`)<br>18.2 / 145.4 (`14.70 GB`)<br>16.4 / 131.1 (`16.31 GB`) |
| **未剪枝 GSQ-RCO Q2_0 (~2.4 bpw)**<br>A6B (`k=10`, FP8 HC, INT4 head) | `0K`<br>`128K` | **51.0** / 51.0 (`5.26 GB`)<br>48.9 / 48.9 (`5.49 GB`) | 43.3 / 86.7 (`6.18 GB`)<br>40.4 / 80.8 (`6.64 GB`) | 33.5 / 133.9 (`7.98 GB`)<br>30.1 / 120.3 (`8.89 GB`) | 23.3 / 186.6 (`11.43 GB`)<br>20.2 / 161.2 (`13.25 GB`) |

### 3.2 投机解码（MTP / DFlash2）天花板

> 以当前盘上 INT4-AR A5B 为基准（取 `locality = 0.80` 反映相邻 token 的路由局部性）。

| 配置（`c=1`） | 上下文 | Verify 耗时 | Draft 耗时 | 单轮耗时 | 平均接受长度 | 理论天花板 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Root（BF16 HC + BF16 MTP `k=3`，散文） | `0K` / `128K` | `26.7` / `27.5 ms` | `6.25` / `6.27 ms` | `32.9` / `33.8 ms` | `2.20` | **`66.8` / `65.1 tok/s`** |
| Root（BF16 HC + BF16 MTP `k=3`，代码/Agent） | `0K` / `128K` | `26.7` / `27.5 ms` | `6.25` / `6.27 ms` | `32.9` / `33.8 ms` | `3.50` | **`106.3` / `103.5 tok/s`** |
| Root + `TF_FLASHNEXT_MTP_WEIGHTS=mxfp8` | `0K` / `128K` | `26.7` / `27.5 ms` | `5.01` / `5.04 ms` | `31.7` / `32.6 ms` | `3.50` | **`110.4` / `107.5 tok/s`** |
| **`fast-fp8`（FP8 HC + FP8 MTP `k=3`）** | `0K` / `128K` | **`24.2` / `25.0 ms`** | **`5.01` / `5.04 ms`** | **`29.2` / `30.0 ms`** | `3.50` | **`120.0` / `116.5 tok/s`** |
| `fast-fp8` + 外部 DFlash2 block-8（假设） | `0K` / `128K` | `31.1` / `31.9 ms` | `3.46 ms`（并行） | `34.5` / `35.4 ms` | `5.50` | **`159.3` / `155.5 tok/s`** |

**多流并发 + MTP `k=3`（`ctx = 32K`，取保守平均接受长度 `3.0 tok/round`）**：

| 并发 `c` | Root（BF16 HC + BF16 MTP）单流 / 聚合 | `fast-fp8`（FP8 HC + FP8 MTP）单流 / 聚合 |
| ---: | ---: | ---: |
| `c=1` | `90.3` / `90.3 tok/s`（`33.2 ms`/轮） | `101.8` / `101.8 tok/s`（`29.5 ms`/轮） |
| `c=2` | `71.8` / **`143.6 tok/s`**（`41.8 ms`/轮） | `79.4` / **`158.7 tok/s`**（`37.8 ms`/轮） |
| `c=4` | `51.6` / **`206.3 tok/s`**（`58.2 ms`/轮） | `55.9` / **`223.4 tok/s`**（`53.7 ms`/轮） |
| `c=8` | `34.1` / **`272.7 tok/s`**（`88.0 ms`/轮） | `36.3` / **`290.5 tok/s`**（`82.6 ms`/轮） |

---

## 4. Prefill 理论天花板（512-Expert MoE 权重带宽拐点）

在 512 专家 MoE 上，`chunk = 2048` 时每个专家平均仅分到 `20`（A5B）或 `40`（A6B）个 token，算术强度约 `77–154 FLOP/B`，**远低于 Thor 的硬件脊点（BF16 `612` / FP8 `1,395` / NVFP4 `2,008` FLOP/B）**。因此有效 prefill 上限受 $\min(\text{算力上限}, \text{Chunk 权重带宽上限})$ 共同约束：

| 约束维度 | INT4-AR A5B（Root） | INT4-AR A5B（`fast-fp8`） | 未剪枝 NVFP4 A6B（CUTLASS） | 假设 EXL3-3.06 A6B |
| --- | ---: | ---: | ---: | ---: |
| **Chunk 权重带宽上限** (`chunk=512`) | `2,056 tok/s` | `2,077 tok/s` | `1,897 tok/s` | `2,744 tok/s` |
| **Chunk 权重带宽上限** (`chunk=1024`) | `4,086 tok/s` | `4,128 tok/s` | `3,794 tok/s` | `5,488 tok/s` |
| **Chunk 权重带宽上限** (`chunk=2048`) | **`8,172 tok/s`** | **`8,255 tok/s`** | **`7,588 tok/s`** | **`10,977 tok/s`** |
| **Chunk 权重带宽上限** (`chunk=4096`) | `16,344 tok/s` | `16,510 tok/s` | `15,176 tok/s` | `21,954 tok/s` |
| **50% 利用率算力上限** (`ctx=4K`) | `11,263 tok/s` (`0.36s`) | `12,674 tok/s` (`0.32s`) | `11,471 tok/s` (`0.36s`) | `9,298 tok/s` (`0.44s`) |
| **50% 利用率算力上限** (`ctx=64K`) | `10,710 tok/s` (`6.12s`) | `11,978 tok/s` (`5.47s`) | `10,898 tok/s` (`6.01s`) | `8,918 tok/s` (`7.35s`) |
| **50% 利用率算力上限** (`ctx=128K`) | `10,177 tok/s` (`12.88s`) | `11,316 tok/s` (`11.58s`) | `10,347 tok/s` (`12.67s`) | `8,545 tok/s` (`15.34s`) |
| **50% 利用率算力上限** (`ctx=256K`) | `9,256 tok/s` (`28.32s`) | `10,188 tok/s` (`25.73s`) | `9,396 tok/s` (`27.90s`) | `7,886 tok/s` (`33.24s`) |
| 注意力 + GDN 占总算力比例 (`4K → 256K`) | `10.2% → 26.2%` | `11.4% → 28.8%` | `10.3% → 26.6%` | `8.4% → 22.3%` |

---

## 5. 内存、并发容量与冷启动下界

- **单流精确动态占用（FP8 KV + Indexer + FP32 GDN）**：
  - `@ 262K`：`3.352 GiB`（13 层 FP8 KV）+ `0.375–0.750 GiB`（Indexer）+ `0.105 GiB`（FP32 GDN）= **`~3.84–4.21 GiB/流`**（BF16 KV 为 `7.36 GiB/流`）。
  - `@ 64K`：**`~1.13 GiB/流`**。
- **并发容量上限（扣除线上同款 `9.0 GiB` prompt cache 池后，保留 `--vision` 及 `12 GiB` 安全护栏）**：

| 配置 | 序列池总容量 | 扣 9 GiB 缓存后可用 | 满载 262K 并发流 | 满载 64K 并发流 |
| --- | ---: | ---: | ---: | ---: |
| 线上 `0.6.5`（Root + Vision + 12G 预留） | **`35.68 GiB`** *(实测)* | `26.68 GiB` | `6` 流 | `23` 流 |
| `v1.4.2` + `MTP=mxfp8` + Vision（省 `2.42 GiB`） | `38.10 GiB` | `29.10 GiB` | `6–7` 流 | `25` 流 |
| `v1.4.2` + `fast-fp8` + Vision（省 `3.06 GiB`） | `38.74 GiB` | `29.74 GiB` | `7` 流 | `26` 流 |
| 假设 `EXL3-3.06bpw` + `fast-fp8` + Vision | `54.16 GiB` | `45.16 GiB` | `10–11` 流 | `39` 流 |

- **冷启动 NVMe 下界**：`75.15 GB ÷ 8.69 GB/s` = **`8.6 s`**（单线程 `19.8 s`；线上 `0.6.5` 实测 `88.1–92.0 s`）。

---

## 6. 运行时兼容性实查（`TensorFold v1.4.2` vs 盘上 `0.2.4`）与未剪枝 A6B 路线

### 6.1 官方 `TensorFold v1.4.2` (`linux-aarch64`) 实查结论

对官方 `tensorfold-1.4.2-linux-aarch64.tar.gz`（内含 `513.2 MiB` `bin/tensorfold-native`）完成 ELF/fatbin 解析、容器内 `capabilities --json` 与 Thor 实机启动验证：
- **原生 `sm_110` CUBIN**：**205/205 fatbin（100%）** 均内置 CUDA 13.0 编译的原生 `sm_110` CUBIN（`kernel_sms: [80, 86, 110, 120, 121]`）。
- **⚠️ 实机硬拒绝结论（已核对上游源码）**：官方预编译 `v1.4.2` 在 Thor (`sm_110`) 上直接硬拒绝 `qwen4_exp`——实机启动报错 `tensorfold: sm_110 product: qwen4_exp is not qualified; serve Qwen3.8-27B`。核查上游 `zig/src/native/cuda_refusal.zig` 与 `zig/cuda_release_refusal_tests.zig` 确认：`v1.4.2` 的 `sm110Product()` 仅放行 **纯文本 `Qwen3.8-27B` + DFlash2**，无环境变量开关（`TF_EXPERIMENTAL=1` 无效），且同样在 CUDA 侧硬拒绝 `deepseek_v41`。
- **格式清单变更**：`v1.4.2` 的 `capabilities --json` 显示 `families.qwen4_exp = ['mlx-q4g32', 'modelopt-mixed', 'tfq3', 'exl3', 'modelopt-nvfp4', 'fp8-block128', 'bf16', 'exlr8']`，已不再包含 `gptq-b4`；同时 `--vision` 从 Python helper 改为原生 CUDA（容器已有 `libcublasLt.so.13`，但 JPEG/WebP/Video 需另备 `libturbojpeg.so.0` / `libwebpdecoder.so.3` / `libtfvideo.so`）。
- **Thor 当前可用运行时**：本地盘上的 **`runtime-thor-zig-0.2.4`**（引擎版本 `0.6.5`，含完整 SM110 AOT CUBIN 与 Python vision helper）完整支持 `qwen4_exp` 的 `["modelopt-nvfp4", "modelopt-mixed-precision", "gptq-b4"]`、完整 `--vision` 及 **top-5 / top-10 双路由**，实测结果见 [受控实验记录](experiments.md)。

### 6.2 可选未剪枝 A6B（`k=10`）检查点候选

| 候选检查点 | 格式与体积（不含 49 GB PLE mmap） | Thor 运行时适配状态 | 优劣权衡 |
| --- | --- | --- | --- |
| **`Saren/Qwen3.8-Flash-Next-W4A16-AutoRound-hybrid`**（基于 `Intel/W4A16-AutoRound`） | INT4 GPTQ g128 + FP8 dense（`~75 GB`，直接复用盘上 `ple-table/`） | **可直接在 `0.2.4` 上运行**（`gptq-b4` + `top-10` + 完整 `--vision`） | 恢复完整 10 专家能力（`51.8`），decode 理论仅慢 ~12–15%，落地成本最低 |
| **`RadixArk/Qwen3.8-Flash-Next-NVFP4`** | `modelopt_mixed`（NVFP4 routed + FP8 dense/head，`~72 GiB`） | **可直接在 `0.2.4` 上运行**（`modelopt-mixed-precision` + `top-10`） | prefill 可走原生 FP4 算子提速，但 decode 带宽占优不如 INT4/EXL3（`39.1 tok/s`） |
| **`turboderp/Qwen3.8-Flash-Next-exl3`** / `Dyluhn/qwen3.8-flash-next-exl3` | EXL3 ~3–4 bpw（`~46–60 GB`） | 需 `TensorFold v1.4.2+`（官方预编译包在 `sm_110` 拒绝 `qwen4_exp`，需等上游解禁或自编源码） | 3 bpw 兼顾未剪枝 10 专家 + 速度反超 A5B + 省 `~15 GiB` 内存，长期理论最优 |
| `TensorFold/Qwen3.8-Flash-Next-TFQ-Balanced` | TFQ3 `.tffpw`（`78.99 GiB`） | 同上，需 `v1.4.2+` 解禁 `sm_110`（`capabilities` 显示 CUDA `qwen4_exp` 含 `tfq3`） | 视解禁后的实测速度与质量门禁而定 |

> 受控实测台账、负结果分析与全套 `publishing.md §4` 验收记录见 [experiments.md](experiments.md)。
