# Muse-Glimmer-1.5-30B on NUC11 TITAN RTX (`sm_75`) 受控实验记录

[NUC11 推理概览](../README.md) · [理论天花板与显存分析](theory.md) · [NUC11 硬件基线](../../../inventory/guanggu/nuc11/hardware-profile.md)

实验日期为 `2026-12-24`（Asia/Shanghai）。本轮按 [`sybil-solutions/inference-optimisation-skill`](https://github.com/sybil-solutions/inference-optimisation-skill)（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）在 NUC11 上对 `strata-glimmer`（`v0.2.41`）与 `llama.cpp`（`3eb48dc`）进行双引擎同机实测，并验证视觉、三路会话加标题缓存隔离以及去拒答 LoRA。测试期间临时停止 `strata-inference.service`，锁定 CPU governor 为 `performance`、GPU persistence mode 为 `Enabled`；测后均已恢复 `powersave`、`Disabled` 与线上 `Qwen4-35B-A3B` 服务。

**选型阶段性结论。** 在 NUC11 `sm_75` 上，`llama.cpp` 全面胜过 `strata-glimmer`，完整跑通了 `18.9 GiB` 显存内同时承载 `DFlash-2`、GPU 视觉、三路 `99.9%` 缓存隔离和 `8.3 MB` 去拒答 LoRA。但由于 Turing `sm_75` 上稠密 30B 中文流式解码速率落在 `25 至 32 tok/s`（远慢于现役 `Qwen4-35B-A3B` 的 `143.6 tok/s`），本次仅归档实测结果，**暂不替换 NUC11 线上服务**。

## 双引擎与现役基线总览

权重优先取自 ModelScope 直连镜像 `ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF`（`IQ3_XXS` `12.63 GB`、`dflash-Q4_K` `1.88 GB`、`mmproj-Q8_0` `2.06 GB`，零代理流量），另从 Hugging Face `AtomicChat/Muse-Glimmer-1.5-30B-Uncensored-GGUF` 单独拉取 `8.3 MB` 的 `Muse-Glimmer-1.5-30B-Uncensored-LoRA.gguf` 做去拒答单变量对照。`c1` 面板固定为 6 题（中文散文、英文散文、Python、Rust、JSON 结构化、数学推导，`temp=0.6`），所有速率按服务端真实 `usage` 与 `timings` 计数。

| 指标 | `strata-glimmer` `0.1.93`（`v0.2.41`, `75-real`, `--parallel 3`） | **`llama.cpp` `3eb48dc`（`sm_75`, `-np 3 --kv-unified -c 524288`）** | 对照：NUC11 现役 `Qwen4-35B-A3B`（`A2-kv64k`） |
| --- | ---: | ---: | ---: |
| 冷 / 热启动时间 | `9.09 s` | **`5.06 s` / `4.05 s`** | `11.1 至 14.1 s` |
| 峰值显存 / 宿主机已用内存 | `22.64 GiB`（`23,182 MiB`）/ `11 GiB` | **`18.92 GiB`**（`19,378 MiB`，余 `4.6 GiB`）/ **`8.8 GiB`** | `20.41 GiB` / `34 GiB` |
| 无投机单流解码 | `20.01 tok/s`（CLI 4K，占上限 `35.7%`） | **`25.61 ± 0.11 tok/s`**（`llama-bench` 3 轮，占上限 `46%`） | `110.3 tok/s` |
| `c1` 6 题面板中位数（`DFlash-2`） | `35.85 tok/s`（区间 `22.3 至 91.7`） | **`39.75 tok/s`**（区间 `27.53 至 126.27`）<br>加 `8.3 MB` LoRA：**`38.59 tok/s`**（`26.40 至 119.60`） | **`142.41 tok/s`** |
| `c1` 分项（中文 / Python / JSON / 数学） | `22.3 / 38.1 / 73.6 / 91.7` | `n_max=15`：`27.5 / 40.4 / 56.5 / 126.3`<br>`n_max=8`：中文 `25.4` / **Python `51.2`** | 中文 `143.6` |
| `c2` 双并发聚合（Python + 中文） | `32.6 tok/s`（`16.2 + 16.4`） | **`45.87 tok/s`**（`27.29 + 23.12`） | **`170.62 tok/s`** |
| 冷 Prefill（`512` / `4K` / `20K` / `92K`） | 单槽 4K `753`；`p3` `4.9K` `370`；`52K` `215.5` | **`921.8` / `884.4` / `789.7` / `671.8 tok/s`** | `2,276 / 2,521 / 2,393`（126K） |
| 三路缓存隔离（`A -> B -> 标题 C -> A2 / B2`） | **`0%` 命中**（全部重算） | **`99.9%` 命中**（`A2: 0.384 s`, `B2: 0.426 s`） | `99.6%`（`0.104 s`） |
| 长上下文热续写（Turn 2） | 未通过 | **`92K` 命中 `92,047 / 92,069`（`99.98%`），TTFT `0.428 s`** | `235K` TTFT `0.158 s` |
| 视觉 PNG（`256×256` 红蓝白块） | CPU AVX-512 `0 VRAM`，编码 `3.15 s`（TTFT `4.85 s`） | **GPU `mmproj-Q8_0`，TTFT `0.526 s`（总耗时 `1.45 s`），描述准确** | 无视觉 |
| 正确性抽检（Chat / 9K 三针） | 未全跑（因缓存失效中断） | `17*23 = 391`（`65.2 tok/s`）、三针 **`3/3`**（`87.0 tok/s`） | `10/10 PASS` |

## 实验台账与瓶颈归因

### 第一轮：`strata-glimmer` `0.1.93`（`v0.2.41`, `75-real` 编译）

本机使用 CUDA `13.0.88` 单独编译 `-DSTRATA_BUILD_GLIMMER=ON -DCMAKE_CUDA_ARCHITECTURES=75-real`，测试 `--max-context 262144 --kv q8_0 --kv-swa q8_0 --parallel 3` 加 `DFlash-2` 与 `mmproj-Q8_0`。

- **显存共存结论成立。** 引擎在 `21.90 GiB` 设备分配（`23,182 MiB` `nvidia-smi`）内一次性分配了 `12,288` 个 64-token 全局分页（完整 `3 × 262,144` `q8_0` KV 全部常驻显存，`host_mib=0.0`），同时将 `mmproj-Q8_0` 放于主机内存走 CPU AVX-512 编码（占 `0 VRAM`，单图 `3.15 s`）。
- **为何解码与预填充显著低于预期（`--profile` 实测归因）。**
  1. `strata-glimmer` 的手写内核面向 Ampere（`sm_86`）、Ada（`sm_89`）与 Volta（`sm_70`），Turing `sm_75` 落回低效反量化路径：无草稿仅 `20.01 tok/s`（`565.2 GB/s` 带宽上限的 `35.7%`）；`DFlash-2` 单轮草稿仅耗时 `8.47 至 8.63 ms`，目标验证却高达 `97.97 ms`（`k=15`）与 `87.22 ms`（`k=7`），是 RTX 3090 实测 `22.2 ms` 的 `4` 倍以上。
  2. 多槽 `BGEN` 关闭 `DFlash-2`，双并发聚合仅 `32.6 tok/s`，低于单流中位数。
  3. 开启 `--parallel 3` 后剩余显存缩减，导致 `iq_repack` 重排矩阵数由单槽 `208/239`（`9.61 GiB`）降至 `118/239`（`4.67 GiB`），且默认 `--prefill-chunk` 缩到 `256`，使 Prefill 从单槽 `4K` 的 `753 tok/s` 跌至 `4.9K` `370 tok/s` 与 `52.1K` `215.5 tok/s`。
- **三路前缀缓存失效（淘汰主因）。** `p3` 模式下，连紧邻的同会话续写（`A1` `4,944` tok 到 `A2` `4,952` tok）及三路交替（`A -> B -> 标题 C -> A3 / B2`）全部出现 `cached=0` 并整段重算，无法支撑多会话交互。

### 第二轮：`llama.cpp` `3eb48dc`（`sm_75`, `GGML_CUDA_FA_QUANTS="f16-f16;q8_0-q8_0;q4_0-q4_0"`）

1. **原始内核基线（`llama-bench`，3 轮均值，无草稿，`-ot "token_embd.weight=CPU"`）。** `pp512 = 921.80 ± 0.81 tok/s`，`pp4096 = 884.37 ± 3.11 tok/s`（达到 `1,080 tok/s` 实用上限的 `82%`），`tg128 = 25.61 ± 0.11 tok/s`（达到 `56 tok/s` 带宽上限的 `46%`）。剩余解码带宽缺口来自 Turing `sm_75` 上混合 `IQ2_S`/`IQ3_XXS` 查表反量化的指令开销。
2. **三路缓存隔离实证（`-np 3 --kv-unified -c 524288 --kv-unified-per-slot 262144 --cache-ram 8192`）。**
   - 会话 A 冷首轮：`20,324` tok，`25.72 s`（`788.3 tok/s`）。
   - 会话 B 冷首轮：`18,103` tok，`22.86 s`（`791.0 tok/s`）。
   - 标题生成 C：`169` tok，`0.320 s`。
   - 会话 A 二轮：**命中 `20,319 / 20,344`（`99.88%`），TTFT `0.384 s`**。
   - 会话 B 二轮：**命中 `18,098 / 18,124`（`99.86%`），TTFT `0.426 s`**。
   - 长上下文 `92K` 冷首轮 `136.95 s`（`671.8 tok/s`），二轮**命中 `92,047 / 92,069`（`99.98%`），TTFT `0.428 s`**。
3. **草稿长度与去拒答 LoRA 单变量对照。**
   - 挂载 `8.3 MB` `AtomicChat` 去拒答 LoRA（`--lora-scaled ...:1.1`）后，`c1` 6 题中位数从 `39.75` 变为 `38.59 tok/s`（中文 `27.5 -> 32.4`、Python `40.4 -> 40.3`、JSON `56.5 -> 62.1`），处于测量噪声内，无显著额外开销。
   - 将 `--spec-draft-n-max` 从 `15` 降到 `8` 后，Python `512` token 生成从 `40.42` 升至 **`51.18 tok/s`**（草稿接受 `387/982 = 39.4%`）；中文散文受低接受长度（`mean len = 2.18`）限制，落在 `25.37 tok/s`。
4. **模板参数注意事项（实测踩坑）。** 传 `--reasoning off` 并未关闭 `Muse-Glimmer-1.5` 的思考通道，短 `max_tokens` 请求会把输出全部写进 `reasoning_content` 导致 `content` 为空。改传 **`--reasoning-effort low`** 后思考与正文正常分离：数学 `17*23` 返回 `391`（`finish=stop`）、GPU 视觉 `1.45 s` 准确识别红蓝白块、`9K` 三针 `3/3` 原样召回。

## 固定制品清单与未验证项

- **已编译引擎与权重暂存位置（NUC11 实验目录 `/home/beacon/nuc11-glimmer-eval/`，未入 NixOS 声明式配置）。**
  - `llama.cpp` commit `3eb48dc`（`-DCMAKE_CUDA_ARCHITECTURES=75 -DGGML_CUDA=ON -DGGML_CUDA_FA_QUANTS="f16-f16;q8_0-q8_0;q4_0-q4_0" -DGGML_NATIVE=ON`）。
  - `strata-glimmer` `v0.2.41`（commit `b931c30`, `75-real`）。
  - ModelScope 权重：`ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF`（`IQ3_XXS`、`dflash-Q4_K`、`mmproj-Q8_0`）。
  - 去拒答适配器：`AtomicChat/Muse-Glimmer-1.5-30B-Uncensored-GGUF` 的 `Muse-Glimmer-1.5-30B-Uncensored-LoRA.gguf`（`8.3 MB`）。
- **本轮尚未验证项。** 满窗 `235K` 并发 Soak，以及 `8.3 MB` LoRA 相对内置去拒答 GGUF（`AtomicChat IQ3_S_RCO`）在边界提示词上的去拒答率等价性。

推荐参考启动命令（若后续在 NUC11 上启用 `llama.cpp`）：

```text
llama-server -m Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS.gguf \
  -md dflash-Muse-Glimmer-1.5-30B-Q4_K.gguf --spec-type draft-dflash2 --spec-draft-n-max 8 -ngld 99 \
  --mmproj mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf \
  --lora-scaled Muse-Glimmer-1.5-30B-Uncensored-LoRA.gguf:1.1 \
  -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -ot "token_embd.weight=CPU" \
  --kv-unified -c 524288 --kv-unified-per-slot 262144 -np 3 --cache-ram 8192 \
  --jinja --reasoning-effort low
```
