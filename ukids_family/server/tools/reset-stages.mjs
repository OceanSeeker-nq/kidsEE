import { db, initializeDatabase } from '../src/db.js';

initializeDatabase();

const a = db.prepare("DELETE FROM profile_settings WHERE key = 'daily_stages'").run();
console.log('cleared daily_stages:', a.changes);

const b = db.prepare('DELETE FROM daily_tasks').run();
console.log('cleared tasks:', b.changes);

const c = db.prepare('DELETE FROM daily_plans').run();
console.log('cleared plans:', c.changes);

const d = db.prepare('DELETE FROM recordings').run();
console.log('cleared recordings:', d.changes);

const e = db.prepare('DELETE FROM word_progress').run();
console.log('reset word_progress:', e.changes);

const f = db.prepare('DELETE FROM level_challenges').run();
console.log('reset challenges:', f.changes);

const g = db.prepare('DELETE FROM history').run();
console.log('cleared history:', g.changes);

const h = db.prepare('DELETE FROM play_sessions').run();
console.log('cleared sessions:', h.changes);

const i = db.prepare('DELETE FROM quota_usage').run();
console.log('cleared quota usage:', i.changes);

// 清重新生成计划的审计记录，否则每日 2 次限额会卡住测试
const j = db.prepare("DELETE FROM audit_log WHERE action = 'plan_regenerate'").run();
console.log('cleared regen audit:', j.changes);

console.log('active words:', db.prepare("SELECT COUNT(*) AS n FROM words WHERE status='active'").get().n);
