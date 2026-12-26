import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { CodexRPC, findCodex } from './protocol.mjs';
import { createBridgeServer } from './server.mjs';
import { validateNetwork } from './security.mjs';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
let rpc; let bridge;
try {
  const network = validateNetwork({
    bindHost: process.env.BIND_HOST || '127.0.0.1', port: Number(process.env.PORT || 8787),
    publicOrigin: process.env.PUBLIC_ORIGIN, tlsCert: process.env.TLS_CERT, tlsKey: process.env.TLS_KEY
  });
  const executable = findCodex();
  const mode = process.env.CODEX_PROXY_SOCKET ? 'proxy' : 'isolated';
  const args = mode === 'proxy' ? ['app-server', 'proxy', '--sock', process.env.CODEX_PROXY_SOCKET] : ['app-server', '--stdio'];
  rpc = new CodexRPC({ command: executable.command, args: [...executable.prefix, ...args] });
  await rpc.start();
  bridge = await createBridgeServer({ rpc, stateDir: process.env.STATE_DIR || join(root, '.state'), network, mode });
  await new Promise((resolve, reject) => { bridge.server.once('error', reject); bridge.server.listen(network.port, network.bindHost, resolve); });
  console.log(`Codex Remote host: ${network.publicOrigin}`);
  console.log(`Pairing code (single use, 10 minutes): ${bridge.pairing.code}`);
  console.log(`Mode: ${mode}. Credentials stay on this computer; paired devices can operate Codex.`);
  if (mode === 'isolated') console.log('This is a separate app-server. Pause desktop work on a thread before explicitly resuming it here. It is not a ChatGPT cloud-chat or desktop-screen mirror.');
  console.log('Tokens are stored as hashes in the local state directory. Never expose the loopback HTTP port directly.');
  rpc.once('closed', () => console.error('Codex disconnected. Stop and restart this host, reconnect, and refresh history.'));
  let closing = false;
  for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, async () => {
    if (closing) return; closing = true; await bridge.close(); process.exitCode = 0;
  });
} catch (error) {
  console.error(`Host startup failed: ${error.message}`);
  if (bridge) await bridge.close(); else if (rpc) await rpc.close();
  process.exitCode = 1;
}
