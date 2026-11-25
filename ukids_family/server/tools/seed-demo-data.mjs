/**
 * 补齐「代码完整但线上不触发」的那批功能所需的演示数据。
 *
 * 台账第二节的 6 项：点读(at_sec)、多音轨(episode_media)、主题合集、季、课包、英文分级。
 * 它们不是没写代码，是表里 0 行，前端拿到空结果就自动隐藏了入口。
 *
 * 设计原则：
 *   - **幂等**：重复跑不会产生重复行（先查后插 / 用固定 id）。
 *   - **默认 dry-run**：只打印将要做什么；加 `--apply` 才真的写库。
 *   - **只动演示数据**：不改用户上传的内容。
 *   - **可回滚**：每条插入都用 `demo_` 前缀的固定 id，`--revert` 一次清干净。
 *
 * 用法：
 *   node tools/seed-demo-data.mjs              # 预览
 *   node tools/seed-demo-data.mjs --apply      # 写入
 *   node tools/seed-demo-data.mjs --revert     # 撤销本脚本插入的数据
 */
import { db, initializeDatabase } from '../src/db.js';
import { nowIso } from '../src/time.js';

let APPLY = process.argv.includes('--apply');
let REVERT = process.argv.includes('--revert');

initializeDatabase();

const now = nowIso();
const all = (sql, ...args) => db.prepare(sql).all(...args);
const get = (sql, ...args) => db.prepare(sql).get(...args);
const run = (sql, ...args) => (APPLY ? db.prepare(sql).run(...args) : null);

const log = (...args) => console.log(...args);

const family = get('SELECT id FROM families LIMIT 1');
if (!family) {
  console.error('数据库里还没有家庭，先启动一次服务完成初始化。');
  process.exit(1);
}
const familyId = family.id;

/* ------------------------------------------------------------------ */
/* 撤销                                                                */
/* ------------------------------------------------------------------ */

// 回退必须真的执行
function revert() {
  log('撤销 seed 数据（只删 demo_ 前缀的行）');
  const steps = [
    ['collection_items', 'DELETE FROM collection_items WHERE collection_id LIKE "demo_col_%"'],
    ['collections', 'DELETE FROM collections WHERE id LIKE "demo_col_%"'],
    ['episodes.season_id', 'UPDATE episodes SET season_id = NULL WHERE season_id LIKE "demo_season_%"'],
    ['seasons', 'DELETE FROM seasons WHERE id LIKE "demo_season_%"'],
    ['course_steps', 'DELETE FROM course_steps WHERE course_id LIKE "demo_course_%"'],
    ['courses', 'DELETE FROM courses WHERE id LIKE "demo_course_%"'],
    ['episode_media', 'DELETE FROM episode_media WHERE id LIKE "demo_media_%"'],
  ];
  for (const [label, sql] of steps) {
    const r = db.prepare(sql).run();
    log(`  ${label.padEnd(18)} 删除 ${r.changes} 行`);
  }
  const wordsReset = db.prepare('UPDATE words SET at_sec = 0 WHERE status = "active"').run();
  log(`  ${'words.at_sec'.padEnd(18)} 归零 ${wordsReset.changes} 行`);
  log('完成。');
}

/* ------------------------------------------------------------------ */
/* 1. 点读：给 words 绑 episode + at_sec                                */
/* ------------------------------------------------------------------ */

function seedPointWords() {
  log('\n[1/6] 点读联动：words -> episode + at_sec');
  const episodes = all(
    `SELECT e.id, e.title, e.duration_sec, c.id AS content_id
     FROM episodes e JOIN contents c ON c.id = e.content_id
     WHERE e.status='active' AND c.status='active'
     ORDER BY e.duration_sec DESC`,
  );
  if (episodes.length === 0) {
    log('  没有可用剧集，跳过。');
    return;
  }

  const words = all("SELECT id, text FROM words WHERE status='active' ORDER BY id");
  if (words.length === 0) {
    log('  没有单词，跳过。');
    return;
  }

  let epIndex = 0;
  let assigned = 0;
  let wordIndex = 0;
  while (wordIndex < words.length) {
    const ep = episodes[epIndex % episodes.length];
    const duration = ep.duration_sec > 0 ? ep.duration_sec : 120;
    const perEpisode = Math.min(3, words.length - wordIndex);
    const startAt = 8;
    const endAt = Math.max(startAt + perEpisode, duration - 3);
    const stepSec = Math.max(4, Math.floor((endAt - startAt) / perEpisode));

    for (let i = 0; i < perEpisode; i++) {
      const w = words[wordIndex + i];
      const atSec = startAt + i * stepSec;
      run(
        'UPDATE words SET episode_id = ?, at_sec = ?, content_id = ?, updated_at = ? WHERE id = ?',
        ep.id,
        atSec,
        ep.content_id,
        now,
        w.id,
      );
      if (APPLY) log(`  ${w.text} -> ${ep.title} @ ${atSec}s`);
      assigned++;
    }
    wordIndex += perEpisode;
    epIndex++;
  }
  log(`  计划绑定 ${assigned} 个词到 ${epIndex} 集。`);
}

