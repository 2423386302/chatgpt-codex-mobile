# ChatGPT Remote · iPhone 远程 Codex

非官方 iOS 客户端，参照 dsh-mobile 的远程访问设计，为电脑上的 **本地 Codex 工作会话**提供移动端。

## 0.4.0 · 同局域网直连（推荐）

1. 电脑登录 Codex。电脑和 iPhone 接入同一个可信局域网，不要用隔离设备的访客 Wi-Fi。无需 Tailscale、DNS、外网转发或在手机上安装根证书。
2. 完整解压本版电脑端，双击 **Start-LAN.cmd**。使用电脑自带的 Codex 运行环境或 PowerShell 7.4+ 与 Node.js 24+。Windows 若询问，仅允许可信专用网络。保留终端窗口。
3. 自行签名并安装 **0.4.0 或更新版本 IPA**。在 App 内点「＋ → 扫描电脑配对二维码」，对准局域网窗口，核对地址与指纹，点「配对并添加」，允许本地网络访问。不要用 iPhone 系统相机或 Safari 打开自签链接。
4. 码仅一次有效，10 分钟后失效。在主机窗口输入 `pair` 回车换码，`quit` 关闭。扫码页也可粘贴电脑显示的完整配对链接，不能只填 IP 和配对码。请勿向他人发送链接或二维码。

直连模式只绑定选定的私有 IPv4，按网卡子网掩码限定请求来源，使用 HTTPS + 手机扫码绑定的证书 SHA-256 指纹。TLS 证书与密钥只保存在当前 Windows 用户的本地应用数据目录 CodexRemote/lan。网卡地址或证书变化后，请重新扫码；既有电脑记录不会自动切换到新指纹。地址选错时，用 `Start-LAN.cmd -Address 192.168.1.23`（示例地址换成本机实际的局域网地址）。本机无需更改路由器设置。配对后请先暂停电脑上同一会话，再在手机接管。扫码确认相当于授权这部手机访问 Codex 及操作它的工具。

新版添加电脑页面常显配对码填写状态、区分电脑地址与手机名称。截图中系统可能隐藏安全输入框内容，以填写状态为准。找不到主机、配对码失效、证书不一致和本地网络权限问题均有中文提示。

以下远程模式为可选配置，**使用局域网不需要执行下述远程接入步骤**。

## 0.3.0 · iOS 27 液态玻璃与粉色强调色

- 使用 Xcode 27 和 iOS 27 SDK。iOS 26/27 使用 SwiftUI 的原生 Liquid Glass 按钮、输入框与悬浮操作，消息和代码保持普通可读背景。iOS 16–18 及开启“降低透明度”时，使用兼容样式。
- 手机首页左上角滑杆 → 外观 → 强调色 → 粉色。保留青绿、蓝色、紫色及原有偏好。网页版在“设置 → 界面”中独立选择。
- 首次连接：在手机和电脑使用同一 Tailscale 私有网络，按下面的方式 A 取得 HTTPS 地址。电脑解压主机包，双击 `codex-remote/Start-Host.cmd`，在 HTTPS origin 提示处粘贴地址。iPhone 点首页右上角 + → 扫描电脑配对二维码 → 核对地址 → 配对并添加。添加电脑页内置「手机与电脑怎么连接？」分步说明。
- 手机端可直接继续使用 0.2 主机。更新电脑端时请保留原 `host/.state` 与 HTTPS 地址。相同签名身份、同一 App 标识覆盖安装更适合保留设备记录；更换签名后如果无法读取钥匙串，请重新配对。

## 安装与升级

下载本次构建的未签名 IPA 和电脑端 ZIP，两端一起更新。升级前先退出旧主机并备份原来的 `host/.state`，保留目录权限；同一电脑和同一 HTTPS 地址可沿用原设备记录。不要向他人分享配对二维码、链接和状态目录。

