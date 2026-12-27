import { pairingLink } from './lan.mjs';
import { presentQR } from './qr-window.mjs';
import { delimiter, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { CodexSupervisor } from './supervisor.mjs';
import { findCodex } from './protocol.mjs';
import { createBridgeServer } from './server.mjs';
import { createGateway } from './gateway.mjs';
import { createSkillLibrary } from './skills.mjs';
import { createInterface } from 'node:readline';
import { PairingCode, validateNetwork } from './security.mjs';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
let rpc; let bridge;
try {
  const network = validateNetwork({
    bindHost: process.env.BIND_HOST || '127.0.0.1', port: Number(process.env.PORT || 8787),
    publicOrigin: process.env.PUBLIC_ORIGIN, tlsCert: process.env.TLS_CERT, tlsKey: process.env.TLS_KEY
  });
  const pin = process.env.CODEX_LAN_PIN;
  if (pin !== undefined) {
    if (!/^[0-9a-f]{64}$/.test(pin)) throw new Error('Invalid LAN pin. Restart Start-LAN.cmd.');
    network.lanPin = pin;
  }
  const executable = findCodex();
  const mode = process.env.CODEX_PROXY_SOCKET ? 'proxy' : 'isolated';
  const args = mode === 'proxy' ? ['app-server', 'proxy', '--sock', process.env.CODEX_PROXY_SOCKET] : ['app-server', '--stdio'];
  rpc = new CodexSupervisor({ command: executable.command, args: [...executable.prefix, ...args] });
  await rpc.start();
  const stateDir = process.env.STATE_DIR || join(root, '.state');
  let addons;
  try { addons = await import('../addons/index.mjs'); }
  catch { console.warn('QR and Web Push are unavailable. For source builds run npm ci --ignore-scripts in host/addons.'); }
  const gateway = createGateway({ stateDir, origin: network.publicOrigin, addons });
  const roots = process.env.CODEX_REMOTE_SKILL_ROOTS?.split(delimiter).map(p => p.trim()).filter(Boolean);
  const skillLibrary = createSkillLibrary({ roots });
  bridge = await createBridgeServer({ rpc, stateDir, network, mode, gateway,
    workspaceRoot: process.env.WORKSPACE_ROOT, skillLibrary });
  await new Promise((resolve, reject) => { bridge.server.once('error', reject); bridge.server.listen(network.port, network.bindHost, resolve); });
  console.log(`Codex Remote host: ${network.publicOrigin}`);
  let closeQR;
  const hideCode = () => { closeQR?.(); closeQR = undefined; };
  bridge.server.on('close', hideCode);
  if (pin) {
    const expiry = setInterval(() => {
      if (bridge.pairing.used || bridge.pairing.expiresAt <= Date.now()) hideCode();
    }, 1000);
    expiry.unref();
    bridge.server.once('close', () => clearInterval(expiry));
    process.once('exit', hideCode);
  }
  const showCode = () => {
    hideCode();
    const link = pairingLink(network.publicOrigin, bridge.pairing.code, pin);
    const short = pin ? pin.slice(0, 12) + '...' + pin.slice(-8) : '';
    if (pin) console.log('局域网 · 用新版 App 扫码，允许本地网络访问。SHA-256: ' + short);
    console.log('Pairing code (single use, 10 minutes): ' + bridge.pairing.code);
    if (network.publicOrigin.startsWith('https:')) {
      console.log('Private pairing link (do not share): ' + link);
      if (pin && process.platform === 'win32' && process.stdout.isTTY && addons?.qrRows) {
        try { closeQR = presentQR(addons.qrRows(link), network.publicOrigin, short); }
        catch { console.warn('Use the QR in the console.'); }
      }
      if (addons && process.stdout.isTTY) {
        try { console.log(addons.terminalQR(link)); } catch { console.log('Use the pairing link or enter the code manually.'); }
      }
    }
  };
  if (!pin || !bridge.devices.devices.length) showCode();
  else console.log('已保留原设备配对。手机请返回电脑列表重新进入；要添加其他设备，输入 pair。');
  if (process.stdin.isTTY) {
    const terminal = createInterface({ input: process.stdin, output: process.stdout });
    console.log('Local commands: pair = replace code, devices = list devices, revoke <device-id> = remove device, quit = stop.');
    terminal.on('line', async line => {
      const cmd = line.trim();
      if (cmd === 'pair') { Object.assign(bridge.pairing, new PairingCode()); showCode(); }
      if (cmd === 'devices') for (const d of bridge.devices.devices) console.log(d.id, JSON.stringify(d.name), d.createdAt);
      if (cmd.startsWith('revoke ')) {
        const id = cmd.slice(7).trim();
        if (!bridge.devices.devices.some(d => d.id === id)) return console.log('Device not found.');
        try { await bridge.revokeDevice(id); console.log('Device revoked.'); }
        catch { console.warn('Device revocation failed. Check state directory.'); }
      }
      if (cmd === 'quit') { terminal.close(); await bridge.close(); }
    });
    terminal.on('SIGINT', () => { terminal.close(); process.emit('SIGINT'); });
  }
  console.log('Shared workspace: ' + (process.env.WORKSPACE_ROOT ? 'configured' : 'not configured (file browser off)'));
  console.log(`Mode: ${mode}. Credentials stay on this computer; paired devices can operate Codex.`);
  if (mode === 'isolated') console.log('This is a separate app-server. Pause desktop work on a thread before explicitly resuming it here. It is not a ChatGPT cloud-chat or desktop-screen mirror.');
  console.log('Tokens are stored as hashes in the local state directory. Never expose the loopback HTTP port directly.');
  rpc.on('closed', reason => {
    const kind = /frame limit/.test(reason?.message) ? '数据帧过大' :
      /invalid protocol/.test(reason?.message) ? '响应格式异常' : '本地子进程中断';
    console.warn('正在自动重连 Codex：' + kind + '。不会自动重发操作。');
  });
  rpc.on('ready', () => console.log('Codex 已重新连接，请在手机刷新会话并按需重新接管。'));
  let closing = false;
  for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, async () => {
    if (closing) return; closing = true; await bridge.close(); process.exitCode = 0;
  });
} catch (error) {
  console.error(`Host startup failed: ${error.message}`);
  if (bridge) await bridge.close(); else if (rpc) await rpc.close();
  process.exitCode = 1;
}
