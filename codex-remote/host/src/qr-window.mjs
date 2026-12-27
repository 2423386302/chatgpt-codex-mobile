import { spawn } from 'node:child_process';
import { join } from 'node:path';

// The QR payload never appears in process arguments or temporary files.
// Render individual modules at integer scale with a four-module quiet zone.
const display = String.raw`
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$data = [Console]::ReadLine() | ConvertFrom-Json
$n = $data.rows.Length
if ($n -lt 21 -or $n -gt 177) { exit 1 }
$scale = [Math]::Max(3,[Math]::Min(10,[int][Math]::Floor(([System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea.Height-180)/($n+8))))
$w = ($n+8)*$scale
$b = New-Object Drawing.Bitmap $w,$w
$g = [Drawing.Graphics]::FromImage($b)
$g.Clear([Drawing.Color]::White)
for ($y=0;$y -lt $n;$y++) {
    $row = [string]$data.rows[$y]
    for ($x=0;$x -lt $n;$x++) {
        if ($row[$x] -eq '1') {
            $g.FillRectangle([Drawing.Brushes]::Black,($x+4)*$scale,($y+4)*$scale,$scale,$scale)
        }
    }
}
$g.Dispose()
$form = New-Object Windows.Forms.Form
$form.StartPosition='CenterScreen'
$form.Text='Codex Remote   /   iPhone + Wi-Fi'
$form.FormBorderStyle='FixedDialog'
$form.MaximizeBox=$false
$form.BackColor=[Drawing.Color]::White
$form.ClientSize = New-Object Drawing.Size $w,($w+66)
$pic = New-Object Windows.Forms.PictureBox
$pic.Size=$b.Size
$pic.Image=$b
$form.Controls.Add($pic)
$label = New-Object Windows.Forms.Label
$label.Location = New-Object Drawing.Point 0,$w
$label.Size = New-Object Drawing.Size $w,60
$label.TextAlign = 'MiddleCenter'
$label.Font = New-Object Drawing.Font 'Segoe UI',11
$label.Text = $data.origin + [Environment]::NewLine + 'SHA-256   ' + $data.short
$form.Controls.Add($label)
$form.Add_Shown({$form.Activate()})
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 1500
$limit = [DateTime]::UtcNow.AddSeconds(600)
$timer.Add_Tick({ if ([DateTime]::UtcNow -gt $limit -or !(Get-Process -Id $data.parent -ErrorAction SilentlyContinue)) {$form.Close()} })
$timer.Start()
[void]$form.ShowDialog()
$timer.Dispose()
$b.Dispose()
$form.Dispose()
`;

export function presentQR(rows, origin, short) {
  const viewer = spawn(join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
    ['-NoProfile', '-NonInteractive', '-STA', '-Command', display],
    // The first WinForms window also inherits SW_HIDE; this is a user-facing dialog.
    { windowsHide: false, stdio: ['pipe', 'ignore', 'ignore'] });
  const warn = () => console.warn('QR window unavailable. Use the QR in the console.');
  viewer.once('error', warn);
  viewer.once('exit', code => { if (code && viewer.exitCode !== null && !viewer.killed) warn(); });
  viewer.stdin.once('error', () => {});
  viewer.stdin.end(JSON.stringify({ rows, origin, short, parent: process.pid }) + '\n');
  return () => { if (viewer.exitCode === null && !viewer.killed) viewer.kill(); };
}
