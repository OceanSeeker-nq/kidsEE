import { config } from './config.js';

const partsFormatter = new Intl.DateTimeFormat('en-CA', {
  timeZone: config.timezone,
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
  hour: '2-digit',
  minute: '2-digit',
  second: '2-digit',
  hourCycle: 'h23',
});

export function zonedParts(date = new Date()) {
  const parts = Object.fromEntries(
    partsFormatter.formatToParts(date).filter((p) => p.type !== 'literal').map((p) => [p.type, p.value]),
  );
  return {
    date: `${parts.year}-${parts.month}-${parts.day}`,
    time: `${parts.hour}:${parts.minute}:${parts.second}`,
    hour: Number(parts.hour),
    minute: Number(parts.minute),
  };
}

/** The logical day starts at DAY_CUTOFF_HOUR, default 04:00 Asia/Shanghai. */
export function logicalDate(date = new Date()) {
  const p = zonedParts(date);
  if (p.hour < config.dayCutoffHour) return addDays(p.date, -1);
  return p.date;
}

export function logicalMinuteOfDay(date = new Date()) {
  const p = zonedParts(date);
  return p.hour * 60 + p.minute;
}

export function addDays(dateStr, days) {
  const [y, m, d] = dateStr.split('-').map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d));
  dt.setUTCDate(dt.getUTCDate() + days);
  return dt.toISOString().slice(0, 10);
}

export function dayOfWeek(dateStr) {
  const [y, m, d] = dateStr.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d)).getUTCDay();
}

export function isWeekend(dateStr) {
  const day = dayOfWeek(dateStr);
  return day === 0 || day === 6;
}

export function lastNDates(endDate, n) {
  return Array.from({ length: n }, (_, i) => addDays(endDate, i - n + 1));
}

export function weekStart(dateStr) {
  const dow = dayOfWeek(dateStr);
  const back = dow === 0 ? 6 : dow - 1;
  return addDays(dateStr, -back);
}

export function parseClock(value) {
  if (!value || typeof value !== 'string') return null;
  const m = /^(\d{1,2}):(\d{2})$/.exec(value.trim());
  if (!m) return null;
  const hour = Number(m[1]);
  const minute = Number(m[2]);
  if (hour > 23 || minute > 59) return null;
  return hour * 60 + minute;
}

export function inQuietHours(start, end, nowMinute = logicalMinuteOfDay()) {
  const a = parseClock(start);
  const b = parseClock(end);
  if (a === null || b === null || a === b) return false;
  if (a < b) return nowMinute >= a && nowMinute < b;
  return nowMinute >= a || nowMinute < b;
}

export function nowIso() {
  return new Date().toISOString();
}

/**
 * 把「本地逻辑日」转换成对应的 UTC ISO 区间 [start, end)。
 *
 * 为什么需要：nowIso() 存的是 UTC，而用户在意的「今天」是本地时区。
 * 直接 SQL `date(col) = ?` 按 UTC 算，在北京时间 0-8 点之间会差一天，
 * 导致「今天录了音 / 学了词」查不到。
 *
 * 实现：取该本地日 00:00 对应的 UTC 瞬间。因为逻辑日在 04:00 切换，
 * 区间实际从当天 00:00 开始而不是 04:00（录音/单词按自然日累计更直观）。
 */
export function localDayUtcRange(dateStr) {
  // 先算出该本地日 12:00 的 UTC 时间，再回推到 00:00，避开 DST 边界问题。
  const noonUtcMs = localWallClockToUtcMs(`${dateStr}T12:00:00`);
  const startMs = noonUtcMs - 12 * 60 * 60 * 1000;
  const endMs = startMs + 24 * 60 * 60 * 1000;
  return {
    start: new Date(startMs).toISOString(),
    end: new Date(endMs).toISOString(),
  };
}

/** 把「本地墙上时间」（如 2026-11-24T12:00:00）转成 UTC 毫秒。 */
function localWallClockToUtcMs(localIso) {
  // 先当 UTC 解析，再根据时区偏差修正两次（一次得出偏差，一次应用偏差）
  const asUtc = Date.parse(`${localIso}Z`);
  const offset1 = tzOffsetMs(asUtc);
  const guess = asUtc - offset1;
  const offset2 = tzOffsetMs(guess);
  return asUtc - offset2;
}

/** 给定 UTC 毫秒，返回该时刻本地时区与 UTC 的偏差（毫秒）。 */
function tzOffsetMs(utcMs) {
  const parts = zonedParts(new Date(utcMs));
  const localAsUtc = Date.parse(`${parts.date}T${parts.time}Z`);
  return localAsUtc - utcMs + (utcMs % 1000);
}
