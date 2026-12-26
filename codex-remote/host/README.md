# Codex Remote 主机（0.3）

这是 iPhone 原生客户端和配套网页连接电脑 Codex 的主机程序，需 **Node.js 24+**。核心桥接不依赖 npm 包；终端二维码和 Web Push 使用可选扩展包。

## 安装、启动

先在电脑安装 Codex 并完成登录。主机使用现有 Codex 登录状态，不读取、复制或输出 `auth.json` 或账户 Token。

### 使用云端构建的主机 ZIP

完整解压后，从项目根启动启动脚本，或在 `host` 目录执行：

```powershell
node .\src\main.mjs
```

GitHub Actions 通过 `npm ci --ignore-scripts` 构建扩展包，并将 **`host/addons/node_modules` 一起打包**。请完整保留 `addons`、`src`、`web`，不要只复制 `main.mjs`。

### 使用源码

在 `host` 目录先安装可选扩展包：

```powershell
npm --prefix .\addons ci --ignore-scripts
node .\src\main.mjs
```

未安装扩展包时，基本 API、手工配对和网页仍可使用；终端二维码不可用，推送接口返回 `PUSH_DISABLED`。启动时会明确提示。扩展依赖以 `addons/package-lock.json` 为准。

## 连接方式

默认只监听 `127.0.0.1:8787`。远程连接需要自己配置受信任的 HTTPS 入口，例如 Tailscale HTTPS Serve 或反向代理；设置 `PUBLIC_ORIGIN` 为手机实际访问的**精确 Origin**，不带路径、查询参数、片段或账户信息。

```powershell
$env:PUBLIC_ORIGIN = 'https://你的电脑地址'
$env:WORKSPACE_ROOT = 'G:\你的项目'
node .\src\main.mjs
```

反向代理应保留公网 Host 头并转发到 `127.0.0.1:8787`。不接受跨 Origin 请求，不信任客户端传入的 `X-Forwarded-Host`。**不要直接将明文 8787 端口暴露到公网。**

也可设置 `TLS_CERT`、`TLS_KEY` 为受信任证书和私钥文件，再用 `BIND_HOST` 绑定局域网地址直接提供 HTTPS。非回环明文监听与远程明文 Origin 会被拒绝；手机不提供跳过证书校验的开关。此主机不自动签发证书、安装远程通道或修改防火墙。

### 参数

| 环境变量 | 含义 |
|---|---|
| `BIND_HOST` | 监听地址，默认 `127.0.0.1` |
| `PORT` | 监听端口，默认 `8787` |
| `PUBLIC_ORIGIN` | 手机使用的精确 Origin；远程必须 HTTPS |
| `TLS_CERT`、`TLS_KEY` | 可选的本机 HTTPS 证书/私钥文件，须同时提供 |
| `STATE_DIR` | 私有状态目录，默认 `host/.state` |
| `CODEX_COMMAND` | 可选的 `codex.exe` 或 npm `codex.js` 绝对路径；默认自动查找 |
| `CODEX_PROXY_SOCKET` | 可选的现有 app-server 控制 socket；需自行确认对应实例可用 |
| `WORKSPACE_ROOT` | 文件浏览与新建会话使用的共享根目录；不设置则关闭文件功能 |
| `CODEX_REMOTE_SKILL_ROOTS` | Skills 根目录列表，Windows 用 `;`、Unix 用 `:` 分隔；默认 `~/.codex/skills` 与 `~/.agents/skills` |

## 配对、设备与状态

终端显示随机配对码，有效期 10 分钟，成功使用一次即失效。HTTPS 模式还会显示私有配对链接；安装扩展包且终端支持交互时显示二维码。链接中的配对码同样是凭据，请勿公开分享或截图传播。

交互终端支持：

```text
pair                 换发一次性配对码，不删除已有设备
devices              列出已配对设备
revoke <device-id>    撤销指定设备及其待处理审批/推送订阅
quit                 正常停止主机
```

后台/服务模式没有交互命令，可先前台配对，再使用同一 `STATE_DIR` 部署。主机重启会生成新配对码，但保留已有设备 Token 的验证记录；手机需重新接管会话。

