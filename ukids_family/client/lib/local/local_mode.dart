/// 单机化开关（HTTP ⇄ 本地 SQLite）。
///
/// 数据层两条路都保留：
///   * [kLocalMode] = `true`  → 全部走本地 SQLite（[LocalApp]）
///   * [kLocalMode] = `false` → 全部走 HTTP（[ApiClient]，旧行为）
///
/// 页面里写成三目，两种模式都能编译、都能跑，出问题一键切回：
///
/// ```dart
/// final plan = kLocalMode
///     ? await (await localApp(context)).plans.todayPlan(profile.id, date)
///     : await AppScope.read(context).api.plan(profile.id, date: date);
/// ```
///
/// 只有**已经移植到本地**的能力才加这个开关；录音上传、配音、测级、
/// 家长端后台管理等还没移植的，继续直接走 HTTP，并在调用处注释
/// `// TODO(单机化): 尚未移植`。
library;

import 'package:flutter/widgets.dart';

import 'local_app.dart';

/// 单机模式开关。`true` = 全部走本地 SQLite；`false` = 走 HTTP（保留兼容）。
///
/// 想临时切回联网模式，把这里改成 `false` 重新编译即可 —— 所有页面的
/// HTTP 分支都还在，不需要改任何别的代码。
const bool kLocalMode = true;

/// 便捷入口：拿到聚合后的本地数据层。
///
/// [context] 只是为了让调用点和 `AppScope.read(context)` 写法保持一致，
/// 目前不参与任何逻辑（本地层不依赖 Widget 树）。
Future<LocalApp> localApp(BuildContext context) => LocalApp.instance();
