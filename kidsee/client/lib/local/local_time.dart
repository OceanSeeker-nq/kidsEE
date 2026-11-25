/// 单机版的「时间」工具（本地时区）。
///
/// 翻译自后端 `server/src/time.js`，但**去掉了时区配置**：
/// 单机版跑在孩子自己的设备上，设备本地时区就是逻辑时区，
/// 所以 `config.timezone` / `zonedParts` 那套全部简化掉了。
///
/// 与后端保持一致的两点：
///   1. **逻辑日切换点仍然是 04:00**（[kDayCutoffHour]）。孩子凌晨 0–4 点
///      还在学，算前一天，不要把连击打断。
///   2. 所有「日期」字符串一律 `yyyy-MM-dd`（[logicalDate] / [addDays] /
///      [formatDate]），「时间戳」一律 ISO-8601（[nowIso]）。
///
/// 为什么要单独一个文件：`repo_words / growth / plan` 都要用同一套
/// 日期口径，抄三份必然写歪（去重键、配额日、复习日必须完全一致，
/// 否则同一件事会被记两次）。
library;

import 'dart:math' as math;

/// 逻辑日的切换小时：凌晨 [kDayCutoffHour] 点之前算前一天。
///
/// 对齐后端 `config.dayCutoffHour`（默认 4）。
const int kDayCutoffHour = 4;

/// 当前时刻的 ISO-8601 字符串（UTC）。
///
/// 对齐后端 `nowIso()`：后端存的是 UTC 的 `toISOString()`，
/// 这里也统一用 `toUtc().toIso8601String()`，保证字符串可直接比较大小。
String nowIso([DateTime? at]) => (at ?? DateTime.now()).toUtc().toIso8601String();

/// 逻辑日：`yyyy-MM-dd`，本地时区，凌晨 [kDayCutoffHour] 点前算前一天。
///
/// 对齐后端 `logicalDate()`。
String logicalDate([DateTime? at]) {
  final now = at ?? DateTime.now();
  final date = formatDate(now);
  if (now.hour < kDayCutoffHour) return addDays(date, -1);
  return date;
}

/// 逻辑日的「当天第几分钟」（0–1439），用于禁播时段判断。
///
/// 对齐后端 `logicalMinuteOfDay()`。
int logicalMinuteOfDay([DateTime? at]) {
  final now = at ?? DateTime.now();
  return now.hour * 60 + now.minute;
}

/// `DateTime` → `yyyy-MM-dd`（按本地时区的年月日）。
String formatDate(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// `yyyy-MM-dd` 加减天数。
///
/// 对齐后端 `addDays()`：按 UTC 日历做加减，只取日期部分，
/// 因此不会受夏令时影响（这是后端刻意的做法，这里保持一致）。
/// 解析失败时回退到「今天」。
String addDays(String dateStr, int days) {
  final base = parseDate(dateStr);
  final next = DateTime.utc(base.year, base.month, base.day + days);
  return formatDate(next);
}

/// 解析 `yyyy-MM-dd`；解析失败时回退到「今天」（本地时区）。
DateTime parseDate(String dateStr) {
  final parts = dateStr.split('-');
  if (parts.length == 3) {
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y != null && m != null && d != null) {
      return DateTime.utc(y, m, d);
    }
  }
  return parseDate(todayString());
}

/// 本地时区的「今天」`yyyy-MM-dd`（**不**做 04:00 偏移）。
///
/// 给「按自然日累计」的场景用（今日收获、每日报告等），
/// 对齐后端 `localDayUtcRange()` 里「区间从当天 00:00 起」的口径。
String todayString([DateTime? at]) => formatDate(at ?? DateTime.now());

/// `yyyy-MM-dd` 是星期几：0 = 周日，1 = 周一 … 6 = 周六。
///
/// 对齐后端 `dayOfWeek()`（UTC 计算）。
int dayOfWeek(String dateStr) => parseDate(dateStr).weekday % 7;

/// 是否周末（周六 / 周日）。
bool isWeekend(String dateStr) {
  final dow = dayOfWeek(dateStr);
  return dow == 0 || dow == 6;
}

