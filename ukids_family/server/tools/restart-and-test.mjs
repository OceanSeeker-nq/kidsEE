import { execSync, spawn } from 'node:child_process';

// 停掉占用 3000 的进程
try {
  const out = execSync(
    'powershell -NoProfile -Command "(Get-NetTCPConnection -LocalPort 3000 -State Listen -ErrorAction SilentlyContinue).OwningProcess"',
    { encoding: 'utf8' },
  ).trim();
  if (out) {
    execSync(`powershell -NoProfile -Command "Stop-Process -Id ${out} -Force -ErrorAction SilentlyContinue"`);
    console.log('stopped pid', out);
  }
} catch {
  /* ignore */
}

await new Promise((r) => setTimeout(r, 2500));

const child = spawn('node', ['src/index.js'], {
  cwd: process.cwd(),
  detached: true,
  stdio: 'ignore',
  windowsHide: true,
});
child.unref();
console.log('started new server pid', child.pid);

await new Promise((r) => setTimeout(r, 5000));

// 健康检查
const h = await fetch('http://127.0.0.1:3000/health');
console.log('health:', h.status);
