# 本地技能阅读器

这是可独立使用的纯静态技能阅读客户端，不需要启动 Host、登录账号或联网。

## Windows 使用

用 Edge 或 Chrome 双击打开同目录 `index.html`。点击“选择技能文件”或“选择技能文件夹”，浏览器只向页面提供你主动选中的文件。文件夹模式会递归寻找名称精确为 `SKILL.md` 的文件。

- 支持名称、描述、相对路径及正文搜索、分类、收藏、只读正文和复制。
- 每次最多载入 500 个技能，每个文件不超过 128 KiB；新选择替换旧列表。
- 正文只放在页面内存，刷新或“清空”即移除；收藏标识保存在当前浏览器本地存储，不保存正文。
- Markdown、HTML、脚本和链接均按纯文本显示，不会执行，也不自动访问链接。
- “复制技能引用”只复制 `$skill-name` 文本，粘贴和发送由使用者自行决定。
- 页面禁止网络连接；没有上传、分析统计、字体/CDN依赖或后台服务。
- 浏览器不允许自动复制时，选中正文并按 Ctrl+C。文件夹选择功能以桌面 Edge/Chrome 为主；其他浏览器可用多选文件。

目录内三个运行文件 `index.html`、`reader.css`、`reader.js` 必须保持在同一目录。不要把私人技能放入公开仓库或构建产物。

## 电脑桥接 / iOS 阅读器

独立 Node 模块 `../src/skills.mjs` 默认只读扫描当前用户 `~/.codex/skills` 和 `~/.agents/skills`。`createSkillLibrary({ roots: [...] })` 可接受由电脑管理员设置的绝对可信目录，不接受手机提交任意文件路径。

认证路由契约：

- `GET /v1/skills?q=关键词&category=分类` 返回 `{ skills, categories, truncated }`。
- `GET /v1/skills/{id}` 返回摘要字段和 `content`；`id` 是服务端生成的 64 位十六进制标识。
- 摘要字段：`id/name/description/category/source/relativePath/insertText`。
- 不返回绝对路径，不执行文档。拒绝目录链接、符号链接、硬链接、越界路径及超大文件；目录深度和数量有界。
- Node 模块的默认正文上限为 128 KiB；扫描上限为 5,000 个条目、1,000 个技能、6 层子目录。

测试：在项目根目录执行 `node --test codex-remote/host/test/skills.test.mjs`。测试只使用临时夹具，不读取、导出或上传你的个人技能。
