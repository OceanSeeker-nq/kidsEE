/**
 * 阶段 2.3 U 值难度 + 剑桥对标验收。
 *
 * 核心行为：
 *   1. U 值算法：级别越高越难，单测各维度
 *   2. U 值范围恒在 0–10
 *   3. 内容接口返回 uValue / cambridge
 *   4. 剑桥映射：P1-6 → Pre-A1，P7-12 → A1，P13-18 → A2，P19-24 → A2+
 *   5. 回填后所有活跃内容都有 U 值
 */
import { db, initializeDatabase } from '../src/db.js';
import {
  computeUValue,
  levelDifficulty,
  durationDifficulty,
  cambridgeFor,
} from '../src/difficulty.js';

initializeDatabase();

const BASE = 'http://127.0.0.1:3000';
let pass = 0;
let fail = 0;

function check(name, ok, detail = '') {
  if (ok) {
    pass++;
    console.log(`  ok   ${name}${detail ? ` — ${detail}` : ''}`);
  } else {
    fail++;
    console.log(`  FAIL ${name}${detail ? ` — ${detail}` : ''}`);
  }
}

async function call(pathname, { token } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  const res = await fetch(`${BASE}${pathname}`, { headers });
  const text = await res.text();
  let data;
  try {
    data = JSON.parse(text);
  } catch {
    data = text.slice(0, 200);
  }
  return { status: res.status, data };
}

console.log('\n=== U 值难度 + 剑桥对标（阶段 2.3） ===\n');

// --- 1. 级别难度阶梯
check('P1 基础难度为 0', levelDifficulty(1) === 0, `${levelDifficulty(1)}`);
check('P6 基础难度为 0', levelDifficulty(6) === 0, `${levelDifficulty(6)}`);
check('P7 进入第二档', levelDifficulty(7) === 1.4, `${levelDifficulty(7)}`);
check('P13 进入第三档', levelDifficulty(13) === 2.8, `${levelDifficulty(13)}`);
check('P19 进入第四档', levelDifficulty(19) === 4, `${levelDifficulty(19)}`);
check('级别难度单调不减', levelDifficulty(1) < levelDifficulty(13) && levelDifficulty(13) < levelDifficulty(24));

// --- 2. 时长难度
check('3 分钟内不增难', durationDifficulty(180) === 0, `${durationDifficulty(180)}`);
check('4 分钟开始增加', durationDifficulty(240) > 0, `${durationDifficulty(240)}`);
check('时长难度封顶 2', durationDifficulty(99999) === 2, `${durationDifficulty(99999)}`);

// --- 3. 综合 U 值
const easy = computeUValue({ levelId: 1, durationSec: 60, language: 'zh', contentRole: 'core', ageMin: 3, ageMax: 3 });
check('最简单内容 U 值低', easy.uValue <= 1, `${easy.uValue}`);
check('返回 breakdown', typeof easy.breakdown === 'object' && 'level' in easy.breakdown);

const hard = computeUValue({ levelId: 24, durationSec: 600, language: 'en', contentRole: 'expand', ageMin: 3, ageMax: 12 });
check('最难内容 U 值高', hard.uValue >= 6, `${hard.uValue}`);
check('U 值不超过 10', hard.uValue <= 10, `${hard.uValue}`);

// 各种极端组合都不越界
let outOfRange = 0;
for (const levelId of [1, 6, 12, 18, 24]) {
  for (const durationSec of [0, 180, 600, 99999]) {
    for (const language of ['zh', 'en']) {
      for (const contentRole of ['core', 'expand']) {
        const r = computeUValue({ levelId, durationSec, language, contentRole, ageMin: 2, ageMax: 12 });
        if (r.uValue < 0 || r.uValue > 10) outOfRange++;
      }
    }
  }
}
check('所有组合 U 值都在 0-10', outOfRange === 0, `越界 ${outOfRange} 次`);

// --- 4. 剑桥映射
check('P1 → Pre-A1', cambridgeFor(1).code === 'Pre-A1', cambridgeFor(1).code);
check('P6 → Pre-A1', cambridgeFor(6).code === 'Pre-A1', cambridgeFor(6).code);
check('P7 → A1', cambridgeFor(7).code === 'A1', cambridgeFor(7).code);
check('P12 → A1', cambridgeFor(12).code === 'A1', cambridgeFor(12).code);
check('P13 → A2', cambridgeFor(13).code === 'A2', cambridgeFor(13).code);
check('P19 → A2+', cambridgeFor(19).code === 'A2+', cambridgeFor(19).code);
check('P24 → A2+', cambridgeFor(24).code === 'A2+', cambridgeFor(24).code);
check('每个映射都有中文文案', cambridgeFor(1).label.includes('剑桥'));

// --- 5. 数据完整性
// 空库时这两项跳过（软件为「空架子」设计，内容由用户导入）
const activeCount = db.prepare("SELECT COUNT(1) AS n FROM contents WHERE status='active'").get().n;
if (activeCount > 0) {
  const missing = db
    .prepare("SELECT COUNT(*) AS n FROM contents WHERE status = 'active' AND u_value IS NULL")
    .get();
  check('所有活跃内容都有 U 值', missing.n === 0, `缺 ${missing.n} 条`);

  const range = db
    .prepare('SELECT MIN(u_value) AS mn, MAX(u_value) AS mx FROM contents WHERE status = \'active\'')
    .get();
  check('库内 U 值范围合理', range.mn >= 0 && range.mx <= 10, `${range.mn} – ${range.mx}`);
} else {
  console.log('  SKIP 所有活跃内容都有 U 值：库里没有内容（空架子设计）');
  console.log('  SKIP 库内 U 值范围合理：库里没有内容');
}

// --- 6. 接口返回
const login = await call('/api/auth/login', {
  method: 'POST',
  body: { username: 'parent', password: 'family123' },
});
// login 用 POST，补一个
const loginRes = await fetch(`${BASE}/api/auth/login`, {
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ username: 'parent', password: 'family123' }),
});
const loginData = await loginRes.json();
const token = loginData.token;
check('登录成功', Boolean(token));

const list = await call('/api/contents?profileId=child_duoduo&type=video&limit=5', { token });
check('列表接口可用', list.status === 200);
const first = (list.data.items || [])[0];
if (first) {
  check('内容带 uValue', typeof first?.uValue === 'number', `${first?.uValue}`);
  check('内容带 cambridge', first?.cambridge && typeof first.cambridge.label === 'string', first?.cambridge?.label);
} else {
  console.log('  SKIP 内容带 uValue：库里没有内容（空架子设计）');
  console.log('  SKIP 内容带 cambridge：库里没有内容');
}

console.log(`\n${pass}/${pass + fail} checks passed\n`);
process.exit(fail === 0 ? 0 : 1);
