/// HLS m3u8 解析（只解析我们关心的部分）。
///
/// 目的：让播放器知道**这个 m3u8 本身是否支持多码率切换**。
///
///   * **Master playlist**（多码率）：含一条或多条 `#EXT-X-STREAM-INF`，
///     每条后面跟一个子播放列表地址。这是“能在播放器里选清晰度”的情况。
///   * **Media playlist**（单码率）：只有 `#EXTINF` + 分片，没有
///     `#EXT-X-STREAM-INF`。这种情况切换清晰度没有意义，UI 不该显示菜单。
///
/// 我们只解析变体的 `BANDWIDTH` / `RESOLUTION` / `URI`，别的（编码、帧率、
/// 音频组）一律忽略——播放器交给系统 ExoPlayer/AVPlayer 自适应即可。
library;

/// 一个码率变体。
class M3u8Variant {
  const M3u8Variant({
    required this.uri,
    required this.bandwidthBps,
    this.width = 0,
    this.height = 0,
  });

  /// 子播放列表地址（可能是相对路径，调用方负责拼成绝对地址）。
  final String uri;

  /// 峰值带宽，单位 bit/s（`#EXT-X-STREAM-INF:BANDWIDTH=...`）。
  final int bandwidthBps;

  /// 分辨率宽（`RESOLUTION=1280x720` 的 1280）；没有则为 0。
  final int width;

  /// 分辨率高（`RESOLUTION=1280x720` 的 720）；没有则为 0。
  final int height;

  /// 人类可读的清晰度标签：有分辨率用 `720P`，否则用码率 `1.5Mbps`。
  String get qualityLabel {
    if (height > 0) return '${height}P';
    if (bandwidthBps > 0) {
      final mbps = bandwidthBps / 1000000;
      return mbps >= 1
          ? '${mbps.toStringAsFixed(mbps >= 10 ? 0 : 1)}Mbps'
          : '${(bandwidthBps / 1000).round()}Kbps';
    }
    return '自动';
  }
}

/// 解析 m3u8 文本，返回其中的码率变体列表。
///
/// 单码率 media playlist 会返回空列表——调用方据此判断“无需显示清晰度菜单”。
List<M3u8Variant> parseM3u8Variants(String text) {
  final lines = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');

  final variants = <M3u8Variant>[];

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (!line.startsWith('#EXT-X-STREAM-INF')) continue;

    final attrs = _parseAttributes(line);
    final bandwidth = int.tryParse(attrs['BANDWIDTH'] ?? '') ?? 0;

    var width = 0;
    var height = 0;
    final resolution = attrs['RESOLUTION'];
    if (resolution != null) {
      final parts = resolution.toLowerCase().split('x');
      if (parts.length == 2) {
        width = int.tryParse(parts[0].trim()) ?? 0;
        height = int.tryParse(parts[1].trim()) ?? 0;
      }
    }

    // 变体地址必须是紧随其后的那条 URI 行。按 HLS 规范，
    // `#EXT-X-STREAM-INF` 后面紧接的就是 URI；若下一非空行仍是标签
    // （以 # 开头）说明这条变体缺 URI，直接跳过，不能“借用”下一条的地址。
    var uri = '';
    for (var j = i + 1; j < lines.length; j++) {
      final candidate = lines[j].trim();
      if (candidate.isEmpty) continue;
      if (candidate.startsWith('#')) break; // 缺 URI，放弃这条变体
      uri = candidate;
      break;
    }
    if (uri.isEmpty) continue;

    variants.add(M3u8Variant(
      uri: uri,
      bandwidthBps: bandwidth,
      width: width,
      height: height,
    ));
  }

  return variants;
}

/// 是否是 master playlist（含至少一条 `#EXT-X-STREAM-INF`）。
bool isMasterPlaylist(String text) =>
    text.contains('#EXT-X-STREAM-INF');

/// 解析 `#EXT-X-STREAM-INF:` 后的 `KEY=VALUE,KEY="VALUE"` 属性串。
///
/// 简单实现，只处理单层引号（HLS 属性值里没有转义引号）：
/// `BANDWIDTH=1280000,RESOLUTION=1280x720,CODECS="avc1.4d401f,mp4a.40.2"`
Map<String, String> _parseAttributes(String line) {
  final colon = line.indexOf(':');
  if (colon < 0) return const {};
  final body = line.substring(colon + 1);

  final result = <String, String>{};
  var i = 0;
  final n = body.length;
  while (i < n) {
    // 跳过逗号与空白
    while (i < n && (body[i] == ',' || body[i] == ' ')) {
      i++;
    }
    final keyStart = i;
    while (i < n && body[i] != '=' && body[i] != ',') {
      i++;
    }
    if (i >= n || body[i] != '=') {
      // 没有 '=' 的残片，跳过
      while (i < n && body[i] != ',') {
        i++;
      }
      continue;
    }
    final key = body.substring(keyStart, i).trim();
    i++; // 跳过 '='
    String value;
    if (i < n && body[i] == '"') {
      i++; // 跳过开引号
      final valStart = i;
      while (i < n && body[i] != '"') {
        i++;
      }
      value = body.substring(valStart, i);
      if (i < n) i++; // 跳过闭引号
    } else {
      final valStart = i;
      while (i < n && body[i] != ',') {
        i++;
      }
      value = body.substring(valStart, i).trim();
    }
    if (key.isNotEmpty) result[key] = value;
  }
  return result;
}
