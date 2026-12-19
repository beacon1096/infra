# subagent：单一主代理短时并行

子代理只覆盖当前会话内边界明确、结果回流主代理的并行子任务，不承担长期 Agent 身份、跨会话协作或任意代理网络通信。

## 当前决策

沿 [pi-subagents](https://github.com/nicobailon/pi-subagents) 方向做小规模分层验收，当前 Nix 配置尚未默认启用。

## 候选对比

| 候选方案 | 能力范围 | 结论 |
| --- | --- | --- |
| [pi-subagents](https://github.com/nicobailon/pi-subagents) | 单任务、并行与工作流、前后台 runner、完成通知、artifacts、`interrupt`/`stop`/`steer`/`resume`、父子问答 | 优先评估；已包含基本主子协作，不必额外叠装通信插件。 |
| [pi-messenger](https://github.com/nicobailon/pi-messenger) | 多代理消息通信与 Crew 编排 | 已否决；与 Multica 等上层平台职责重叠。 |

## 验收要点

- 区分取消当前生成（`interrupt`）、强制停止（`stop`）和队列插话（`steer`/`follow_up`），投递回执不等于模型已经遵从指令。
- `resume` 基于历史会话文件启动新子进程，不是恢复原有操作系统进程。
- 并行修改文件时必须明确共享工作目录与独立 worktree 的隔离边界，避免互相覆盖。
