# Thor / 算力舱推理

[本地推理总览](../README.md) ·
[Thor 系统与固件](../../inventory/guanggu/thor/system.md) ·
[Thor 硬件性能基线](../../inventory/guanggu/thor/hardware-profile.md)

设备为 Jetson AGX Thor T5000（`GB10B` / `sm_110`，128 GiB LPDDR5X 统一内存）。自 2026-12 起，Thor 推理规划与调优按 `sybil-solutions/inference-optimisation-skill`（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）的「硬件实测基线 → `THEORY.md` 天花板建模 → 单变量受控实验」流程推进；此前的历史文档统一收归 [`legacy/`](legacy/)。后续无论是自建部署，还是对照懒猫微服官方 AI Pod 应用做的部署测试，均须先经过该 skill 测试后再记录数据。

## 当前主线（基于 `inference-optimisation-skill`）

- **设备硬件基线（模型无关）**：[hardware-profile.md](../../inventory/guanggu/thor/hardware-profile.md)（`120W` 与 `MAXN` 下的真实显存带宽、CPU 带宽、BF16/FP8/MXFP8/NVFP4 GEMM 稳态算力与 NVMe I/O 基线）
- **Muse-Glimmer-1.5-30B**：
  - [生产运行基线（Basalt v0.11.0 sm_110）](muse-glimmer-1.5-30b/experiments.md)（NVFP4 原生 `cuBLASLt` 快路径、`c1`/`c4`/`c8` 实测、巡检验证与 Tailscale PMTU 保护）
  - [Basalt v0.12.0 去拒答适配器实测记录](muse-glimmer-1.5-30b/adapters-v0.12.0.md)（`sm_110` 变基验证、`alesha-pro` 残差投影 vs `grumd0` / `AtomicChat` LoRA 交错 A/B、跨别名缓存共享与老模型 ID 兼容回落）
- **Qwen3.8-Flash-Next**：
  - [理论天花板与检查点分析](qwen3.8-flash-next/theory.md)（精准张量清点、Decode/Prefill/内存天花板、`TensorFold v1.4.2` 二进制 SM110 核查、A5B vs 未剪枝 A6B 路线对比）
  - [受控实验记录](qwen3.8-flash-next/experiments.md)（基线标定、引擎版本、并发扩展、量化/权重杠杆与视觉路径验证）

---

## 历史文档归档（`legacy/`，未采用当前 `inference-optimisation-skill` 流程）

以下文档保留供历史溯源与对照，不代表当前生产配置或推荐路径：

- **旧版生产运维与 SGLang 故障记录**：
  - [Thor 推理运维](legacy/thor-inference.md)（[英文原版](legacy/thor-inference_en.md)）· [旧入口](legacy/operations.md)
  - [SGLang 取消修复](legacy/thor-sglang-abort-fix.md)（[英文原版](legacy/thor-sglang-abort-fix_en.md)）
- **旧版引擎与算子探测**：[引擎记录](legacy/engine/README.md) · [基准夹具](legacy/benchmark/fixtures.json)
- **旧版模型实验**：

| 模型 | 记录 | 范围 |
| --- | --- | --- |
| Qwen3.8-27B 概览与自建 SGLang | [概览](legacy/model/qwen3.8-27b/README.md) · [SGLang 调优](legacy/model/qwen3.8-27b/sglang.md) · [原版 NVFP4](legacy/model/qwen3.8-27b/original.md) · [Huihui](legacy/model/qwen3.8-27b/huihui.md) | 早期 DFlash2 K16、YaRN、FA4/Triton 对照 |
| Qwen3.8-27B 懒猫官方应用 | [官方部署与基准测试](../../inventory/guanggu/lcmd/thor-apps/qwen3.8-27b.md) | 厂商预构建算力舱运行时记录 |
| Qwen3.8 Flash Next 旧版 SGLang/vLLM | [部署与性能](legacy/model/qwen3.8-flash-next/original.md) · [未审查版调研](legacy/model/qwen3.8-flash-next/uncensored-swap-survey.md) | 早期 vLLM SM110 修复、SGLang G1/MTP、BF16 vs FP32 GDN state 数值漂移机制 |
| Qwen3.8 Flash Next 懒猫官方应用 | [官方部署与基准测试](../../inventory/guanggu/lcmd/thor-apps/qwen3.8-flash-next.md) | 厂商预构建算力舱运行时记录 |
| MiniMax H3 VDN FP8 | [官方部署与基准测试](../../inventory/guanggu/lcmd/thor-apps/minimax-h3.md) | 懒猫应用计时矩阵 |
| DeepSeek-v4 Flash | [可行性评估](legacy/model/deepseek-v4-flash.md) | 早期容量与架构约束分析 |

### 厂商公布的性能快照（历史参考）

来源为用户提供的“懒猫 AI 算力舱”产品页快照（2026-09-13，非本地受控实测）：

| 宣传模型 | 硬件 | 单路解码 | 并发解码 | 预填充 | 首字延迟（TTFT） | 最大上下文 |
| --- | --- | --- | --- | --- | --- | --- |
| Qwen 3.8 27B | 1 × Thor T5000 | 49–135 TPS | 8 并发：182–423 TPS | 2133 TPS | 5K：2.49 s | 900K |
| Qwen 3.8 Flash Next 未审查版 | 1 × Thor T5000 | 59–116 TPS | 8 并发：108–313 TPS | 2589 TPS | 5K：2.5 s | 320K |
| GLM 5.3 Flash | 2 × Thor T5000 | 18 TPS | 16 并发：90 TPS | 4K：698 TPS | 4K：5.89 s | 1M |
| DeepSeek V4 Flash Vision 未审查版 | 2 × Thor T5000 | 37.40–39.29 TPS | 8 并发：122.01–124.53 TPS | 4K：674.70 TPS（18K）/ 268.87 TPS（1M） | 5K：7.22–7.25 s | 1M |
