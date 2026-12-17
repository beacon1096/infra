# NUC9 / RTX A2000 12GB 推理

[本地推理总览](../README.md) · [NUC9 主机声明](../../../hosts/personal/nuc9/configuration.nix) · [NUC9 硬件性能基线](../../inventory/mobile/nuc9/hardware-profile.md)

设备为 Intel NUC9 vPro（`NUC9VXQNX`，Xeon E-2286M、64 GiB DDR4-2666 ECC、致态 Ti600 1 TB QLC NVMe）配单张 NVIDIA RTX A2000 12GB（`sm_86`，开启 GPU ECC，实测可用显存 `10.87 GiB`）。在分层算力架构中，本机定位为支持 Intel vPro 远程维护的便携无人值守弹性备用节点，保留 GPU 与宿主机双 ECC 以降低维护频率，在 LiteLLM 路由下与 NUC11 组成优先级互补组（两机同时暂停时直接失败，不回退至专用节点或云端）。

自 2026-12 起，本机推理调优与选型统一按 [`sybil-solutions/inference-optimisation-skill`](https://github.com/sybil-solutions/inference-optimisation-skill)（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）执行。

## 当前主线（已按 `inference-optimisation-skill` 评测定型）

- **硬件基线（模型无关）**：[hardware-profile.md](../../inventory/mobile/nuc9/hardware-profile.md)（实测 `225.2 GB/s` P2 显存带宽、`38.38 至 38.70 TFLOPS` FP16/BF16-FP32 累加 Tensor Core 算力、`13.08 / 13.03 GB/s` 满宽 `PCIe Gen3 x16`、`31.82 GB/s` 8 线程 DDR4 ECC 拷贝与 `2.8 / 2.1 GB/s` QLC NVMe 读写）。
- **选定部署目标（`Qwen4-35B-A3B` Strata 双并发 `ST-5`，已通过 10/10 门禁）**：本机 `sm_86-real` 编译的 Strata `0.1.83`（`v0.2.33`）加 `ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF` `IQ3_XXS`（`3.25 bpw`，与 NUC11 共用完全一致的引擎源码与权重）、2026-12-07 内置 `Q4_K` MTP、`engram-IQ4_NL`、`--ple-io ram --kv q4_0 --kv-resident 20480 --batch 2 --batch-mtp`（262,144 上下文，`4,456 / 10,240` 热专家常驻显存，峰值显存 `10.18 至 10.22 GiB`，冷启 `8.1 至 11.0 s`，短文 `c1 = 69.65 tok/s`，中文 6 题 `75.34 tok/s`，双并发 `c2 = 86.96 tok/s` 聚合，`235K` 三针 `3/3` 与 `67.68 tok/s` 解码，`2×123K` 与 `2×230K` 双并发长文 Soak 全 `6/6`，全部 10 项门禁写盘仅 `33.3 MB`，全程 GPU 与内存 ECC `0 CE / 0 UE`）。
  - [理论天花板与显存适配分析](qwen4-35b-a3b/theory.md)
  - [三引擎受控实验记录与 10/10 验收门禁](qwen4-35b-a3b/experiments.md)（包含 `llamAmpere v0.9.0.5`、`Strata 0.1.83` 与 `Magnitude v0.3.36` 的横向对比、`ST-5` 全量 10 项门禁实证与 Ti600 QLC 写放大防护结论）
