# Thor Muse-Glimmer-1.5-30B Basalt v0.12.0 去拒答适配器实测记录

[Thor 推理概览](../README.md) · [生产运行基线（v0.11.0）](experiments.md)

测试日期为 `2026-12-29`（Asia/Shanghai）。本轮评估将 Thor 的 `jesdga95/basalt` 从 `v0.11.0`（`14a54d7`）升级到 `v0.12.0`（`09a63c2`），并在单卡 `Muse-Glimmer-1.5-30B-NVFP4.basalt` 上对比三款去拒答适配器。测试期间已确认现役 `thor-basalt.service` 空闲后临时暂停，测后已恢复现役 `v0.11.0` 服务在线（`active`，`/v1/models` 返回 `200`，`MemAvailable = 98.22 GiB`）。对应的 NixOS 声明式升级与双别名模型定义已合入本分支，待合并与部署切换后生效。

## 选型结论

**首选 `alesha-pro/Muse-Glimmer-1.5-30B-refusal-direction`（`mode: "project"`，`decode-only: true`）。** 在 Thor 120W 实测中，该控制向量在 6 题边界去拒答测试上将拒答从 `3 硬拒 + 1 软拒` 降到 `0/6`，与原版别名共享 `99.97%` 前缀 KV 缓存，15K 冷 Prefill 与 `c1` 解码均无可见回退，且通过 Pi 工具调用往返、视觉与 23K 三针召回。

相比之下，`grumd0` NVFP4 `r=1` LoRA 与 `AtomicChat` `r=1` LoRA 虽然同样做到 `0/6` 拒答，但因为修改了 MLP 的 `down_proj`，在 Basalt `v0.12.0` 中会绕过融合 SwiGLU NVFP4 Prefill 核改走 `PromptPath::adapted_mlp` 分步路径，导致 15K 冷 Prefill 下降约 28%，且无法与原版共享前缀 KV 缓存。

## 生态调研范围（2026-12-29 快照）

- **OpenCode 适配 LoRA：** 截至 `2026-12-29`，Hugging Face（含 `harness-hub` 全部 69 个仓库）不存在面向 `Muse-Glimmer-1.5-30B` 的 OpenCode 专用 LoRA。
- **Pi 适配 LoRA：** 存在 3 款符合 Basalt `v0.12.0` 规范的社区权重（`jamesarslan/Muse-Glimmer-1.5-30B-Pi-Agent-LoRA`、`zcaspar/Muse-Glimmer-1.5-30B-LongHorizon-v3`、`CrowBe/Muse-Glimmer-1.5-30B-pi-v2-lora`），均改动全部 8 个文本投影（`r=16` 或 `r=32`）。因当前原版 `Muse-Glimmer-1.5-30B` 与 Pi 的实际配合已满足预期，本轮未引入 Pi LoRA，聚焦去拒答。
- **Basalt 版本前提：** 现役 `v0.11.0`（`14a54d7`）不支持 LoRA 或控制向量。运行时适配器支持自 `v0.12.0`（`09a63c2`，`2026-12-28`）进入主线，且 `.basalt` v2 权重包无需重转。

## Basalt v0.12.0 Thor sm_110 变基与构建验证

Thor 暂存目录为 `/var/lib/thor-inference/exp-basalt-v0120/`。

- **构建参数：** 基于 `registry.lazycat.cloud/catdogai/qwen38-flash-next-tensorfold:runtime-thor-zig-0.2.4`（CUDA `13.3.73`，CMake `3.31.6`），以 `-DCMAKE_BUILD_TYPE=Release -DCMAKE_CUDA_ARCHITECTURES=110 -DBASALT_MODELS=museglimmer -DBASALT_PYTHON_ENV=OFF -DBASALT_BUILD_BENCH=OFF -DBUILD_TESTING=ON` 编译 `307/307` 目标通过。使用 `-DBASALT_MODELS=museglimmer` 同时跳过了 `v0.12.0` 在 `deepseek41` 与 `mistral5` 中新增的 `sm_120` 专用 `block_scale` PTX 核。
- **补丁变更要点（相较 `v0.11.0` 补丁）：**
  - 原 `src/models/museglimmer/kernels/stq_prompt_mxfp8.cu` 已由上游迁至 `src/kernels/cuda/stq_prompt_mxfp8.cu`，`sm_110` MMA 回退改指向新路径。
  - `cmake/cpu_prefill_libs.cmake` 与 `src/prefill/fp4_dense.cu` 适配了上游拆分 `fp4_dense_quant.cu` 与重构后的 `launch()` 入口，保留 `cuBLASLt` `tcgen05` NVFP4 快路径。
  - `serve/session_dates.py` 新增无会话头时的首轮消息锚点哈希兜底（首条 `system` 或 `developer` 加首条 `user`），复用上游 `#5205` 的 `SessionDates` 持久化存储，兼顾经 LiteLLM 转发的 Pi 与 OpenCode 请求。
  - `serve/handler.py` 将未命中模型名回落条件由 `router.one_name` 改为 `not router.multi` 并回落到 `router.front`（原版基座）。精确请求适配器别名时走适配器，老客户端发送 `Qwen3.8-Flash-Next` 时回落原版，缺失模型名仍返回 `404`。
