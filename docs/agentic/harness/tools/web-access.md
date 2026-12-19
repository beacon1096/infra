# web-access：搜索路由与网页抓取

Pi 原生不包含联网搜索工具。我们选用固定版本 `0.28.0` 的 [pi-web-access](https://github.com/nicobailon/pi-web-access)（打包见 [package.nix](../../../../modules/home/pi-web-access/package.nix)，配置见 [pi.nix](../../../../modules/home/pi.nix)），放弃重复向同一模型暴露 Tavily MCP，也未选用仅覆盖 Exa 的 [pi-simple-web-tools](https://github.com/jillesme/pi-simple-web-tools)。

## 路由与功能取舍

- **有序默认路由**：`searchRouting.providers` 设为 `["searxng", "tavily"]`，省略顶层 `provider` 和 `searchProvider` 以免覆盖路由。仅在 `unsupported`、`transient`、`quota`、`network`、`invalid-response` 错误时回退，空结果不触发跨后端回退。模型仍可在单次调用中显式指定 `provider`。
- **来源偏好**：不接入国内搜索后端，也不启用 `provider: "all"`。
- **关闭冗余工作流与启发式核验**：默认 `workflow: "none"`，避免普通搜索拉起 curator 网页界面或额外摘要模型（`/curator` 和 `/websearch` 保留供人工触发）；关闭 `sourceCheck`，其 `assessClaim` 仅靠英文关键词重合与固定字面判断，不可当作事实核验器。
- **正文、PDF 与多媒体**：正文提取仅走本地 HTTP（`allowRemoteHostedProviders: false`），PDF 默认 `unpdf` 本地提取，保留 GitHub clone/PR/issue 集成。暂不默认安装 `ffmpeg` 和 `yt-dlp`（仅指定时间戳抽帧需要）。
- **Gemini Web 按需选用**：不加入默认自动回退链。个人桌面环境允许时通过专用 Chrome profile 加 `libsecret` 读取登录态，临时 Coder 工作区默认关闭 `allowBrowserCookies`。

## 已知坑点

- npm 发布的 `0.28.0` 默认读取 `~/.pi/web-search.json`（与 Git 标签 `v0.28.0` 的 `~/.pi/agent/web-search.json` 不一致）。[pi.nix](../../../../modules/home/pi.nix) 的激活脚本按实际 npm 路径写入，保持文件可写且凭据经运行时命令读取。
- 自建 SearXNG 对 Python 默认 User-Agent 返回 403，配置显式设置 `searxngHeaders.User-Agent = "node"`；扩展不透传 `unresponsive_engines`，HTTP 200 不代表所有上游引擎都健康。
- 网络代理统一由 sing-box 处理，不开启 `ssrf.trustEnvProxy`，避免宽泛绕过本地 SSRF 预检。
