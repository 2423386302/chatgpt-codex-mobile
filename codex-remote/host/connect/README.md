# Windows 本地连接配置向导

双击 `index.html`，用 Edge/Chrome 打开。所有参数处理都在本地页面完成；无需启动服务器。选择方式、填写实际 HTTPS Origin 和本机端口，再点击“生成说明”。可复制命令或配置后自行审阅、执行。

向导**不是服务管理器**：不会安装工具、登录账户、建立隧道、修改 DNS/防火墙、信任证书或持久化任何供应商配置。它不接收密码、认证 token、API Key、证书内容或私钥。页面禁止网络连接；只有用户点击“官方文档”链接时，浏览器才导航到外站。

`Check-Tools.ps1` 仅用 `Get-Command` 检查 Node、Codex、Tailscale、cpolar、cloudflared、frpc、Caddy 是否在 PATH。它不执行这些工具，不访问网络或打印凭据；未找到 PATH 命令不代表系统一定未安装。

## 支持的说明模板

- **局域网**：使用已有且受手机信任的证书启动 Host HTTPS；网络、本地网络权限与防火墙仍需使用者配置。
- **Tailscale**：推荐私有 Serve；设备和 ACL 须配置妥当。生成命令中的 `--bg` 只有在使用者运行后才产生持久配置。[官方 Serve 文档](https://tailscale.com/docs/reference/tailscale-cli/serve)
- **cpolar**：生成本地端口转发命令；需自行登录并把实际 HTTPS 地址回填，临时域名不保证稳定。[官方教程](https://www.cpolar.com/blog/how-do-i-use-cpolar-to-create-a-tunnel-to-access-the-intranet)
- **cloudflared 临时隧道**：提供临时公开 HTTPS 入口，域名会变，不保证可用性且不支持 SSE。本项目使用事件轮询，但没有据此声称已通过公网真机验收。原生客户端不适配新增的浏览器邮件登录保护。[官方 Quick Tunnels 文档](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/)
- **cloudflared 命名隧道**：生成本地管理配置及手动登录、创建、DNS和运行步骤。UUID/本机凭据路径由用户补齐；配置中不包含凭据内容。[官方本地管理指南](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/do-more-with-tunnels/local-management/create-local-tunnel/)
- **FRP**：模板选择 HTTPS 透传，本地 Host 也必须提供 HTTPS；frps 不替这类代理终止 TLS。服务端认证、端口及 DNS 配置不可省略，但不会在向导收集。[官方 HTTPS/HTTP 代理说明](https://gofrp.org/en/docs/examples/vhost-http/)
- **自有代理/Caddy**：保持 Host 与 PUBLIC_ORIGIN 一致、保留 Authorization，但不记录凭据或正文。Caddy 自动证书仍取决于使用者的 DNS 和网络条件。[官方 Caddy 命令文档](https://caddyserver.com/docs/command-line)
- **iroh**：当前 App 没有原生 iroh 传输实现。节点 ID、`iroh://` 地址不是 HTTPS Origin；不会生成冒充支持的命令。

## 使用顺序

1. 在供应商官方程序中自行准备账号、域名和必要认证，不把秘密复制到此向导。
2. 对临时隧道，先手动取得实际 HTTPS 地址，再回填并重新生成。
3. 在 `codex-remote` 目录手动启动 Host；脚本默认只监听本机回环端口。仅局域网直连模板会明确列出非回环监听和证书参数。
4. 用 iPhone 配对。403 优先核对代理 Host 和 PUBLIC_ORIGIN，证书错误优先修证书链/名称，不关闭校验。
5. 关闭不再需要的 Host 和第三方连接。持久 Serve、DNS、后台服务的回收仍由用户按官方说明执行。

测试：`node --test codex-remote/host/test/connect.test.mjs`。这是纯生成器输入/输出测试，不是供应商服务已连通的证明。
