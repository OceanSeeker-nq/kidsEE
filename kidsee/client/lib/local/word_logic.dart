/// 单词卡 / 间隔重复复习的纯逻辑（不碰数据库）。
///
/// 翻译自后端 `server/src/words.js`，只取其中的纯计算部分：
///
///   1. [serializeWord] —— `serializeWord(row)` 的字段映射（row → [WordItem] 风格），
///      对应原版 lines 21–40。
///   2. [computeReview] —— `reviewWord()` 里的 stage 推进 / 计数累加 /
///      `next_review_date` 计算 / 掌握判定，对应原版 lines 161–204 与
///      `dateAfter()`（lines 206–211）。
///
/// **刻意没有翻译**的部分：`listWords` / `getWord` / `getProgress` /
/// `pickWordTask` 等所有涉及 `db.prepare(...)` 的数据库读写。
///
/// 原版设计要点（保持完全一致）：
///   * 复习采用简化的间隔重复：stage 0→1→2→3→4→5，间隔 1/2/4/7/15/30 天。
///   * 答对进一格（封顶 [masterStage]），答错退回一格（保底 0）。
///   * 掌握(mastered) 判定：`review_stage >= 5 && correct_count >= 5`。
///
/// 本文件只依赖 `dart:core`（日期口径除外：复用 local_time 的 logicalDate）。
library;

import 'local_time.dart';

/// 间隔重复的天数表，对应原版 `REVIEW_INTERVALS = [1, 2, 4, 7, 15, 30]`。
///
/// 索引即 stage，超出表长时取最后一档（30 天）。
const List<int> reviewIntervals = <int>[1, 2, 4, 7, 15, 30];

/// 达到「掌握」所需的复习阶段，对应原版 `MASTER_STAGE = 5`。
const int masterStage = 5;

/// 达到「掌握」所需的累计答对次数，对应原版 `MASTER_CORRECT = 5`。
const int masterCorrect = 5;

/// 把数据库 row 映射成 [WordItem] 风格的结构（纯字段搬运，无副作用）。
///
/// 对应原版：
/// ```js
/// export function serializeWord(row, extra = {}) {
///   if (!row) return null;
///   return { id: row.id, kind: row.kind, ..., status: row.status, ...extra };
/// }
/// ```
///
/// [row] 保持 `Map<String, Object?>` 形态（与 sqflite 的查询结果一致），
/// 值为 null 或缺省时按下面的默认值兜底：
///   * `kind` 默认 `'word'`
///   * `levelId` 默认 `1`
///   * `status` 默认 `'active'`
///
/// [extra] 是可选的附加字段（原版的 `...extra`），用于把
/// seenCount / correctCount / reviewStage / nextReviewDate / mastered /
/// favorite 之类的 join 结果一并塞进来。
///
/// [row] 为 null 时返回 null（对齐原版的 `if (!row) return null`）。
WordItem? serializeWord(
  Map<String, Object?>? row, {
  Map<String, Object?>? extra,
}) {
  if (row == null) return null;
  return WordItem(
    id: _asString(row['id']),
    kind: _asString(row['kind'], 'word'),
    text: _asString(row['text']),
    phonetic: _asString(row['phonetic']),
    meaning: _asString(row['meaning']),
    example: _asString(row['example']),
    exampleMeaning: _asString(row['example_meaning']),
    imageUrl: _asString(row['image_url']),
    audioUrl: _asString(row['audio_url']),
    levelId: _asInt(row['level_id'], 1),
    contentId: _asNullableString(row['content_id']),
    episodeId: _asNullableString(row['episode_id']),
    atSec: _asNullableInt(row['at_sec']),
    category: _asString(row['category']),
    status: _asString(row['status'], 'active'),
    extra: extra == null
        ? const <String, Object?>{}
        : Map<String, Object?>.unmodifiable(extra),
  );
}

