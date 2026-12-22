# 平台设计与部署

- [TPM 托管密钥与 Secret](tpm.md)：跨主机的硬件身份与登记流程。
- [nix-darwin 远程部署](deploy-nix-darwin.md)：脚本入口和部署边界。
- [NixOS 容器镜像](container-images.md)：私有仓的 NixOS-in-container 实例及运行时密钥边界。
- [MeshVPN 中间层与迁移路线](mesh-vpn.md) [WIP]：Tailscale 与 NetBird 并存、按前缀灰度及独立的 DNS 工作项。
- [反向代理与入口架构](reverse-proxy.md) [WIP]：Cloudflare Tunnel、自建边缘 Caddy 与 Envoy Gateway 分层及 Keep-Alive 超时约束。
