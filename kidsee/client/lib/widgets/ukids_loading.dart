/// 儿童模式加载 / 空态组件。
///
/// 资源：
///   `assets/ukids/lottie/walking_orange.json`  加载动画（Lottie）
///   `empty_data_image.png`                     通用空态
///   `class_item_no_data.png`                   列表无数据
library;

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../ukids_child_theme.dart';
import 'ukids_assets.dart';

/// 儿童模式加载动画（LottieFiles「Walking Orange」小橙人走路）。
///
/// 用 [Lottie.asset] 播 `walking_orange.json`；加载失败退化成一个转圈，
/// 不会因为资源缺失把页面卡住。
class UkidsLoading extends StatelessWidget {
  const UkidsLoading({
    super.key,
    this.size = 140,
    this.message,
  });

  /// 动画边长（原版是 800×746，等比缩到屏幕合适大小）。
  final double size;
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: size,
            height: size,
            child: Lottie.asset(
              UkidsLottie.loading,
              fit: BoxFit.contain,
              repeat: true,
              errorBuilder: (_, __, ___) => Center(
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    color: UkidsChildColors.brand,
                  ),
                ),
              ),
            ),
          ),
          if (message != null) ...[
            const SizedBox(height: 12),
            Text(
              message!,
              style: const TextStyle(
                fontSize: UkidsChildType.cardSubtitle,
                color: UkidsChildColors.tabUnselected,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 原版空状态（图片 + 说明）。
class UkidsEmpty extends StatelessWidget {
  const UkidsEmpty({
    super.key,
    required this.message,
    this.image = UkidsImages.empty,
    this.imageWidth = 160,
    this.action,
  });

  final String message;
  final String image;
  final double imageWidth;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              image,
              width: imageWidth,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: UkidsChildType.cardSubtitle,
                color: UkidsChildColors.tabUnselected,
                height: 1.5,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: 18),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// 原版图标（`Image.asset` 包装，统一尺寸与颜色处理）。
class UkidsIcon extends StatelessWidget {
  const UkidsIcon(
    this.path, {
    super.key,
    this.size = 24,
    this.color,
  });

  final String path;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final img = Image.asset(
      path,
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => SizedBox(width: size, height: size),
    );
    if (color == null) return img;
    return ColorFiltered(
      colorFilter: ColorFilter.mode(color!, BlendMode.srcIn),
      child: img,
    );
  }
}
