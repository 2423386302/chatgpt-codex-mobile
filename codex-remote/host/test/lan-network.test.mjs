import test from 'node:test';
import assert from 'node:assert/strict';
import { pairingLink, sameLAN } from '../src/lan.mjs';

const nic = (address, netmask = '255.255.255.0') => ({ WiFi: [{ address, netmask, internal: false, family: 'IPv4' }] });

test('LAN restricts clients to the bound subnet, including non-/24 networks', () => {
  const allowed = sameLAN('192.168.12.34', nic('192.168.12.34'));
  for (const address of ['192.168.12.1','192.168.12.34','192.168.12.251']) assert.equal(allowed(address), true);
  for (const address of ['192.168.13.1','10.0.0.2','::1','127.0.0.1','100.64.1.2','1.1.1.1',undefined]) assert.equal(allowed(address), false);
  const small = sameLAN('172.20.30.131', nic('172.20.30.131','255.255.255.240'));
  assert.equal(small('172.20.30.142'), true);
  assert.equal(small('172.20.30.144'), false);
});
test('LAN mode requires an active, private interface', () => {
  for (const ip of ['127.0.0.1','0.0.0.0','169.254.1.1','100.64.0.2','172.32.0.3','198.51.100.1']) {
    assert.throws(() => sameLAN(ip, nic(ip)));
  }
  assert.throws(() => sameLAN('192.168.1.12', nic('192.168.1.11')));
});
test('pinned QR carries the code and certificate in the fragment and leaves legacy links compatible', () => {
  const code = '0000-0000-0000-0000';
  const pin = '12'.repeat(32);
  const url = new URL(pairingLink('https://192.168.12.34:8787', code, pin));
  assert.equal(url.hash, '#pair=' + code + '&pin=' + pin);
  assert.equal(url.search, '');
  assert.equal(pairingLink('https://test.example', code), 'https://test.example/#pair=' + code);
  assert.throws(() => pairingLink(url.origin, code, '123'));
});
