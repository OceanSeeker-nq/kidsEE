import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 把一个 widget 渲染成 PNG 字节。
///
/// 用法：
/// ```dart
/// final key = GlobalKey();
/// // ... RepaintBoundary(key: key, child: card)
/// final bytes = await captureWidget(key);
/// ```
///
/// 注意：必须先让 widget 完成一帧渲染（`addPostFrameCallback` 之后），
/// 否则 `toImage` 会拿到空白。
Future<Uint8List?> captureWidget(
  GlobalKey key, {
  double pixelRatio = 2.0,
}) async {
  final ctx = key.currentContext;
  if (ctx == null) return null;
  final obj = ctx.findRenderObject();
  if (obj is! RenderRepaintBoundary) return null;
  // 等一帧，保证内容已绘制
  await Future<void>.delayed(const Duration(milliseconds: 60));
  try {
    final image = await obj.toImage(pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}

/// 报告分享图的画布尺寸（宽 720，高度自适应内容）。
const double kShareImageWidth = 720;
