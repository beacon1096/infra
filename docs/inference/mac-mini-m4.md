# Mac mini M4 本地推理

[本地推理总览](README.md) · [主机声明](../../hosts/personal/beacon-mac-mini-m4/configuration.nix) · [oMLX 包定义](../../packages/omlx/default.nix)

> **未按 skill 评测标记**。本页服务目前仅完成功能连通验证（2026-09-30），**尚未参考** `sybil-solutions/inference-optimisation-skill`（revision `fda968e7fc1996aa23c67139c755fe541c9d4be0`）采集硬件基线或性能数据。后续如需记录延迟与吞吐指标，必须先按 [总览中的评测基准](README.md#评测与记录标准) 完成受控测试。

Mac mini M4（32 GiB 统一内存）同时运行 `forgejo-runner` CI，本机推理只承担轻量的 Embedding、ASR 与 TTS 服务。本页记录当前在线能力与运行约束，不包含性能基准。

## 当前模型清单

三类能力统一由本机 `services.omlx`（`0.7.0rc1`，监听 `0.0.0.0:8000`，权重目录 `~/.omlx/models`）提供 OpenAI 兼容接口（`/v1/embeddings`、`/v1/audio/transcriptions`、`/v1/audio/speech`）。下列模型均在 `hosts/personal/beacon-mac-mini-m4/configuration.nix` 中按完整 revision 固定。

| 能力 | 状态 | 模型仓库 | 固定 revision | 说明 |
| --- | --- | --- | --- | --- |
| Embedding | 主力在用 | `mlx-community/Qwen3-Embedding-0.6B-4bit-DWQ` | `6c3ae70858513f1a78e9cdca3cae330d9075cd2a` | 1024 维；`config.json` 为 `Qwen3ForCausalLM`，键名必须包含 `embed` 或 `embedding` |
| ASR | 主力在用 | `mlx-community/Qwen3-ASR-0.6B-8bit` | `89e96d92ba34aca20b3e29fb10cc284097d1219f` | `Qwen3ASRForConditionalGeneration`，支持转写 `prompt` 偏置 |
| TTS | 主力在用 | `mlx-community/Qwen3-TTS-12Hz-0.6B-CustomVoice-8bit` | `049ef77fe8816b536193c0c25f9a214d17921282` | 预设音色，支持中英文合成 |
| Embedding | 声明对照 | `mlx-community/bge-m3-mlx-8bit` | `7eca4a1c6ea1a0c5efc37598b369012f3985910f` | 1024 维，无需 query instruction |
| ASR | 声明对照 | `mlx-community/whisper-large-v3-turbo-asr-fp16` | `624c19c9af5603fa73b83bce14d4aeea96156d18` | 需使用含 `preprocessor_config.json` 与 tokenizer 的完整导出仓 |

未部署项包括两类。Kokoro 暂缓，原因是 oMLX `0.7.0rc1` DMG 内置的 `libespeak-ng` 写死了构建期 `espeak-ng-data` 路径，合成请求会导致进程退出。Rerank 暂不部署，留待真实检索数据证实 Top 20 排序不足时再引入。

## Nix 声明与权重同步

`darwinModules.omlx` 管理服务进程与模型清单，`packages/omlx/default.nix` 固定官方 DMG 版本与哈希。默认包面向 macOS 26/27；macOS 15 通过 `pkgs.callPackage ./packages/omlx { macosVersion = "15"; }` 设置 `services.omlx.package`。

权重保存在 `~/.omlx/models`，不进入 Nix store。新增或更新模型时，在 M4 上按顺序执行以下命令。

```bash
nix build .#darwinConfigurations.beacon-mac-mini-m4.config.system.build.omlx
./result/sync/bin/omlx-sync --download-only
sudo darwin-rebuild switch --flake .#beacon-mac-mini-m4
```

`omlx-sync` 校验每个文件的大小与内容哈希，不会自动删除旧权重。`~/.omlx/settings.json` 与 `model_settings.json` 保持可写，不链接到只读 store。

## 运行与接入约束

### 运行时边界

- `0.7.0rc1` 绑定非回环地址时禁止 `skip_api_key_verification=true`。本机 `~/.omlx/settings.json` 已将该项设为 `false`，调用方必须携带 API key。
- oMLX 启动时由 `process_memory_enforcer` 将 `iogpu.wired_limit_mb` 抬至 28 GB，无需额外声明 `iogpuWiredLimit`。
- 本机与 `forgejo-runner` 共享 32 GiB 统一内存和根盘空间，不承载大参数 LLM 负载。

### Memoh v0.20.0 接入约束

- **Embedding 无 query instruction**。索引写入与查询共用 `client.Embed(text)`，无法单独附加 Qwen3-Embedding 查询指令。
- **向量维度强校验**。Memoh 按配置的 `dimensions` 校对长度，`Qwen3-Embedding-0.6B` 与 `bge-m3` 均为 1024 维。
- **TTS 不透传 `instructions`**。Memoh 的 OpenAI speech provider 仅在模型 ID 包含 `gpt-4o-mini-tts` 时发送 `instructions`，因此 `Qwen3-TTS` 仅使用固定预设音色。
- **ASR `prompt` 可用**。Memoh 发送的 `prompt` 会映射到 Qwen3-ASR 偏置上下文或 Whisper `initial_prompt`。
- **模型发现**。Memoh 通过 `GET /v1/models` 拉取候选列表。
