# 反向代理与入口架构 [WIP]

本页记录 `wanxiang` 集群对外与对内 HTTP/HTTPS 流量的入口分层、长连接 Keep-Alive 约束，以及公开仓 `infra` 与私有仓 `infra-private` 之间的配置边界。当前内容作为后续文档专项的基线，具体服务清单和域名映射以实际声明文件为准。

## 入口分层与三条路径

集群服务按流量特征分为三条入口路径。

1. **Cloudflare Tunnel 到 `envoy-external`（默认公网 Web 入口）**
   `wanxiang/kubernetes/apps/network/cloudflare-tunnel/app/helmrelease.yaml` 通过 QUIC 隧道将公网流量回源至集群内的 `envoy-external` Gateway（声明见 `wanxiang/kubernetes/apps/network/envoy-gateway/app/envoy.yaml`）。这条路径适合常规 Web 服务，但受 Cloudflare 代理侧的回源读超时与请求头策略约束。

2. **自建边缘 Caddy 到 Tailscale 暴露的集群 Service（长连接与大负载公网入口）**
   需要绕开 Cloudflare 回源超时、大体积上传限制或非浏览器 SDK 拦截的服务，由自建边缘节点的 Caddy 终止 TLS，再经 Tailnet 转发到集群内通过 Tailscale Operator 暴露的 Service。这类服务在公开仓的 `HTTPRoute` 上标注 `external-dns.alpha.kubernetes.io/controller: none`，防止 `external-dns` 重建指向 Cloudflare 的代理记录。`envoy-external` 仅保留作回退路径。当前采用此模式的服务包括 `litellm`（`wanxiang/kubernetes/apps/ai/litellm/app/httproute.yaml`）、`attic`（`wanxiang/kubernetes/apps/nix/attic/app/httproute.yaml`）与 `forgejo`（`wanxiang/kubernetes/apps/development/forgejo/app/httproute.yaml`）。边缘主机清单、Caddy 配置生成库（`lib/edge-caddy`）与 TLS 证书凭据留在私有仓 `infra-private`。

3. **集群内与 Tailnet 水平分割到 `envoy-internal`（内网入口）**
   `envoy-internal` Gateway 承载集群内与 Tailnet 直连访问，并通过 `wanxiang/kubernetes/apps/network/envoy-gateway/app/service-tailscale.yaml` 以 `internal-ingress` 暴露到 Tailnet。集群节点上的容器镜像拉取等内网流量经水平分割直达 `envoy-internal`，不绕行公网。

## HTTP/1.1 Keep-Alive 与长连接超时约束

反向代理启用上游 HTTP/1.1 连接池时，上游 HTTP 服务器的空闲 keep-alive 超时必须严格大于反向代理的空闲连接池超时，或者由反向代理关闭到该上游的 keep-alive。

如果上游先于反向代理关闭空闲连接，下一次请求落在关闭边界时会撞上连接复用竞态。当请求是携带较大请求体的非幂等 `POST`（例如 `/v1/chat/completions`）时，反向代理写出部分请求体后无法自动重发，客户端会直接收到空响应体的 `502 Bad Gateway`。多轮工具调用场景中，本地工具执行耗时常落在数秒区间，更容易反复命中短空闲超时。

| 链路环节 | 配置位置 | 关键超时与流式参数 |
| --- | --- | --- |
| 自建边缘 Caddy | 私有仓 `lib/edge-caddy` | `transport http` 默认 `keepalive 2m`（120s），SSE 流式路由配置 `flush_interval -1`，LiteLLM 路由关闭上游连接池（`keepalive off`） |
| Envoy Gateway | `wanxiang/kubernetes/apps/network/envoy-gateway/app/envoy.yaml` | `BackendTrafficPolicy` 设置 `timeout.http.requestTimeout: 0s`，开启 `tcpKeepalive`，并在 `reset` 时重试 2 次 |
| LiteLLM（Uvicorn） | `wanxiang/kubernetes/apps/ai/litellm/app/deployment.yaml` | Uvicorn 默认 `timeout_keep_alive` 为 5s，集群部署显式传入 `--keepalive_timeout 150`，在边缘节点尚未发版前即高于 Caddy 默认的 120s |
| LiteLLM 到推理后端 | 私有仓 `terraform/litellm-wanxiang/models.json` | 本地推理路由配置 `timeout: 2400`、`stream_timeout: 2400` 与 `num_retries: 0`，需与客户端请求超时保持同量级 |

## 仓库边界与发布节奏

入口链路横跨两个仓库，变更生效节奏不同。

- **公开仓 `infra`（`main`）** 声明 Envoy Gateway、Cloudflare Tunnel、应用 `HTTPRoute` 及工作负载部署参数（例如 LiteLLM 的 `--keepalive_timeout`）。合并到 `main` 后由 Flux 同步至 `wanxiang` 集群。
- **私有仓 `infra-private`（`main` 与 `prod`）** 维护自建边缘 Caddy 生成库、边缘节点主机配置与 Tailscale 暴露资源。改动合入 `main` 不会直接改变边缘节点运行状态，需要另行晋级 `prod` 分支才会上线。

同时调整上游应用与边缘代理时，先让上游参数兼容当前线上边缘默认值（例如 LiteLLM `--keepalive_timeout 150` 大于 Caddy 默认 120s），再在后续 `prod` 发布时切换边缘 Caddy 配置，可以在不阻塞发版的情况下先消除故障。

## 后续文档专项待补项

- 与 [MeshVPN 中间层与迁移路线](mesh-vpn.md) 对齐服务发现、MagicDNS 与水平分割 DNS 的归属说明。
- 梳理各入口路径的超时、重试与错误码观测手段，统一公私仓的排查入口。
