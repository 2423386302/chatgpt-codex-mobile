import qrCode from 'qrcode-generator';
import { generateVAPIDKeys, generateRequestDetails } from 'web-push';

export { generateVAPIDKeys, generateRequestDetails };
export function qrRows(value) {
  const qr = qrCode(0, 'M');
  qr.addData(value, 'Byte');
  qr.make();
  const n = qr.getModuleCount();
  return Array.from({ length: n }, (_, y) =>
    Array.from({ length: n }, (_, x) => qr.isDark(y, x) ? '1' : '0').join(''));
}
export function terminalQR(value) {
  const qr = qrCode(0, 'M');
  qr.addData(value, 'Byte');
  qr.make();
  const n = qr.getModuleCount();
  const dark = (x, y) => x >= 0 && y >= 0 && x < n && y < n && qr.isDark(y, x);
  const rows = [];
  // Terminal-independent visible white quiet zone on a dark console.
  for (let y = -4; y < n + 4; y += 2) {
    let row = '';
    for (let x = -4; x < n + 4; x++) {
      row += ['█', '▀', '▄', ' '][Number(dark(x, y)) * 2 + Number(dark(x, y + 1))];
    }
    rows.push(row);
  }
  return rows.join('\n');
}