- `devices.json` 存储设备元信息与 **Token 哈希**，不存明文设备 Token。
- `webpush.json`（启用推送后）保存私有 VAPID 密钥及订阅资料，**也属于敏感状态**。
- Windows 状态目录/设备文件限制为当前用户及 SYSTEM；Unix 目录/设备文件权限为 0700/0600。新附件与推送文件位于该私有目录内。
- 不要上传 `.state`、TLS 私钥或任何账户文件。发布 ZIP 不应包含个人状态。
- 配对设备属于完全受信任的操作端：可以浏览 Codex 会话、管理已配对设备并通过 Codex 操作电脑。这不是多租户权限沙盒。

## 会话、模型与能力边界

默认启动一个使用本机 Codex 配置的**独立 app-server**，支持读取持久化会话、明确接管、发送消息/附件、中断、审批与补充输入。它不是桌面画面镜像，不连接普通 ChatGPT 云聊天，也不保证自动加入桌面正在运行的 app-server。

接管现有会话前，请先停止电脑端同一会话的运行，避免两个进程同时写入。选择新的模型时仅传递用户明确选择的模型字段；没有选择时保留 Codex 默认值。不会自动修改审批策略、沙盒或授予持久权限。未知服务器请求会被拒绝，不会自动批准。

新建会话自动归当前设备控制：配置了 `WORKSPACE_ROOT` 时，默认工作目录为该根；可选根下相对目录。未配置时可不传 `cwd`，使用 Codex 的默认工作目录；不能通过手机提供任意绝对路径。

`CODEX_PROXY_SOCKET` 使用 `codex app-server proxy --sock ...`。仅当所指定 socket 确实属于目标实例且可连接时才能用；不自动发现或宣称兼容所有桌面版本。

仍未实现：桌面屏幕遥控、完整交互式 MCP App 画布、原生 IPA 的 APNs、语音实时会话、iOS 后台持续运行、所有 dsh-mobile 远程通道的自动安装/托管。原生 App 进入后台后暂停轮询，回来会恢复连接。

## 工作区、预览与分享

文件接口严格限定 `WORKSPACE_ROOT` 内的相对路径：拒绝遍历、绝对路径、隐藏路径、符号链接、junction、硬链接、特殊设备文件，以及常见密钥/凭据/数据库等敏感名称和扩展名。目录每次最多列 500 项，并返回 `truncated`。

- UTF-8 文本预览最多 **256 KiB**，截断会标记。
- PNG/JPEG/GIF/WebP 图片预览最多 **8 MiB**；其他二进制仅显示元信息。
- 原件下载/分享最多 **16 MiB**，不修改源文件。
- 路径复制的是**相对工作区路径**，并非电脑绝对路径。
- 规则是保守的路径/名称检查，不是内容级防泄漏系统。请只共享必要的项目目录，人工检查待分享内容。

## 手机附件

- 图片：PNG/JPEG/GIF/WebP，最多 **8 MiB/个**；不支持 SVG/任意二进制上传。
- 文本：有效 UTF-8，最多 **64 KiB/个**。
- 每条消息最多 **8 个附件**；纯附件消息允许文本为空。
- 附件绑定上传设备，其他设备不能引用其 ID。
- 当前额度：设备累计 **32 MiB**、主机累计 **64 MiB**、最多 **128 项**。
- 附件是当前主机进程的临时数据，不保证重启后可用；发送后及手机移除附件标记时，暂不立即释放服务器存储。额度用尽需等待任务结束再重启主机，**不要自动重发已超时的消息**。
- 正常停止会清理本次临时上传目录；异常终止可能留下旧 `uploads-*` 目录。确认没有任务引用后，可在电脑端人工清理。

## Skills

支持列出、分类、搜索与读取配置根目录中的 `SKILL.md`。只读扫描，不安装、不运行技能脚本；选中技能由客户端显式加入消息。返回 opaque ID，不接受任意文件读取路径；超限、链接及越界项会被过滤或拒绝。技能正文仍应由用户确认后再使用。

## 网页与 Web Push

使用 HTTPS 入口打开配套网页。推送需浏览器支持 Web Push、用户主动授权并完成订阅；iPhone/iPad 请按浏览器要求将网页作为主屏 Web App 使用。此处是**网页推送，不是原生 IPA 的 APNs**。

支持任务完成、失败、中断、执行异常、等待审批、等待回答六类通知及分类开关。通知只带通用标题/状态，不包含会话正文、命令或文件内容。可发送测试通知；服务端接受不等于已在真机送达。

