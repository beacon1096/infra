# pstack 技能组接入边界

本文记录各编程客户端接入 [cursor/plugins/pstack](https://github.com/cursor/plugins/tree/main/pstack) 的上游源选择、声明式路径、模型策略以及刻意未接入的能力边界。

## 上游源与版本锁定

所有客户端配置均在 [coding-agent.nix](../../../modules/home/coding-agent.nix) 与 [pi.nix](../../../modules/home/pi.nix) 中声明式管理，通过 `fetchFromGitHub` 锁定源码版本，不增加跨仓库 flake 输入依赖。

| 客户端 | 上游源与锁定提交 | 接入路径 | 技能与子代理形态 |
| --- | --- | --- | --- |
| OpenCode | [pstack-ports/opencode-pstack](https://github.com/pstack-ports/opencode-pstack) (`8b300b2f5880`, 上游 `0.15.51`) | [opencode-pstack/package.nix](../../../modules/home/opencode-pstack/package.nix)，经 `programs.opencode.settings.plugin` 加载 | 62 个技能（含 `deslop`、`control-cli`、`control-ui`，去掉 Cursor 专用的 `make-bot-ui`），原生注册 `poteto-agent` 与只读 `comment-sicko` |
| Pi Agent | [backnotprop/pstack](https://github.com/backnotprop/pstack) (`d15665c4fc84`, 上游 `0.15.51`) | [pstack/source.nix](../../../modules/home/pstack/source.nix)，经 `beacon.pi.skills.pstack` 软链至 `~/.pi/agent/skills/pstack` | 60 个上游技能，通过 `/skill:<name>` 调用，单会话串行执行 |
| Antigravity | [backnotprop/pstack](https://github.com/backnotprop/pstack) (`d15665c4fc84`, 上游 `0.15.51`) | `home.file.".gemini/config/plugins/pstack"` | 根 `plugin.json` 原生加载 60 个技能与 2 个子代理（`poteto-agent`、`comment-sicko`） |
| Codex | [backnotprop/pstack](https://github.com/backnotprop/pstack) (`d15665c4fc84`, 上游 `0.15.51`) | `home.file.".codex/skills/pstack"` | 60 个技能，借助内置的 59 份 `agents/openai.yaml` 保持隐式调用关闭，通过 `$<name>` 调用 |

## 选型原因

### OpenCode 单独使用 `opencode-pstack` 插件

本机与工作区使用 OpenCode v2.4 系列。`backnotprop/pstack` 中的 OpenCode 说明仍指向旧版 `task` 工具与 `~/.local/share/opencode/storage/` 文件目录，而 OpenCode v2.4 已改为 `subagent` 工具与 `~/.local/share/opencode/opencode.db` 数据库。

`pstack-ports/opencode-pstack` 已同步至上游 `0.15.51` 且零滞后，同时补齐了以下适配：

- 插件 `index.js` 将 `disable-model-invocation: true` 显式映射为 OpenCode 插件的 `autoinvoke: false`。
- 原生注册 `poteto-agent` 与严格只读的 `comment-sicko`（仅允许 `read`、`glob`、`grep`）。
- `.agents/skills/poteto-mode/references/opencode.md` 适配 `opencode api session.list` / `session.message.list` 会话作用域查询与 `automation.*` 定时接口。
- 附带 `cursor-team-kit` 中的 `deslop`、`control-cli`、`control-ui`。

### Pi Agent 仅接入纯技能，未采用 `pi-pstack`

我们评估过 [pi-pstack](https://pi.dev/packages/pi-pstack)（`kkgogogo17/pi-pstack@0.1.0`），结论是不采用，原因有三点：

1. 版本落后超过四个月。该包停留在 2026-08-08，只有 44 个技能，缺少 16 个后续新增技能、`worker.md` 与新版 9 角色配置格式。
2. 会阻断 Multica 的无头 Pi 运行。其 `extensions/pstack/index.ts` 注册了全局 `tool_call` 钩子，未检查是否开启 `poteto-mode` 就在 `!ctx.hasUI` 条件下直接阻断 `git push`、`gh pr`、`rm -r`、`kubectl apply/delete` 与 `terraform apply/destroy`。Multica 通过 `pi -p --mode json --session <file>` 驱动 Pi（见 [Pi 的职责与实现边界](pi.md)），全局启用该扩展会误杀自动化任务。
3. 其自带的 `comment-sicko` 误开放了 `bash` 工具权限。

### Antigravity 与 Codex 共用 `backnotprop/pstack`

Antigravity 的运行时状态写入 `~/.gemini/antigravity-cli/plugin_data/pstack`，与只读插件目录 `~/.gemini/config/plugins/pstack` 分离。Codex 通过 `agents/openai.yaml` 的 `allow_implicit_invocation: false` 避免隐式上下文膨胀。两者均不使用 `@swarm` 或额外压缩恢复钩子，因此直接与 Pi 共用同一份 `backnotprop/pstack` 源码，不单独引入 `agy-pstack-next` 或 `codex-pstack`。

## 当前未接入的能力（Pi 边界）

Pi 仅接入单代理技能与原则库，以下能力当前刻意未接入，排查行为差异时以此为准：

- 未接入 `subagent` 工具与并行扇出。`@swarm`、`@arena`、`@interrogate` 以及 `architect`、`blast-radius`、`recall` 的并发探索阶段在 Pi 中不会派生子进程，而是退化为单会话内串行执行。后续如需短时子代理，按 [subagent 选型文档](tools/subagent.md) 单独验收，不与 `pstack` 技能源耦合。
- 未接入粘性 `/poteto-mode` 状态与压缩后自动重注入。每次在 Pi 中需要按流程执行时，显式使用 `/skill:poteto-mode <任务>`。
- 未接入 `cursor-team-kit` 的 `deslop`、`control-cli`、`control-ui`。
- 未接入 `/loop` 或 Cursor Automations 轮询等待。

## 模型配置与子代理派发确认策略

单一真源位于 [pstack/models.md](../../../modules/home/pstack/models.md)，由 Home Manager 同时软链到以下两个路径：

- `~/.agents/pstack-models.md`（供 Antigravity、Codex、Pi 读取）
- `~/.config/opencode/pstack-models.md`（供 `opencode-pstack` 优先读取）

配置约定如下：

- 所有 9 个标准角色均固定为 `inherit-parent`，避免上游 Cursor 模型 slug 在自建 `beacoworks` / `litellm` 网关下解析失败。
- 文件顶部声明了子代理派发确认策略，要求模型在调用 `Task`、`subagent`、`invoke_subagent`、`spawn_agent`、`Agent` 或 `swarm` 派发子代理前先向用户确认目标角色、模型与任务范围，除非当前用户请求已明确授权派发，且该要求优先于 `poteto-mode` 默认的自主派发规则。
- 该策略属于提示词层约束，不是客户端运行时硬沙箱。OpenCode 与其他客户端的工具权限边界仍由各自运行配置控制。

## 路径隔离与首次迁移注意事项

- 不要将 `backnotprop/pstack` 放进 `~/.agents/skills/` 或 `programs.opencode.skills`。`opencode-pstack/index.js` 在注册技能时会跳过已存在的同名技能 ID，向共享目录写入 `backnotprop/pstack` 会静默覆盖 OpenCode v2.4 适配版。
- 首次从手动安装切换到声明式管理前，需先移除宿主机上旧的非软链文件 `~/.gemini/config/plugins/pstack` 与 `~/.agents/pstack-models.md`，再执行系统或 Home Manager 重建。
- 更新 `opencode-pstack` 后，可用上游仓库自带的 `test/opencode.mjs` 针对构建产物 `$out/lib/node_modules/pstack` 回归验证全部 62 个技能与 2 个子代理注册。
