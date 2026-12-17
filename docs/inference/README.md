# 本地推理

这里记录自部署模型服务的运行约束、选型与实验结果，并按设备组织目录。Agent 如何选择和使用模型见 [Agentic / models](../agentic/models/README.md)，设备硬件、固件和网络事实归入 [inventory](../inventory/README.md)。

## 评测与记录标准

自 2026-12 起，本目录下所有自部署模型的性能测量与调优记录统一参考 [`sybil-solutions/inference-optimisation-skill`](https://github.com/sybil-solutions/inference-optimisation-skill) 执行，固定基线版本如下。

- 仓库：`https://github.com/sybil-solutions/inference-optimisation-skill`
- 固定 revision：`fda968e7fc1996aa23c67139c755fe541c9d4be0`（2026-11-16）

后续数据记录须满足以下两条边界。

- **范围覆盖所有对照对象**。无论是自建部署，还是对照懒猫微服（AI Pod）官方应用做的部署测试，均须先按上述 skill 的硬件基线、天花板建模、受控复测与验收门禁完成测试，再记录性能数据。
- **区分历史未按 skill 测试的记录**。除 [Thor 当前主线](thor/README.md#当前主线基于-inference-optimisation-skill)、[NUC11 当前主线](nuc11/README.md#当前主线已按-inference-optimisation-skill-评测定型) 与 [NUC9 当前主线](nuc9/README.md#当前主线已按-inference-optimisation-skill-评测定型) 之外，本目录其余早于 2026-12 的既有测量与功能验证记录均未使用该 skill，只作历史溯源或运行清单，不作为当前性能基线，也不跨文档直接排名。

## 设备目录

- [Thor / 算力舱](thor/README.md)。专用主力 LLM 与 VLM 节点，当前主线已按 `inference-optimisation-skill` 推进；旧版记录收归 `thor/legacy/`。
- [NUC11 / TITAN RTX](nuc11/README.md)。非专用弹性主力节点（游戏时暂停），已按 `inference-optimisation-skill` 完成 `Qwen4-35B-A3B` 路线 A（Strata `0.1.83` + `GSQ-RCO-IQ3_XXS`）选型与 10/10 门禁；旧双卡 Strata 实验收归 `nuc11/legacy/strata/`。
- [NUC9 / RTX A2000 12GB](nuc9/README.md)。便携无人值守弹性备用节点（保留 GPU 与内存双 ECC、支持 Intel vPro），已按 `inference-optimisation-skill` 完成 `Qwen4-35B-A3B` 三引擎评测并选定 Strata 双并发 `ST-5` 与 10/10 门禁（与 NUC11 统一引擎与权重）。
- [Mac mini M4](mac-mini-m4.md)。专用轻量服务（Embedding、ASR 与 TTS），当前仅完成功能连通验证，尚未按 `inference-optimisation-skill` 采集性能基线。
- [AI 算力设备盘点](ai-compute-inventory.md)。宿主机与 GPU 的历史盘点、供电与容量约束；Thor、NUC11、NUC9 与 Mac mini M4 现状见各自设备目录。
