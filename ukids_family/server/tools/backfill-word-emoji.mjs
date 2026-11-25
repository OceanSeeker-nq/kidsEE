/**
 * 回填单词 emoji 配图。
 *
 * 背景：`words.image_url` 一直是空的（22 个词，0 个有图），
 * 孩子看单词卡只有文字，没有可指着认的东西。
 *
 * 做法：把 emoji 以 `emoji:🌱` 的形式写进 image_url。
 * 用前缀区分「emoji 占位」和「家长上传的真实图片路径」——
 * 前端看到 emoji: 前缀就按文字渲染，否则当图片 URL 加载。
 *
 * 可反复运行：只补空的，不覆盖已有真实图片。
 */
import { db, initializeDatabase } from '../src/db.js';
import { emojiFor } from '../src/word_emoji.js';

initializeDatabase();

const rows = db
  .prepare("SELECT id, text, kind, image_url FROM words WHERE status = 'active'")
  .all();

console.log(`共 ${rows.length} 个词`);

const update = db.prepare('UPDATE words SET image_url = ? WHERE id = ?');
let filled = 0;
let skipped = 0;

for (const r of rows) {
  // 已有真实图片（不是 emoji: 前缀）就不动
  if (r.image_url && !r.image_url.startsWith('emoji:')) {
    skipped += 1;
    continue;
  }
  const emoji = emojiFor(r.text, r.kind);
  update.run(`emoji:${emoji}`, r.id);
  filled += 1;
  console.log(`  ${emoji}  ${r.text}`);
}

console.log(`\n回填 ${filled} 个，跳过已有图 ${skipped} 个`);

const stat = db
  .prepare("SELECT COUNT(*) AS n FROM words WHERE status = 'active' AND image_url != ''")
  .get();
console.log(`现在有配图的词：${stat.n} / ${rows.length}`);

db.close();
