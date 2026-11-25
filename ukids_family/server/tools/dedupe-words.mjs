/**
 * 词库去重：把演示词的 emoji 配图迁移到官方词，然后归档演示词。
 *
 * 背景：上一轮为了「修假」建了 22 个演示词（`w_*`），带 emoji 配图；
 * 本轮从官方词卡导入了 1360 个词（`official_*`），其中 16 个与演示词同名，
 * 导致词句库里同一个词出现两次。
 *
 * 处理：
 *   1. 找出 `w_*` 与 `official_*` 同名的词
 *   2. 把演示词的 `image_url`（emoji）搬到官方词上（官方词目前没配图）
 *   3. 把演示词的 `status` 改为 `archived`（不删，保留可追溯）
 *   4. 把演示词上的学习进度/收藏迁到官方词上（避免孩子白学）
 *
 * 幂等：重复跑不会产生副作用（已归档的不会再次处理）。
 *
 * 用法：
 *   node tools/dedupe-words.mjs            # 预览
 *   node tools/dedupe-words.mjs --apply    # 执行
 */
import { db, initializeDatabase } from '../src/db.js';
import { nowIso } from '../src/time.js';

const APPLY = process.argv.includes('--apply');
initializeDatabase();

const now = nowIso();
const log = (...a) => console.log(...a);

// 找同名对：演示词（无 official_ 前缀）与官方词
const pairs = db
  .prepare(
    `SELECT
       d.id AS demo_id, d.text AS demo_text, d.image_url AS demo_image,
       o.id AS official_id, o.text AS official_text, o.image_url AS official_image
     FROM words d
     JOIN words o ON LOWER(o.text) = LOWER(d.text)
     WHERE d.status = 'active'
       AND d.id NOT LIKE 'official_%'
       AND o.id LIKE 'official_%'
       AND o.status = 'active'
     ORDER BY d.text`,
  )
  .all();

if (pairs.length === 0) {
  log('没有需要去重的词。');
  process.exit(0);
}

log(`找到 ${pairs.length} 组同名词：\n`);

let emojiMoved = 0;
let progressMoved = 0;
let favoritesMoved = 0;

db.exec('BEGIN');
try {
  for (const p of pairs) {
    const hasEmoji = (p.demo_image || '').startsWith('emoji:');
    const officialHasImage = (p.official_image || '').length > 0;

    log(
      `  ${p.demo_text.padEnd(18)} ${p.demo_id} -> ${p.official_id}` +
        (hasEmoji && !officialHasImage ? '  [迁移 emoji]' : ''),
    );

    // 1. 迁移 emoji（官方词没有配图时才搬）
    if (hasEmoji && !officialHasImage && APPLY) {
      db.prepare('UPDATE words SET image_url = ?, updated_at = ? WHERE id = ?').run(
        p.demo_image,
        now,
        p.official_id,
      );
    }
    if (hasEmoji && !officialHasImage) emojiMoved++;

    // 2. 迁移学习进度：如果官方词还没有该孩子的进度，把演示词的搬过去
    if (APPLY) {
      const demoProgress = db
        .prepare('SELECT * FROM word_progress WHERE word_id = ?')
        .all(p.demo_id);
      for (const pr of demoProgress) {
        const exists = db
          .prepare('SELECT 1 FROM word_progress WHERE profile_id = ? AND word_id = ?')
          .get(pr.profile_id, p.official_id);
        if (!exists) {
          db.prepare(
            'UPDATE word_progress SET word_id = ? WHERE profile_id = ? AND word_id = ?',
          ).run(p.official_id, pr.profile_id, p.demo_id);
          progressMoved++;
        }
      }

      // 3. 迁移收藏（word_favorites 有唯一约束，冲突时直接删掉演示词那条）
      const favs = db.prepare('SELECT * FROM word_favorites WHERE word_id = ?').all(p.demo_id);
      for (const f of favs) {
        const exists = db
          .prepare('SELECT 1 FROM word_favorites WHERE profile_id = ? AND word_id = ?')
          .get(f.profile_id, p.official_id);
        if (!exists) {
          db.prepare(
            'UPDATE word_favorites SET word_id = ? WHERE profile_id = ? AND word_id = ?',
          ).run(p.official_id, f.profile_id, p.demo_id);
          favoritesMoved++;
        } else {
          db.prepare('DELETE FROM word_favorites WHERE profile_id = ? AND word_id = ?').run(
            f.profile_id,
            p.demo_id,
          );
        }
      }

      // 4. 归档演示词
      db.prepare("UPDATE words SET status = 'archived', updated_at = ? WHERE id = ?").run(
        now,
        p.demo_id,
      );
    }
  }
  db.exec(APPLY ? 'COMMIT' : 'ROLLBACK');
} catch (error) {
  db.exec('ROLLBACK');
  console.error('失败已回滚：', error.message);
  process.exit(1);
}

log(APPLY ? '\n=== 已完成 ===' : '\n=== 预览（加 --apply 才执行） ===');
log(`  归档演示词 ${pairs.length} 个`);
log(`  迁移 emoji ${emojiMoved} 个`);
if (progressMoved) log(`  迁移学习进度 ${progressMoved} 条`);
if (favoritesMoved) log(`  迁移收藏 ${favoritesMoved} 条`);

const active = db.prepare("SELECT COUNT(1) AS n FROM words WHERE status='active'").get().n;
const archived = db.prepare("SELECT COUNT(1) AS n FROM words WHERE status='archived'").get().n;
log(`\n  当前在架词 ${active}，归档词 ${archived}`);

const remainingDups = db
  .prepare(
    "SELECT COUNT(1) AS n FROM (SELECT LOWER(text) t FROM words WHERE status='active' GROUP BY LOWER(text) HAVING COUNT(1)>1)",
  )
  .get().n;
log(`  剩余重复词条组：${remainingDups}`);

if (!APPLY) {
  log('\n确认后执行：node tools/dedupe-words.mjs --apply');
}
