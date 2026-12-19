# exec：同步、自动让出与完成通知

Pi `1.10.0` 的原生 `bash` 工具始终等待进程退出才返回，stdout 和 stderr 的流式刷新不改变阻塞语义。对于长耗时命令，有三种交互模式。

| 模式 | 模型与人的体验 |
| --- | --- |
| 同步等待 | 工具等进程退出才返回，期间模型无法处理其他独立工作。 |
| 异步加轮询 | 工具立即返回任务 ID，但模型反复查询状态或 `sleep`，浪费回合与上下文。 |
| 同步快路径加自动让出与完成通知 | 短命令直接返回；长命令让出执行权并返回任务 ID，结束后由运行时将结果注入会话并唤醒模型，无需轮询。 |

我们采用第三种模式，通过自有扩展 [extension.ts](../../../../../modules/home/pi-exec/extension.ts) 覆盖原生 `bash`，并提供 `exec_status` 和 `exec_cancel`。已排除或部分借鉴的社区候选见 [exec 候选方案参考](reference.md)。

## 现行实现与设计取舍

### 可选后台、自动让出与硬超时

- **显式后台（`background: true`）**：模型明知命令耗时较长时直接后台启动，跳过前景等待。
- **自动让出（默认 30 秒，支持 `PI_EXEC_YIELD_MS` 覆盖）**：防止模型未传 `background: true` 导致长命令阻塞整个循环。相比早期 10 秒阈值，30 秒让大多数测试和小构建同步返回，减少回合碎片。用户在前景命令运行期间发送 `steer` 时，扩展通过 `input` 事件立即把前景命令转后台，不卡住用户输入。
- **总时长硬超时（`timeout`，可选且无默认值）**：默认不设硬截止，避免误杀长 Nix 构建、大文件下载或等待任务。只有明确需要截止期限时才传 `timeout`。

### 完成通知：`turn_end` 边界注入加空闲 `steer`

早期实现把运行期间的完成通知压到 `agent_before_settle` 或使用 `followUp`。两种方式都会等到模型停止调工具并写出面向人类的总结正文之后再强行续开一轮，导致主消息被后续补丁回复淹没。

当前实现将运行中与空闲态统一为更早且单条合并的投递机制。

- **运行中（`turn_end` 边界）**：每个助手回合的整批工具调用结束后、下一次模型请求发出前，把本轮期间已完成的全部待发任务合并为**一条** `custom_message` 写入会话并继续本轮。模型在写出最终回复前即可消化后台结果；本轮内已被 `exec_status` 或 `exec_cancel` 观察过的任务不再重复通知。
- **空闲态（250 ms 合并窗加 `deliverAs: "steer"`）**：空闲时收集 250 ms 窗口内完成的任务，合并为单条 `custom_message` 并通过 `triggerTurn: true` 唤醒新回合。
- **为何强制合并为单条消息**：Pi 默认 `steeringMode` 为 `one-at-a-time`，每任务单独发一条会被拆成多轮推理；同时 `pi-ai` 在 OpenAI 兼容端点和 Anthropic 适配器中都不会合并相邻的 `user` 角色消息，同轮塞入多条 `custom_message` 会产生连续多个 `user` 消息并触发严格模板校验报错。单条完成通知严格限制在 8 KiB 内。

### 状态机、异常暂停与跨重启恢复

将进程终态、消息已提交和模型上下文已确认收到拆为独立状态（`none`、`pending`、`sent(batchId)`、`observed`）。

- **请求报错或用户中断不杀后台任务**：`turn_end` 和 `agent_end` 遇到 `error` 或 `aborted` 时只设置 `paused = true` 暂停自动唤醒，不再调用 `stopAll()` 杀进程或清表，与 [pi-turn-aborted](../../../../../modules/home/pi-turn-aborted/extension.ts) 告知模型的语义保持一致。`message_end` 确认回执后才标为 `observed`；若 `sent` 批次在 `agent_settled` 前被清空或未落盘，自动重装回 `pending`。下一次用户消息触发 `before_agent_start` 时解除暂停并立即注入待发结果。
- **`/reload` 保留与跨重启账本**：`session_shutdown` 在 `reason === "reload"` 时通过进程内 `globalThis` 移交存活任务不杀进程。任务元数据与自增序号原子写入每会话 JSON（默认 `$XDG_STATE_HOME/pi-exec/<session>.json`，测试时隔离到 `PI_CODING_AGENT_DIR/exec-state`）。进程异常重启后，`session_start` 恢复编号，将重启前仍在运行的任务标为 `lost`，并通过 `deliverAs: "nextTurn"` 发出 `exec-recovery` 摘要告知模型；`exec_status` 继续返回历史任务与日志路径，不再回答 `No matching tasks`。
- **无头模式（`print`/`json`）收尾**：仅在 `print` 和 `json` 模式的正常 `agent_end` 中等待当前会话后台任务结束并刷出通知，使 Multica 等一次性 CLI 调用在退出前消费结果；RPC 和交互模式保持常驻。

### 输出整形与日志上限

完整输出写入受限磁盘日志（单任务上限 64 MiB），给模型的默认预览限制为 4 KiB 与 80 行，采用单次定界整形。

- 按行折叠 `\r` 进度条，只保留每行最后一个 `\r` 后的非空文本。
- 保留约 1/3 头部与 2/3 尾部，兼顾首错在头部与末错在尾部两类输出；采集阶段仅在内存中维持 2 KiB 头部加 4 KiB 尾部。

### 与 Paseo RPC 的边界

Paseo `v0.9.2` 已在上游实现 `agent_settled` 回合收敛与中断前 `clearQueue()`，不再依赖本仓历史补丁（详见 [Paseo Daemon](../../../dispatcher/paseo/daemon.md)）。`pi-exec` 的回执确认与 `agent_settled` 重装机制保证了中断前清空队列不会吃掉已完成任务的通知。

## 验收与待跟进

回归测试位于 [smoke.py](../../../../../modules/home/pi-exec/tests/smoke.py)，通过 `nix build .#checks.x86_64-linux.pi-exec-smoke` 在真实 Pi 二进制上验证成功、失败、硬超时、取消、进程树清理、自动让出、多任务合并、9 任务单条批处理、状态观察去重、头尾加进度条整形、RPC、`abort` 与 `abort_resume`、`error_resume` 以及崩溃后 `restart_recovery`。

### @TODO：关注 ACP v2

[《如何设计 Agent 制度体系与运行平台》](https://blog.yanli.one/pycon-china-2026-agent-platform-zh)将运行中插入消息和跨回合异步命令列为持续实时交互案例，并提及 ACP v2 方向。后续核对 ACP v2 在 `steer`、中断、后台完成通知与会话生命周期上的正式协议定义，再评估 Pi 与 Paseo 是否需要适配。