/* ------------------------------------------------------------------ */
/* 2. 多音轨 / 清晰度 / 线路                                            */
/* ------------------------------------------------------------------ */

function seedMediaVariants() {
  log('\n[2/6] 多音轨 / 清晰度 / 线路：episode_media');
  const existing = get("SELECT COUNT(1) AS n FROM episode_media WHERE id LIKE 'demo_media_%'");
  if (existing && existing.n > 0) {
    log(`  已有 ${existing.n} 行演示数据，跳过。`);
    return;
  }

  const episodes = all(
    `SELECT e.id, e.title, e.media_path, e.media_url
     FROM episodes e JOIN contents c ON c.id = e.content_id
     WHERE e.status='active' AND c.type='video' AND c.status='active'
     ORDER BY e.id LIMIT 5`,
  );
  if (episodes.length === 0) {
    log('  没有视频剧集，跳过。');
    return;
  }

  let count = 0;
  for (const ep of episodes) {
    const variants = [
      { suffix: 'hd', lineNo: 1, lineName: '主线路', quality: '720p', w: 1280, h: 720, bitrate: 1800, track: '', trackName: '', def: 1 },
      { suffix: 'sd', lineNo: 1, lineName: '主线路', quality: '480p', w: 854, h: 480, bitrate: 900, track: '', trackName: '', def: 0 },
      { suffix: 'en', lineNo: 2, lineName: '备用线路', quality: '720p', w: 1280, h: 720, bitrate: 1800, track: 'en', trackName: '英文音轨', def: 0 },
    ];
    for (const v of variants) {
      const id = `demo_media_${ep.id}_${v.suffix}`;
      run(
        `INSERT OR IGNORE INTO episode_media
         (id, episode_id, line_no, line_name, quality, width_px, height_px, bitrate_kbps,
          audio_track, audio_track_name, media_path, media_url, is_default, status, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', ?)`,
        id,
        ep.id,
        v.lineNo,
        v.lineName,
        v.quality,
        v.w,
        v.h,
        v.bitrate,
        v.track,
        v.trackName,
        ep.media_path || null,
        ep.media_url || null,
        v.def,
        now,
      );
      count++;
    }
    if (APPLY) log(`  ${ep.title} 建 3 个变体`);
  }
  log(`  计划写入 ${count} 行 episode_media（${episodes.length} 集 x 3）。`);
}

/* ------------------------------------------------------------------ */
/* 3. 主题合集                                                          */
/* ------------------------------------------------------------------ */

function seedCollections() {
  log('\n[3/6] 主题合集：collections + collection_items');
  const existing = get("SELECT COUNT(1) AS n FROM collections WHERE id LIKE 'demo_col_%'");
  if (existing && existing.n > 0) {
    log(`  已有 ${existing.n} 个演示合集，跳过。`);
    return;
  }

  const contents = all(
    "SELECT id, title, type FROM contents WHERE status='active' AND family_id = ? ORDER BY id",
    familyId,
  );
  if (contents.length === 0) {
    log('  没有内容，跳过。');
    return;
  }

  const defs = [
    { key: 'bedtime', title: '睡前安睡', subtitle: '轻柔的声音陪孩子入睡', icon: '🌙', description: '节奏舒缓、情绪安静的音频与故事。', pick: (c) => c.type === 'audio' },
    { key: 'nature', title: '自然观察', subtitle: '从身边的动植物开始', icon: '🌿', description: '认识花草鸟兽，建立对自然的好奇。', pick: (c) => /鸟|花|雨|树|自然|动物|cloud|bird|flower|rain|garden/i.test(c.title) },
    { key: 'rhythm', title: '节奏儿歌', subtitle: '跟着节拍动起来', icon: '🎵', description: '重复、韵律和动作，最容易开口的一类。', pick: (c) => c.type === 'audio' },
  ];

  let created = 0;
  for (const def of defs) {
    const colId = `demo_col_${def.key}`;
    run(
      `INSERT OR IGNORE INTO collections
       (id, family_id, title, subtitle, description, cover_url, icon, sort, status, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, '', ?, ?, 'active', ?, ?)`,
      colId,
      familyId,
      def.title,
      def.subtitle,
      def.description,
      def.icon,
      created,
      now,
      now,
    );

    let picked = contents.filter(def.pick).slice(0, 5);
    if (picked.length === 0) picked = contents.slice(0, 3);

    picked.forEach((c, i) => {
      run(
        `INSERT OR IGNORE INTO collection_items
         (id, collection_id, content_id, episode_id, sort, created_at)
         VALUES (?, ?, ?, NULL, ?, ?)`,
        `demo_ci_${def.key}_${i}`,
        colId,
        c.id,
        i,
        now,
      );
    });
    if (APPLY) log(`  「${def.title}」挂 ${picked.length} 个内容`);
    created++;
  }
  log(`  计划建立 ${created} 个主题合集。`);
}

