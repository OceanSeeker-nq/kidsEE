/// 剧情配音（dubbing_works）的本地实现。
///
/// 翻译自后端 `server/src/dubbing.js` 全部函数。
///
/// **玩法与设计取向（照抄后端的注释，因为这是产品决策，不是实现细节）**：
/// 选一集里的一段 → 静音看一遍 → 跟着录自己的声音 → 一起回放对比。
/// 这是原版最吸引孩子的互动之一，也是口语练习里最自然的形式：
/// 不是「跟读一个单词」，而是「演一个角色」。
///
/// 技术取舍（同样照搬）：
///   * **不做视频合成**。2C4G 跑 ffmpeg 合成 1 分钟视频要几十秒，孩子点完
///     要等很久，体验很差。改为存「原片区间 + 录音文件」，回放时播放器
///     同时拉起两路：视频原声静音 + 录音作音轨。合成感一样，但**零等待**。
///   * **片段最长 90 秒**（[kMaxClipSec]）：太长孩子记不住台词，也拖慢上传；
///     最短 [kMinClipSec] 秒，否则「按一下就停」也能存成作品。
///
/// 与后端的差异（单机化取舍）：
///   * 没有 `family_id`：`WHERE family_id = ?` 全部去掉。
///   * **`audio_path` 存绝对路径**（后端只存文件名，再拼 `DUBBING_DIR`）。
///     单机版没有固定的服务端数据目录，录音文件由调用方（录音 UI）
///     自己决定落盘位置，这一层只负责记路径和删文件。
///     —— 与 `SpeakingRepo` 里 `recordings.file_path` 的做法保持一致。
///   * 没有 HTTP：`audioUrl` 恒为空串（后端是 `/api/dubbing/<id>/audio`）。
///     回放时请直接用 `audioPath` 喂本地播放器。
///   * 没有 `ensureDir()`：目录归调用方管，这一层不创建任何目录
///     （sqlite 层去碰文件系统只会让错误更难定位）。
library;

import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';

/// 片段最长 90 秒。
const int kMaxClipSec = 90;

/// 片段最短 3 秒。
const int kMinClipSec = 3;

/// 作品标题最多 60 个字符（对齐后端 `String(title || '').slice(0, 60)`）。
const int kMaxDubbingTitle = 60;

/// 列表默认条数（对齐后端 `listWorks(profileId, limit = 30)`）。
const int kDefaultDubbingLimit = 30;

/// 配音作品数据访问层。
class DubbingRepo {
  DubbingRepo(this._db);

  final Database _db;

  /* ------------------------------------------------------------------ */
  /* 校验                                                                */
  /* ------------------------------------------------------------------ */

  /// 校验配音区间，返回 `{startSec, endSec}` 或 `{error: '<CODE>'}`。
  ///
  /// 规则（逐条对齐后端 `validateClip()`，判定**顺序**也必须一致，
  /// 因为 UI 按 code 给提示文案，顺序错了会提示错的原因）：
  ///   1. `start = max(0, Number(startSec) || 0)` —— 负数夹到 0
  ///   2. `end <= start`                → `INVALID_RANGE`
  ///   3. `end - start < 3`             → `TOO_SHORT`
  ///   4. `end - start > 90`            → `TOO_LONG`
  ///   5. `episodeDuration > 0 && start >= episodeDuration`
  ///                                    → `OUT_OF_RANGE`
  ///
  /// 注意：**`end` 不夹到剧集时长**。后端只拦「起点已经在片尾之后」，
  /// 故意放过「起点够前但终点超出去」的情况 —— 这样旧剧集时长被修正后，
  /// 已经存下来的作品依然能正常回放（只是回放时会播到片尾为止）。
  ///
  /// 返回的 `startSec` / `endSec` 是 `double`（后端 `start_sec` / `end_sec`
  /// 是 REAL 列），方便秒级小数的精确片段。
  Map<String, dynamic> validateClip(
    num startSec,
    num endSec,
    num episodeDuration,
  ) {
    final start = startSec.toDouble() < 0 ? 0.0 : startSec.toDouble();
    final end = endSec.toDouble();
    if (end <= start) return <String, dynamic>{'error': 'INVALID_RANGE'};

    final len = end - start;
    if (len < kMinClipSec) return <String, dynamic>{'error': 'TOO_SHORT'};
    if (len > kMaxClipSec) return <String, dynamic>{'error': 'TOO_LONG'};

    final duration = episodeDuration.toDouble();
    if (duration > 0 && start >= duration) {
      return <String, dynamic>{'error': 'OUT_OF_RANGE'};
    }
    return <String, dynamic>{'startSec': start, 'endSec': end};
  }

