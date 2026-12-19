# 截断与中断回合的重放

本页记录模型响应达到输出上限（`stopReason: length`）或被用户中断（`stopReason: aborted`）时，Pi 及对照运行时的历史重放行为与处理方案。

## 问题机制

在使用 Qwen3.8 等长思考模型经 LiteLLM 调用 SGLang 时，曾出现连续多轮全部在思考阶段耗尽输出上限、随后模型反复从同一上下文重新规划的现象。排查确认丢失发生在执行层而非模型模板（Qwen3.8 chat template 默认等效 `preserve_thinking: true`），成因有三点。

1. **输出上限过低**：模型配置 `maxTokens` 设为 8192 时，Pi 每次请求都会发送该 `max_tokens`，长思考直接耗尽配额。
2. **纯思考截断回合不重放**：`pi-ai` 的 `openai-completions` 适配器把思考放入 `reasoning_content`，并在重放历史时跳过“既无正文又无工具调用”的助手消息，避免部分 OpenAI 兼容服务拒绝空 `content` 消息。
3. **中断与错误回合整条丢弃**：Pi 转换历史时丢弃所有 `aborted` 和 `error` 回合，不论其中是否已有正文或工具调用，也不提示模型上一轮曾被打断。

## 跨运行时对照

经记录请求的代理实测（Pi `0.85.1`、OpenCode `1.18.3`、DeepSeek Harness `0.1.7-alpha.1`）及源码阅读（Codex `99784bd`）：

| 运行时 | 只有思考的截断回合 | 思考阶段手动中断 |
| --- | --- | --- |
| Pi | 丢弃 | 丢弃，无提示 |
| OpenCode | 保留：`content: ""` 加完整 `reasoning_content` | 丢弃，无提示 |
| DeepSeek Harness | 丢弃（OpenAI 兼容路由底层复用 `pi-ai`） | 丢弃，无提示 |
| Codex | 不发送 `max_output_tokens`，极少截断；`response.incomplete` 按流错误处理 | 丢弃未完成项，写入 `<turn_aborted>` 标记 |

## 当前处理

- **输出上限提高到 65536**：Pi 发送 `min(maxTokens, 上下文长度 - 估算提示长度 - 4096)`。Pi 按每 4 字符 1 token 估算会明显低估中文，上限不能直接设为整个上下文，否则读入较大中文文件会被 SGLang 拒收。取 65536 仅在上下文超过约 19 万 token 时才触及边界，日常效果等同于不截断。
- **公开仓中断标记扩展**：由 [pi-turn-aborted/extension.ts](../../../../modules/home/pi-turn-aborted/extension.ts)（通过 [pi.nix](../../../../modules/home/pi.nix) 启用）在每个 `stopReason === "aborted"` 的助手回合后注入与 Codex 措辞一致的 `<turn_aborted>` 用户消息，告知模型上一轮被用户有意中断且后台 `exec` 任务可能仍在运行。该提示与新版 [pi-exec](../tools/exec/README.md) 在 `aborted` 时只暂停派发、不杀后台任务的行为保持一致。
- **提示词约束**：共享 `AGENTS.md` 明确说明思考同样计入输出上限，禁止在思考中起草整份文件，应直接分次用工具写入。

## 已知未处理项

只有思考的截断回合在 `pi-ai` 侧依然不会重放。将 `maxTokens` 放大到 65536 后，该问题在常规任务中基本不再触发（极端长输出转由请求超时处理）。上游追踪见 [earendil-works/pi#9602](https://github.com/earendil-works/pi/issues/9602)。