- **独立技能阅读器**：Windows 双击 [host/reader/index.html](host/reader/index.html)，选择文件夹或多个 SKILL.md。支持全文检索、分类、收藏、复制原文与技能引用；不需要登录、Node 或联网。
- **iOS 技能阅读器**：首页「本地技能阅读器」无需配对，可从系统文件选择 SKILL.md、搜索正文。连接后从会话列表「技能阅读器」或对话右上角「… → 技能手册」打开电脑上的技能。默认显示电脑当前用户的 `~/.codex/skills` 及 `~/.agents/skills`；如需限制内容，启动时传入 `-SkillRoot`。阅读本身不执行脚本，插入仅填写草稿，须自行确认发送。技能能否被 Codex 调用取决于该主机的实际安装。
- **文件与任务**：增加创建会话、按可用模型列表选模型、工作目录、只读文件浏览、预览、复制相对路径、原件下载和系统分享。支持图片及 UTF-8 文本附件。单图片 8 MiB、文本附件 64 KiB，单次最多 8 件；原件下载 16 MiB，文本预览 256 KiB。
- **配对**：App 可直接扫描主机控制台的二维码或粘贴配对链接，再核对地址并确认。控制台输入 `pair` 更换配对码、`devices` 列出设备、`revoke 设备编号` 撤销、`quit` 退出。电脑端勿将控制台输出录入公共日志。
- **网页客户端**：浏览器打开同一 HTTPS 根地址，单独配对。iPhone 可添加到主屏幕。从“设置”主动启用系统支持的 Web Push，选择任务完成、失败、中断、异常、审批、输入六类。每个订阅只接收本网页设备所控制会话的提醒；不会把原生 App 的配对自动转给网页。勾选“记住授权”会在本浏览器的本站存储持久保存设备令牌，否则只保存到当前会话。建议使用独立、可信域名，勿共用其他站点脚本。通知测试成功仅表示提供商已接受，实际送达须真机验证。
- **界面与诊断**：新增 iPad 可拖动调宽的双栏、外观、字号、强调色、常用导航与设置 8 种语言、主机可达性检查、配对设备管理与脱敏诊断。详细提示和部分操作仍为中文。
- **连接向导**：[host/connect/index.html](host/connect/index.html) 本地生成连接命令和配置示例。详见 [接入说明](host/connect/README.md)。单独附带 [移动接入技能](host/mobile-access/SKILL.md)，不会自动安装。

```powershell
# 在解压后的 codex-remote 目录执行，替换为自己的地址和实际目录
.\Start-Host.ps1 -PublicOrigin 'https://你的电脑.你的网络.ts.net' -WorkspaceRoot 'D:\Projects\Demo' -SkillRoot 'D:\Skills'
```

不传 `-WorkspaceRoot` 时关闭文件浏览。工作区限制只适用于文件浏览器和新建时选择的目录，并非 Codex 的执行沙盒；历史会话使用它们原来的工作目录。不要共享包含隐私或凭据的目录。附件只临时存于主机，异常退出后请检查受保护的 `.state` 中是否残留 uploads 目录。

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
5. 不包含原生 APNs、远程桌面画面或语音。原生提醒仅覆盖应用已接收的事件，网页推送需单独开启。手机锁屏后不保证持续联网；电脑必须开机且桥接进程保持运行。
6. 配对手机能以本机 Codex 的现有权限发起操作。只给自己的可信设备配对；桥接不修改审批策略、沙盒或模型配置。

## Windows 启动

需要电脑已安装并登录 Codex，以及 Node.js 24+。云构建电脑端 ZIP 已包含 QR 与推送模块，无需再安装依赖。源码运行请先在 `host/addons` 执行 `npm ci --ignore-scripts`，否则仅手动配对、不支持网页推送。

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

在有 Xcode 27 的 Mac 上：

```sh
bash codex-remote/scripts/build-ipa.sh
```

输出：`codex-remote/dist/ChatGPT-Remote-unsigned.ipa` 与 `SHA256SUMS.txt`。未签名包不能直接安装，签名期限和设备限制由你选择的签名方式决定。

## 网页外观热更新

可请电脑上的 Codex 修改 `host/web/appearance.json`，或手工编辑。网页前台约每 15 秒加载上述 JSON 的四个字段：`title` 最多 48 个字符、`accent` 可选 teal / blue / violet / amber / pink、`textSize` 可选 standard / large / compact、`density` 可选 regular / compact。只允许外观值，不执行动态脚本；原生 App 独立使用“偏好设置”。

## 与上游的差异

当前是 Codex 适配，不能当作 DSH 插件的完全替代。已做的工作集中在 iOS、HTTPS 主机、浏览器和技能阅读器。不含 iroh、内置隧道进程托管、私有 CA 及自动证书轮换、自动改防火墙、DSH 第三方 WS/插件接口、任意自定义前端代码热加载、原生 Android/Harmony/Windows DSH 客户端。连接向导不会替你登录、安装或启动网络服务。未承诺所有远程通道、Web Push、真机签名或真实模型回复已经验收。

## 本地测试

```powershell
npm ci --prefix .\host\addons --ignore-scripts
node --test .\host\test\*.test.mjs
```

测试使用模拟协议或隔离的临时 Codex profile，不在你的真实会话中发送消息。构建成功不代表已通过 iPhone 真机安装、外网连接或真实模型执行验证。

## 回滚

停止桥接进程即可，不修改 Codex 原安装和配置。卸载手机 App 前建议先撤销设备。电脑的 `host/.state` 保存授权记录；完全重置前先停止服务并备份该目录，再按需要移走，旧令牌将不再被接受。

来源和差异见 `NOTICE.md`；许可证见 `LICENSE`。
