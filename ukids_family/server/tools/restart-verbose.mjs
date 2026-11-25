import { execSync, spawn } from 'node:child_process';
import fs from 'node:fs';

try {
  const out = execSync(
    'powershell -NoProfile -Command "(Get-NetTCPConnection -LocalPort 3000 -State Listen -ErrorAction SilentlyContinue).OwningProcess"',
    { encoding: 'utf8' },
  ).trim();
  if (out) {
    execSync(`powershell -NoProfile -Command "Stop-Process -Id ${out} -Force -ErrorAction SilentlyContinue"`);
    console.log('stopped', out);
  }
} catch {}

await new Promise((r) => setTimeout(r, 2500));

const logPath = 'data/server-verbose.log';
const fd = fs.openSync(logPath, 'w');
const child = spawn('node', ['src/index.js'], {
  cwd: process.cwd(),
  detached: true,
  stdio: ['ignore', fd, fd],
  windowsHide: true,
});
child.unref();
console.log('started pid', child.pid, 'log ->', logPath);

await new Promise((r) => setTimeout(r, 5000));
const h = await fetch('http://127.0.0.1:3000/health');
console.log('health:', h.status);
