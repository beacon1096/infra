# exec 候选方案参考

本页记录构建和迭代自有 [pi-exec](README.md) 期间审查过的社区扩展与外部实现，以及未整包采用或仅部分借鉴的原因。

## 社区扩展对比

| 候选方案 | 检查版本 | 核心能力 | 排除或仅部分借鉴的原因 |
| --- | --- | --- | --- |
| [pi-interactive-shell](https://github.com/nicobailon/pi-interactive-shell) | `0.15.2` | 完整 PTY、人工接管、`dispatch` 后台与监听 | 偏交互终端，原生 `zigpty` 打包依赖重；`dispatch` 默认 `autoExitOnQuiet=true` 会自动终止静默编译任务；无跨进程恢复。 |
| [pi-background-work](https://github.com/Davidcreador/pi-background-work) | `0.2.0` | 用户通过 `/background` 将正在运行的原生 `bash` 转后台 | 仅支持人工手动脱离，模型不能主动传后台参数；默认捆绑 subagent 分支模块；adaptive 通知策略并非总是唤醒模型。 |
| [pi-background-bash](https://github.com/sshkeda/pi-background-bash) | `1.0.1` | `background` 参数、自动后台化、`followUp` 完成唤醒 | 无 `print`/`json` 模式退出等待路径，`session_shutdown` 直接清表杀任务；通知无消费确认。 |
| [pi-background-tasks](https://github.com/ismailsaleekh/pi-background-tasks) | `2.5.0` | 后台 `bg_run`、日志与元数据落盘、`followUp` 通知 | 捆绑整套代理委派、多模型 Fusion 与 Anthropic attribution 扩展，无纯 shell 裁剪开关，超出单会话执行层边界；正常退出仍杀任务。 |
| [pi-bg-bash](https://github.com/gvanderclay/pi-bg-bash) | `0.8.0` | `steer` 250 ms 合并、`context_with_system` 回执观察、`error`/`aborted` 暂停不杀任务、reload 保留、`bash_watch` | 刻意不做自动 yield 超时；无 `print`/`json` 自动 drain（要求显式 `bash_wait` 或外置 hold host）；不跨进程重启恢复；包含大量 TUI 视图组件。**借鉴了异常暂停与回执重装状态机。** |
| `@hheei/pi-bg-bash` | `0.4.2` | SQLite 持久化账本、branch 对账、`pending`/`submitted`/`recorded` 三态投递、静默提醒 | 不覆盖原生 `bash`（另起 `bg_bash_*` 工具集）；无自动 yield；非 reload 退出仍杀进程；强依赖私有核心包 `@hheei/pi-ext-core`。**借鉴了持久化账本与回执对账思路。** |
| `pi-bg-tasks` (`cyzlmh`) | `0.1.4` | 覆盖 `bash`、超时自动后台、用户 `steer` 触发前景立即转后台、`steer` 投递 | 每任务单独调用一次 `sendMessage` 不合并，在 Pi 默认 `one-at-a-time` 下会拆轮；发送前直接锁死 `notified`，失败或 `clear_queue` 即丢通知；`session_shutdown` 无条件全杀。**借鉴了用户 `steer` 提前让出前景命令。** |
| `@dis446/pi-bg-tasks` | `1.0.1` | `setsid` 加磁盘 JSON 跨重启存活、`session_start` 恢复与补发、`stallWakeSeconds` | 自动后台默认仅在 `tui` 模式开启（RPC 与 print 关闭），且默认 3 秒过于激进；1 秒轮询驱动；无发送失败重投；绑定大量 Paseo 用不到的 TUI 卡片代码。可作为未来升级为“进程跨重启继续存活”的参考实现。 |
| `pi-patty-bg-tasks` / `@stagefright5/pi-bg-bash` / `pi-lean-bg` | `1.1.6` / `0.3.0` / `0.1.1` | 后台 bash、TUI dock、监控或代理编排 | `patty` 捆绑 `agent_bg` 与 monitor 超出范围；后两者仍采用 `followUp` 且以 TUI dock 为中心，缺无头 drain 与回执确认。 |
| [huggingface/oppi](https://github.com/huggingface/oppi) | `main` | 1/3 头部加 2/3 尾部裁剪、`\r` 进度条折叠、`SigIgn` 保留 `&` 后台进程 | 面向无人工介入的容器评测（固定 300 秒硬超时、关闭流式更新、无异步完成回调）。**直接吸收了头尾裁剪与 `\r` 进度条折叠。** |

## 宿主生命周期参考（非 Pi 扩展）

- **`pi-subagents` headless auto-drain（`v0.67.0`）**：曾验证在 `print`/`json` 模式通过 `awaited agent_end` 延迟运行结束并触发后续回合的可行性。因 `pi-exec` 仅需管理自身子进程，最终直接在扩展内实现 `agent_end` 等待，不再引入整套子代理编排包。
- **Claude Code headless 模式**：早期源码快照（2026-03-31）与官方文档（2026-09）的策略随版本变化：普通后台 shell 在 `final result` 后约 5 秒清理，而后台 subagent/workflow 默认持续等待。两者共同印证“单次模型输出结束”与“宿主销毁进程”必须解耦，换 CLI 并不能自动解决宿主生命周期问题。