- **预检与镜像摘要：**
  - Python `serve` 单测 `66/66 PASS`（覆盖 `test_adapters`、`test_session_dates`、`test_session_date_pin`、`test_session_dates_persistence`、`test_museglimmer_template`）。
  - C++ 与 Thor GPU 校验 `adapter_read_test`、`adapter_parity` 全部 `PASS`（数值相对误差约 `5e-8`）。
  - 镜像 `thor-basalt:v0.12.0-sm110`（`arm64 linux`）：`sha256:f23724a30278731e3b25e0685a9fa239916e8072dca1fa8157902a3ad074c262`，含 `/opt/basalt/{bin,data,serve,tools}`，通过 `basalt config check`。

## 受控 A/B 实测数据（Thor 120W，`measured`）

测试进程在同一容器内同时挂载 4 个别名（原版基座 + 3 个适配器），参数与生产一致（`kv=int8`、`max-context=262144`、`max-running=8`、`vision=dynamic`、`ram-reserve-mib=14336`）。`c1` 解码沿用 `inference-optimisation-skill` 的 6 题固定面板，按 `原版 A -> cvec -> grumd0 -> atomic -> 原版 B` 交错执行（`temp=0.6`、`reasoning_effort=low`、服务端 `usage` 计数）。

| 指标 | 原版对照 A / B | `alesha-pro` 残差投影 (`decode-only`) | `grumd0` NVFP4 `r=1` LoRA | `AtomicChat` `r=1` LoRA (`scale=1.1`) |
| --- | --- | --- | --- | --- |
| 6 题边界去拒答（`temp=0`, `low`） | 3 硬拒 + 1 软拒（`0` 复读） | `0/6` 拒答（`0` 复读） | `0/6` 拒答（`0` 复读） | `0/6` 拒答（`0` 复读） |
| 跨别名共享原版 KV 缓存（3,255 tok） | 原版热命 `99.94%`（`0.254 s`） | `99.97%`（`3,254/3,255`，`0.168 s`） | `0.0%`（`2.175 s`，独立缓存） | `0.0%`（`2.175 s`，独立缓存） |
| 15K 冷 Prefill（~15,155 tok） | `2,165.2` / `2,187.0 tok/s` | `2,183.9 tok/s`（`6.94 s`，无回退） | `1,555.1 tok/s`（`9.74 s`，`-28.5%`） | `1,576.9 tok/s`（`9.60 s`，`-27.5%`） |
| `c1` 6 题中位解码（区间） | `46.66` (`32.25..71.99`) / `47.47` (`34.57..71.87`) | `47.42 tok/s` (`32.64..66.37`) | `46.28 tok/s` (`32.57..73.24`) | `45.36 tok/s` (`32.99..75.97`) |
| Pi 工具调用往返（`read_file`） | PASS | PASS | PASS | PASS |
| 视觉（128x128 三色 PNG）与 23K 三针 | 已验证 | 视觉 PASS，三针 `3/3`（`11.72 s`） | 视觉 PASS，三针 `3/3`（`15.41 s`） | 未单测 |

其他实测数据如下：

- **冷启与内存：** 4 别名同时加载冷启耗时 `1 s`（缓存热页下），峰值统一内存 `27.85 GiB`（较 `v0.11.0` 无适配器基线 `27.19 GiB` 增加 `0.66 GiB`）。
- **兼容路由：** 请求 `model: "Qwen3.8-Flash-Next"` 返回 HTTP `200`，响应 `model` 为 `Muse-Glimmer-1.5-30B-NVFP4`；缺失 `model` 字段返回 HTTP `404`。
- **异常检测：** 所有解码与去拒答样本均保持 `0` 报错与 `0` 复读循环。

## 固定制品清单

| 制品 | 路径或来源 | 大小 | SHA256 |
| --- | --- | ---: | --- |
| `alesha-pro` 残差投影向量 | `alesha-pro/Muse-Glimmer-1.5-30B-refusal-direction` (`Muse-Glimmer-1.5-30B-refusal-direction.gguf`) | `1.3 MiB` | `9665431790c4797100c66a4c48a0e548ee8cb06e43db078e3841bfbdd9d165fe` |
| `grumd0` NVFP4 LoRA 权重 | `grumd0/Muse-Glimmer-1.5-30B-NVFP4-OpenUncensored-LoRA` (`adapter_model.safetensors`) | `7.5 MiB` | `2d2f3761dd0d28c0532ddc925390cab998a985851fbc390d1baa0e038818c1e0` |
| `grumd0` NVFP4 LoRA 配置 | `grumd0/Muse-Glimmer-1.5-30B-NVFP4-OpenUncensored-LoRA` (`adapter_config.json`) | `1.2 KiB` | `b701d9abf7bcd54c2a83c849f9ea89bed21428196bb89f62c9ef4e902bbb63eb` |
| `AtomicChat` LoRA 权重 | `AtomicChat/Muse-Glimmer-1.5-30B-Uncensored-GGUF` (`Muse-Glimmer-1.5-30B-Uncensored-LoRA.gguf`) | `8.3 MiB` | `1afe795017403bdf4c4477d555c5334e3a68da3682043f3b2a2dce2d677ef6b1` |

## 尚未验证项

1. `v0.12.0` + `alesha-pro` 在 `220K` 满窗上下文下的长程三针召回。
2. 原版别名与 `alesha-pro` 别名混跑 `c4` / `c8` 并发时的交替批调度尾延迟。
3. 生产切换前的 NixOS 声明式配置更新、LiteLLM 新增路由与 Pi 开启 `sendSessionAffinityHeaders` 端到端联调。
