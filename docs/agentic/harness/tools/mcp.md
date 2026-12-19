# MCP 与 Code Mode

Pi `1.10.0` 已内置 MCP 客户端与 Code Mode，无需再引入外部 `pi-mcp-adapter`。

## 配置来源与凭据边界

- Home Manager 从共享的 `programs.mcp.servers`（[mcp.nix](../../../../modules/home/mcp.nix)）生成 `~/.pi/agent/mcp.json`，与 OpenCode 共用同一份服务定义。
- Nix 生成阶段自动转换环境变量占位符，凭据只在运行时从环境读取，不写入 Nix store。
- 共享条目通过 Nix 修改，不在 `/mcp` 中直接改写 `~/.pi/agent/mcp.json`。Paseo 自带工具由 daemon 按会话注入，不写入此清单。

## Code Mode 取舍

- **默认保留 Code Mode**（[Pi Code Mode 文档](https://docs.pi.dev/latest/mcp#control-tool-exposure)）：避免把所有设施的 MCP 工具 schema 全量塞进上下文。Pi `1.10.0` 已大幅精简 `codemode` 描述，提供 `api()` 按需查签名，并通过 pending namespace 让慢启动 MCP 服务不再阻塞会话启动或无关脚本。
- **按需关闭方式**：如要关掉 Code Mode 但保留 MCP，在用户或项目设置的 `extensions` 中加入 `-builtin:codemode`，并用 `defaultTools` 的 `+tool_search` 保留按需发现，或将少量高频工具设为 `direct`。关闭后应通过实际工具调用验证，不只看 `/mcp` 是否列出服务器。
