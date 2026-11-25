import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 在 widget/golden 测试里加载真实字体。
///
/// 默认测试字体是 Ahem（全方块），截图完全看不出内容。
/// 这里从系统加载微软雅黑（中文）+ 一个 ASCII 字体，让截图可读。
Future<void> loadTestFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 常见 Windows 中文字体
  const candidates = <String>[
    'C:/Windows/Fonts/msyh.ttc',
    'C:/Windows/Fonts/msyhbd.ttc',
    'C:/Windows/Fonts/simhei.ttf',
    'C:/Windows/Fonts/simsun.ttc',
  ];

  String? path;
  for (final c in candidates) {
    if (File(c).existsSync()) {
      path = c;
      break;
    }
  }
  if (path == null) return;

  try {
    final bytes = File(path).readAsBytesSync();
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.view(bytes.buffer)));
    await loader.load();
  } catch (_) {
    // 加载失败就用默认字体，不阻断测试
  }
}
