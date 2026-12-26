'use strict';
// Pure text/config generation. No process, filesystem or network operations.
(() => {
  const providers = Object.freeze({ tailscale: 'Tailscale 私有网络', lan: '局域网直连 HTTPS', cpolar: 'cpolar', 'cloudflare-quick': 'Cloudflare 临时隧道', 'cloudflare-named': 'Cloudflare 命名隧道', frp: 'FRP HTTPS 透传', proxy: '自有 HTTPS 代理', caddy: 'Caddy HTTPS 代理', iroh: 'iroh 支持边界' });
  const docs = Object.freeze({ tailscale: 'https://tailscale.com/docs/reference/tailscale-cli/serve', cpolar: 'https://www.cpolar.com/blog/how-do-i-use-cpolar-to-create-a-tunnel-to-access-the-intranet', 'cloudflare-quick': 'https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/', 'cloudflare-named': 'https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/do-more-with-tunnels/local-management/create-local-tunnel/', frp: 'https://gofrp.org/en/docs/examples/vhost-http/', caddy: 'https://caddyserver.com/docs/command-line' });
  function buildGuide(input = {}) {
    const mode = input.mode || 'tailscale';
    if (!Object.hasOwn(providers, mode)) throw new Error('未知连接方式。');
    const port = Number(input.port ?? 8787), frpPort = Number(input.frpPort ?? 7000);
    if (![port, frpPort].every(value => Number.isInteger(value) && value >= 1024 && value <= 65535)) throw new Error('端口必须是 1024–65535 的整数。');
    const originText = input.origin || 'https://CHANGE-ME.example';
    if (typeof originText !== 'string' || !/^https:\/\/[A-Za-z0-9.-]+(?::\d{1,5})?\/?$/.test(originText)) throw new Error('请输入精确 HTTPS Origin，不含凭据、路径、查询或命令字符。');
    const origin = new URL(originText);
    if (!origin.hostname.split('.').every(part => /^[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?$/.test(part))) throw new Error('主机名格式无效。');
    const tunnel = input.tunnel || 'codex-remote';
    if (typeof tunnel !== 'string' || !/^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/.test(tunnel)) throw new Error('隧道名只允许字母、数字、下划线和横线。');
    const frpServer = input.frpServer || 'frp.example';
    if (typeof frpServer !== 'string' || !/^[A-Za-z0-9.-]{1,253}$/.test(frpServer)) throw new Error('FRP 地址只填写域名或 IPv4，不含端口或命令字符。');
    const backend = `http://127.0.0.1:${port}`;
    const slash = String.fromCharCode(92);
    const relativeWindows = name => '.' + slash + name;
    const cert = ['C:', 'certs', 'fullchain.pem'].join(slash);
    const key = ['C:', 'certs', 'privkey.pem'].join(slash);
    const credentials = ['C:', 'Users', 'YOUR_USER', '.cloudflared', 'REPLACE_WITH_TUNNEL_UUID.json'].join(slash);
    const launch = `${relativeWindows('Start-Host.ps1')} -PublicOrigin '${origin.origin}' -Port ${port}`;
    const tlsLaunch = `${launch} -ListenAddress '0.0.0.0' -Certificate '${cert}' -PrivateKey '${key}'`;
    const localTLSLaunch = `${launch} -Certificate '${cert}' -PrivateKey '${key}'`;
    const lines = ['# 仅生成说明：本向导不会运行以下命令、安装软件或开放端口。', '# 在 codex-remote 目录手动执行；不要把配对码、API Key、token 或私钥填进本向导。'];
    const notes = ['App 只接受受 iOS 信任的 HTTPS Origin；Host、端口和代理转发的 Host 必须一致。', '外部身份登录页/交互验证码可能不兼容原生 API 客户端。本向导不绕过第三方认证。', '代理不可记录 Authorization 头或请求正文。不要关闭证书验证。'];
    let config = '', configName = '';
    switch (mode) {
      case 'tailscale':
        lines.push(`tailscale serve --bg ${backend}`, 'tailscale serve status', '# 把实际输出的 https://...ts.net 回填到向导后，再启动 Host：', launch);
        notes.push('电脑与手机需在同一 tailnet，并自行配置 ACL。Serve 不是公开 Funnel。--bg 配置会持续运行，停止时按官方说明清理。'); break;
      case 'lan':
        lines.push('# 先准备与手机访问域名/IP匹配、且受 iPhone 信任的证书，再按需手动配置可信来源防火墙：', tlsLaunch);
        notes.push('手机和电脑需网络可达；手机本地网络权限也必须允许。不会自动生成证书、信任CA或修改防火墙。'); break;
      case 'cpolar':
        lines.push(`cpolar http ${port}`, '# 选择实际 HTTPS 转发地址回填；不要使用 HTTP 地址，也不要加入请求Host重写选项。', launch);
        notes.push('自行在 cpolar 官方客户端完成登录；免费/临时地址和配额由服务方决定。随机地址变化后需重配 Origin。'); break;
      case 'cloudflare-quick':
        lines.push(`cloudflared tunnel --url ${backend}`, '# 等待输出实际 https://...trycloudflare.com 地址，回填后启动 Host：', launch);
        notes.push('临时隧道会公开入口，适合测试；地址会变，无可用性保证，不支持 SSE。本客户端事件接口采用轮询；仍须实际验收。不要加依赖浏览器登录的 --allowed-mail。'); break;
      case 'cloudflare-named':
        configName = 'codex-tunnel.yml';
        config = `tunnel: REPLACE_WITH_TUNNEL_UUID\ncredentials-file: '${credentials}'\ningress:\n  - hostname: ${origin.hostname}\n    service: ${backend}\n    originRequest:\n      httpHostHeader: ${origin.host}\n  - service: http_status:404\n`;
        lines.push('# 下列是手动配置流程；登录和创建会改变你的Cloudflare账户，不会由向导执行：', 'cloudflared tunnel login', `cloudflared tunnel create '${tunnel}'`, '# 从创建结果填写配置中的 UUID/凭据文件路径，凭据文件只留本机。', `cloudflared tunnel route dns '${tunnel}' '${origin.hostname}'`, `cloudflared tunnel --config '${relativeWindows(configName)}' run '${tunnel}'`, launch);
        notes.push('此处为本地管理的命名隧道模板；需拥有相应域名并自行完成DNS/认证配置，不安装系统服务。'); break;
      case 'frp':
        configName = 'frpc-codex.toml';
        config = `serverAddr = "${frpServer}"\nserverPort = ${frpPort}\n# 必须自行添加服务端要求的认证与TLS设置；向导不接收认证秘密。\n\n[[proxies]]\nname = "codex-remote-https"\ntype = "https"\nlocalIP = "127.0.0.1"\nlocalPort = ${port}\ncustomDomains = ["${origin.hostname}"]\n`;
        lines.push('# 本模板使用HTTPS透传，frps不负责终止TLS。先准备匹配域名的本地证书：', localTLSLaunch, `frpc -c '${relativeWindows(configName)}'`);
        notes.push('服务端另需配置 vhostHTTPSPort、认证和域名DNS。本模板要求本地Host真的提供HTTPS；不能把https代理直接指向明文HTTP。'); break;
      case 'proxy':
        configName = 'reverse-proxy-checklist.txt';
        config = `Public HTTPS Origin: ${origin.origin}\nUpstream: ${backend}\nPreserve Host: ${origin.host}\nPreserve Authorization header; never log it.\nDo not log request bodies or cache authenticated API responses.\nDo not rewrite /v1 paths or turn JSON responses into login HTML.\n`;
        lines.push('# 在现有受信任代理上手动配置右侧检查清单，然后启动Host：', launch); break;
      case 'caddy':
        configName = 'Caddyfile';
        config = `${origin.host} {\n    reverse_proxy ${backend}\n}\n`;
        lines.push(`caddy reverse-proxy --from '${origin.host}' --to '${backend}'`, `# 或保存右侧 Caddyfile 后：caddy run --config ${relativeWindows('Caddyfile')}`, launch);
        notes.push('Caddy证书签发依赖域名、DNS和入站条件；不会自动替你开放80/443。保持默认Host透传，不用--change-host-header或--insecure。'); break;
      case 'iroh':
        lines.push('# 当前客户端只实现 HTTPS REST 传输，未实现 dsh-mobile 的原生 iroh 协议。', '# 不能把 iroh:// 地址或节点ID当成HTTPS地址，也不能靠HTTP代理转换为原生iroh。', '# 请选用上面的HTTPS连接方式；这里不生成虚假的iroh启动命令。'); break;
    }
    return { title: providers[mode], commands: lines.join('\n'), config, configName, notes, documentation: docs[mode] || '' };
  }
  globalThis.ConnectionGuide = Object.freeze({ buildGuide, providers });
})();
