import { X509Certificate, createHash } from 'node:crypto';
import { isIPv4, BlockList } from 'node:net';
import { networkInterfaces } from 'node:os';

const privateAddresses = new BlockList();
for (const [base, size] of [['10.0.0.0', 8], ['172.16.0.0', 12], ['192.168.0.0', 16]]) {
  privateAddresses.addSubnet(base, size, 'ipv4');
}

export function sameLAN(host, interfaces = networkInterfaces()) {
  if (!isIPv4(host) || !privateAddresses.check(host)) throw new Error('Select a private IPv4 adapter for LAN mode.');
  const addr = Object.values(interfaces).flat().find(item => item?.address === host && !item.internal && item.family === 'IPv4');
  if (!addr || !isIPv4(addr.netmask)) throw new Error('No matching local network adapter. Check the Wi-Fi connection.');
  const number = ip => ip.split('.').reduce((acc, val) => (acc << 8) | Number(val), 0);
  const mask = number(addr.netmask);
  const subnet = number(host) & mask;
  if (mask === 0) throw new Error('Invalid local subnet mask.');
  return peer => isIPv4(peer) && privateAddresses.check(peer) && (number(peer) & mask) === subnet;
}

export function verifyLANCertificate(config, certData, pin) {
  const origin = new URL(config.publicOrigin);
  if (origin.protocol !== 'https:' || origin.hostname !== config.bindHost || Number(origin.port || 443) !== config.port ||
      !config.tlsCert || !config.tlsKey || !isIPv4(config.bindHost) || !privateAddresses.check(config.bindHost)) {
    throw new Error('LAN pairing requires the exact local HTTPS endpoint.');
  }
  const leaf = new X509Certificate(certData);
  const digest = createHash('sha256').update(leaf.raw).digest('hex');
  if (digest !== pin || !leaf.checkIP(config.bindHost) || Date.now() < leaf.validFromDate.getTime() ||
      Date.now() >= leaf.validToDate.getTime()) {
    throw new Error('LAN certificate or address changed. Restart Start-LAN.cmd.');
  }
}

export function pairingLink(origin, code, pin) {
  if (pin !== undefined && !/^[0-9a-f]{64}$/.test(pin)) throw new Error('Invalid LAN certificate fingerprint.');
  return origin + '/#pair=' + code + (pin ? '&pin=' + pin : '');
}
