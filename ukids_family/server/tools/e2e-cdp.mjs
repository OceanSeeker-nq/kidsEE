/**
 * 零依赖浏览器端到端验证：Chrome DevTools Protocol 驱动真实 Chrome。
 *
 * 踩过的坑（别改回去）：
 *  1) Flutter Web 会注册 Service Worker。要跑最新构建，正确做法是
 *     ——用全新 profile 启动 Chrome——而不是 reload 或 bypass SW
 *     （bypass 会让 flutter 静态资源加载失败，页面空白）。
 *  2) Flutter Web 的 aria 语义树按需重建、时序不稳；
 *     断言一律用 document.body.innerText。
 *  3) 登录不走表单（CDP 键盘对 Flutter 输入框不可靠），
 *     改为 API 拿 token 注入 localStorage，验证聚焦导航结构。
 *
 * 用法：node tools/e2e-cdp.mjs [baseUrl]
 * 前置：后端 npm start；Chrome --remote-debugging-port=9222 已启动
 * 产物：docs/screenshots/e2e-*.png
 */
import fs from 'node:fs';
import path from 'node:path';

const BASE = process.argv[2] || 'http://127.0.0.1:3000';
const CDP = 'http://127.0.0.1:9222';
const OUT = path.resolve('..', 'docs', 'screenshots');

const results = [];
function check(name, ok, detail = '') {
  results.push({ name, ok });
  console.log(`  ${ok ? 'ok  ' : 'FAIL'}  ${name}${detail ? ` — ${detail}` : ''}`);
  return ok;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

class Session {
  constructor(ws) {
    this.ws = ws;
    this.id = 0;
    this.pending = new Map();
    this.netLog = [];
    ws.addEventListener('message', (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.id && this.pending.has(msg.id)) {
        const { resolve, reject } = this.pending.get(msg.id);
        this.pending.delete(msg.id);
        if (msg.error) reject(new Error(JSON.stringify(msg.error)));
        else resolve(msg.result);
        return;
      }
      if (msg.method === 'Network.responseReceived') {
        const { url, status } = msg.params.response;
        if (url.includes('/api/')) this.netLog.push(`${status} ${url.replace(BASE, '')}`);
      }
    });
  }

  send(method, params = {}) {
    const id = ++this.id;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.ws.send(JSON.stringify({ id, method, params }));
      setTimeout(() => {
        if (this.pending.has(id)) {
          this.pending.delete(id);
          reject(new Error(`CDP timeout: ${method}`));
        }
      }, 30000);
    });
  }

  async eval(expression) {
    const { result, exceptionDetails } = await this.send('Runtime.evaluate', {
      expression,
      returnByValue: true,
      awaitPromise: true,
    });
    if (exceptionDetails) throw new Error(exceptionDetails.text || 'eval error');
    return result.value;
  }

  async text() {
    return (await this.eval('(document.body && document.body.innerText) || ""')) || '';
  }

  async shot(name) {
    const { data } = await this.send('Page.captureScreenshot', { format: 'png' });
    fs.mkdirSync(OUT, { recursive: true });
    const file = path.join(OUT, `e2e-${name}.png`);
    fs.writeFileSync(file, Buffer.from(data, 'base64'));
    return file;
  }

  /** 轮询等待页面文本出现关键字。 */
  async waitText(needle, { timeout = 25000 } = {}) {
    const deadline = Date.now() + timeout;
    let last = '';
    while (Date.now() < deadline) {
      last = await this.text();
      if (last.includes(needle)) return last;
      await sleep(700);
    }
    return last;
  }

  async clickText(needle, { timeout = 8000, exact = false } = {}) {
    const deadline = Date.now() + timeout;
    while (Date.now() < deadline) {
      const info = await this.eval(`(() => {
        const needle = ${JSON.stringify(needle)};
        const els = document.querySelectorAll('flt-semantics, [aria-label], [role], span, p, div');
        for (const el of els) {
          const raw = el.getAttribute && el.getAttribute('aria-label');
          const label = (raw || el.textContent || '').trim();
          const hit = ${exact ? 'label === needle' : 'label.includes(needle)'};
          if (!hit) continue;
          const r = el.getBoundingClientRect();
          if (r.width < 4 || r.height < 4 || r.width > 1400 || r.height > 400) continue;
          return { ok: true, x: r.x + r.width / 2, y: r.y + r.height / 2 };
        }
        return { ok: false };
      })()`);
      if (info?.ok) {
        for (const type of ['mousePressed', 'mouseReleased']) {
          await this.send('Input.dispatchMouseEvent', {
            type,
            x: info.x,
            y: info.y,
            button: 'left',
            clickCount: 1,
          });
        }
        await sleep(2200);
        return true;
      }
      await sleep(400);
    }
    return false;
  }
}