  /* ------------------------------------------------------------------ */
  /* CRUD                                                                */
  /* ------------------------------------------------------------------ */

  /// 保存一个配音作品。
  ///
  /// [filePath] 是**录音文件的绝对路径**（后端收到的是上传的 buffer，
  /// 单机版没有上传管道，音频已经由录音 UI 写在磁盘上了）。
  /// 这一层只写库，不校验文件是否存在 —— 校验留给调用方，
  /// 否则「先存库再落盘」的调用顺序会被这里挡掉。
  ///
  /// 落库字段：
  ///   * `title` —— trim 后截断到 [kMaxDubbingTitle]
  ///   * `duration_ms` —— `round((end - start) * 1000)`，由区间算出来而不是
  ///     读音频文件（与后端一致：这样即使录音实际偏长，作品时长也等于
  ///     「孩子选的那段」）
  ///   * `created_at` —— UTC ISO（[nowIso]）
  ///
  /// 返回序列化后的作品，见 [get] 的字段说明。
  ///
  /// ⚠️ 区间**不在这里再校验一次**：后端 `saveWork()` 也不校验（校验是
  /// 路由层做的）。但单机没有路由层，所以调用方必须自己先调
  /// [validateClip]，再用返回的 `startSec` / `endSec` 调这个方法。
  Future<Map<String, dynamic>> save({
    required String profileId,
    required String episodeId,
    String title = '',
    required double startSec,
    required double endSec,
    required String filePath,
  }) async {
    final id = localUid('dub');
    final row = <String, Object?>{
      'id': id,
      'profile_id': profileId,
      'episode_id': episodeId,
      'title': _clip(title.trim(), kMaxDubbingTitle),
      'start_sec': startSec,
      'end_sec': endSec,
      'audio_path': filePath,
      // 作品时长 = 选中的区间长度（不是音频文件的真实时长）。
      'duration_ms': ((endSec - startSec) * 1000).round(),
      'created_at': nowIso(),
    };

    await _db.insert('dubbing_works', row);
    return _serialize(row);
  }

  /// 某个孩子的配音作品列表（新的在前）。
  ///
  /// [limit] 按后端 `Math.min(Math.max(Number(limit) || 30, 1), 100)` 裁剪：
  /// **非数字 / 0 / 负数都当默认值 30**（`0 || 30 === 30`），上限 100。
  /// 这里用 `limit <= 0` 近似 `|| 30`（Dart 没有 falsy 数字，语义等价）。
  Future<List<Map<String, dynamic>>> list(
    String profileId, {
    int limit = kDefaultDubbingLimit,
  }) async {
    final raw = limit <= 0 ? kDefaultDubbingLimit : limit;
    final safeLimit = raw < 1 ? 1 : (raw > 100 ? 100 : raw);

    final rows = await _db.query(
      'dubbing_works',
      where: 'profile_id = ?',
      whereArgs: <Object?>[profileId],
      orderBy: 'created_at DESC',
      limit: safeLimit,
    );
    return rows.map(_serialize).toList(growable: false);
  }