/// 计算一次复习作答的结果（纯函数，不写数据库）。
///
/// 对应原版 `reviewWord()` 的算法分支：
///
/// **首次作答**（[currentSeen] 为 0，等价于 `word_progress` 里还没有这条记录）：
///   * `stage = correct ? 1 : 0`
///   * `correctCount = correct ? 1 : 0`
///   * `seenCount = 1`
///   * `mastered = false`（原版首次插入写死 `mastered = 0`，
///     即使一次答对 stage=1 也远未达 [masterStage]，结论一致）
///
/// **非首次**：
///   * `seen = currentSeen + 1`
///   * `correctCount = currentCorrect + (correct ? 1 : 0)`
///   * `stage = correct ? min(currentStage + 1, 5) : max(currentStage - 1, 0)`
///     —— 答对进一格（封顶 5），答错退回一格（保底 0）
///   * `mastered = stage >= 5 && correctCount >= 5`
///
/// **下次复习日期** `nextReviewDate`：取 `reviewIntervals[min(stage, 5)]` 天
/// 之后（即 1/2/4/7/15/30 天），基于 [today]（形如 `yyyy-MM-dd`）加天数。
/// 注意原版 `REVIEW_INTERVALS[...] || 1`，表里没有 0 值所以等价于直接取值。
WordReviewResult computeReview({
  required int currentStage,
  required int currentCorrect,
  required int currentSeen,
  required bool correct,
  String? today,
}) {
  // 首次作答：原版走 INSERT 分支，stage 直接由对错决定，没有 ±1 的过程。
  if (currentSeen <= 0) {
    final stage = correct ? 1 : 0;
    final correctCount = correct ? 1 : 0;
    return WordReviewResult(
      reviewStage: stage,
      correctCount: correctCount,
      seenCount: 1,
      // 首次插入原版写死 mastered = 0，这里保持一致。
      mastered: false,
      nextReviewDate: _dateAfter(stage, today ?? _logicalTodayString()),
    );
  }

  final seen = currentSeen + 1;
  final correctCount = currentCorrect + (correct ? 1 : 0);
  // 答错退回一格，答对进一格。
  final stage = correct
      ? _jsMinInt(currentStage + 1, masterStage)
      : _jsMaxInt(currentStage - 1, 0);
  final mastered = stage >= masterStage && correctCount >= masterCorrect;

  return WordReviewResult(
    reviewStage: stage,
    correctCount: correctCount,
    seenCount: seen,
    mastered: mastered,
    nextReviewDate: _dateAfter(stage, today ?? _logicalTodayString()),
  );
}

/// 掌握判定：`review_stage >= 5 && correct_count >= 5`。
///
/// 抽成独立函数方便 UI 侧（如词卡列表）直接判断，逻辑与原版一致。
bool isMastered({required int reviewStage, required int correctCount}) =>
    reviewStage >= masterStage && correctCount >= masterCorrect;

/// 给定 stage，返回对应的复习间隔天数（1/2/4/7/15/30）。
///
/// 对应原版 `REVIEW_INTERVALS[Math.min(stage, REVIEW_INTERVALS.length - 1)] || 1`。
int intervalDaysForStage(int stage) {
  final idx = _jsMinInt(stage, reviewIntervals.length - 1);
  if (idx < 0) return 1;
  final days = reviewIntervals[idx];
  return days == 0 ? 1 : days; // 对齐 JS 的 `|| 1`
}

// ============ 结果对象 ============

/// 一次复习后的新状态（对应原版 `getProgress()` 返回的字段）。
class WordReviewResult {
  const WordReviewResult({
    required this.reviewStage,
    required this.correctCount,
    required this.seenCount,
    required this.mastered,
    required this.nextReviewDate,
  });

  /// 推进后的复习阶段（0–5）。
  final int reviewStage;

  /// 累计答对次数。
  final int correctCount;

  /// 累计看过次数。
  final int seenCount;

