# Qwen3.8-Flash-Next on AGX Thor T5000 (`sm_110`) — 受控实验记录

[Thor 推理概览](../README.md) ·
[理论天花板与检查点分析](theory.md) ·
[Thor 硬件基线](../../../inventory/guanggu/thor/hardware-profile.md)

> **实验日期**：2026-12-13
> **方法论与基准工具**：`sybil-solutions/inference-optimisation-skill`（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`），完全采用其原生 `scripts/bench.py`（固定 6 题面板、`temperature=0.6`、`enable_thinking=false`、6 轮中位数、`usage` 计 token、冷 prefill、`LOOP/REQ_FAIL/MEM_CAP` 标志）与 `references/publishing.md` §4 的 6+1 项验收门禁（Load / Chat / Reasoning / Tools 完整往返 / ~85% 满窗口针检索 / 持续解码 / Vision PNG）。
> **硬件与电源条件**：单机 Jetson AGX Thor T5000（`GB10B` / `sm_110`），`NV Power Mode: 120W`，内存护栏红线 `MemAvailable >= 12 GiB`（对应使用上限 `110 GiB`）。
> **受测检查点**：`azampatti/Qwen3.8-Flash-Next-125B-A5B-INT4-AutoRound`（rev `1464274120d3`，`k=5` 路由专家 + GPTQ INT4 `lm_head` + FP8 dense + 49 GB mmap PLE 表 + Vision 塔）。

---

## 1. 一句话总结（Was → Now）

| 指标 | 基线（Exp 0：`0.2.1`, `--parallel 1`, `PS=2`） | 胜出配置（Exp 3c/4：`0.2.4`, `--parallel 8`, `PS=8`） | 变化 | 性质 |
| --- | ---: | ---: | ---: | --- |
| `c1_decode` 中位数（6 题，temp 0.6） | `51.42 tok/s` | **`52.16 tok/s`**（Wave 1 `50.17` / Wave 2 `52.16`） | `+1.4%`（噪声内持平） | 100% 无损（SHA 逐位一致） |
| **`c4_aggregate`**（wall clock） | `54.51 tok/s` | **`104.53–106.57 tok/s`** | **`+92% ~ +95%`（~1.94×）** | 100% 无损 |
| **`c8_aggregate`**（wall clock） | *(受 `--parallel 1` 串行锁死)* | **`156.73–163.83 tok/s`**（中位 `160.3`） | **相对基线 ~2.94×** | 100% 无损 |
| 冷 Prefill `2.8K` (`prefill_4096`) | `864.6 tok/s` | **`1,175.8 tok/s`** | **`+36.0%`** | 100% 无损 |
| 冷 Prefill `21.5K` (`prefill_32768`) | `1,109.6 tok/s` | **`1,186.5 tok/s`** | **`+6.9%`** | 100% 无损 |
| 冷 Prefill `86.1K` / `219.9K` | `1,095.2 tok/s`（`86.1K`） | `1,097.8`（`86.1K`）/ **`929.9 tok/s`**（`219.9K`） | 持平 / 83.9% 满窗实测通过 | 针检索全过 |
| 峰值统一内存（`MemTotal - MemAvailable`） | `85.62 GiB` | **`78.89–81.45 GiB`**（`220K` 后 `83 GiB`） | **降 ~4 GiB**（距红线余 27+ GiB） | — |
| `publishing.md §4` 验收门禁（含 Vision 与 220K 针） | 6/6 *(未跑 220K)* | **7/7 全通过** | — | — |

---

## 2. 实验台账（单变量 Hill-Climb，按顺序记录全部正/负结果）

> 说明：`bench.py` 的 `prefill_4096` / `prefill_32768` / `--long 131072` 均以服务端真实 `prompt_tokens` 计速（对应 `2,799` / `21,533` / `86,101` 真实 token，全部确认 `cached=0`）。`flags` 在全部成功运行中均为空（无 `LOOP` / `REQ_FAIL` / `MEM_CAP`）。

| 实验 | 单变量变更 | 性质 | `c1` 中位 | `c4` 聚合 | `c8` 聚合 | Prefill `2.8K` / `21.5K` / `86.1K` | `86.1K` 针 | 峰值内存 | 判定 |
| --- | --- | --- | ---: | ---: | ---: | ---: | :---: | ---: | --- |
| **Exp 0** | 基线：`0.2.1` (`0.6.5`), `--parallel 1`, `PS=2`, Root + Vision | 控制组 | `51.42` | `54.51` | — | `864.6` / `1,109.6` / `1,095.2` | `3/3` | `85.62 GiB` | 基线 |
| **Exp 1a** | 官方 `TensorFold v1.4.2` (`linux-aarch64`) 直接启动 `/model` | 引擎升级 | — | — | — | — | — | — | **硬拒绝（负结果）**：`sm_110 product: qwen4_exp is not qualified; serve Qwen3.8-27B` |
| **Exp 1b** | 镜像 `0.2.1` → **`0.2.4`**（其余完全同 Exp 0） | 无损 | `52.27` | `54.69` | — | `1,065.3` / `1,175.1` / `1,097.8` | `3/3` | `80.74 GiB` | **保留**：6 题与 2048-tok 输出 SHA 100% 逐位一致，prefill `2.8K` +23%、持续解码 `47.58 → 48.90` (+2.8%) |
| **Exp 2** | `--parallel 1` → **`--parallel 8`**（仍 `PS=2`） | 无损 | **`52.60`** | **`106.94`** | `149.76` | `1,179.3` / `1,191.0` / `1,097.7` | `3/3` | `82.87 GiB` | **保留**：`c4` 聚合 **+95.5%**，`c8` 达 `149.8`，单流无损持平（2048-tok `49.84`） |
| **Exp 3a** | 开启 **`TF_FLASHNEXT_INT4AR_FAST=1`**（加载 `/model/fast-fp8`：FP8 HC + FP8 MTP） | **有损** | `53.94` *(4/6 题变慢)* | `106.62` | `146.81` | `1,122.4` / `1,125.0` / `1,040.9` | `3/3` | `82.29 GiB` | **淘汰**：持续解码 `49.84 → 46.39`（单轮 `40.75 → 43.09 ms`，慢 5.7%）、prefill 全降 ~5%、序列池未省（`35.00 → 35.16 GiB`）且改变输出 SHA |
| **Exp 3b** | 退回 Root，开启 **`TF_FLASHNEXT_MTP_Q4=1`**（4-bit MTP 稠密头） | 无损 target | `51.18` | `107.89` | `155.21` | `752.8` / `1,085.0` / `1,053.4` | `3/3` | `82.93 GiB` | **淘汰**：仅量化 10 个稠密矩阵（`168.6 → 53.9 MB`，未量化 5 GB MTP 路由专家），2048-tok 轮数 `1008 → 1043`、持续解码跌至 `47.00`（−5.7%） |
| **Exp 3c** | 退回 Root，**`TF_FLASHNEXT_PRODUCT_STREAMS=2 → 8`** | 无损 | `50.17` *(首波冷态)* | `106.57` | **`163.83`** | `843.9` / `1,048.5` / `1,097.8` | `3/3` | `82.93 GiB` | **保留**：`c8` 聚合 **`149.76 → 163.83`（+9.4%）**，8 条流单流全线上涨（`20.6–39.0 tok/s`），零额外内存 |
| **Exp 3d** | 叠加 **`TF_FLASHNEXT_PREFILL_ROWS=4096`** | 无损 | `51.88` | `106.20` | — | `1,177.0` / `1,198.9` / `1,107.0` | `3/3` | `81.61 GiB` | **淘汰**：虽把内核路径改为 `4096-row` 并多占 `1.43 GiB` 序列池（`35.00 → 33.57 GiB`），但服务调度器仍按 `2,048 tokens` 切片，prefill 增幅 <1% |
| **Exp 4** | **胜出配置二轮复测 + 完整 7/7 门禁**（`0.2.4`, `--parallel 8`, `PS=8`, Root + Vision） | 无损终验 | **`52.16`** | **`104.53`** | **`156.73`** | **`1,175.8` / `1,186.5`** / `929.9` *(220K)* | `220K: 1/1` | `81.45 GiB` *(220K: `83 GiB`)* | **通过终验**：确认 `c1` 无退化、2048-tok SHA 逐位一致、`c8` 稳定在 `157–164 tok/s` |

---

## 3. 关键机理分析（为什么有赢有输）

### 3.1 为什么官方 `TensorFold v1.4.2` 无法直接用于 Thor Flash-Next

- 实机启动 `v1.4.2`（`linux-aarch64` 官方包，确实内置 205/205 个原生 `sm_110` CUBIN）在 `t=2s` 即退出：`tensorfold: sm_110 product: qwen4_exp is not qualified; serve Qwen3.8-27B`。
- 核对上游 `ashhart/TensorFold v1.4.2` 源码 `zig/src/native/cuda_refusal.zig` 与 `zig/cuda_release_refusal_tests.zig` 确认：
  1. 官方预编译二进制在 `sm_110` 上将 `sm110Product()` 硬限定为 **仅允许纯文本 `Qwen3.8-27B` + DFlash2**，无环境变量开关（`TF_EXPERIMENTAL=1` 无效）；
  2. 官方发行版同样在 CUDA 侧硬拒绝 `deepseek_v41`；
  3. `v1.4.2` 的 `qwen4_exp` 族（`capabilities --json`：`['mlx-q4g32', 'modelopt-mixed', 'tfq3', 'exl3', 'modelopt-nvfp4', 'fp8-block128', 'bf16', 'exlr8']`）也已去掉 `gptq-b4`。
- 因此，在官方 `v1.4.2` 解除 `sm_110` 产品门禁或自编源码前，**`runtime-thor-zig-0.2.4` 是当前 Thor 盘上能跑 Flash-Next + Vision + GPTQ/NVFP4 的最新可用原生 Zig 运行时**。

### 3.2 为什么 `fast-fp8`（Exp 3a）在理论上应提速 12%、实测却变慢 5.7%

- 理论预期建立在「FP8 Hyper-Connection 反量化零开销、纯受内存带宽限制」之上；但实测显示在 `0.2.4` 的 `sm_110` 算子实现中，blockwise 128×128 FP8 HC + FP8 MTP 的反量化与核函数调度开销反超了省下的 `0.68 GB/step`，同时引起草稿接受率轻微下滑（2048-token 持续解码 `1008 → 1024` 轮），且加载后序列内存并未增加（`35.00 → 35.16 GiB`）。这是严格执行「先算天花板、再实测验证、不信直觉」避免负优化的典型案例。

### 3.3 剩余与天花板的差距定位

- **Decode (`c=1`)**：实测 2048-token 持续解码（`2.03 tok/round`）单轮耗时 **`40.75 ms`**，对比 [theory.md](theory.md) 计算的单轮物理带宽下界 `32.93 ms`，**已达硬件带宽天花板的 80.8%**，在当前权重与 `0.2.4` 引擎上已高度逼近物理极限；
- **Decode (`c=4 / c=8`)**：开启 `--parallel 8` + `TF_FLASHNEXT_PRODUCT_STREAMS=8` 后聚合吞吐从 `54.51` 升至 **`104.5–106.9` (`c=4`) / `156.7–163.8 tok/s` (`c=8`)**，分别达理论上限（`206 / 273 tok/s`）的 **52% / 59%**；
- **Prefill (`1,100–1,190 tok/s`，`220K` 处 `930 tok/s`)**：距 `chunk=2048` 理论上限 `8,172 tok/s` 仍有较大距离，根因在于当前检查点的路由专家为 **W4A16 GPTQ INT4**（需反量化到 BF16 计算，吃不到 SM110 `tcgen05` 原生 FP4 算力，且 `0.2.4` 服务层 chunk 上限硬锚在 `2048`）。

---

## 4. 胜出配置全套 `publishing.md §4` 验收门禁实证（Exp 4）

| 门禁项 | 结果 | 实测观测 |
| --- | :---: | --- |
| **1. Load** | **PASS** | `96s` ready，`/health` 报告 `status: ok`, `max_batch_size: 8`；`/v1/models` 列出 `Qwen3.8-Flash-Next` |
| **2. Chat** | **PASS** | `finish_reason: stop`，`ttft = 0.129s`，单句准确定义统一内存 |
| **3. Reasoning** | **PASS** | 开启 `enable_thinking: true`，`reasoning_content`（186 字符）与最终 `content`（`3108`）干净分离，`finish: stop` |
| **4. Tools（完整往返）** | **PASS** | 首轮发出合法 `lookup_ticket_token({"ticket_id":"THOR-992"})`；回传 `role: "tool"` 含随机码 `TOOL-MM79EW` 后，终轮准确引用 `**TOOL-MM79EW**` 并 `finish: stop` |
| **5. Context（~84% 满窗口针检索）** | **PASS** | **`219,889` 真实 prompt tokens**（262,144 上限的 **83.9%**），冷 prefill `236.46s`（`929.9 tok/s`），精确召回 85% 深度埋针 `GATE-55AMKLVC`（`rounds=1, accepted=7/7`），测后 `MemAvailable = 39 GiB` |
| **6. Speed（持续无截断解码）** | **PASS** | `2048` completion tokens，无循环（`looping=False`），输出 SHA 与 `0.2.1` 基线逐位一致（`9984c366dfec`，`1008 rounds`, `1039/1355`） |
| **7. Vision（PNG 图像）** | **PASS** | `ttft = 0.228s`，准确识别红/蓝左右分区与中心白块，`finish: stop` |

---

## 5. 环境恢复与后续路线建议

1. **Thor 状态已洁净恢复**：实验结束后已清理全部临时容器与 `/var/lib/thor-inference/tf142-exp`，重启并核验原声明式 `thor-tensorfold.service`、`thor-tensorfold-memwatch`、`thor-fan-control` 均为 `active`，`/health` 返回 `200 ok`，`MemAvailable = 47 GiB`，`NV Power Mode: 120W`。
2. **立即低风险收益（声明式配置升级，100% 无损）**：
   - 将 `thor/tensorfold/run.sh` 镜像摘要由 `0.2.1`（`b7d9544e6dfc...`）切换至已驻留本地的 **`0.2.4`**（`d8a149bd3cbc...`），把 `TF_FLASHNEXT_PRODUCT_STREAMS` 改为 **`8`**，并执行 `nixos-rebuild switch` 让私有配置中早已设好的 `parallel = 8` 真正生效。
   - **立得收益**：`c4` 聚合吞吐 **~1.94×**、`c8` 达 **`157–164 tok/s`**、短 prefill **+36%**，保留完整 `--vision` 且 100% 逐位无损。
3. **中长期路线：恢复未剪枝 A6B（`k=10`）**：
   - **最快可落地（不换引擎，复用 `0.2.4` + 现有 `ple-table/` + 完整 `--vision`）**：`0.2.4` 实查已原生支持 **`top-10` 路由** 与 **`modelopt-nvfp4` / `modelopt-mixed-precision` / `gptq-b4`**，可直接切换为未剪枝 10 专家检查点：
     - **候选 A**：`Saren/Qwen3.8-Flash-Next-W4A16-AutoRound-hybrid`（与现有盘上格式同源，直接复用 49 GB `ple-table/`，恢复完整 10 专家能力 `51.8`，decode 仅慢 ~12–15%）；
     - **候选 B**：`RadixArk/Qwen3.8-Flash-Next-NVFP4`（`modelopt-mixed-precision`，prefill 可走原生 FP4 算子提速，decode 略慢于 INT4）。
   - **更高上限路线（`routed-EXL3 ~3 bpw`，未剪枝 10 专家 + 速度反超 A5B + 省 15 GiB 内存）**：需等待上游 `TensorFold` 正式解除 `sm_110` 对 `qwen4_exp` 的 `sm110Product()` 限制，或自行从开源 `TensorFold v1.4.2` 源码构建并适配视觉依赖（`libturbojpeg.so.0` / `libtfvideo.so`）。
