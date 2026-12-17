# Qwen4-35B-A3B on NUC11 TITAN RTX (`sm_75`) 理论天花板与检查点分析

[NUC11 推理概览](../README.md) · [受控实验记录](experiments.md) · [NUC11 硬件基线](../../../inventory/guanggu/nuc11/hardware-profile.md)

方法论与版本固定为 [`sybil-solutions/inference-optimisation-skill`](https://github.com/sybil-solutions/inference-optimisation-skill)（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）。硬件常数取自 [hardware-profile.md](../../../inventory/guanggu/nuc11/hardware-profile.md)，所有张量体积直接解析自 NUC11 盘上 GGUF 与 MTP 文件头。

## 硬件物理常数

| 参数 | 实测值 | 说明 |
| --- | ---: | --- |
| GPU 架构与显存 | NVIDIA TITAN RTX（`sm_75`，24 GiB GDDR6） | 支持 FP16、INT8 与 INT4 Tensor Core，无原生 BF16 与 FP8 单元 |
| 显存带宽（`DtoD 512 MiB`） | **`565.2 GB/s`** | CUDA P2 状态将显存锁在 `6,500 MHz`（物理上限 `624 GB/s`），取实测值作分母 |
| FP16 Tensor Core 稳态算力 | **`115.45–118.44 TFLOPS`** | `4096³` / `8192³` 实测；50% MFU 实用 Prefill 算力上限 **`57.5 TFLOPS`** |
| PCIe 带宽（Pinned `256 MiB`） | `6.31 / 6.59 GB/s`（初始 `x8`）<br>**`12.59 / 13.17 GB/s`**（`Forced X16`） | 即使升至 `x16`，仍只有显存带宽的 `2.2%`，热专家必须 100% 常驻显存 |
| 宿主机内存与安全预算 | `46.6 GiB`（无 swap，空载可用 `~41 GiB`） | 服务安全红线设为 RSS `<= 36 GiB`、显存 `<= 23.5 GiB` |

## 模型结构与两套检查点精确字节清点

`Qwen4-35B-A3B` 主干共 40 层（30 层 GDN 线性注意力加 10 层 Full-Attention，位于 `blk.3, 7, ..., 39`），每层 256 个路由专家选 top-8，hidden size 为 `2,048`，16 个 Q head、2 个 KV head、head dim 为 `256`，词表 `248,320`，原生训练上下文 `1,048,576`（本机服务上限固定为精确的 `262,144`）。另有 1 张 `20.48B` 参数的 Engram（PLE）稀疏查表（`engram-IQ4_NL.gguf`，`11.520 GB` / `10.729 GiB`，驻留主机内存不占显存）与 1 层 MoE MTP 草稿层（`blk.40`）。

本机调优先后核对了第一阶段基线权重（Unsloth `UD-IQ3_XXS`，`3.06 bpw`）与最终选定路线 A 的权重（`ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF` `IQ3_XXS`，`3.25 bpw`，官方 5 项基准恢复度 `100.2% BF16`）。

| 组件 | Unsloth `UD-IQ3_XXS` 总计（每步 `c1` 读量） | **路线 A `GSQ-RCO-IQ3_XXS` 总计（每步 `c1` 读量）** | 差异与工程影响 |
| --- | ---: | ---: | --- |
| 路由专家（`40 × 256 = 10,240` 对） | `14.177 GB` / `13.203 GiB`（`0.443 GB`） | **`12.109 GB` / `11.277 GiB`（`0.378 GB`）** | 省 **`1.926 GiB`** 显存，全部 10,240 专家全常驻 |
| Full-Attention（10 层 + indexer） | `1.090 GB`（`1.090 GB`） | **`0.682 GB`（`0.682 GB`）** | 每步少读 `0.408 GB` |
| GDN 线性注意力（30 层） | `0.276 GB`（`0.276 GB`） | **`0.184 GB`（`0.184 GB`）** | 每步少读 `0.092 GB` |
| Hyper-Connection | `0.185 GB`（`0.185 GB`） | `0.370 GB`（verify 按 `STRATA_HC_Q8=1` 约 `0.33 GiB`） | 保精度同时控制 verify 读量 |
| Shared Expert / Router / Norms | `0.286 GB`（`0.286 GB`） | `0.260 GB`（`0.260 GB`） | 基本持平 |
| Target LM Head（`Q6_K`，248K 词表） | `0.417 GB`（`0.417 GB`） | `0.417 GB`（`0.417 GB`） | 同为 `Q6_K` |
| `token_embd`（主机内存映射） | `0.286 GB`（`IQ4_NL`，不占显存） | `1.017 GB`（`BF16`，主机映射 `970 MiB`） | 单行查表，不影响 GPU 带宽 |
| **Target 短上下文单 token 读量** | **`2.697 GB/tok`** | **`~2.25–2.29 GB/tok`** | 每步少读约 **16%**，理论无投机上限从 `206` 升至 **`~247–251 tok/s`** |
| MTP 草稿权重（显存总占用） | 独立 `Q8_0` 包 `1.96 GiB`（草稿头占 `540 MB`） | **2026-12-07 内置 `Q4_K/Q4_K` 仅 `540 MiB`**（专家 `432 MiB` + 稠密 `61 MiB`） | 省 **`~1.42 GiB`** 显存，双槽私有状态仅各 `44 MiB` |
| Engram / PLE 表（主机内存） | `11.520 GB` / `10.729 GiB` | 复用同一 `engram-IQ4_NL.gguf`（`10.729 GiB`） | 稀疏按行查表，不占显存 |

两项叠加（路由专家省 `1.93 GiB`、内置 `Q4_K` MTP 省 `1.42 GiB`、稠密投影省 `~0.3 GiB`）让路线 A 在 100% 路由专家常驻、开启 `--batch 2 --batch-mtp` 且将显存常驻 KV 窗口从 `32K` 翻倍到 `64K` 之后，总显存峰值仍从 `22.77 GiB` 降至 **`20.41 GiB`**（空余 `3.6 GiB`）。

## KV Cache 显存账

模型 40 层里只有 10 层 Full-Attention 保存 KV（2 个 KV head，head dim `256`）。

| KV 精度 | 每 token 字节数 | 单槽 `256K`（`262,144`）体积 | 24 GiB TITAN RTX 适配结论 |
| --- | ---: | ---: | --- |
| `fp16` | `20,480 B` | `5.00 GiB` | 与全专家和 MTP 共存会挤爆 24 GiB 显存，导致专家回退到 PCIe |
| **`int8` / `fp8`** | **`10,560 B`** | **`2.58 GiB`** | 配合 `--kv-resident 65536` 将 64K 常驻显存、完整 256K 存锁页内存，兼顾 2×256K 双槽与全专家常驻 |
| `k8v4` | `8,160 B` | `1.99 GiB` | 仅省 `580 MiB` 显存，实测（Round 11）导致 32K prefill 跌 13.0%，已否决 |
| `q4_0` | `5,760 B` | `1.41 GiB` | 路线 B（ExLlamaV3）用于单 256K 共享池全显存驻留 |

## Decode 与 Prefill 理论天花板

### 单流解码 `c1` 理论上限（基于 `565.2 GB/s` 实测带宽）

下表首先保留第一阶段 `THEORY.md` 经 `ceiling.py` 算出的 Unsloth `UD-IQ3_XXS` 基线天花板，用来定位每一轮 hill-climb 的物理占比。

| 检查点与模式 | 草稿 LM Head 读量 | `4K` | `32K` | `128K` | `256K` |
| --- | ---: | ---: | ---: | ---: | ---: |
| Unsloth `IQ3_XXS`，无投机（`a=1.0`） | 无 | `206` | `186` | `138` | `103` |
| Unsloth `IQ3_XXS`，MTP `k=1`（`a=1.65`） | 全词表 `Q8_0`（`0.54 GB`） | `245` | `227` | `181` | `143` |
| Unsloth `IQ3_XXS`，MTP `k=2`（`a=2.20`） | 全词表 `Q8_0`（`0.54 GB`） | `256` | `241` | `201` | `164` |
| Unsloth `IQ3_XXS`，MTP `k=3`（`a=2.60`） | 全词表 `Q8_0`（`0.54 GB`） | `249` | `237` | `203` | `171` |
| Unsloth `IQ3_XXS`，MTP `k=2`（`a=2.20`） | 裁剪加 Q4（估算 `~0.09 GB`） | `314` | `292` | `235` | `186` |
| **`GSQ-RCO-IQ3_XXS`，无投机估算（`a=1.0`）** | 无 | **`~247`** | **`~220`** | **`~156`** | **`~113`** |

天花板模型直接预言了实验中的两个关键现象。第一，使用未裁剪的 `Q8_0` 草稿头时，`0.54 GB` 的草稿 LM Head 占单步草稿访存的 85%，因此把 `--spec` 盲目拉到 4 会导致净降速（Round 2 实测验证为 `−18.0%`）。第二，`GSQ-RCO-IQ3_XXS` 通过缩减稠密投影与路由专家体积，使基础单 token 访存降低约 16%，同时把 MTP 压缩至 `Q4_K` `540 MiB`，为路线 A 带来了带宽与显存双重收益。

### 并发解码 `c2` 与 Prefill 实用上限

- **双并发 `c2` 聚合解码上限**（Unsloth `IQ3_XXS`，修正 `ceiling.py` 第 25 行重复乘 `n` 系数后）：无投机在 `4K / 32K / 128K / 256K` 下分别约为 `352 / 296 / 192 / 131 tok/s`；带轻量草稿（`k=2, a=2.2`）在 `4K / 32K` 下约为 `449 / 404 tok/s`。
- **Prefill 实用上限**（按 `115 TFLOPS` FP16 Tensor Core 的 50% MFU 即 `57.5 TFLOPS` 估算）：`4K` 约 `8,665 tok/s`、`32K` 约 `6,400 tok/s`、`128K` 约 `3,375 tok/s`、`256K` 约 `2,070 tok/s`。短上下文受量化反量化与 256 专家小批量行宽限制，实测远低于密集 FP16 算力上限；在 `235K` 超长上下文下注意力计算占主导，路线 A 实测达到 `2,217.8 tok/s`，基本贴近实用上限。
