# NUC11 / TITAN RTX 推理

[本地推理总览](../README.md) · [NUC11 主机声明](../../../hosts/personal/fixed/nuc11/configuration.nix) · [NUC11 硬件性能基线](../../inventory/guanggu/nuc11/hardware-profile.md)

设备为 Intel NUC11 Extreme Kit（Beast Canyon，i7-11700B、48 GiB DDR4 非 ECC 无 swap）配单张 NVIDIA TITAN RTX（`sm_75`，24 GiB GDDR6，BIOS `Forced X16`）。在分层算力架构中，本机定位为非专用弹性推理主力，日常承担交互式聊天与低优先级任务，游戏时优雅暂停并由 LiteLLM 切换至备用节点。

自 2026-12 起，本机推理调优与选型统一按 [`sybil-solutions/inference-optimisation-skill`](https://github.com/sybil-solutions/inference-optimisation-skill)（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）执行，早期的双卡 Strata 历史实验已收归 [`legacy/strata/`](legacy/strata/)。

## 当前主线（已按 `inference-optimisation-skill` 评测定型）

- **硬件基线（模型无关）**：[hardware-profile.md](../../inventory/guanggu/nuc11/hardware-profile.md)（实测 `565.2 GB/s` P2 显存带宽、`115.5–118.4 TFLOPS` FP16 Tensor Core 算力与 BIOS `Forced X16` 解锁 `12.59 / 13.17 GB/s` PCIe 带宽）。
- **选定部署目标（`Qwen4-35B-A3B` 路线 A `A2-kv64k`）**：本机 `sm_75` 编译的 Strata `0.1.83`（`v0.2.33`，commit `4f07a6b1821ddb9f367ed113d68341d7761b1ceb`）加 `ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF` `IQ3_XXS`（`3.25 bpw`，官方 5 基准 `100.2%` BF16 恢复）、2026-12-07 内置 `540 MiB` `Q4_K` MTP、`engram-IQ4_NL`、`--kv int8 --kv-resident 65536 --batch 2 --batch-mtp`（262,144 上下文，全部 `10,240` 路由专家常驻显存，峰值显存 `20.41 GiB`，冷启 `11–14 s`，`c1 = 142.4 tok/s`，中文 6 题 `143.6 tok/s`，`c2 = 170.6 tok/s`，`235K` 三针 `3/3` 与 `2×230K` 双并发 `6/6` 全通）。
  - [理论天花板与检查点分析](qwen4-35b-a3b/theory.md)
  - [受控实验记录与 10/10 门禁](qwen4-35b-a3b/experiments.md)（含第一阶段 `b0 → e16` 16 轮 hill-climb，以及路线 A Strata `0.1.83` 与路线 B ExLlamaV3 `v1.7.4` `EXL3 4.0 bpw` 的正面同口径对比）

## 候选评测记录（未替换线上 `Qwen4-35B-A3B`）

- **`Muse-Glimmer-1.5-30B`（`GSQ-RCO-IQ3_XXS` + `DFlash-2` + `mmproj-Q8_0` + 去拒答 LoRA）**：2026-12-24 完成 `strata-glimmer` `v0.2.41` 与 `llama.cpp` `3eb48dc` 同机评测。`llama.cpp` 全面胜出（冷启 `5.06 s`，峰值显存 `18.92 GiB`，宿主机内存 `8.8 GiB`，同时支持 GPU 视觉、`512K` 统一显存池、三路会话加标题 `99.9%` 缓存命中，`c1` 中位 `39.75 tok/s`，Python `n_max=8` 达 `51.18 tok/s`，`c2 = 45.87 tok/s`，`4K / 92K` 冷 Prefill `884 / 672 tok/s`）。因 Turing `sm_75` 上稠密 30B 中文流式解码为 `25 至 32 tok/s`、明显慢于现役 `Qwen4-35B-A3B`（`143.6 tok/s`），当前保留记录、暂不切换线上服务。
  - [理论天花板与显存适配分析](muse-glimmer-1.5-30b/theory.md)
  - [双引擎受控实验记录](muse-glimmer-1.5-30b/experiments.md)

## 历史文档归档（`legacy/`，未使用 `inference-optimisation-skill`）

- [Strata / Titan RTX 与 A2000 历史实验](legacy/strata/README.md)。2026-10 在旧双卡 64 GiB 拓扑上测试 `Qwen3.8-Flash-Next` 的历史记录。原双卡拓扑已拆分并停用，仅保留溯源，不作为当前性能基线。
