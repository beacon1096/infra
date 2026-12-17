# Qwen4-35B-A3B on NUC9 RTX A2000 12GB (`sm_86`) 受控实验记录

[NUC9 推理概览](../README.md) · [理论天花板与显存适配分析](theory.md) · [NUC9 硬件基线](../../../inventory/mobile/nuc9/hardware-profile.md)

实验日期为 `2026-12-17`（Asia/Shanghai）。全程按 [`sybil-solutions/inference-optimisation-skill`](https://github.com/sybil-solutions/inference-optimisation-skill)（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）执行。压测期间锁定 CPU governor 为 `performance`、GPU persistence mode 为 `Enabled`、功耗上限 `70.00 W`、GPU 与宿主机 DDR4 ECC 保持开启，结束后已恢复 `powersave` 与 `Disabled`。全程 GPU 与内存 ECC 均为 `0 CE / 0 UE`，零报错。

NUC9 最终选定 **Strata 双并发配置 `ST-5`**（`sm_86-real` 编译的 Strata `0.1.83` + `ISTA-DASLab GSQ-RCO-IQ3_XXS` + 2026-12-07 内置 `Q4_K` MTP + `engram-IQ4_NL` + `--ple-io ram --kv q4_0 --kv-resident 20480 --batch 2 --batch-mtp`），与 NUC11 统一引擎源码和权重制品，并解决备用节点上的单卡并发排队问题。

## 三引擎核心结果总览（262,144 上下文）

所有横向对比均采用统一脚本对 OpenAI 流式接口实测（`temperature=0.6`、`enable_thinking=false`、服务端真实 `usage` 计 token、`c1` 为 6 题固定面板中位数并丢弃首次冷预热、4K/32K 冷 Prefill 分别对应 `3,956` 与 `30,767` token、4K 前缀缓存命中 `3,958 / 3,975`）。短文 `c1` 理论上限约 `94 至 95 tok/s`。

| 引擎与配置 | 冷启 | 短文 `c1` 中位（占上限） | 双并发 `c2` 聚合 | 中文 6 题中位 | Prefill `4K / 32K` | `126K / 235K` Decode | 235K 三针与二轮 TTFT | 峰值显存 / 内存 | 门禁状态与写盘 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | --- |
| `llamAmpere v0.9.0.5` + `ATX-12GB-3.5bpw`（`LA-2`/`LA-5` 无损，`sjkvarn4` KV + 内置 MTP） | `18.6 至 19.1 s` | **`85.16 至 85.63`**（`91.1%`） | 不支持（`-np 1`） | **`87.14`** | `1,009 / 1,642` | `53.65 / 42.99` | `3/3` / `0.425 s` | **`8.52 至 8.68`** / `21.7 至 26.7 GiB` | `9/9 PASS`（`16.3 MB`） |
| `llamAmpere v0.9.0.5` + `GSQ-RCO-IQ3_XXS`（`--fit off --cpu-moe --moe-cache auto -ub 512`） | `6.1 s` | `68.70`（`72.4%`） | 不支持 | 未测 | `398.3 / 431.3` | 未测 | 未测 | `8.72` / `21.17 GiB` | 未测 |
| `Strata 0.1.83` (`sm_86-real`) + `GSQ-RCO` **`ST-1`**（单槽，`--kv int8 --kv-resident 32768`） | `9.1 s` | `76.92`（`81.1%`） | 仅单槽 | `74.25` | **`1,557.9 / 1,695.0`** | **`60.94 / 63.88`** | **`3/3` / `0.266 s`** | `10.22` / `29.7 至 31.5 GiB` | **`9/9 PASS`（`14.6 MB`）** |
| **`Strata 0.1.83` (`sm_86-real`) + `GSQ-RCO` `ST-5`（选定，`--batch 2 --batch-mtp --kv q4_0 --kv-resident 20480`）** | **`8.1 至 11.0 s`** | `69.65`（`73.4%`） | **`86.96`（`48.08 + 47.37`）** | **`75.34`** | `1,295.5 / 1,369.2` | **`62.09 / 67.68`** | **`3/3` / `0.263 s`** | `10.18 至 10.22` / `26.5 至 31.6 GiB` | **`10/10 PASS`（`15.2 + 18.1 MB`）** |
| `Strata 0.1.83` + `GSQ-RCO` `ST-3`（单槽，`q4_0 + kv-grow + DFlash2`） | `6.6 s` | `76.52`（代码峰 `102.95`） | 不支持组合 | 未测 | `1,367.2 / 1,435.2` | 未测 | 未测 | `10.16` / `26.90 GiB` | 未测 |
| `Magnitude v0.3.36`（Seismic `sm_86`）+ `GSQ-RCO`（`256K + MTP`） | 约 `6 min` | `39.59`（`41.7%`） | `47.35`（`24.64 + 24.09`） | 未测 | `1,004.9 / 856.6` | 未测 | 未测 | `10.80` / `18.00 GiB` | 淘汰（慢且读盘 `28.8 GB`） |

## 三轮受控实验台账

### 第一轮：`llamAmpere v0.9.0.5` + `ATX-12GB-3.5bpw`（单变量调优）

本轮验证 Ampere 专属量化 `ATX-12GB-3.5bpw`（`14.44 GiB`，原生 3-bit AmpInt+ 权重、内置 2026-12-07 MTP 与 4-bit `SJ-KVaRN` KV）在 `10.87 GiB` 显存上的极限表现。

| 组别 | 配置变更 | `c1` 中位（6 题区间） | 草稿接受率 | Prefill `4K / 32K` | 短 TTFT / 4K 缓存二轮 | 显存 / 内存峰值 | 判定与归因 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| `la1` | `--preset 12qwen4-headless`（默认开启 `mb-MTP`） | `83.41`（`76.6 至 99.6`） | `63.2%` | `1,023.2 / 1,670.5` | `511.5 ms` / `0.302 s` | `9.52` / `21.55 GiB` | 基线；默认含损失性近似选项 |
| **`la2`** | 加 `--moe-skip off --no-spec-mb-mtp`（无损） | **`85.16`**（`71.2 至 100.3`） | `63.0%` | `1,009.4 / 1,642.2` | `517.5 ms` / `0.310 s` | **`8.58`** / `21.70 GiB` | **候选 A 主配**；MoE 命中率 `89.5% 至 95.7%`，显存降 `0.94 GiB` |
| `la3` | `--spec-type none`（关闭 MTP） | `50.67`（`49.8 至 51.9`） | 无 | `1,270.6 / 1,741.8` | `334.1 ms` / `0.273 s` | `9.52` / `20.40 GiB` | 对照；证明内置 MTP 带来 **`+68.1%`** 解码净加速 |
| `la4` | `--dflash -md Dflash2-Q5_K_M` | `74.36`（`64.3 至 99.4`） | `51.5%` | `1,347.0 / 1,743.4` | `327.0 ms` / `0.298 s` | `9.01` / `22.15 GiB` | 淘汰；散文接受率低，中位数慢于内置 MTP `12.7%` |
| `la5` | `--preset 10qwen4-headless`（无损） | **`85.63`**（`72.3 至 97.9`） | `63.3%` | `1,001.2 / 1,629.0` | `526.3 ms` / `0.304 s` | `8.68` / `21.58 GiB` | 与 `la2` 基本持平（`91.1%` 理论上限） |
| `la6` | 加 `--moe-cpu-split` | `84.25`（`72.3 至 99.4`） | `63.8%` | `1,006.0 / 1,636.9` | `529.4 ms` / `0.305 s` | `8.58` / `21.51 GiB` | 淘汰；日志显示 `0 on the CPU`，无收益 |
| `la7` | 加 `--moe-prefetch auto` | `83.97`（`72.9 至 93.2`） | `64.0%` | `1,002.4 / 1,629.5` | `525.1 ms` / `0.307 s` | `9.52` / `21.52 GiB` | 淘汰；未超越 `la2`/`la5` |
| `la8` | `--no-ub-auto -ub 1024 -b 2048` | `81.86`（`72.2 至 97.3`） | `62.9%` | `664.7 / 910.8` | `520.7 ms` / `0.241 s` | `8.58` / `21.68 GiB` | 淘汰；破坏 preset 的 `[CACHELOAN]` 机制，32K Prefill 暴跌 `44.5%` |

**QLC 写放大关键发现**：`llamAmpere` 默认启用 `~/.cache/llamampere/prompt-cache`（16 GiB 上限），8 轮短测试即向致态 Ti600 写入约 **`16 GB`**。后续门禁加入 `--no-cache-disk` 强制仅用主机内存缓存后，全部 9 项长文门禁写盘骤降至 **`16.3 MB`**（降幅近千倍）。

### 第二轮：同权重正面对比（`GSQ-RCO-IQ3_XXS` + `engram-IQ4_NL`）

本轮使用与 NUC11 字节级一致的 `GSQ-RCO-IQ3_XXS` 与 `engram-IQ4_NL`，在同口径下比较 `llamAmpere` 与本机 `sm_86-real` 编译的 Strata `0.1.83`（`STRATA_SM86_PERF` 默认开启 19 项 Ampere 加速开关；`--prefill auto` 在 `10.9 GiB` 显存下自动设为 `8,192` 块长）。

| 组别 | 引擎与关键参数 | 显存专家槽 | `c1` 中位（6 题区间） | `c2` 聚合 | Prefill `4K / 32K` | 末态温度 / 核心频率 | 显存 / 内存峰值 |
| --- | --- | ---: | ---: | ---: | ---: | --- | ---: |
| `la-gsq-preset12` | `llamAmpere` 默认 `--fit`（无损） | 静态 24/41 层 | `48.55`（`40.3 至 59.0`） | 无 | `725.8` / 未跑 | `80 °C` / `1,417 MHz` | `10.61` / `13.85 GiB` |
| `la-gsq-cmoe` | `llamAmpere --fit off --cpu-moe --moe-cache auto -ub 512` | 动态缓存 | `68.70`（`57.0 至 84.0`） | 无 | `398.3 / 431.3` | `84 °C` / `1,402 MHz` | `8.72` / `21.17 GiB` |
| **`st1`** | Strata 单槽，`--ple-io ram --kv int8 --kv-resident 32768 --spec 2` | `5,326`（`52.0%`） | **`76.92`**（`70.3 至 84.6`） | 单槽 | **`1,557.9 / 1,695.0`** | `68 °C` / `1,492 MHz` | `10.22` / `29.66 GiB` |
| `st2` | Strata 单槽，`--kv q4_0 --kv-grow --spec 2`（冷态复测） | `5,508`（`53.8%`） | `74.72`（`70.6 至 82.7`） | 单槽 | `1,385.9 / 1,436.0` | `78 °C` / `1,275 MHz` | `10.23` / `26.86 GiB` |
| `st3` | Strata 单槽，`--kv q4_0 --kv-grow` + `DFlash2`（冷态复测） | `5,654`（`55.2%`） | `76.52`（`68.1 至 103.0`） | 不支持组合 | `1,367.2 / 1,435.2` | `80 °C` / `1,290 MHz` | `10.16` / `26.90 GiB` |
| `st4` | Strata 单槽，`--kv k8v4 --kv-grow --spec 2`（热态起跑） | `5,465`（`53.4%`） | `71.02`（`66.2 至 78.7`） | 单槽 | `1,293.5 / 1,318.5` | `86 °C` / `1,252 MHz` | `10.22` / `26.87 GiB` |
| **`st5`（选定）** | **Strata 双并发，`--batch 2 --batch-mtp --kv q4_0 --kv-resident 20480`** | **`4,456`（`43.5%`）** | **`69.65`**（`65.3 至 79.0`） | **`86.96`（`48.08 + 47.37`）** | **`1,295.5 / 1,369.2`** | `86 °C` / `1,275 MHz` | **`10.22` / `31.60 GiB`** |

注：`st2` 与 `st3` 在背靠背热态首测（`79 至 84 °C`）后进行了冷态复测（上表列出冷态复测值；首测 `st2` 为 `75.03 tok/s`，`st3` 为 `73.50 tok/s`）。`st5` 为热态起跑测量，单流草稿接受率为 `67.9%`，短文 TTFT 为 `273.0 ms`，4K 前缀缓存二轮 TTFT 为 `0.163 s`（冷首轮 `3.085 s`）。

### 第三轮：`Magnitude v0.3.36`（Seismic `sm_86`）对照

`Magnitude v0.3.36` 在 NixOS 上需要把 `/run/opengl-driver/lib` 加入 `NIX_LD_LIBRARY_PATH`（引擎会清空 `LD_LIBRARY_PATH`），且拆分后的第二分片需补充 `split.no=1, split.count=2, split.tensors.count=912` 元数据。实测 `mag1-gsq-256k-mtp` 仅能将约 `33%` 专家放进 `10.80 GiB` 显存，冷启动耗时约 6 分钟且产生约 `28.8 GB` NVMe 读取，单流 `c1 = 39.59 tok/s`（区间 `38.2 至 43.6`）、双并发 `c2 = 47.35 tok/s`（`24.64 + 24.09`）、Prefill `1,004.9 / 856.6 tok/s`，与 Strata 差距悬殊而淘汰。

## 选型权衡与瓶颈归因

1. **为什么选 Strata `ST-5` 双并发而非 `llamAmpere ATX-12GB` 或 Strata `ST-1`**：
   - 相对 `llamAmpere`：`ST-5` 在 `10.87 GiB` 显存内实现了可用双并发（`c2 = 86.96 tok/s`，每路约 `48 tok/s`），避免备用节点遇并行 Agent 请求时直接阻塞排队；同时与 NUC11 共享完全一致的 Strata `0.1.83` 引擎源码与 `GSQ-RCO-IQ3_XXS` 权重，NixOS 打包只需单一 `sm_75;86` 构建。此外，Strata 在 `235K` 超长上下文下的解码速度（`ST-1` 实测 `63.88 tok/s`）比 `llamAmpere`（`42.99 tok/s`）快 **`48.6%`**。
   - 相对单槽 `ST-1`：`ST-5` 换取双并发的直接代价是显存专家槽由 `5,326`（`52.0%`）缩减为 `4,456`（`43.5%`）、KV 精度由 `int8`（`32K` 显存窗）降为 `q4_0`（`20K` 显存窗），且 `--batch 2` 自动关闭单卡 `<= 16 GiB` 默认启用的非比特一致加速开关 `STRATA_ADAPT_FETCH`。三项叠加使单流中位数由 `76.92` 降至 `69.65 tok/s`（约 `-9.5%`），但双并发聚合高出单槽 `13.1%`。
2. **`ST-5` 双并发硬件计数器拆解（回答为什么没有翻倍）**：
   - `engine-st5-gsq-batch2-q4-mtp2.log` 实录双并发 `276` 个 batch 窗口（平均 `3.56` 行/窗，MTP 接受 `434 / 549 = 79.1%`），单个窗口总耗时 **`37.08 ms`**，构成为 GPU 等待 `21.45 ms`、CPU 专家池 `8.60 ms`、commit `1.67 ms`、emit `3.02 ms`、自适应换入等待 `0.56 ms`（引擎内部吞吐 `92.4 rows/s`，客户端端到端 `86.96 tok/s`）。
   - 路由专家去向精确拆分为 **`87.6%` 显存命中**（`1,158.7` 次/窗）、**`11.7%` Xeon 7 核 AVX2 计算**（`154.6` 次/窗）与仅 **`0.7%` PCIe 传输**（`9.6` 次/窗）。可见 `ST-5` 并发扩展的直接限制在于 `43.5%` 专家驻留带来的 `11.7%` CPU 侧冷专家计算（占窗口总耗时 `23.2%`），以及 `225.2 GB/s` 显存带宽本身。
3. **持续高负载的散热限制**：单槽涡轮 A2000 在 NUC9 机箱内持续 65 W 负载超过 4 分钟后稳定在 `86 至 88 °C`，核心频率从 `1,492 MHz` 降至 `1,260 至 1,400 MHz`，但显存频率保持 `5,701 MHz`，且全程 `0 CE / 0 UE`。

## 10/10 验收门禁实证（含 `ST-5` `q4_0` 长文与双并发 Soak）

2026-12-17 在同一套门禁脚本口径下，先后对 `llamAmpere ATX-12GB`（`gates-champ-a.json`）、单槽 `Strata ST-1`（`gates-champ-b.json`）与选定的双并发 **`Strata ST-5`**（`gates-st5-batch2.json` 与 `gates-st5-soak.json`）完成全量门禁验证。`ST-5` 在 `q4_0` KV 与 `20,480` 显存窗配置下通过全部 **10/10 项门禁**，且 `235K` 单流解码（`67.68 tok/s`）反超 `ST-1` `int8`（`63.88 tok/s`）`5.9%`，原因在于 `q4_0` KV 将超长上下文注意力读量减半。

| 门禁项 | **选定 `Strata ST-5`（`q4_0` 双并发）** | `Strata ST-1`（`int8` 单槽参考） | `llamAmpere ATX-12GB`（单槽对照） |
| --- | --- | --- | --- |
| 1. Load | **PASS**（冷启 `11 s`，VRAM `10.13 GiB`，RSS `26.48 GiB`，`MemAvailable=39.97 GiB`，ECC `0/0`） | **PASS**（VRAM `10.22 GiB`，RSS `29.42 GiB`，`MemAvailable=41.63 GiB`，ECC `0/0`） | **PASS**（VRAM `8.53 GiB`，RSS `13.14 GiB`，`MemAvailable=46.89 GiB`，ECC `0/0`） |
| 2. Chat 与严格 JSON | **PASS**（`391` 与精确 JSON，`ttft=0.605 s`） | **PASS**（`391` 与精确 JSON，`ttft=0.307 s`） | **PASS**（`391` 与精确 JSON，`ttft=1.163 s`） |
| 3. Reasoning | **PASS**（思考 59 字符与正文 `70 km/h` 分离，`83.80 tok/s`） | **PASS**（思考 59 字符与正文 `70 km/h` 分离，`85.47 tok/s`） | **PASS**（思考 65 字符与正文分离，`100.63 tok/s`） |
| 4. Tools 往返 | **PASS**（调用 `lookup_vault_code("VLT-42")` 后准确回复 `ORION-9847`） | **PASS**（同上） | **PASS**（同上） |
| 5. 中文 6 题面板 | **PASS**（中位 **`75.34 tok/s`**，各题 `75.66, 64.22, 75.01, 78.48, 67.70, 81.72`） | **PASS**（中位 `74.25 tok/s`，各题 `78.88, 65.46, 71.62, 76.88, 68.30, 80.84`） | **PASS**（中位 **`87.14 tok/s`**，各题 `89.38, 67.41, 84.90, 90.51, 65.70, 91.73`） |
| 6. 4K 旁路缓存隔离 | **PASS**（命中 `4,026 / 4,043`，TTFT `2.882 s` 降至 **`0.172 s`**） | **PASS**（命中 `4,026 / 4,043`，TTFT `2.674 s` 降至 `0.147 s`） | **PASS**（命中 `4,010 / 4,026`，TTFT `3.882 s` 降至 `0.410 s`） |
| 7. 2,048 tok 连续输出 | **PASS**（`thinking=off` **`70.77`** / `low` **`69.22 tok/s`**，无循环） | **PASS**（`thinking=off` `70.85` / `low` `69.48 tok/s`，无循环） | **PASS**（`thinking=off` **`87.98`** / `low` **`81.38 tok/s`**，无循环） |
| 8. 中断恢复 | **PASS**（超时取消后 **`0.429 s`** 恢复返回 `CANCEL_RECOVERED`） | **PASS**（超时取消后 `0.265 s` 恢复返回 `CANCEL_RECOVERED`） | **PASS**（超时取消后 `1.799 s` 恢复返回 `CANCEL_RECOVERED`） |
| 9a. `126K` 三针（`125,858` tok） | **PASS**（`3/3`，Prefill `1,296.7 tok/s` / `97.1 s`，decode **`62.09`**，VRAM `10.18 GiB`，`85 °C`） | **PASS**（`3/3`，Prefill `1,434.3 tok/s` / `87.8 s`，decode `60.94`，VRAM `10.22 GiB`，`86 °C`） | **PASS**（`3/3`，Prefill `1,565.5 tok/s` / `80.4 s`，decode `53.65`，VRAM `8.52 GiB`，`86 °C`） |
| 9b. `235K` 三针（`235,086` tok） | **PASS**（`3/3`，Prefill `1,139.6 tok/s` / `206.3 s`，decode **`67.68`**，热二轮 **`0.263 s`** 命中 `235,128/235,147`，VRAM `10.18 GiB`，`88 °C`） | **PASS**（`3/3`，Prefill `1,262.8 tok/s` / `186.2 s`，decode `63.88`，热二轮 `0.266 s` 命中 `235,113/235,132`，VRAM `10.22 GiB`，`88 °C`） | **PASS**（`3/3`，Prefill `1,384.4 tok/s` / `169.8 s`，decode `42.99`，热二轮 `0.425 s` 命中 `235,113/235,132`，VRAM `8.52 GiB`，`88 °C`） |
| 10. 双并发长文 Soak | **PASS**（`2×123K` 共 `245,643` tok，耗时 `194.5 s` 全 **`6/6`**；`2×230K` 共 `460,458` tok，耗时 `409.1 s` 全 **`6/6`**，VRAM `10.21 GiB`，RSS `30.67 GiB`，`MemAvailable=36.23 GiB`，`88 °C`） | 仅单槽，未测 | 不支持并发（`-np 1`） |
| 整轮写盘与 ECC 校验 | 9 门禁写盘 **`15.2 MB`** + Soak 写盘 **`18.1 MB`**（总计 `33.3 MB`），GPU 与 RAM ECC `0 CE / 0 UE` | 写盘 `14.6 MB`，GPU 与 RAM ECC `0 CE / 0 UE` | 写盘 `16.3 MB`（加 `--no-cache-disk`），GPU 与 RAM ECC `0 CE / 0 UE` |

**Gate 10 双并发长文调度行为实录（计数器归因）**：在 `2×230K`（`230,187 + 230,271` 独立冷提示，双路 `cached=0`）并发期间，Strata 按 chunk 依次对两个超长提示执行 Prefill，并在第二个提示 Prefill 间隙插入第一路的解码（`the prompt was read in 2 parts, the slots decoding 932 ms between them`）。由于 Prefill 路径会临时借用 `2,929` 个专家槽（`3.23 GiB`），重叠解码阶段的第一路专家显存命中率暂降至 `38.7%`（CPU `54.8%`、PCIe `6.6%`，表观流速率 `5.7 tok/s`）；待第二路 Prefill 结束归还槽位后，解码命中率立即回升至 `97.5% 至 98.9%`（短回复速率 `28.05 至 32.54 tok/s`），且双路 `230K` 各自完整换入换出仅耗时 `170 至 332 ms`，全程零错误与零 ECC 告警。

## 选定落地方案与固定制品清单

下列版本与启动参数对应本次选定的 Strata 双并发方案 `ST-5`（当前实验产物留在 NUC9 实验目录，尚未迁移为 NixOS 声明式常驻服务）。

- **推理引擎**：`Niko1221/Strata` tag `v0.2.33`（`strata --version` 报告 `strata 0.1.83`，与 NUC11 同源），在 NUC9 上以 `-DCMAKE_CUDA_ARCHITECTURES=86-real` 源码编译。NixOS 统一打包可编译 `75-real;86-real` 双架构以同时覆盖 NUC11 与 NUC9。
- **主干权重与内置 MTP**：`ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF` 的 `Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf`（`15,537,914,144` 字节，SHA-256 `6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033`，与 NUC11 字节一致）。由于原文件头带 `split 1/2` 标记（第二分片为独立 Engram 表而非主干分片），启动 Strata 时需使用剥离分片标记并提取 `mtp-rt` 后的 `trunk.gguf`（`15,051,128,128` 字节）与 `mtp-rt/`（`Q4_K/Q4_K`，约 `497 MiB`）。
- **Engram 表与专家画像**：`engram-IQ4_NL.gguf`（`11,520,258,240` 字节，SHA-256 `da740466adc6ca45106b7bb1612a6f47be3c0079364be382c299aa001287ba2b`）与 `expert-profile-qwen4.bin`（`81,944` 字节，`10,240` 对专家热度排序，直接复用 NUC11 产物）。
- **对照制品（留档参考）**：`llamAmpere v0.9.0.5`（CUDA 12 预编译包）+ `Qwen4-35B-A3B-ATX-12GB-3.5bpw.gguf`（`15,506,420,096` 字节，SHA-256 `df3c65092b1643ca9c9b2641a9a484153b7fa974ade9b9d2ea0486b86c1d20d2`）；`Magnitude v0.3.36`。

`ST-5` 核心启动参数（`CUDA_DEVICE_ORDER=PCI_BUS_ID`、`CUDA_VISIBLE_DEVICES=0`，systemd 服务建议配置 `LimitMEMLOCK=infinity` 以便锁定 10.7 GiB PLE 表）：

```text
--pack <pack-dir> --native <trunk.gguf> --native-dense-gguf <trunk.gguf>
--ple-gguf <engram-IQ4_NL.gguf> --ple-io ram
--expert-profile <expert-profile-qwen4.bin>
--max-context 262144 --conversation-cache-mib 4096 --conversation-cache-min-tokens 1024
--prefill auto --kv q4_0 --kv-resident 20480 --expert-cache auto
--spec 2 --mtp <mtp-rt-dir> --batch 2 --batch-mtp
```

## 已排除或未实测候选

- **`TensorFold v1.4.4`（Zig）**：依据上游文档直接排除。`sm_86` 仅验证过 `Qwen3.5-2B MLX-4bit`，不具备 `Qwen4-35B-A3B` 12 GiB 显存卸载路径。
- **`ExLlamaV3 v1.7.4`（`EXL3-v2-24GB`）与 `vLLM` / `SGLang`**：本轮未在 NUC9 实跑。理论建模表明 `19.27 GiB` 的 `EXL3` 主干在 `10.87 GiB` 显存中仅能常驻约 `37% 至 45%` 专家，开启 MTP 反而拉低上限至约 `45 至 48 tok/s`；`vLLM` 与 `SGLang` 更适合可完整装入 `10.87 GiB` 显存的 8B 至 14B 稠密模型。
- **`Inkling 2 Mini` 与 `UD-IQ2_XS`**：尚未拉取实测，如需评估更小体量模型或更高专家驻留率可按本页同口径追测。

压测结束后已核验 NUC9 恢复空闲态（CPU governor 回到 `powersave`，GPU persistence mode 回到 `Disabled`，功耗上限 `70.00 W`，GPU 与内存 ECC 开启且 `0 CE / 0 UE`，显存占用仅 `12 MiB`，`8080` 与 `11101` 端口无监听）。
