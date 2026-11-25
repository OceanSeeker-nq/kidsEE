import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// 测试基础设施：溢出检测、尺寸切换、文字截断检查。
///
/// Flutter 的文字溢出/遮挡不会让 build 失败，只在控制台打印
/// "A RenderFlex overflowed by X pixels" 并画黄黑条纹。
/// 肉眼容易漏，必须在测试里主动捕获 FlutterError 才算真正验证了视觉。

/// 常见设备尺寸（逻辑像素）。
class Screens {
  static const small = Size(320, 568);
  static const phone = Size(390, 844);
  static const phoneLarge = Size(430, 932);
  static const tablet = Size(800, 1280);
  static const tabletLandscape = Size(1280, 800);
  static const tv720 = Size(1280, 720);
  static const tv1080 = Size(1920, 1080);

  static const all = <String, Size>{
    '小型手机 320x568': small,
    '手机 390x844': phone,
    '大屏手机 430x932': phoneLarge,
    '平板竖屏 800x1280': tablet,
    '平板横屏 1280x800': tabletLandscape,
    '电视 1280x720': tv720,
    '电视 1920x1080': tv1080,
  };

  /// 核心三档（日常回归用，跑得快）
  static const core = <String, Size>{
    '手机 390x844': phone,
    '平板竖屏 800x1280': tablet,
    '电视 1280x720': tv720,
  };
}

/// 收集测试期间的 FlutterError。
class ErrorCollector {
  final List<FlutterErrorDetails> errors = [];
  FlutterErrorDetails? lastError;
  void Function(FlutterErrorDetails)? _previous;

  void install() {
    _previous = FlutterError.onError;
    // 完全接管：不转发，否则测试框架会把溢出当成 test failure
    FlutterError.onError = (details) {
      errors.add(details);
    };
  }

  void restore() {
    FlutterError.onError = _previous ?? FlutterError.presentError;
  }

  List<FlutterErrorDetails> get overflowErrors {
    return errors.where((e) => e.exceptionAsString().contains('overflowed')).toList();
  }

  void clear() => errors.clear();
}

/// 设置屏幕尺寸。不注册 tearDown（避免循环里冲突），由调用方自行 reset。
void setScreen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
}

void resetScreen(WidgetTester tester) {
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
}

/// 在指定尺寸下渲染一个 Widget，返回捕获的错误。
/// 调用方负责断言。
Future<ErrorCollector> renderAt(
  WidgetTester tester,
  Widget widget, {
  required Size size,
}) async {
  // 先把旧树拆掉，避免上一尺寸的布局残留污染本次测量
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();

  resetScreen(tester);
  setScreen(tester, size);

  final collector = ErrorCollector()..install();
  try {
    await tester.pumpWidget(widget);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  } finally {
    collector.restore();
  }
  return collector;
}

/// 断言某一屏在指定尺寸下没有溢出。
Future<void> expectNoOverflowAt(
  WidgetTester tester,
  Widget widget, {
  required String label,
  required Size size,
}) async {
  final collector = await renderAt(tester, widget, size: size);
  final overflows = collector.overflowErrors;
  if (overflows.isNotEmpty) {
    final messages = overflows.map((e) => e.exceptionAsString()).join('\n---\n');
    fail('[$label] 出现 ${overflows.length} 处溢出：\n$messages');
  }
}

/// 断言某个文字没有被 maxLines 截断。
void expectNotTruncated(WidgetTester tester, String text, {bool required = true}) {
  final finder = find.text(text, skipOffstage: false);
  if (finder.evaluate().isEmpty) {
    if (required) fail('文字「$text」没有出现在界面上');
    return;
  }
  for (final element in finder.evaluate()) {
    final ro = element.renderObject;
    if (ro is RenderParagraph && ro.didExceedMaxLines) {
      fail('文字「$text」被截断');
    }
  }
}