  /// 取单个作品；不属于这个孩子（或不存在）返回 null。
  ///
  /// `profileId` 是必填的第二道闸门 —— 与后端
  /// `WHERE id = ? AND profile_id = ?` 一致，避免孩子 A 拿着 B 的 id
  /// 直接播放（多孩子共用一台设备的场景）。
  ///
  /// 返回字段：
  ///   * `id` / `profileId` / `episodeId` / `title`
  ///   * `startSec` / `endSec` —— 原片区间（秒）
  ///   * `audioPath` —— 录音文件绝对路径
  ///   * `audioUrl` —— 恒为 `''`（单机没有 HTTP 音频接口，见文件头）
  ///   * `durationMs` —— 区间长度（毫秒）
  ///   * `createdAt` —— UTC ISO
  Future<Map<String, dynamic>?> get(String id, String profileId) async {
    final rows = await _db.query(
      'dubbing_works',
      where: 'id = ? AND profile_id = ?',
      whereArgs: <Object?>[id, profileId],
      limit: 1,
    );
    return rows.isEmpty ? null : _serialize(rows.first);
  }

  /// 删除作品：**先删文件，再删记录**。
  ///
  /// 文件删不掉（不存在 / 权限问题 / 路径已失效）时只吞掉异常，行照删 ——
  /// 与后端 `deleteWork()` 的 try/catch 语义一致：数据库里留一条指向
  /// 不存在文件的记录比「删不掉」更糟（列表里会多一个永远播不了的卡片）。
  ///
  /// 返回值表示**记录是否存在过**（`false` 说明本来就没了 / 不是这个孩子的）。
  /// 注意返回值不表示「文件删成功」—— 文件失败也算删除成功。
  Future<bool> delete(String id, String profileId) async {
    final rows = await _db.query(
      'dubbing_works',
      where: 'id = ? AND profile_id = ?',
      whereArgs: <Object?>[id, profileId],
      limit: 1,
    );
    if (rows.isEmpty) return false;

    final audioPath = rows.first['audio_path'] as String?;
    if (audioPath != null && audioPath.isNotEmpty) {
      try {
        final file = File(audioPath);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {
        // 文件删不掉不影响记录删除（见上面的说明）。
      }
    }

    await _db.delete(
      'dubbing_works',
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    return true;
  }

  /* ------------------------------------------------------------------ */
  /* 内部                                                                */
  /* ------------------------------------------------------------------ */

  /// row → 对外结构（对齐后端 `serializeWork()`）。
  ///
  /// 用 `Map<String, dynamic>`（而不是其他 repo 的 `Map<String, Object?>`）：
  /// 这里混了 String / double / int，`dynamic` 让 UI 侧取值不用到处强转，
  /// 也和后端 JSON `jsonDecode` 出来的类型一致 —— 从 HTTP 切到本地时
  /// 调用方代码零改动。
  Map<String, dynamic> _serialize(Map<String, Object?> row) {
    final audioPath = (row['audio_path'] as String?) ?? '';
    return <String, dynamic>{
      'id': row['id'],
      'profileId': row['profile_id'],
      'episodeId': row['episode_id'],
      'title': (row['title'] as String?) ?? '',
      'startSec': _toDouble(row['start_sec']),
      'endSec': _toDouble(row['end_sec']),
      'audioPath': audioPath,
      // 后端的 audioUrl 是 `/api/dubbing/<id>/audio`，单机版没有 HTTP 层，
      // 恒为空串。保留字段是为了让 UI 侧从「HTTP + jsonDecode」切过来时
      // 字段名不用改（见文件头）。
      'audioUrl': '',
      'durationMs': toInt(row['duration_ms']),
      'createdAt': row['created_at'],
    };
  }

  /// SQLite 的 REAL 列在 sqflite 里可能回读成 `int`（例如 `3.0` → 3），
  /// 统一再转一次 `double`，保证 UI 侧拿到的类型稳定。
  double _toDouble(Object? value) {
    if (value == null) return 0;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString()) ?? 0;
  }

  /// 按字符截断（对齐 JS 的 `String(x).slice(0, max)`）。
  ///
  /// ⚠️ 中文 / emoji 在 JS 里按 UTF-16 码元计、Dart 的 `String.length` 也是
  /// UTF-16 码元，所以 `substring` 的截断位置与 JS 完全一致
  /// （emoji 被劈成半个代理对的情况也一样，属于「与后端同款瑕疵」）。
  String _clip(String value, int max) =>
      value.length <= max ? value : value.substring(0, max);
}