async function connect() {
  const targets = await (await fetch(`${CDP}/json/list`)).json();
  const page = targets.find((t) => t.type === 'page');
  if (!page) throw new Error('没有可用的 page target');
  const ws = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => {
    ws.addEventListener('open', resolve);
    ws.addEventListener('error', reject);
  });
  return new Session(ws);
}

async function apiLogin() {
  const res = await fetch(`${BASE}/api/auth/login`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ username: 'parent', password: 'family123' }),
  });
  if (!res.ok) throw new Error(`登录失败: ${res.status}`);
  const data = await res.json();
  return { token: data.token, profiles: data.profiles || [] };
}

async function main() {
  const session = await connect();
  await session.send('Page.enable');
  await session.send('Runtime.enable');
  await session.send('Network.enable');
  await session.send('Emulation.setDeviceMetricsOverride', {
    width: 1440,
    height: 900,
    deviceScaleFactor: 1,
    mobile: false,
  });

  console.log('== 0. API 登录 ==');
  const { token, profiles } = await apiLogin();
  check('家庭账号登录成功', Boolean(token));
  check('存在孩子档案', profiles.length > 0, `${profiles.length} 个`);
  const childId = profiles[0]?.id;

  console.log('\n== 1. 登录页 ==');
  await session.send('Page.navigate', { url: BASE });
  let t = await session.waitText('小芽成长');
  console.log('   文本:', t.slice(0, 80).replace(/\n/g, ' / ') || '(空)');
  check('登录页可渲染', t.includes('小芽成长') || t.includes('登录'));
  await session.shot('01-login');

  console.log('\n== 2. 注入会话 → 孩子端 ==');
  await session.eval(`(() => {
    localStorage.setItem('access_token', ${JSON.stringify(token)});
    localStorage.setItem('active_profile_id', ${JSON.stringify(childId)});
    return true;
  })()`);
  session.netLog = [];
  await session.send('Page.reload');
  t = await session.waitText('今日');
  console.log('   文本:', t.slice(0, 160).replace(/\n/g, ' / ') || '(空)');
  console.log('   网络:', session.netLog.slice(0, 5).join(' | ') || '(无)');
  await session.shot('02-child-today');

  console.log('\n== 3. 儿童端导航结构 ==');
  check('儿童端有「今日」Tab', t.includes('今日'));
  check('儿童端有「探索」Tab', t.includes('探索'));
  const lines = t.split('\n').map((s) => s.trim());
  const legacy = ['发现', '成长', '我的'].filter((x) => lines.includes(x));
  check('儿童端已无四 Tab（发现/成长/我的）', legacy.length === 0, legacy.join(',') || '无残留');

  console.log('\n== 4. 探索页货架 ==');
  const entered = await session.clickText('探索', { exact: true });
  check('可进入探索页', entered);
  if (entered) {
    const et = await session.waitText('动画', { timeout: 15000 });
    console.log('   文本:', et.slice(0, 220).replace(/\n/g, ' / '));
    await session.shot('03-explore');
    for (const shelf of ['动画', '电影', '听听', '英文分级']) {
      check(`探索页有「${shelf}」货架`, et.includes(shelf));
    }
  }

  console.log('\n== 5. 今日页头像菜单 ==');
  await session.clickText('今日', { exact: true });
  await sleep(2500);
  const menuOpen = await session.clickText('更多');
  check('头像菜单可打开', menuOpen);
  if (menuOpen) {
    await sleep(1500);
    const mt = await session.text();
    check('菜单含「成长」', mt.includes('成长'));
    check('菜单含「切换孩子」', mt.includes('切换孩子'));
    await session.shot('04-profile-menu');
  }

  session.ws.close();

  const failed = results.filter((r) => !r.ok);
  console.log(`\n${'='.repeat(56)}`);
  console.log(`${results.length - failed.length}/${results.length} checks passed`);
  if (failed.length) {
    console.log('失败项:');
    for (const f of failed) console.log(` - ${f.name}`);
    process.exit(1);
  }
  console.log('产物：docs/screenshots/e2e-*.png');
}

main().catch((err) => {
  console.error('E2E 异常:', err.message);
  process.exit(1);
});
