/// 媒体 / 封面地址解析（单机模式）。
///
/// 单机化之前，图片和音频地址都要经过 `ApiClient.absolute(path)` 把
/// `/media/x.mp4` 拼上服务器 `baseUrl`。现在没有服务器了，规则简化成
/// 「原样使用」：
///
///   * `http://` / `https://` 开头的网络地址 —— 原样返回（NAS / 网盘素材）
///   * `file://` 开头的本地 URL —— 原样返回
///   * 其他（绝对路径 / `media/x.mp4` 这种相对路径） —— 原样返回，
///     交给播放器 / 图片组件自己按本地路径解析
///
/// 保留这个函数的意义：把「地址拼接」这件事集中到一处，
/// 将来若要重新支持远程媒体库，只需要改这里。
library;

/// 把一个可能是相对路径的媒体地址转成可直接使用的地址。
///
/// 单机模式没有 `baseUrl` 可拼，所以除了去空白之外基本是恒等变换。
/// 空输入返回空串，调用方据此走占位图 / 跳过播放。
String absoluteMediaUrl(String urlOrPath) {
  final value = urlOrPath.trim();
  if (value.isEmpty) return '';
  // 已经是完整地址或本地路径，无需处理。
  return value;
}
