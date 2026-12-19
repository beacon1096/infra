# Pi 的职责与实现边界

Pi 只承担单次运行内的模型调用和基本工具执行，不在 Pi 内再造一套工单或消息平台。

## 平台分工

- Multica 管理长期 Agent 身份、工单、父子阶段协同和跨运行交接。
- Coder 工作区提供持久化目录与隔离的执行环境。
- Paseo 承接个人设备和临时工作区上的交互式会话，选择设备、运行时与模型。
- 未来接入聊天软件的 Agent 由上层平台管理身份与入口，不把聊天平台绑定进 Pi 配置。

| 职责 | Pi | 上层平台（Multica / Paseo） |
| --- | --- | --- |
| 目标与范围 | 记住当前运行的目标、验收条件与局部返回点 | 管理需求、工单关系、负责人和最终验收 |
| 任务拆分 | 分解当前执行步骤，超范围依赖时给出拆单建议 | 创建或复用工单、关联依赖并指派运行 |
| 并行执行 | 通过子代理处理边界明确、结果回流当前会话的子任务 | 调度可独立交付、重试或审核的运行 |
| 外部等待 | 持久化检查点并明确阻塞原因，不在一次性 CLI 中无限空等 | 等待依赖完成或人工审批，再触发后续运行 |
| 交付收尾 | 提交修改、运行验证并汇报剩余问题 | 决定工单审核、合并和关闭 |

Multica 的 Pi 适配器按每次运行启动独立的 `pi -p --mode json --session <file>` 进程，不维持常驻 RPC，也没有通用的运行中挂起（live-run park）或任意依赖图调度。跨运行依赖只应通过平台工单与检查点衔接，而不是在 Pi 本地复制调度器。

## 实现边界与版本

公开配置位于 [Pi Home Manager 模块](../../../modules/home/pi.nix)，通过 `flake.nix` 的 `pi-nixpkgs` 输入锁定 Pi `1.10.0`。模块提供以下通用能力。

- 异步命令执行扩展 [pi-exec](../../../modules/home/pi-exec/extension.ts) 及真实 CLI 回归套件 [smoke.py](../../../modules/home/pi-exec/tests/smoke.py)。
- 中断标记扩展 [pi-turn-aborted](../../../modules/home/pi-turn-aborted/extension.ts)。
- 固定版本的联网扩展 [pi-web-access](../../../modules/home/pi-web-access/package.nix)（`0.28.0`）。
- 共享 MCP 清单与本地 LiteLLM provider 注册，运行时凭据从环境变量或 SOPS 解密文件读取，不写入公开仓或 Nix store。
- 请求空闲超时与重试策略在激活阶段写入 `~/.pi/agent/settings.json`，私有仓可在主机层覆盖模型清单与端点。

私有仓的 flake 输入独立锁定公开仓提交。公开模块修改在审查、提交并更新私有仓输入前，不会自动替换私有主机的运行配置。

## Provider 选择

模型网关接入保持本地 Nix 生成的 `litellm.ts` 扩展，暂不替换为 `pi-provider-litellm`。

- Pi 与 OpenCode 共用仓库内维护的模型表，上下文窗口、输出上限和模态声明明确可控。
- `pi-provider-litellm` 的自动发现优先请求 `/model/info`，但当前 Agent key 对该接口返回 403，回退到 `/v1/models` 无法可靠提供上下文与输出预算。
- 当前不需要额外的登录 SSO 或网关侧 MCP 管理层，避免两套扩展同时注册同名 `litellm` provider。

工具层面的具体取舍见 [exec 设计](tools/exec/README.md) 与 [工具目录](README.md#工具与取舍)，截断与中断回合的重放排查见 [截断与中断回合的重放](agent-loop/turn-replay.md)。