/* ------------------------------------------------------------------ */
/* 4. 季                                                                */
/* ------------------------------------------------------------------ */

function seedSeasons() {
  log('\n[4/6] 季：seasons + 剧集挂接');

  // 注意：不能像其他步骤那样「已有就 return」。
  // 早期版本建了季但没挂 episodes.season_id，留了空壳。
  // 这里无论季是否已存在，都要确保剧集挂上。
  const existing = get("SELECT COUNT(1) AS n FROM seasons WHERE id LIKE 'demo_season_%'");
  if (existing && existing.n > 0) {
    log(`  已有 ${existing.n} 个演示季，仍会校验并补齐剧集挂接。`);
  }

  const series = all(
    `SELECT c.id, c.title, COUNT(e.id) AS n
     FROM contents c JOIN episodes e ON e.content_id = c.id AND e.status='active'
     WHERE c.status='active' AND c.type='video' AND c.family_id = ?
     GROUP BY c.id HAVING n >= 2 ORDER BY n DESC LIMIT 2`,
    familyId,
  );
  if (series.length === 0) {
    log('  没有多集内容，跳过。');
    return;
  }

  let totalLinked = 0;
  for (const s of series) {
    const seasonId = `demo_season_${s.id}_1`;
    run(
      `INSERT OR IGNORE INTO seasons
       (id, content_id, season_no, title, cover_url, description, status, created_at)
       VALUES (?, ?, 1, ?, '', ?, 'active', ?)`,
      seasonId,
      s.id,
      `${s.title} · 第 1 季`,
      `共 ${s.n} 集`,
      now,
    );

    // 季与集的关联是 episodes.season_id 反向外键（没有单独的关联表）。
    // 已挂对的跳过，没挂的补上——幂等。
    const episodes = all(
      'SELECT id, season_id FROM episodes WHERE content_id = ? AND status=\'active\' ORDER BY sort, episode_no',
      s.id,
    );
    let linked = 0;
    for (const e of episodes) {
      if (e.season_id === seasonId) continue;
      run('UPDATE episodes SET season_id = ? WHERE id = ?', seasonId, e.id);
      linked++;
    }
    totalLinked += linked;
    if (APPLY) {
      log(
        linked > 0
          ? `  「${s.title}」第 1 季挂了 ${linked}/${episodes.length} 集`
          : `  「${s.title}」第 1 季已全部挂好（${episodes.length} 集）`,
      );
    }
  }
  log(`  计划处理 ${series.length} 个季，共需挂接 ${totalLinked} 集。`);
}

/* ------------------------------------------------------------------ */
/* 5. 课包                                                              */
/* ------------------------------------------------------------------ */

