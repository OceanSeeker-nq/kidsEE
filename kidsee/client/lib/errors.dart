/// 应用内统一的「业务异常」类型。
///
/// 单机化之前它定义在 `api.dart` 里（跟 HTTP 客户端一起）。现在没有 HTTP 了，
/// 但错误语义还得保留 —— `widgets.friendlyError()`、播放页的拒绝分支、
/// 家长 PIN 的拦截、`parent_gate` 都靠 `code` / `statusCode` 判断。
///
/// 所以把它单独搬到这里，谁需要就 import 这里，不再依赖任何网络层。
library;

/// 业务异常。
///
/// [statusCode] 在单机模式下恒为 0（没有 HTTP 响应码），保留这个字段是为了
/// 让 `error.statusCode == 401` 这类既有判断不用改。
class ApiException implements Exception {
  ApiException(this.statusCode, this.code, this.message, [this.data]);

  final int statusCode;
  final String code;
  final String message;
  final Map<String, dynamic>? data;

  /// 家长区需要 PIN（`requestParentPin` 靠它决定要不要弹窗）。
  bool get isParentRequired => code == 'PARENT_PIN_REQUIRED';

  /// 登录过期。单机模式永远不会出现，保留以兼容既有判断。
  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}
