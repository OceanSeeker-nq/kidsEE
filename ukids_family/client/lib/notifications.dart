import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// 每日学习提醒（阶段 C4）。
///
/// 为什么自己做而不靠服务端推送：
/// 家庭版是局域网自部署，没有 FCM/APNs 凭据，也用不起推送服务。
/// 但「19:30 提醒今天还没学」这个需求完全可以在设备本地排期，
/// 不需要联网，也不泄漏任何数据。
///
/// 实现要点：
///   - 用 `zonedSchedule` 排「每天同一时间」的重复通知
///   - 排期前先 cancelAll，避免改时间后留下旧通知
///   - Android 需要精确闹钟权限（Android 12+），拿不到就退化成
///     不精确的 `inexact`（可能晚几分钟，但不会崩）
///   - 通知只在本机生效，换设备/重装要重排（App 启动时会自动重排）
class ReminderService {
  ReminderService();

  static const int _dailyReminderId = 1001;
  static const String _channelId = 'daily_reminder';
  static const String _channelName = '每日学习提醒';

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool _supported = true;

  /// Web/桌面不支持本地通知（web 走浏览器 Notification API，
  /// 与这里的行为不同），直接跳过，避免调用抛异常。
  bool get isSupported {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  Future<void> init() async {
    if (_ready || !isSupported) {
      _supported = isSupported;
      return;
    }
    try {
      tzdata.initializeTimeZones();
      // 家庭版默认中国时区；后续如需可改为读系统时区
      tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));

      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinSettings = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: androidSettings,
          iOS: darwinSettings,
        ),
      );
      _ready = true;
    } catch (e) {
      _supported = false;
      debugPrint('[reminder] init failed: $e');
    }
  }

  /// 请求通知权限（Android 13+ / iOS）。返回是否拿到。
  Future<bool> requestPermission() async {
    if (!isSupported) return false;
    await init();
    if (!_ready) return false;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        final granted = await android?.requestNotificationsPermission();
        return granted ?? false;
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final ios = _plugin.resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>();
        final granted = await ios?.requestPermissions(alert: true, badge: true, sound: true);
        return granted ?? false;
      }
    } catch (e) {
      debugPrint('[reminder] permission failed: $e');
    }
    return false;
  }

  /// 排一个每天的提醒。传 `null` 表示取消。
  ///
  /// [hour]/[minute] 是本地时间（Asia/Shanghai）。
  Future<bool> scheduleDaily({int? hour, int? minute, String body = '今天的学习计划还在等你～'}) async {
    if (!isSupported) return false;
    await init();
    if (!_ready) return false;

    try {
      await _plugin.cancel(id: _dailyReminderId);
      if (hour == null || minute == null) return true;

      final now = tz.TZDateTime.now(tz.local);
      var when = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
      // 今天的时间点已过 → 从明天开始
      if (!when.isAfter(now)) when = when.add(const Duration(days: 1));

      const androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: '每天提醒还没完成的学习计划',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      );
      const details = NotificationDetails(
        android: androidDetails,
        iOS: DarwinNotificationDetails(),
      );

      // 精确闹钟需要 SCHEDULE_EXACT_ALARM；拿不到会抛
      // PlatformException(exact_alarms_not_permitted)，退化成不精确排期。
      try {
        await _plugin.zonedSchedule(
          id: _dailyReminderId,
          title: '小芽成长',
          body: body,
          scheduledDate: when,
          notificationDetails: details,
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          matchDateTimeComponents: DateTimeComponents.time,
        );
      } on Object catch (e) {
        debugPrint('[reminder] exact schedule failed, fallback: $e');
        await _plugin.zonedSchedule(
          id: _dailyReminderId,
          title: '小芽成长',
          body: body,
          scheduledDate: when,
          notificationDetails: details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          matchDateTimeComponents: DateTimeComponents.time,
        );
      }
      return true;
    } catch (e) {
      debugPrint('[reminder] schedule failed: $e');
      return false;
    }
  }

  Future<void> cancelDaily() async {
    if (!isSupported) return;
    await init();
    if (!_ready) return;
    try {
      await _plugin.cancel(id: _dailyReminderId);
    } catch (e) {
      debugPrint('[reminder] cancel failed: $e');
    }
  }

  /// 排期是否真的存在（App 重启后可据此确认没丢）。
  Future<bool> isScheduled() async {
    if (!isSupported) return false;
    await init();
    if (!_ready) return false;
    try {
      final pending = await _plugin.pendingNotificationRequests();
      return pending.any((p) => p.id == _dailyReminderId);
    } catch (_) {
      return false;
    }
  }

  bool get unsupported => !_supported;
}