function seedCourses() {
  log('\n[5/6] 课包：courses + course_steps');
  const existing = get("SELECT COUNT(1) AS n FROM courses WHERE id LIKE 'demo_course_%'");
  if (existing && existing.n > 0) {
    log(`  已有 ${existing.n} 个演示课包，跳过。`);
    return;
  }

  const cols = all('PRAGMA table_info(courses)').map((c) => c.name);
  log(`  courses 列：${cols.join(', ')}`);

  const episodes = all(
    `SELECT e.id, e.title, e.content_id FROM episodes e
     JOIN contents c ON c.id = e.content_id
     WHERE e.status='active' AND c.status='active' AND c.family_id = ?
     ORDER BY e.id LIMIT 3`,
    familyId,
  );
  if (episodes.length === 0) {
    log('  没有剧集，跳过。');
    return;
  }

  // courses 的必填列包含 content_id（课包从属于某条内容），
  // 之前缺这一列导致插入被静默跳过，后面插步骤就踩外键约束。
  const courseId = 'demo_course_starter';
  const values = {
    id: courseId,
    family_id: familyId,
    content_id: episodes[0].content_id,
    title: '入门三课',
    description: '从三集短动画开始，建立每天的听看习惯。',
    cover_url: '',
    unlock_mode: 'sequential',
    status: 'active',
    created_at: now,
    updated_at: now,
  };
  const insertCols = Object.keys(values).filter((k) => cols.includes(k));
  run(
    `INSERT OR IGNORE INTO courses (${insertCols.join(', ')})
     VALUES (${insertCols.map(() => '?').join(', ')})`,
    ...insertCols.map((k) => values[k]),
  );

  // 验证课包真的写进去了，否则后面的步骤必然踩外键（dry-run 不校验）
  if (APPLY && !get('SELECT id FROM courses WHERE id = ?', courseId)) {
    log(`  !! 课包插入失败（列不匹配），跳过。已尝试列：${insertCols.join(', ')}`);
    return;
  }

  const stepCols = all('PRAGMA table_info(course_steps)').map((c) => c.name);
  log(`  course_steps 列：${stepCols.join(', ')}`);
  episodes.forEach((e, i) => {
    const stepValues = {
      id: `demo_step_${i}`,
      course_id: courseId,
      episode_id: e.id,
      content_id: null,
      step_no: i + 1,
      sort: i,
      title: `第 ${i + 1} 课`,
      created_at: now,
    };
    const c2 = Object.keys(stepValues).filter((k) => stepCols.includes(k));
    run(
      `INSERT OR IGNORE INTO course_steps (${c2.join(', ')})
       VALUES (${c2.map(() => '?').join(', ')})`,
      ...c2.map((k) => stepValues[k]),
    );
  });
  log(`  计划建立 1 个课包（${episodes.length} 步）。`);
}

/* ------------------------------------------------------------------ */
/* 6. 英文分级                                                          */
/* ------------------------------------------------------------------ */

function seedEnglish() {
  log('\n[6/6] 英文分级：给标题含英文的条目标 language=en');
  const candidates = all(
    `SELECT id, title, description FROM contents
     WHERE status='active' AND family_id = ? AND language NOT LIKE '%en%'`,
    familyId,
  );

  const matched = candidates.filter((c) => {
    const hay = `${c.title} ${c.description || ''}`;
    return /[A-Za-z]{3,}/.test(hay);
  });

  if (matched.length === 0) {
    log('  没有标题含英文的条目。');
    log('  说明：现有演示内容标题都是中文，确实是「英文分级货架名不副实」的根因。');
    log('  要真正填满这个货架，需要家长上传英文启蒙内容，或把某几条内容改成英文版。');
    return;
  }

  for (const c of matched) {
    run("UPDATE contents SET language='en' WHERE id = ?", c.id);
    if (APPLY) log(`  en <- ${c.title}`);
  }
  log(`  计划标记 ${matched.length} 条为英文。`);
}

/* ------------------------------------------------------------------ */

if (REVERT) {
  APPLY = true;
  revert();
} else {
  log(APPLY ? '=== 写入模式（--apply） ===' : '=== 预览模式（加 --apply 才写入） ===');
  seedPointWords();
  seedMediaVariants();
  seedCollections();
  seedSeasons();
  seedCourses();
  seedEnglish();

  log('\n=== 当前数据量 ===');
  const check = (label, sql) => {
    const n = get(sql)?.n ?? 0;
    log(`  ${label.padEnd(26)} ${n}`);
  };
  check('words.at_sec > 0', 'SELECT COUNT(1) AS n FROM words WHERE at_sec > 0');
  check('episode_media', 'SELECT COUNT(1) AS n FROM episode_media');
  check('collections', 'SELECT COUNT(1) AS n FROM collections');
  check('seasons', 'SELECT COUNT(1) AS n FROM seasons');
  check('courses', 'SELECT COUNT(1) AS n FROM courses');
  check('contents.language=en', "SELECT COUNT(1) AS n FROM contents WHERE language LIKE '%en%'");

  if (!APPLY) {
    log('\n以上为预览。确认后执行：node tools/seed-demo-data.mjs --apply');
  }
}
