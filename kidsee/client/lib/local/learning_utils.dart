/// 修炼曲线相关的纯计算工具（不碰数据库）。
///
/// 翻译自后端 `server/src/learning.js`，只提取无 DB 依赖的计算部分：
///
///   1. [onlyEnglishEnabled]  —— 原版 `onlyEnglishEnabled()` 里的 flag 判定部分
///      （去掉 `getProfileSettings` / `familySettings` 两次查询）。
///   2. [browseLevelLimited]  —— 原版 `browseLevelLimited()` 里的 flag 判定部分。
///   3. [computeQuota]        —— 原版 `quotaFor()` 里算 allowance / remaining /
///      unlimited / 分钟换算的部分（去掉 rule / usage / bonus 的查询）。
///   4. [streakFor]           —— 原版 `streakFor()` 的连续天数遍历（去掉查询，
///      改为传入「已完成的日期集合」）。
///
/// **刻意没有翻译**的部分：`getProfile` / `getRules` / `quotaFor` 的 SQL、
/// 计划生成、任务完成、加币加经验等所有写库逻辑。
///
/// 本文件只依赖 `dart:core`。
library;

/// 判断「只推纯英文内容」开关是否打开。
///
/// 对应原版：
/// ```js
/// if (ps.only_english !== undefined) return flag(ps.only_english);
/// return flag(familySettings(profile.family_id).only_english);
/// ```
/// 即：**个人设置优先，没有则回退到家庭设置**。这里把「已合并好的设置」直接传进来：
///
/// 传参方式二选一：
///   * `onlyEnglishEnabled({'only_english': '1'})` —— 单层设置
///   * `onlyEnglishEnabled({'only_english': ...}, profileValue: ..., familyValue: ...)`
///
/// [profileValue] 不为 null 时优先，否则用 [familyValue]；
/// 两者都为 null 时再回退到 [settings] 里的 `only_english` 键。
///
/// flag 判定（对齐原版 `flag()`）：`true` / `1` / `'1'` / `'true'` / `'on'` 为真。
bool onlyEnglishEnabled(
  Map<String, Object?> settings, {
  Object? profileValue,
  Object? familyValue,
}) {
  final raw = profileValue ?? familyValue ?? settings['only_english'];
  return flag(raw);
}

/// 判断「浏览内容时限制在孩子当前级别」开关是否打开。
///
/// 对应原版 `browseLevelLimited()`：只看家庭设置里的 `limit_level_browse`，
/// flag 判定规则同 [onlyEnglishEnabled]。
bool browseLevelLimited(Map<String, Object?> settings) =>
    flag(settings['limit_level_browse']);

/// 计算当天的配额快照（纯计算，不含任何 DB 查询）。
///
/// 对齐原版 `quotaFor()` 里的这几行：
/// ```js
/// const allowance = daily > 0 ? daily + bonus : 0;
/// const remaining = daily > 0 ? Math.max(0, allowance - used) : -1;
/// ...
/// unlimited: daily === 0,
/// usedMin: Math.round((used / 60) * 10) / 10,
/// remainingMin: remaining < 0 ? -1 : Math.round((remaining / 60) * 10) / 10,
/// dailyMin: Math.round(daily / 60),
/// sessionMin: Math.round(session / 60),
/// ```
///
/// 关键语义（与 JS 保持一致，不要"优化"）：
///   * `dailySec == 0` 表示**不限量**：此时 `allowanceSec = 0`、`remainingSec = -1`、
///     `unlimited = true`。
///   * `remainingSec` 不会小于 0（不限量时用 -1 作为哨兵值）。
///   * `remainingMin` 同样用 -1 作哨兵。
class QuotaSnapshot {
  const QuotaSnapshot({
    required this.dailySec,
    required this.sessionSec,
    required this.usedSec,
    required this.bonusSec,
    required this.allowanceSec,
    required this.remainingSec,
    required this.unlimited,
    required this.usedMin,
    required this.remainingMin,
    required this.dailyMin,
    required this.sessionMin,
  });

  /// 每日基础配额（秒）。0 表示不限量。
  final int dailySec;

  /// 单次连续使用上限（秒）。
  final int sessionSec;

  /// 今日已用（秒）。
  final int usedSec;

  /// 今日奖励加成（秒），例如完成任务给的额外时长。
  final int bonusSec;

  /// 今日总额度 = `dailySec > 0 ? dailySec + bonusSec : 0`。
  final int allowanceSec;

  /// 剩余额（秒）：`dailySec > 0 ? max(0, allowance - used) : -1`。
  final int remainingSec;

  /// 是否不限量（`dailySec == 0`）。
  final bool unlimited;

  /// 已用分钟，保留 1 位小数。
  final double usedMin;

  /// 剩余分钟，保留 1 位小数；-1 表示不限量。
  final double remainingMin;

  /// 每日额度分钟（取整）。
  final int dailyMin;

  /// 单次上限分钟（取整）。
  final int sessionMin;

