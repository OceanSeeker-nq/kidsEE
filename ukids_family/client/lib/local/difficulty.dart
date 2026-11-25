/// U 值难度与剑桥等级对标（纯计算，无副作用）。
///
/// 翻译自后端 `server/src/difficulty.js`（71 行），算法逐行对齐：
/// 分段阈值、权重、四舍五入方式均与原版完全一致，不做任何"优化"。
///
/// U 值是个 0–10 的综合难度分，用来解释「为什么给孩子推这个」：
///
/// | 维度     | 范围 | 含义                                  |
/// |----------|------|---------------------------------------|
/// | level    | 0–4  | 级别带来的基础难度（P1→0，P24→4）     |
/// | duration | 0–2  | 单集时长越长越难                      |
/// | language | 0–2  | 纯英文比双语难                        |
/// | role     | 0–1  | 核心比拓展简单                        |
/// | ageSpan  | 0–1  | 年龄跨度越大越难                      |
///
/// 结果保留 1 位小数，范围 0–10，并给出 breakdown 供前端展开。
///
/// 本文件只依赖 `dart:core`。
library;

/// 级别 id（1–24）→ 0–4 的基础难度。
///
/// 分段阈值：
///   * `n <= 6`  → 0     （P1–P6）
///   * `n <= 12` → 1.4   （P7–P12）
///   * `n <= 18` → 2.8   （P13–P18）
///   * 其余      → 4     （P19–P24）
///
/// 入参为 null 或非数字时按 1 处理（对齐 JS 的 `Number(levelId) || 1`）。
double levelDifficulty(Object? levelId) {
  final n = _toNumberOr(levelId, 1);
  if (n <= 6) return 0;
  if (n <= 12) return 1.4;
  if (n <= 18) return 2.8;
  return 4;
}

/// 时长难度：`<= 180` 秒（3 分钟）为 0，之后每多 300 秒（5 分钟）+0.5，封顶 2。
///
/// 注意：计算用的是浮点除法，与原版 `((sec - 180) / 300) * 0.5` 完全一致，
/// 不做取整。
double durationDifficulty(Object? durationSec) {
  final sec = _toNumberOr(durationSec, 0);
  if (sec <= 180) return 0;
  return _jsMin(2, ((sec - 180) / 300) * 0.5);
}

/// 计算一条内容的 U 值，返回 [UValueResult]（uValue + breakdown）。
///
/// 输入字段名沿用后端蛇形/驼峰混合的调用方式，这里统一用驼峰：
///   * `levelId`     级别 id
///   * `durationSec` 单集时长（秒）
///   * `language`    语种字符串，包含 `en`（忽略大小写）即视为纯英文
///   * `contentRole` `'expand'` 记为拓展，其他一律记为核心
///   * `ageMin` / `ageMax` 年龄区间
UValueResult computeUValue({
  Object? levelId,
  Object? durationSec,
  Object? language,
  Object? contentRole,
  Object? ageMin,
  Object? ageMax,
}) {
  final level = levelDifficulty(levelId);
  final duration = durationDifficulty(durationSec);
  final languageScore =
      (language ?? '').toString().toLowerCase().contains('en') ? 2.0 : 0.0;
  final role = contentRole == 'expand' ? 1.0 : 0.0;
  final ageMinN = _toNumberOr(ageMin, 0);
  final ageMaxN = _toNumberOr(ageMax, 0);
  final ageSpan =
      ageMaxN > ageMinN ? _jsMin(1.0, (ageMaxN - ageMinN) / 12) : 0.0;

  final raw = level + duration + languageScore + role + ageSpan;
  // 与 JS 的 Math.round(Math.min(10, raw) * 10) / 10 等价：
  // Math.round 是「.5 向上取整」，Dart 的 round() 是「.5 远离零取整」，
  // 对非负数结果相同。
  final uValue = (_jsMin(10, raw) * 10).round() / 10;

  return UValueResult(
    uValue: uValue,
    breakdown: UValueBreakdown(
      level: (level * 10).round() / 10,
      duration: (duration * 10).round() / 10,
      language: languageScore.toInt(),
      role: role.toInt(),
      ageSpan: (ageSpan * 10).round() / 10,
    ),
  );
}