  /// 是否已掌握（`reviewStage >= 5 && correctCount >= 5`）。
  final bool mastered;

  /// 下次复习日期，格式 `yyyy-MM-dd`。
  final String nextReviewDate;

  /// 序列化成与原版 `getProgress()` 相同形状的 Map，便于直接写库/传 JSON。
  Map<String, Object?> toJson() => <String, Object?>{
    'seenCount': seenCount,
    'correctCount': correctCount,
    'reviewStage': reviewStage,
    'nextReviewDate': nextReviewDate,
    'mastered': mastered,
  };

  @override
  String toString() =>
      'WordReviewResult(stage: $reviewStage, correct: $correctCount, '
      'seen: $seenCount, mastered: $mastered, next: $nextReviewDate)';
}

/// `WordItem` 风格的结构，对应原版 `serializeWord()` 的输出形状。
///
/// 字段名与原版 camelCase 输出一一对应；`extra` 承载 join 出来的
/// 进度 / 收藏等附加字段（原版的 `...extra`）。
class WordItem {
  const WordItem({
    required this.id,
    required this.kind,
    required this.text,
    required this.phonetic,
    required this.meaning,
    required this.example,
    required this.exampleMeaning,
    required this.imageUrl,
    required this.audioUrl,
    required this.levelId,
    required this.category,
    required this.status,
    this.contentId,
    this.episodeId,
    this.atSec,
    this.extra = const <String, Object?>{},
  });

  final String id;

  /// `'word'` 或 `'sentence'`。
  final String kind;
  final String text;
  final String phonetic;
  final String meaning;
  final String example;
  final String exampleMeaning;
  final String imageUrl;
  final String audioUrl;
  final int levelId;

  /// 关联的内容 id（可选）。
  final String? contentId;

  /// 关联的剧集 id（可选）。
  final String? episodeId;

  /// 单词在剧集中的时间点（秒），可选。
  final int? atSec;
  final String category;
  final String status;

  /// join 出来的附加字段（seenCount / correctCount / reviewStage /
  /// nextReviewDate / mastered / favorite 等）。
  final Map<String, Object?> extra;

  bool get isSentence => kind == 'sentence';

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'kind': kind,
    'text': text,
    'phonetic': phonetic,
    'meaning': meaning,
    'example': example,
    'exampleMeaning': exampleMeaning,
    'imageUrl': imageUrl,
    'audioUrl': audioUrl,
    'levelId': levelId,
    'contentId': contentId,
    'episodeId': episodeId,
    'atSec': atSec,
    'category': category,
    'status': status,
    ...extra,
  };

  @override
  String toString() => 'WordItem($id, $kind, "$text")';
}

// ============ 内部辅助 ============

/// 对应原版 `dateAfter(stage, fromDate)`：
/// `REVIEW_INTERVALS[min(stage, 5)]` 天之后的日期（`yyyy-MM-dd`）。
///
/// 原版用 UTC 加天数（`setUTCDate`），这里同样按 UTC 处理，
/// 避免本地时区在夏令时边界上产生 ±1 天偏差。
String _dateAfter(int stage, String fromDate) {
  final days = intervalDaysForStage(stage);
  final base = _parseDate(fromDate);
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

/// 本机「今天」的 `yyyy-MM-dd`（不传 [computeReview.today] 时的兜底）。
String _logicalTodayString() => logicalDate();

String _asString(Object? value, [String fallback = '']) {
  if (value == null) return fallback;
  return value.toString();
}

String? _asNullableString(Object? value) {
  if (value == null) return null;
  final s = value.toString();
  return s.isEmpty ? null : s;
}

int _asInt(Object? value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value == null) return fallback;
  return int.tryParse(value.toString()) ?? fallback;
}

int? _asNullableInt(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

int _jsMinInt(int a, int b) => a < b ? a : b;

int _jsMaxInt(int a, int b) => a > b ? a : b;