  /// 已用比例（0–1），方便直接喂给进度条。不限量时返回 0。
  double get progress {
    if (unlimited) return 0;
    if (allowanceSec <= 0) return 0;
    final p = usedSec / allowanceSec;
    if (p < 0) return 0;
    if (p > 1) return 1;
    return p;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'dailySec': dailySec,
    'sessionSec': sessionSec,
    'usedSec': usedSec,
    'bonusSec': bonusSec,
    'allowanceSec': allowanceSec,
    'remainingSec': remainingSec,
    'unlimited': unlimited,
    'usedMin': usedMin,
    'remainingMin': remainingMin,
    'dailyMin': dailyMin,
    'sessionMin': sessionMin,
  };

  @override
  String toString() =>
      'QuotaSnapshot(used: ${usedSec}s / ${unlimited ? '∞' : allowanceSec}s, '
      'remaining: ${remainingSec}s, unlimited: $unlimited)';
}

/// 计算配额快照，见 [QuotaSnapshot]。
QuotaSnapshot computeQuota({
  required int dailySec,
  required int sessionSec,
  required int usedSec,
  required int bonusSec,
}) {
  final daily = dailySec;
  final session = sessionSec;
  final used = usedSec;
  final bonus = bonusSec;

  final allowance = daily > 0 ? daily + bonus : 0;
  final remaining = daily > 0 ? _jsMaxInt(0, allowance - used) : -1;

  return QuotaSnapshot(
    dailySec: daily,
    sessionSec: session,
    usedSec: used,
    bonusSec: bonus,
    allowanceSec: allowance,
    remainingSec: remaining,
    unlimited: daily == 0,
    usedMin: _round1(used / 60),
    remainingMin: remaining < 0 ? -1 : _round1(remaining / 60),
    dailyMin: (daily / 60).round(),
    sessionMin: (session / 60).round(),
  );
}

/// 计算连续学习天数（streak）。
///
/// 对齐原版 `streakFor()`：
/// ```js
/// let cursor = today;
/// let streak = 0;
/// const todayPlan = ...(today);
/// if (!todayPlan || todayPlan.status !== 'completed') cursor = addDays(today, -1);
/// for (let i = 0; i < 400; i += 1) {
///   const plan = ...(cursor);
///   if (!plan || plan.status !== 'completed') break;
///   streak += 1;
///   cursor = addDays(cursor, -1);
/// }
/// ```
///
/// 关键语义：
///   * **今天还没完成时不打断连击** —— 从昨天往前数。
///   * 一旦遇到未完成的日子立即停止。
///   * 最多往前数 400 天（原版硬性上限，防止极端数据下死循环）。
///
/// [completedDates] 是「计划已完成的日期」集合，元素形如 `yyyy-MM-dd`。
/// [today] 是今天的逻辑日期，同样形如 `yyyy-MM-dd`。
int streakFor(Set<String> completedDates, String today) {
  var cursor = today;
  var streak = 0;

  // 今天没完成 → 从昨天开始数，保证「今天还没学」不清零连击。
  if (!completedDates.contains(today)) {
    cursor = _addDays(today, -1);
  }

  for (var i = 0; i < 400; i += 1) {
    if (!completedDates.contains(cursor)) break;
    streak += 1;
    cursor = _addDays(cursor, -1);
  }
  return streak;
}

/// 判断某个 `yyyy-MM-dd` 日期是不是周末（周日 / 周六）。
///
/// 对齐原版 `time.js` 的 `isWeekend()`：`dayOfWeek === 0 || dayOfWeek === 6`。
/// `computeQuota` 之外，家长设置页排「工作日/周末两套时段」时也常用到。
bool isWeekend(String dateStr) {
  final dow = dayOfWeek(dateStr);
  return dow == 0 || dow == 6;
}

/// 返回 `yyyy-MM-dd` 是星期几：0 = 周日，1 = 周一 … 6 = 周六。
///
/// 对齐原版 `time.js` 的 `dayOfWeek()`（基于 UTC 计算，不受本地时区影响）。
int dayOfWeek(String dateStr) {
  final d = _parseDate(dateStr);
  return d.weekday % 7; // DateTime.weekday: 1=周一…7=周日 → 0=周日
}

// ============ 内部辅助 ============

/// 对齐原版 `flag()`：`true` / `1` / `'1'` / `'true'` / `'on'` 为真。
bool flag(Object? value) {
  if (value == null) return false;
  if (value is bool) return value;
  if (value is num) return value == 1;
  if (value is String) {
    final v = value.trim().toLowerCase();
    return v == '1' || v == 'true' || v == 'on';
  }
  return false;
}

/// 对齐原版 `Math.round(x * 10) / 10`（保留 1 位小数）。
double _round1(double value) => (value * 10).round() / 10;

/// 对齐原版 `time.js` 的 `addDays(dateStr, days)`（UTC 加天数）。
String _addDays(String dateStr, int days) {
  final base = _parseDate(dateStr);
  final next = DateTime.utc(base.year, base.month, base.day + days);
  return _formatDate(next);
}

/// 解析 `yyyy-MM-dd`；解析失败时回退到「今天」。
DateTime _parseDate(String dateStr) {
  final parts = dateStr.split('-');
  if (parts.length == 3) {
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y != null && m != null && d != null) {
      return DateTime.utc(y, m, d);
    }
  }
  final now = DateTime.now();
  return DateTime.utc(now.year, now.month, now.day);
}

/// 格式化成 `yyyy-MM-dd`（对齐原版 `toISOString().slice(0, 10)`）。
String _formatDate(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

int _jsMaxInt(int a, int b) => a > b ? a : b;
