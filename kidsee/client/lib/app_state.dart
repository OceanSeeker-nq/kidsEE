import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'errors.dart';
import 'local/local_app.dart';
import 'local/local_time.dart';
import 'models.dart';
import 'notifications.dart';

class AppState extends ChangeNotifier {
  /// 阶段 C4：本机每日提醒排期
  final ReminderService reminders = ReminderService();

  bool booting = true;
  String? bootError;
  String? token;
  Map<String, dynamic>? user;
  Map<String, dynamic>? family;
  List<Profile> profiles = [];
  Profile? activeProfile;
  HomeData? home;
  Map<String, dynamic> familySettings = {};
  List<Level> levels = [];
  bool tvMode = false;
  bool parentVerified = false;

  /// 单机模式：家长 PIN 是否已经设置过。
  ///
  /// 决定家长区用的是「首次设置 PIN」还是「输旧 PIN」。联网模式下恒为 true
  /// （PIN 在服务器上，这里不关心）。
  bool parentPinConfigured = true;
  int childTab = 0;
  int parentTab = 0;
  bool homeLoading = false;
  String? homeError;

  /// 内容库版本号：导入/删除资源后自增，孩子端页面（探索页等）
  /// 监听到变化就重新加载，避免“导入后要重启才看得到”。
  int contentVersion = 0;

  void bumpContentVersion() {
    contentVersion++;
    notifyListeners();
  }
  String? _activeProfileId;
  SharedPreferences? _prefs;

  /// 单机模式没有「服务器地址」的概念，保留这个 getter 只为兼容旧调用点。
  String get serverUrl => '';

  /// 单机模式没有登录概念，永远算「已登录」。
  bool get isLoggedIn => true;
  bool get isParentAccount => user?['role'] == 'parent';
  String get displayName =>
      activeProfile?.name ?? (user?['displayName']?.toString() ?? '小朋友');
  bool get useTvLayout => tvMode;