当前推送订阅端点仅允许 Apple Push 与 Google FCM；其他浏览器推送提供方可能被拒绝。HTTPS、扩展包、系统通知授权、浏览器后台策略与电脑在线状态都会影响送达，未承诺所有系统/浏览器实际推送成功。

## HTTP API

`GET /health` 和网页静态资源不需要设备 Token；`POST /v1/pair` 使用一次性配对码。其余 `/v1/*` 均需 `Authorization: Bearer <device-token>`。不把设备凭据放在查询参数里。

| 方法/路径 | 请求或结果 |
|---|---|
| `POST /v1/pair` | `{code,deviceName}` → `{token,deviceId,name}`，201 |
| `GET /v1/models?cursor=...` | Codex `{data,nextCursor}` |
| `GET /v1/threads?cursor=...` | Codex `{data,nextCursor}` |
| `POST /v1/threads` | `{cwd?,model?}` → `{thread,mode}`，201 |
| `GET /v1/threads/{id}/history?cursor=...` | `{data:[Turn],nextCursor}`，每页 20 个 turn，新到旧 |
| `POST /v1/threads/{id}/resume` | `{}` → `{thread,mode}`；历史单独获取 |
| `POST /v1/threads/{id}/turns` | `{text,attachments?:[id],model?}`；须已接管 |
| `POST /v1/threads/{id}/interrupt` | `{turnId}`；须已接管 |
| `GET /v1/events?after=0` | `{events:[{seq,method,params}],cursor,requests:[{id,method,params}]}` |
| `POST /v1/requests/{id}` | `{result:{decision:"accept"\|"decline"\|"cancel"}}` 或 `{result:{answers:{questionId:{answers:["回答"]}}}}` |
| `GET /v1/workspace?path=...` | `{path,name,entries:[{name,path,type,size}],truncated,limits}` |
| `GET /v1/files/preview?path=...` | `{path,name,mime,kind,size,text?,base64?,truncated}` |
| `GET /v1/files/download?path=...` | 原始字节；带 Content-Type/Content-Disposition |
| `POST /v1/attachments` | `{name,mime,base64}` → `{id,name,mime,size,kind}`，201 |
| `GET /v1/devices` | `{devices:[{id,name,createdAt,current}]}`，不含 Token 哈希 |
| `DELETE /v1/devices/{id}` | 撤销设备；`id=self` 表示当前设备 |
| `GET /v1/diagnostics` | 脱敏状态、计数、能力与限额，不含本机绝对路径/凭据 |
| `GET /v1/skills?q=...&category=...` | `{skills,categories,truncated}` |
| `GET /v1/skills/{id}` | 技能摘要及 `content` |
| `GET /v1/push` | 推送 publicKey 与当前分类 |
| `POST /v1/push` | `{subscription,categories}`，更新网页推送订阅 |
| `DELETE /v1/push` | 删除当前设备网页推送订阅 |
| `POST /v1/push/test` | 测试通知，15 秒限速；返回 accepted 不保证真机送达 |

事件游标必须使用 Int64，建议每秒轮询。`requests` 是当前待处理请求快照，不是追加事件。客户端应缓存 cursor；`after=0` 从当前保留缓冲开始。

统一错误：`{error:{code,message}}`。`EVENTS_EXPIRED` / `BRIDGE_RESTARTED`（409）需要刷新历史，再用 `after=0` 重新轮询；重启后还需重新接管。`bridge/refreshRequired` 事件要求刷新历史。`CODEX_UNAVAILABLE`（503）需要电脑端重启主机并重新连接。**发送超时不等于没有发送成功，先检查历史再决定是否重试。**

## 验证与限制

```powershell
node --test test/*.test.mjs
```

自动测试使用临时目录、合成会话、模拟推送及独立 NDJSON 夹具，不访问真实用户数据或调用付费模型。覆盖 0.1 功能及工作区越界/链接拒绝、附件隔离、模型/新会话路由、Skills、设备与可选网关集成。

本机曾完成真实 Codex 只读初始化、会话列表和未接管历史读取。另一次隔离无工具临时会话测试中，`thread/start` 与 `turn/start` 被接受，但 90 秒内未收到完成事件，已中断；**尚不能宣称真实模型回复闭环或真机完整端到端测试通过**。云端编译、模拟测试、签名安装、真实网络与真机通知是不同验证阶段。