/// 最近 N 天的日期（含 [endDate]），从旧到新。
///
/// 对齐后端 `lastNDates()`。
List<String> lastNDates(String endDate, int n) =>
    List<String>.generate(n, (i) => addDays(endDate, i - n + 1));

/* ---------------- 禁播时段 ---------------- */

/// 把 `"21:00"` 解析成「当天第几分钟」；非法返回 null。
///
/// 对齐后端 `parseClock()`。
int? parseClock(String? value) {
  if (value == null) return null;
  final text = value.trim();
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(text);
  if (m == null) return null;
  final hour = int.tryParse(m.group(1)!);
  final minute = int.tryParse(m.group(2)!);
  if (hour == null || minute == null) return null;
  if (hour > 23 || minute > 59) return null;
  return hour * 60 + minute;
}

/// 当前时刻是否落在禁播时段内。
///
/// 对齐后端 `inQuietHours(start, end)`：
///   * 时段非法、或起止相同（＝不限）→ 不算禁播
///   * `start < end` → 正常区间判断
///   * `start > end` → 跨零点，判断 `now >= start || now < end`
///
/// 例：`inQuietHours('21:00', '07:00')` 表示晚 21 点到次日早 7 点禁播。
bool inQuietHours(String? start, String? end, [int? nowMinute]) {
  final a = parseClock(start);
  final b = parseClock(end);
  if (a == null || b == null || a == b) return false;
  final now = nowMinute ?? logicalMinuteOfDay();
  if (a < b) return now >= a && now < b;
  return now >= a || now < b;
}

/* ---------------- 通用小工具 ---------------- */

/// 对齐 JS 的 `Number(v) || 0`：null / 非数字 / 空串都当 0。
int toInt(Object? value) {
  if (value == null) return 0;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is bool) return value ? 1 : 0;
  return int.tryParse(value.toString().trim()) ?? 0;
}

/// 对齐 JS 的 `clamp(n, min, max)`，其中 `Number(n) || 0` 让非数字变 0。
int clampInt(Object? value, int min, int max) {
  final n = toInt(value);
  if (n < min) return min;
  if (n > max) return max;
  return n;
}

/// 对齐 JS 的 `Boolean(row.x)`（SQLite 里 0/1）。
bool toBool(Object? value) {
  if (value == null) return false;
  if (value is bool) return value;
  if (value is num) return value != 0;
  final text = value.toString().trim().toLowerCase();
  return text == '1' || text == 'true';
}

/// 进程内自增计数器，保证同一毫秒内也不会碰撞。
int _uidCounter = 0;

/// 生成一个够用的本地 id（`前缀_毫秒36进制 + 自增 + 随机`）。
///
/// 后端用 `crypto.randomUUID()`，单机版不引第三方库，用
/// 「时间戳 + 进程内自增 + 随机」凑出唯一性：
///   * 时间戳：跨进程/重启不撞
///   * 自增计数：同一毫秒内连续调用也不撞（**这一点很关键**——
///     生成计划时会在同一个循环里批量插任务，光靠时间戳会撞主键）
///   * 随机：额外一层保险
String localUid(String prefix) {
  final ms = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
  final seq = (_uidCounter++ & 0xFFFFFF).toRadixString(36);
  final rnd = (_random.nextInt(0x1000000)).toRadixString(36);
  return '${prefix}_$ms${seq.padLeft(5, '0')}${rnd.padLeft(5, '0')}';
}

final math.Random _random = math.Random();

/// FNV-1a 32 位散列，对齐后端 `simpleHash()`。
///
/// 用途：给「同一孩子 + 同一天 + 同一剧集」一个稳定的伪随机扰动，
/// 让计划生成在分数打平时也有个确定性的顺序（同一天刷新结果不变）。
int simpleHash(String text) {
  var h = 2166136261;
  for (final unit in text.codeUnits) {
    h ^= unit;
    // JS 的 Math.imul(h, 16777619)，在 Dart 里用位运算模拟 32 位乘法。
    h = (h * 16777619) & 0xFFFFFFFF;
  }
  return h & 0xFFFFFFFF;
}
