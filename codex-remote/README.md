# ChatGPT Remote · iPhone 远程 Codex

非官方 iOS 客户端，参照 dsh-mobile 的远程访问设计，为电脑上的 **本地 Codex 工作会话**提供移动端。

## 能做什么

- 配对多台电脑；查看、搜索和分页浏览本机 Codex 会话。
- 查看消息和工具摘要；接管已保存会话后发送消息、接收增量回复、停止任务。
- 在手机上处理受支持的命令/文件审批和补充输入问题。
- 手机令牌存入 Keychain；电脑保存令牌哈希；一次性配对码十分钟过期。
- iOS 16+，iPhone/iPad，深浅色；产物为 **未签名 arm64 IPA**，由使用者自行签名安装。

## 先说明边界

1. **不是 ChatGPT 网页壳，也不是使用 API Key 的独立聊天客户端。** 不读取普通 ChatGPT 云端聊天。
2. 默认启动独立 `codex app-server`，读取同一用户的本地持久化会话。它不等于桌面当前 app-server 的实时镜像；桌面界面可能需要重新打开会话才能刷新。
3. **接管前先停止电脑上同一会话的任务。** 独立进程无法可靠判断另一个桌面进程是否仍在运行同一线程。手机必须显式点击接管，未接管不能发送。
4. 可选 `CODEX_PROXY_SOCKET` 连接已有 app-server 控制 socket；本机默认 socket 的连接尚未验证成功，不能视为已支持桌面同实例接管。
5. 不包含 APNs/后台长期任务推送、远程桌面画面、语音或附件上传。手机锁屏后不保证持续联网；电脑必须开机且桥接进程保持运行。
6. 配对手机能以本机 Codex 的现有权限发起操作。只给自己的可信设备配对；桥接不修改审批策略、沙盒或模型配置。

## Windows 启动

需要电脑已安装并登录 Codex，以及 Node.js 24+。不需要 `npm install`，主机无第三方 Node 依赖。

协议按本机 `codex-cli 0.180.0-alpha.5.1` 生成并验证。其他版本如缺少 `thread/turns/list` 等接口会返回明确错误；本版不保证兼容旧版 CLI，也不会自动升级或修改你的 Codex。

推荐通过你自己的 HTTPS 反向代理连接。主机默认只监听 `127.0.0.1:8787`，不会自动开放防火墙或公网端口。

### 方式 A：Tailscale 私有网络

电脑和 iPhone 安装 Tailscale 并登录同一私有网络。使用 Tailscale Serve 为本机端口提供 HTTPS；仅在自己的设备/ACL范围中使用，不需要 Funnel 公网入口。

```powershell
tailscale serve --bg http://127.0.0.1:8787
tailscale serve status
```

上述命令使用 Tailscale 的 HTTPS 反向代理功能，参见 [Tailscale Serve 官方命令说明](https://tailscale.com/docs/reference/tailscale-cli/serve)。`--bg` 会持久运行，停用时请同时关闭 Serve 配置。

记下显示的 `https://你的电脑.你的网络.ts.net`，再运行：

```powershell
.\Start-Host.ps1 -PublicOrigin 'https://你的电脑.你的网络.ts.net'
```

如果 PowerShell 不允许脚本执行，可直接在 `codex-remote` 目录执行：

```powershell
$env:PUBLIC_ORIGIN = 'https://你的电脑.你的网络.ts.net'
node .\host\src\main.mjs
```

如果没有在 PATH 中找到 Codex，指定 `CODEX_COMMAND` 为实际 `codex.exe` 路径。启动脚本会尝试自动寻找 Microsoft Store 的 Codex 安装。

### 方式 B：已有 HTTPS 域名 / 证书

将你控制的 HTTPS 反向代理指向 `127.0.0.1:8787`，设置 `PUBLIC_ORIGIN` 为该精确 HTTPS Origin。不要把配对码或令牌放进 URL。代理应保留 Host，不能记录 Authorization 请求头或请求正文。

也可直接使用受 iPhone 系统信任的证书监听：

```powershell
.\Start-Host.ps1 -PublicOrigin 'https://你的域名:8787' -ListenAddress '0.0.0.0' -Certificate 'C:\证书\fullchain.pem' -PrivateKey 'C:\证书\privkey.pem'
```

直连需要自行配置防火墙，仅允许可信来源。App 不忽略 TLS 校验，不提供“接受任意证书”。证书私钥和配对状态不要上传 GitHub。

## iPhone 使用

1. 自行签名 `ChatGPT-Remote-unsigned.ipa` 并安装。
2. 打开 App，添加电脑，填写自己的 HTTPS 地址和电脑窗口中的一次性配对码。
3. 浏览会话；停止桌面同一会话后，在手机中确认接管。
4. 输入消息；必要时在手机处理审批或补充问题。默认不自动批准任何请求。
5. 使用设备撤销/删除功能结束授权；关闭电脑桥接窗口可立即停止所有远程访问。

## 构建 IPA

仓库的 `ChatGPT Remote - unsigned IPA` GitHub Actions 工作流会运行主机测试、编译设备 arm64 App 并上传未签名 IPA。无需 Apple 证书，不上传任何本机登录信息。

有 Mac 时：

```sh
bash codex-remote/scripts/build-ipa.sh
```

输出：`codex-remote/dist/ChatGPT-Remote-unsigned.ipa` 与 `SHA256SUMS.txt`。未签名包不能直接安装，签名期限和设备限制由你选择的签名方式决定。

## 本地测试

```powershell
node --test .\host\test\*.test.mjs
```

测试使用模拟协议或隔离的临时 Codex profile，不在你的真实会话中发送消息。构建成功不代表已通过 iPhone 真机安装、外网连接或真实模型执行验证。

## 回滚

停止桥接进程即可，不修改 Codex 原安装和配置。卸载手机 App 前建议先撤销设备。电脑的 `host/.state` 保存授权记录；完全重置前先停止服务并备份该目录，再按需要移走，旧令牌将不再被接受。

来源和差异见 `NOTICE.md`；许可证见 `LICENSE`。
