# Multica 服务与 daemon

Multica 管理长期 Agent 身份、工单、Autopilot 和任务运行；Coder 提供实际执行的工作区。它们是两层系统，不应把万象中的 Multica Web 服务误认为执行 agent 的机器。

## 万象服务

`wanxiang/kubernetes/apps/development/multica/` 使用 `0.17.3` Helm chart 与上游官方镜像（上游 `v0.17.3` 已内置 webhook delivery 去重锁，不再依赖 `0.6.0-beacon.1` 下游补丁），前后端与 Docs 实时协同服务 `collab` 各一副本，数据库为外部 PostgreSQL。配置关闭公开注册和用户自行创建工作区，启用 VCS 集成；入口为集群 Gateway 的 HTTPS 路由（`/ws`、`/collab` 与健康检查直连后端）。Renovate 审查流程另见 [Multica 合并门禁](../../workflow/infra-ops/renovate-multica-gate.md)。`vcsIntegrationEnabled` 只打开集成入口；工单显示 Forgejo PR 还需工作区的 VCS connection、仓库 webhook，以及审核回调时把 issue 标识回写 PR。现状、历史 schema 修复与 n8n 回写见 [Paseo 与 Multica 的 Forgejo 集成](../forgejo-integration.md)。这些是仓库声明，不代表此刻 Pod 健康状态。

## 执行 daemon

Coder 的 `coding-agent` 模板位于 `wanxiang/kubernetes/apps/development/coder/templates/coding-agent/main.tf`。每个工作区有持久化的 `/home/coder` 卷，工作目录为 `/home/coder/workspace`；工作区镜像含本仓固定打包的 `multica` CLI `0.17.3` 和 Pi 等 agent 工具。Coder agent 的启动脚本在 CLI 可用时执行 `multica daemon start`，失败时查询 `multica daemon status`。因此 daemon 依附 Coder 工作区生命周期，不是 Multica HelmRelease 里另一个常驻执行器。

工作区启动时挂载运行所需凭据、Git SSH 和模型入口；具体授权由 Secret 与工作区模板控制，不在本文复制凭据内容。执行中的 agent 应先确认当前工单、运行 ID 和目录，再对代码或其他资源操作；不能因为同一工作区里有未提交改动，就推断它们属于自己的任务。

Multica 与 Pi 的职责边界见 [Pi 的职责与实现边界](../../harness/pi.md)，Daemon 的任务内身份和 CLI 细节见 [任务执行](task-exec-flow.md)。
