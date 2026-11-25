/**
 * 阶段 5 · D7：数据库自动备份。
 *
 * 目标：家里自己部署，最怕的是一次误操作把 sprout.db 写坏。
 * 这里给一个「够用就好」的方案，不引入额外依赖：
 *
 *   - 用 SQLite 自带的 `VACUUM INTO` 做在线一致性快照
 *     （比直接拷文件安全：WAL 模式下拷文件可能拿到半截事务）
 *   - 默认每 6 小时一次 + 进程启动时立刻备份一次
 *   - 只保留最近 N 份（默认 14），按文件名里的时间戳排序
 *   - 可选：备份失败只记日志，绝不影响主服务
 *
 * 环境变量：
 *   BACKUP_DIR          备份目录，默认 <DATA_DIR>/backups
 *   BACKUP_INTERVAL_H   备份间隔小时数，默认 6；设为 0 关闭定时备份
 *   BACKUP_KEEP         保留份数，默认 14
 */
import fs from 'node:fs';
import path from 'node:path';

import { db } from './db.js';
import { DATA_DIR } from './config.js';

export const BACKUP_DIR = process.env.BACKUP_DIR
  ? path.resolve(process.env.BACKUP_DIR)
  : path.join(DATA_DIR, 'backups');

export const BACKUP_INTERVAL_H = Number(process.env.BACKUP_INTERVAL_H ?? 6);
export const BACKUP_KEEP = Number(process.env.BACKUP_KEEP ?? 14);

const FILE_PREFIX = 'sprout-';
const FILE_SUFFIX = '.db';

let timer = null;
let lastResult = null;

function pad2(n) {
  return String(n).padStart(2, '0');
}

/** 生成形如 sprout-2026-11-24T073000.db 的文件名（本地时间，便于人肉辨认）。 */
export function backupFileName(date = new Date()) {
  const stamp =
    `${date.getFullYear()}-${pad2(date.getMonth() + 1)}-${pad2(date.getDate())}` +
    `T${pad2(date.getHours())}${pad2(date.getMinutes())}${pad2(date.getSeconds())}`;
  return `${FILE_PREFIX}${stamp}${FILE_SUFFIX}`;
}

/** 列出已有备份，按时间从新到旧。 */
export function listBackups() {
  try {
    if (!fs.existsSync(BACKUP_DIR)) return [];
    return fs
      .readdirSync(BACKUP_DIR)
      .filter((f) => f.startsWith(FILE_PREFIX) && f.endsWith(FILE_SUFFIX))
      .map((f) => {
        const full = path.join(BACKUP_DIR, f);
        const stat = fs.statSync(full);
        return {
          name: f,
          path: full,
          size: stat.size,
          mtime: stat.mtime.toISOString(),
          // 同一秒内撞名会加 -1/-2 后缀，按 (时间戳, 后缀号) 排序才准
          sortKey: backupSortKey(f),
        };
      })
      .sort((a, b) => (a.sortKey < b.sortKey ? 1 : a.sortKey > b.sortKey ? -1 : 0));
  } catch {
    return [];
  }
}

/** 从文件名提取可排序的 key：时间戳 + 补零后的后缀序号。 */
function backupSortKey(name) {
  // sprout-2026-11-24T073000.db  /  sprout-2026-11-24T073000-2.db
  const m = /^sprout-(.+?)(?:-(\d+))?\.db$/.exec(name);
  if (!m) return name;
  const stamp = m[1];
  const suffix = Number(m[2] || 0);
  return `${stamp}|${String(suffix).padStart(4, '0')}`;
}

/** 删除超出保留份数的旧备份。返回删除的文件名。 */
export function pruneBackups(keep = BACKUP_KEEP) {
  const limit = Math.max(1, Number(keep) || 1);
  const all = listBackups();
  const removed = [];
  for (const item of all.slice(limit)) {
    try {
      fs.unlinkSync(item.path);
      removed.push(item.name);
    } catch {
      /* 删不掉就算了，下次再试 */
    }
  }
  return removed;
}

/**
 * 执行一次备份。
 * @returns {{ok: boolean, file?: string, size?: number, removed?: string[], error?: string}}
 */
export function backupNow() {
  const startedAt = Date.now();
  try {
    fs.mkdirSync(BACKUP_DIR, { recursive: true });
    const name = backupFileName();
    const target = path.join(BACKUP_DIR, name);
    // VACUUM INTO 会先检查目标不存在，重复秒级备份时加后缀避免撞名
    let finalPath = target;
    let finalName = name;
    let n = 1;
    while (fs.existsSync(finalPath)) {
      finalName = name.replace(FILE_SUFFIX, `-${n}${FILE_SUFFIX}`);
      finalPath = path.join(BACKUP_DIR, finalName);
      n += 1;
    }
    // 用参数绑定写路径，避免引号问题
    db.prepare('VACUUM INTO ?').run(finalPath);
    const size = fs.statSync(finalPath).size;
    const removed = pruneBackups();
    lastResult = {
      ok: true,
      file: finalName,
      size,
      removed,
      at: new Date().toISOString(),
      ms: Date.now() - startedAt,
    };
    console.log(
      `[backup] ok ${finalName} (${(size / 1024).toFixed(1)} KB, ${lastResult.ms}ms)` +
        (removed.length ? ` 清理 ${removed.length} 份旧备份` : ''),
    );
    return lastResult;
  } catch (error) {
    lastResult = {
      ok: false,
      error: String(error?.message || error),
      at: new Date().toISOString(),
      ms: Date.now() - startedAt,
    };
    // 备份失败不能拖垮服务
    console.error('[backup] failed:', lastResult.error);
    return lastResult;
  }
}

export function lastBackupResult() {
  return lastResult;
}

/** 启动定时备份。intervalHours <= 0 时只做一次启动备份。 */
export function startAutoBackup() {
  if (timer) return;
  // 启动即备份一次，避免「刚部署完又断电」
  backupNow();
  if (!(BACKUP_INTERVAL_H > 0)) {
    console.log('[backup] 定时备份已关闭（BACKUP_INTERVAL_H=0）');
    return;
  }
  const intervalMs = BACKUP_INTERVAL_H * 60 * 60 * 1000;
  timer = setInterval(backupNow, intervalMs);
  // 别让备份定时器拖住进程退出
  if (typeof timer.unref === 'function') timer.unref();
  console.log(`[backup] 每 ${BACKUP_INTERVAL_H} 小时备份一次，保留 ${BACKUP_KEEP} 份`);
}

export function stopAutoBackup() {
  if (timer) {
    clearInterval(timer);
    timer = null;
  }
}
