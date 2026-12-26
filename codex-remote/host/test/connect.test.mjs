import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { runInNewContext } from 'node:vm';

const source = await readFile(new URL('../connect/guide.js', import.meta.url), 'utf8');
const sandbox = { URL }; runInNewContext(source, sandbox);
const { buildGuide, providers } = sandbox.ConnectionGuide;
test('every provider produces text only and optional configuration', () => {
  for (const mode of Object.keys(providers)) {
    const guide = buildGuide({ mode, origin: 'https://codex.example', port: 8877 });
    assert.ok(guide.commands.length > 50); assert.ok(Array.isArray(guide.notes));
    assert.ok(!guide.commands.includes('--insecure'));
    if (mode !== 'iroh') assert.match(guide.commands, /Start-Host\.ps1/);
  }
});
test('untrusted input cannot add shell commands or YAML/TOML fields', () => {
  for (const origin of ['http://host.example', 'https://user:password@host.example', 'https://host.example/path', 'https://host.example?token=x', "https://host.example';calc", 'https://host.example\ncalc']) assert.throws(() => buildGuide({ origin }));
  for (const tunnel of ['safe;calc', 'name\nother', "bad'name"]) assert.throws(() => buildGuide({ tunnel }));
  assert.throws(() => buildGuide({ port: 0 })); assert.throws(() => buildGuide({ port: 65536 }));
  assert.throws(() => buildGuide({ frpServer: 'host"\nauth.token="bad' }));
  assert.throws(() => buildGuide({ mode: '__proto__' }));
});
test('FRP uses real local HTTPS and iroh is not mislabeled HTTP', () => {
  const frp = buildGuide({ mode: 'frp', origin: 'https://codex.example' });
  assert.match(frp.config, /type = "https"/); assert.match(frp.commands, /-Certificate/);
  const iroh = buildGuide({ mode: 'iroh' }); assert.match(iroh.commands, /未实现/); assert.equal(iroh.config, '');
});
test('Caddy preserves default Host and cloudflare named config pins the public Host', () => {
  const caddy = buildGuide({ mode: 'caddy', origin: 'https://codex.example:8443' });
  assert.match(caddy.config, /codex\.example:8443/); assert.ok(!caddy.commands.includes('--change-host-header'));
  const cf = buildGuide({ mode: 'cloudflare-named', origin: 'https://codex.example' });
  assert.match(cf.config, /httpHostHeader: codex\.example/); assert.match(cf.config, /http_status:404/);
});


test('generated Windows paths retain backslashes and template substitutions', () => {
  const slash = String.fromCharCode(92);
  const path = (...parts) => parts.join(slash);
  for (const mode of Object.keys(providers)) {
    const guide = buildGuide({ mode, origin: 'https://codex.example' });
    const output = guide.commands + guide.config;
    assert.ok(![...output].some(c => c.charCodeAt(0) < 32 && ![9, 10, 13].includes(c.charCodeAt(0))), `Unexpected control character for ${mode}`);
    assert.ok(!output.includes('${'), `Unexpanded template for ${mode}`);
    if (mode !== 'iroh') assert.ok(guide.commands.includes(path('.', 'Start-Host.ps1')));
  }
  const lan = buildGuide({ mode: 'lan' });
  assert.ok(lan.commands.includes(path('C:', 'certs', 'fullchain.pem')));
  assert.ok(lan.commands.includes(path('C:', 'certs', 'privkey.pem')));
  const named = buildGuide({ mode: 'cloudflare-named' });
  assert.ok(named.commands.includes(path('.', 'codex-tunnel.yml')));
  assert.ok(named.config.includes(path('C:', 'Users', 'YOUR_USER', '.cloudflared', 'REPLACE_WITH_TUNNEL_UUID.json')));
  assert.ok(buildGuide({ mode: 'frp' }).commands.includes(path('.', 'frpc-codex.toml')));
  assert.ok(buildGuide({ mode: 'caddy' }).commands.includes(path('.', 'Caddyfile')));
});
