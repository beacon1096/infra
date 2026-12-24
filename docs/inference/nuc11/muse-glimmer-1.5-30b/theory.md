# Muse-Glimmer-1.5-30B on NUC11 TITAN RTX (`sm_75`) 理论天花板与显存适配分析

[NUC11 推理概览](../README.md) · [受控实验记录](experiments.md) · [NUC11 硬件基线](../../../inventory/guanggu/nuc11/hardware-profile.md)

本文按 [`sybil-solutions/inference-optimisation-skill`](https://github.com/sybil-solutions/inference-optimisation-skill)（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）计算 `Muse-Glimmer-1.5-30B` 在 NUC11 TITAN RTX 上的物理天花板。硬件常数取自 [hardware-profile.md](../../../inventory/guanggu/nuc11/hardware-profile.md)，模型参数与张量体积核验自 Hugging Face `config.json`、`model.safetensors.index.json` 与 NUC11 盘上 GGUF 文件头。

## 硬件物理常数

| 参数 | 实测值 | 说明 |
| --- | ---: | --- |
| GPU 架构与显存 | NVIDIA TITAN RTX（`sm_75`，24 GiB GDDR6） | 支持 FP16、INT8、INT4 Tensor Core，无原生 BF16、FP8 或 FP4 单元 |
| 显存带宽（`DtoD 512 MiB`） | **`565.2 GB/s`** | CUDA P2 状态锁在 `6,500 MHz`，作为解码带宽分母 |
| FP16 Tensor Core 稳态算力 | **`115.45 至 118.44 TFLOPS`** | 50% MFU 实用 Prefill 算力上限 **`57.8 TFLOPS`** |
| PCIe 带宽（Pinned `256 MiB`） | **`12.59 / 13.17 GB/s`**（`Forced X16`） | 仅占显存带宽的 `2.2%`，活动权重与热 KV 必须驻留显存 |
| 宿主机内存与安全预算 | `46.6 GiB`（无 swap） | 显存安全红线 `<= 23.5 GiB`，宿主机 RSS 红线 `<= 36 GiB` |

## 模型结构与精确字节账

`Muse-Glimmer-1.5-30B` 是 Meta 发布的稠密多模态因果模型（`model_type: muse_glimmer`），去拒答变体（如 `OpenUncensored` 与 `AtomicChat`）采用 rank-1 方向消融，拓扑结构与原版完全一致。

| 模块 | 精确结构与参数量 | BF16 体积 | `ISTA-DASLab GSQ-RCO-IQ3_XXS`（实测文件头） | 说明 |
| --- | --- | ---: | ---: | --- |
| 52 层稠密解码器 | `hidden_size=6656`, `intermediate_size=19968`, `32 Q / 2 KV`, `head_dim=128`, 门控注意力 `gate_proj`（`25.16B`） | `50.32 GB` | `~8.42 GiB`（混合 `IQ1_M` 到 `Q8_0`） | 每步解码全量读取 |
| Target `lm_head` | `202,048 × 6656`（`1.345B`，不共享嵌入） | `2.69 GB` | `~0.83 GiB`（`IQ4_XS`） | 每步解码全量读取 |
| `token_embd` | `202,048 × 6656`（`1.345B`） | `2.69 GB` | **`2.50 GiB`**（`BF16`） | 单行查表，可放主机内存不占显存（`llama.cpp` 传 `-ot "token_embd.weight=CPU"`） |
| 视觉塔 ViT-G/14 | 50 层视觉编码器加投影器（`1.92B`） | `3.85 GB` | 独立 `mmproj-Q8_0.gguf`（`2.055 GB` / `1.91 GiB`） | 可常驻 GPU 或放 CPU 编码 |
| `DFlash-2` 草稿模型 | 5 层滑动窗口网络，`block_size=16`，共享目标 `lm_head`（`2.77B`） | `5.54 GB` | 独立 `dflash-Q4_K.gguf`（`1.884 GB` / `1.75 GiB`） | 一次前向并行产出多 token 候选，验证步复用目标权重 |
| **解码每 token 激活线性参数** | **`26.51B`**（不含 `token_embd` 查表） | `53.01 GB` | **GPU 权重合计 `9.25 GiB`**（约 `9.94 GB`） | 与 `AtomicChat IQ3_S_RCO`（总文件 `10.65 GB`）GPU 读量接近 |

### KV Cache 与三路会话显存账

52 层解码器按 3:1 交替排布，包含 **39 层 `2,048` 滑动窗口注意力**与 **13 层全局全注意力（NoPE）**，只有这 13 层随上下文增长，且无 GDN 递推状态。

| KV 精度 | 全局 13 层每 token 字节 | 单流 `256K`（`262,144`）全局 KV | 39 层滑动窗口固定开销（每槽） | 24 GiB TITAN RTX 适配结论 |
| --- | ---: | ---: | ---: | --- |
| `fp16` / `bf16` | `13,312 B` | `3.25 GiB`（`3.49 GB`） | `78 MiB` | 可装双流，但压缩视觉与多槽余量 |
| **`q8_0` / `int8`** | **`7,072 B`**（含 scale） | **`1.73 GiB`**（`1.85 GB`） | **`43 MiB`** | **最佳平衡**：`512K` 统一显存池仅 `3.46 GiB`，可与 GPU 视觉、DFlash-2 和三槽并存 |
| `q4_0` | `3,744 B` | `0.91 GiB`（`0.98 GB`） | `23 MiB` | 仅当改用 `16.94 GB` `Q4_K_M` 且需超长多流时使用 |

按 `23.5 GiB` 安全红线核账，在 `GSQ-RCO-IQ3_XXS`（`token_embd` 驻留主机内存，GPU 权重 `9.25 GiB`）下，叠加 `DFlash-2 Q4_K`（`1.75 GiB`）、GPU 视觉 `mmproj-Q8_0`（`1.91 GiB`）和运行时缓冲（约 `2.5 GiB`）后仅占约 `15.4 GiB`，仍留出约 **`8.0 GiB`** 给共享分页 KV 池。**视觉与多槽并发（覆盖双路长会话加第三路标题生成缓存）在 24 GiB 显存内可同时启用，不是单选题。**

## Decode 与 Prefill 理论天花板（`ceiling.py`）

下表以 NUC11 实测 `565.2 GB/s` 带宽与 `115.5 TFLOPS` FP16 算力（`50%` MFU）运行 `scripts/ceiling.py` 得到。`DFlash-2` 按每轮 1 次草稿前向（`1.65 GB` 权重加 `0.85 GB` 共享 `lm_head`）加 1 次目标验证建模，并修正 `ceiling.py` 第 25 行并发重复乘 `n` 的系数。

### 单流解码 `c1` 理论上限（单位 `tok/s`）

| 量化与 GPU 权重读量 | 模式与假设接受长度 `a` | `4K` | `32K` | `128K` | `256K` |
| --- | --- | ---: | ---: | ---: | ---: |
| `GSQ-RCO-IQ3_XXS` / `IQ3_S_RCO`（`~10.0 GB` GPU，`q8_0` KV） | 无投机（`a=1.0`） | `56` | `55` | `52` | `48` |
| 同上 | `DFlash-2` 散文或中文（`a=2.5`） | `113` | `111` | `105` | `98` |
| 同上 | `DFlash-2` 混合 Agent（`a=4.0`） | `180` | `178` | `168` | `158` |
| 同上 | `DFlash-2` 结构化代码（`a=6.5`） | `293` | `289` | `274` | `256` |
| `Q4_K_M`（`~16.2 GB` GPU，`q8_0` KV） | 无投机（`a=1.0`） | `35` | `34` | `33` | `31` |
| 同上 | `DFlash-2` 混合 Agent（`a=4.0`） | `119` | `118` | `114` | `109` |

### 并发解码与 Prefill 实用上限

- **并发解码聚合上限（`GSQ-RCO-IQ3_XXS`, `32K`, `q8_0` KV）。** 稠密模型每步对所有并发流只读一次权重。无投机在 `c=2 / c=4` 下理论聚合上限分别为 `108 / 207 tok/s`；带 `DFlash-2`（`a=3.5`）理论上限为 `305 / 589 tok/s`（实际受限于 Turing 反量化算力与草稿验证长度）。
- **Prefill 实用上限（`50%` MFU = `57.8 TFLOPS`，线性项 `53.0 GFLOPs/tok` 加 13 层全注意力二次项）。** `4K` 约 **`1,080 tok/s`**、`32K` 约 **`1,022 tok/s`**、`128K` 约 **`862 tok/s`**、`256K` 约 **`714 tok/s`**。由于 30B 稠密激活参数是 `Qwen4-35B-A3B` 的 `8.8` 倍，NUC11 上长文本首次冷导入必然慢于 MoE 模型，使用体验高度依赖多会话前缀缓存命中率。

## OpenEvals 榜单参考与 NUC9 排除说明

以下能力分与每题输出长度于 2026-12-24 实时采集自 `OpenEvals/local-llm-leaderboard`（`index.json` 与 `results.json`，Pi harness 下 DeepSWE-113 与 Terminal-Bench 2.1 均值）。

| 榜单排名 | 模型与量化 | Index（95% CI） | 文件体积 | 每题平均输出 token |
| ---: | --- | ---: | ---: | ---: |
| #6 | `Muse-Glimmer-1.5-30B Q8_0`（原版） | `74.95`（69.5 至 80.3） | `29.61 GB` | `48.4K` |
| #8 | `Muse-Glimmer-1.5-30B NVFP4`（原版） | `72.35`（66.5 至 78.1） | `16.36 GB` | `50.9K` |
| #12 | `Muse-Glimmer-1.5-30B Uncensored IQ3_S_RCO` | `70.35`（63.9 至 76.4） | `10.65 GB` | `39.6K` |
| #13 | `Muse-Glimmer-1.5-30B Uncensored Q4_K_M` | `70.05`（63.6 至 76.2） | `16.94 GB` | `36.8K` |
| #16 | `Qwen3.8-Flash-Next UD-Q4_K_XL` | `68.45`（62.6 至 74.3） | `111.33 GB` | `86.7K` |
| #29 | `Qwen4-35B-A3B GSQ-RCO IQ3_XXS`（NUC 现役） | `60.35`（54.0 至 66.7） | `56.50 GB` | `113.2K` |
| #58 / #69 | `Muse-Glimmer-1.5-30B Uncensored IQ2_XXS_S / IQ2_XXS` | `44.40 / 5.15` | `7.95 / 7.96 GB` | 未收录 |

- **量化选型边界。** `IQ3_S_RCO`（`10.65 GB`，`70.35`）与 `Q4_K_M`（`16.94 GB`，`70.05`）得分持平但显存少占 `6 GB`；降到 `IQ2` 以下出现严重掉分断崖。
- **NUC9（RTX A2000 12GB ECC，可用显存 `10.87 GiB`，`225.2 GB/s`）直接排除。** `GSQ-RCO-IQ3_XXS` 单目标权重已占 `9.25 GiB` 显存，装不下 `1.75 GiB` `DFlash-2` 草稿和 `256K` KV；无草稿解码上限仅 `22 tok/s`（实测约 `13 至 16 tok/s`），降到 `IQ2` 又会丧失相对现役 `Qwen4-35B-A3B` 的能力优势。
