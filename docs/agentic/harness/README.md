# Agent 执行层

本目录记录 Pi 的职责边界、按工具拆分的选型取舍，以及 Agent 循环机制排查结论。

## 核心边界

- [Pi 的职责与实现边界](pi.md)
- [pstack 技能组接入边界](pstack.md)

## 工具与取舍

- [exec：同步、自动让出与完成通知](tools/exec/README.md)（[候选方案参考](tools/exec/reference.md)）
- [edit：保留原生实现](tools/edit.md)
- [todo：可见进度、返回路径与拆单边界](tools/todo.md)
- [subagent：单一主代理短时并行](tools/subagent.md)
- [web-access：搜索路由与网页抓取](tools/web-access.md)
- [MCP 与 Code Mode](tools/mcp.md)

## Agent 循环与记忆

- [截断与中断回合的重放](agent-loop/turn-replay.md)
- [Agent 记忆](memory.md)