  Future<SharedPreferences> _preferences() async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  Future<void> boot() async {
    booting = true;
    notifyListeners();
    try {
      // 整体加超时兜底：插件（SharedPreferences / 通知）在个别机型
      // 可能 hang，绝不能让启动图永久卡死。
      //
      // 30s 而不是 12s：导入大资源包（如 P1 包 400MB+）后，
      // 首次 `ensurePlan` 要扫排课 + 选词，很容易超过 12s。
      // 超时后 `home` 仍为 null，首页会显示「还没有加载到今天的计划」，
      // 用户看起来就是「有内容但没有任务」。
      await _runBoot().timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          debugPrint('[boot] 超时，强制进入下一屏');
          bootError = null;
          // 后台继续把首页数据拉完，不阻断首屏。
          unawaited(_loadHomeAfterBootTimeout());
        },
      );
    } catch (error) {
      bootError = '启动失败：$error';
      debugPrint('[boot] 失败: $error');
    } finally {
      booting = false;
      notifyListeners();
    }
  }

  /// boot 超时后，在后台继续把首页数据补上。
  ///
  /// 不这么做的话，超时那一刻 `home` 还是 null，
  /// 用户会一直卡在「还没有加载到今天的计划」，直到手动点刷新。
  Future<void> _loadHomeAfterBootTimeout() async {
    if (activeProfile == null) return;
    try {
      await loadHome(silent: true);
    } catch (error) {
      debugPrint('[boot] 后台补拉首页失败: $error');
    }
  }

  /// boot 的实际逻辑（被 [boot] 包了超时）。
  Future<void> _runBoot() async {
    final prefs = await _preferences();
    tvMode = prefs.getBool('tv_mode') ?? false;
    try {
      if (kIsWeb) {
        final forceTv = Uri.base.queryParameters['tv'];
        if (forceTv == '1' || forceTv == 'true') tvMode = true;
      }
    } catch (_) {}
    _activeProfileId = prefs.getString('active_profile_id');

    await _localBoot();
    bootError = null;
  }

  /// 按当前设置同步本机通知排期（失败不影响启动）。
  Future<void> _syncDailyReminder() async {
    try {
      final raw = asString(familySettings['daily_reminder']);
      final parts = raw.split(':');
      if (parts.length != 2) {
        await reminders.cancelDaily();
        return;
      }
      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);
      if (hour == null || minute == null) return;
      // 启动时不去申请权限（会弹窗打扰），只补排已有的。
      // 真正需要权限时在家长设置里点保存会主动申请。
      await reminders.scheduleDaily(hour: hour, minute: minute);
    } catch (_) {
      /* 通知排不上不能拖垮启动 */
    }
  }

  Map<String, dynamic> _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  /// 单机模式没有登录：`boot()` 已经把本地孩子/设置装好了，
  /// 这里只做一次重载，让历史调用点（启动页、配对页）不出错。
  Future<void> login({
    required String username,
    required String password,
    String? server,
    String? pairingCode,
    String deviceName = '家庭设备',
  }) async {
    bootError = null;
    final prefs = await _preferences();
    if (pairingCode != null && pairingCode.trim().isNotEmpty) {
      await prefs.setBool('tv_mode', true);
      tvMode = true;
    }
    booting = false;
    notifyListeners();
    if (activeProfile != null) await loadHome();
  }

  Future<void> selectProfile(Profile profile) async {
    activeProfile = profile;
    _activeProfileId = profile.id;
    childTab = 0;
    home = null;
    homeError = null;
    notifyListeners();
    final prefs = await _preferences();
    await prefs.setString('active_profile_id', profile.id);
    await loadHome();
    if (!tvMode && activeProfile != null) {
      // Keep the selection sticky; TV mode can be enabled from family settings.
    }
  }

  Future<void> loadHome({bool silent = false}) async {
    final profile = activeProfile;
    if (profile == null) return;
    if (!silent) {
      homeLoading = true;
      homeError = null;
      notifyListeners();
    }
    try {
      // 单机模式：本地拼出 HomeData。
      final Map<String, dynamic> data = await _localHome(profile);
      final parsed = HomeData.fromJson(data);
      home = parsed;
      activeProfile = parsed.profile;
      final index = profiles.indexWhere((p) => p.id == parsed.profile.id);
      if (index >= 0) profiles[index] = parsed.profile;
      homeError = null;
    } on ApiException catch (error) {
      homeError = error.message;
      if (!silent) rethrow;
    } catch (error) {
      // 本地库出问题（空库、文件损坏）也要落成一句人话，别让首页白屏。
      homeError = '读取本地数据失败：$error';
      if (!silent) rethrow;
    } finally {
      homeLoading = false;
      notifyListeners();
    }
  }

  /// 单机版 `/api/profiles/:id/home` 的等价物。
  ///
  /// 只拼孩子端真正会读的字段：
  ///   * `profile` / `level` —— 孩子与当前阶段
  ///   * `plan`              —— 今天的计划（没有就现场生成）
  ///   * `quota`             —— 视频 / 音频额度（本地 `quota_usage` 累计）
  ///   * `progress`          —— 核心内容三遍进度（来自 content_progress）
  ///   * `streak`            —— 连续天数（本地没有 streak 表，暂给 0）
  ///   * `recommendations`   —— 推荐（本地按阶段取前几个活跃内容）
  ///   * `continue`          —— 续播（本地 `history` 第一条）
  ///   * `wordStats`         —— 词库统计
  ///   * `favoritesCount`    —— 内容收藏（本地没有表，恒为 0）
  ///   * `playlists` / `homePlaylist` / `pendingChallenge` —— 本地没有，给空
  ///
  /// 这些「给空」的字段在 UI 侧本来就有 null 分支，不会影响渲染。
  Future<Map<String, dynamic>> _localHome(Profile profile) async {
    final data = await LocalApp.instance();

    final levelRow = await data.level(profile.currentLevelId);
    final levelJson = levelRow == null
        ? <String, dynamic>{'id': profile.currentLevelId}
        : <String, dynamic>{
            'id': levelRow.id,
            'externalCode': levelRow.code,
            'name': levelRow.name,
            'stage': levelRow.stage,
            'ageMin': levelRow.ageMin,
            'ageMax': levelRow.ageMax,
            'targetVideoMin': levelRow.targetVideoMin,
            'targetAudioMin': levelRow.targetAudioMin,
            'wordTarget': levelRow.wordTarget,
            'hoursTarget': levelRow.hoursTarget,
            'description': levelRow.description,
          };

    // 今天（逻辑日，凌晨 04:00 前算前一天）。
    final date = logicalDate();
    final plan = await data.todayPlan(profile.currentLevelId, profile.id, date);

    // 额度与播放检查共用同一份本地配额计算（这里借 checkPlayback 拿两份
    // quota 最省事：它内部就是 `_quota(profileId, mediaType)`）。
    final quota = await data.plans.homeQuota(profile.id);

    // 续播：最近一条历史。
    final history = await data.history(profile.id, limit: 1);
    final historyItems = (history['items'] as List<Object?>? ?? const <Object?>[]);

    // 推荐：同阶段的前几个活跃内容。
    final recommend = await data.contentList(
      profileId: profile.id,
      levelId: profile.currentLevelId,
      limit: 6,
    );

    // 词库统计（按当前阶段为上限，与后端口径一致）。
    final wordStats = await data.wordStats(profile.id, profile.currentLevelId);

    // 核心三遍进度（内容真实观看次数，来自 content_progress）。
    final progress = await data.challenges.levelProgressDetail(profile.id, levelJson) ??
        <String, dynamic>{
          'level': levelJson,
          'coreCount': 0,
          'targetViews': 0,
          'views': 0,
          'percent': 0,
          'items': const <Object?>[],
        };

    // 连续完成天数（从今天/昨天往前数 daily_plans 已完成）。
    final streak = await _localStreak(data, profile.id, date);

    // 内容收藏数（favorites 表已存在）。
    int favoritesCount = 0;
    try {
      final favRows = await data.db.rawQuery(
        'SELECT COUNT(*) AS c FROM favorites WHERE profile_id = ?',
        <Object?>[profile.id],
      );
      favoritesCount = favRows.isEmpty ? 0 : (favRows.first['c'] as int? ?? 0);
    } catch (_) {}

    return <String, dynamic>{
      'profile': <String, dynamic>{
        'id': profile.id,
        'name': profile.name,
        'avatar': profile.avatar,
        'color': profile.colorValue,
        'birthDate': profile.birthDate,
        'currentLevelId': profile.currentLevelId,
        'stars': profile.stars,
        'level': levelJson,
      },
      'level': levelJson,
      'plan': plan,
      'quota': quota,
      'progress': progress,
      'streak': streak,
      'recommendations': recommend['items'] ?? const <Object?>[],
      'favoritesCount': favoritesCount,
      'continue': historyItems.isEmpty ? null : historyItems.first,
      'nextLevel': null,
      'playlists': const <Object?>[],
      'homePlaylist': null,
      'wordStats': wordStats,
      'pendingChallenge': null,
    };
  }

  /// 连续完成天数：从今天（未完成则从昨天）往前逐日数 `daily_plans` 已完成。
  Future<int> _localStreak(LocalApp data, String profileId, String today) async {
    final rows = await data.db.query(
      'daily_plans',
      columns: const <String>['plan_date'],
      where: "profile_id = ? AND status = 'completed'",
      whereArgs: <Object?>[profileId],
    );
    if (rows.isEmpty) return 0;
    final done = <String>{for (final r in rows) r['plan_date'] as String};
    var cursor = today;
    if (!done.contains(cursor)) cursor = addDays(cursor, -1);
    var streak = 0;
    for (var i = 0; i < 400; i++) {
      if (!done.contains(cursor)) break;
      streak++;
      cursor = addDays(cursor, -1);
    }
    return streak;
  }

  Future<void> refreshHomeSilently() async {
    try {
      await loadHome(silent: true);
    } catch (_) {}
  }

  Future<void> switchProfile() async {
    activeProfile = null;
    home = null;
    homeError = null;
    childTab = 0;
    _activeProfileId = null;
    final prefs = await _preferences();
    await prefs.remove('active_profile_id');
    notifyListeners();
  }

  /// 单机启动：从本地库拼出 [profiles] / [familySettings] / [activeProfile]。
  ///
  /// 与联网版 `_loadMe()` 的差别：
  ///   * 没有 `user` / `family`（单机没有账号），用本地占位值。
  ///   * `parentVerified` 永远是 false —— 家长区靠 [unlockParent] 校验本地 PIN。
  Future<void> _localBoot() async {
    final data = await LocalApp.instance();

    final profileRows = await data.settings.profiles();
    profiles = (profileRows['items'] as List? ?? const <Object?>[])
        .map((e) => Profile.fromJson(_map(e)))
        .toList(growable: false);

    final settingsRes = await data.settings.settings();
    familySettings = _map(settingsRes['settings']);

    user = <String, dynamic>{
      'role': 'parent',
      'displayName': '家庭管理员',
      'username': 'local',
    };
    family = <String, dynamic>{'id': 'local', 'name': '我的家'};

    activeProfile = null;
    if (_activeProfileId != null) {
      for (final p in profiles) {
        if (p.id == _activeProfileId) {
          activeProfile = p;
          break;
        }
      }
    }
    // 默认进入儿童模式：只有一个孩子、且没记住上次选中项时，直接选中它，
    // 不要停在「选孩子」页（单孩家庭没有可选的余地）。
    if (activeProfile == null && profiles.length == 1) {
      activeProfile = profiles.first;
      _activeProfileId = activeProfile!.id;
    }

    // 家长 PIN 是否已设置，决定家长区是「首次设置」还是「输密码」。
    parentPinConfigured = await data.settings.hasParentPin();

    await _syncDailyReminder();

    if (activeProfile != null) await loadHome(silent: true);
  }

  Future<void> refreshProfiles() async {
    final data = await LocalApp.instance();
    final res = await data.settings.profiles();
    profiles = (res['items'] as List? ?? const <Object?>[])
        .map((e) => Profile.fromJson(_map(e)))
        .toList();
    if (activeProfile != null) {
      final found = profiles.where((p) => p.id == activeProfile!.id).toList();
      if (found.isNotEmpty) activeProfile = found.first;
    }
    notifyListeners();
  }

  Future<List<Level>> loadLevels() async {
    if (levels.isNotEmpty) return levels;
    // 单机：级别是软件内置骨架（P1–P24），直接从本地 levels 表读。
    final data = await LocalApp.instance();
    levels = await data.levels();
    notifyListeners();
    return levels;
  }

  Future<bool> unlockParent(String pin) async {
    final data = await LocalApp.instance();
    // 还没设过 PIN：家长第一次进家长区，直接把当前输入当成新 PIN。
    if (!parentPinConfigured) {
      final res = await data.settings.setParentPin(newPin: pin);
      if (res['error'] != null) {
        throw ApiException(0, '${res['error']}', '家长密码需要 4–8 位数字');
      }
      parentPinConfigured = true;
      parentVerified = true;
      notifyListeners();
      return true;
    }
    final ok = await data.settings.verifyParentPin(pin);
    if (!ok) {
      parentVerified = false;
      notifyListeners();
      throw ApiException(0, 'PARENT_PIN_REQUIRED', '家长密码不对');
    }
    parentVerified = true;
    notifyListeners();
    return true;
  }

  Future<void> resetParentPin({
    required String password,
    required String newPin,
  }) async {
    // 单机没有登录密码可验，直接重设（对齐「忘了 PIN」的语义）。
    final data = await LocalApp.instance();
    await data.settings.forceParentPin(newPin);
    parentPinConfigured = true;
    parentVerified = true;
    notifyListeners();
  }

  /// 标记家长已验证（乘法题通过后调用）。
  ///
  /// 以前只有 [unlockParent]（PIN 校验）会置位 `parentVerified`。
  /// 改成乘法验证后，如果这里不置位，就会：
  ///   1. 乘法通过了但 `parentVerified` 仍是 false
  ///   2. 下次任何需要家长的入口又重新弹窗
  ///   3. `recoverParentAccess` 反复触发 → “家长验证已过期”死循环
  void markParentVerified() {
    if (parentVerified) return;
    parentVerified = true;
    notifyListeners();
  }

  void lockParent() {
    parentVerified = false;
    notifyListeners();
  }

  /// 单机模式家庭名固定，改名只更新内存（本地没有单独的 family 表）。
  Future<void> renameFamily(String name) async {
    family = _map({...?family, 'name': name});
    notifyListeners();
  }

  Future<void> changeSettings(Map<String, dynamic> values) async {
    final data = await (await LocalApp.instance()).settings.updateSettings(values);
    familySettings = _map(data['settings']);
    if (values.containsKey('tv_mode')) {
      final enabled = values['tv_mode'] == '1' || values['tv_mode'] == true;
      await setTvMode(enabled);
    }
    notifyListeners();
  }

  Future<void> setTvMode(bool value) async {
    tvMode = value;
    final prefs = await _preferences();
    await prefs.setBool('tv_mode', value);
    notifyListeners();
  }

  void setChildTab(int value) {
    childTab = value;
    notifyListeners();
  }

  void setParentTab(int value) {
    parentTab = value;
    notifyListeners();
  }

  Future<void> logout() async {
    // 单机没有登录，「退出」就是回到选孩子页，不能清掉本地数据。
    await switchProfile();
  }
}