/// 级别 → 剑桥少儿英语对标。
///
/// P1–P24 是自研分级，家长更熟悉剑桥体系，
/// 给一个「大致相当于」的映射便于决策。
/// 注意：只是参考，不是官方认证对齐。
///
/// 超出 1–24 范围时回退到第一档（对齐 JS 的 `|| CAMBRIDGE_MAP[0]`）。
CambridgeLevel cambridgeFor(Object? levelId) {
  final n = _toNumberOr(levelId, 1);
  for (final m in cambridgeMap) {
    if (n >= m.from && n <= m.to) return m;
  }
  return cambridgeMap.first;
}

/// 只要剑桥对标的标签字符串（等价于 `cambridgeFor(levelId).label`）。
String cambridgeLabel(Object? levelId) => cambridgeFor(levelId).label;

/// 剑桥对标表，对应原版 `CAMBRIDGE_MAP`。
const List<CambridgeLevel> cambridgeMap = <CambridgeLevel>[
  CambridgeLevel(from: 1, to: 6, code: 'Pre-A1', label: '相当于剑桥 Pre-A1 预备'),
  CambridgeLevel(from: 7, to: 12, code: 'A1', label: '相当于剑桥 A1 Movers'),
  CambridgeLevel(from: 13, to: 18, code: 'A2', label: '相当于剑桥 A2 Flyers'),
  CambridgeLevel(from: 19, to: 24, code: 'A2+', label: 'A2 以上，衔接 KET'),
];

/// U 值计算结果：[uValue] 是 0–10 的综合分，[breakdown] 是各维度明细。
class UValueResult {
  const UValueResult({required this.uValue, required this.breakdown});

  /// 综合难度分，范围 0–10，保留 1 位小数。
  final double uValue;

  /// 各维度的分解值，供前端展开说明。
  final UValueBreakdown breakdown;

  Map<String, Object?> toJson() => <String, Object?>{
    'uValue': uValue,
    'breakdown': breakdown.toJson(),
  };

  @override
  String toString() => 'UValueResult(uValue: $uValue, breakdown: $breakdown)';
}

/// U 值的分维度明细，对应 JS 里的 `breakdown`。
class UValueBreakdown {
  const UValueBreakdown({
    required this.level,
    required this.duration,
    required this.language,
    required this.role,
    required this.ageSpan,
  });

  /// 级别维度：0–4，保留 1 位小数。
  final double level;

  /// 时长维度：0–2，保留 1 位小数。
  final double duration;

  /// 语种维度：0（双语）或 2（纯英文）。
  final int language;

  /// 核心/拓展维度：0（核心）或 1（拓展）。
  final int role;

  /// 年龄跨度维度：0–1，保留 1 位小数。
  final double ageSpan;

  Map<String, Object?> toJson() => <String, Object?>{
    'level': level,
    'duration': duration,
    'language': language,
    'role': role,
    'ageSpan': ageSpan,
  };

  @override
  String toString() =>
      'UValueBreakdown(level: $level, duration: $duration, '
      'language: $language, role: $role, ageSpan: $ageSpan)';
}

/// 剑桥少儿英语对标的一档。
class CambridgeLevel {
  const CambridgeLevel({
    required this.from,
    required this.to,
    required this.code,
    required this.label,
  });

  /// 起始级别（含）。
  final int from;

  /// 结束级别（含）。
  final int to;

  /// 剑桥代码，如 `A1` / `A2+`。
  final String code;

  /// 给家长看的中文标签。
  final String label;

  Map<String, Object?> toJson() => <String, Object?>{
    'from': from,
    'to': to,
    'code': code,
    'label': label,
  };

  @override
  String toString() => 'CambridgeLevel($from-$to, $code, $label)';
}

// ============ 内部辅助 ============

/// 模拟 JS 的 `Number(v) || fallback`：
/// `null`、`NaN`、以及 `0`（因为 JS 中 `0 || fallback` 也会走 fallback）
/// 都返回 [fallback]，否则返回解析出的数值。
double _toNumberOr(Object? value, double fallback) {
  final parsed = _jsNumber(value);
  if (parsed == null || parsed == 0) return fallback;
  return parsed;
}

/// 模拟 JS 的 `Number(v)`：解析失败返回 `null`（对应 JS 的 `NaN`）。
double? _jsNumber(Object? value) {
  if (value == null) return 0; // Number(null) === 0
  if (value is num) return value.toDouble();
  if (value is bool) return value ? 1 : 0;
  final text = value.toString().trim();
  if (text.isEmpty) return 0; // Number('') === 0
  return double.tryParse(text);
}

/// 等价于 JS 的 `Math.min`（两参数版）。
double _jsMin(double a, double b) => a < b ? a : b;
