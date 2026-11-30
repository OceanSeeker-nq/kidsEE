/// 动效与「减少动态效果」适配。
///
/// ## 为什么需要这一层
///
/// 系统设置里有「移除动画 / 减少动态效果」开关（Android 的
/// `Settings > 无障碍 > 移除动画`，iOS 的「减弱动态效果」）。打开后，
/// 系统的 `MediaQuery.disableAnimations` 会变成 `true`。
///
/// 前庭功能敏感的用户（以及部分自闭症、偏头痛用户）会被大幅度的
/// 位移、缩放、旋转动画引发不适。WCAG 2.2 的 2.3.3 与 Android/iOS
/// 的无障碍指南都要求尊重这个设置。
///
/// 项目之前 16 个 `AnimationController` + 12 个 `Animated*` 组件，
/// **没有一处**判断过 `disableAnimations`。这个文件提供统一入口，
/// 避免每个页面各写一遍。
///
/// ## 用法
///
/// ```dart
/// // 时长：减少动效时归零
/// duration: context.motion.medium,
///
/// // 位移：减少动效时不动
/// offset: context.motion.slide(const Offset(0, 0.1)),
///
/// // 装饰性循环动画：减少动效时干脆不跑
/// if (context.motion.playDecorative) { ... }
/// ```
library;

import 'package:flutter/widgets.dart';

/// 动效时长刻度（design.md §7.1）。
class MotionDurations {
  const MotionDurations._();

  /// 微交互（颜色 / 缩放 / 按压）。
  static const Duration micro = Duration(milliseconds: 120);

  /// 容器变化（卡片展开、列表插入）。
  static const Duration short = Duration(milliseconds: 180);

  /// 页面 / 区块转场。
  static const Duration medium = Duration(milliseconds: 260);

  /// 弹窗进出。
  static const Duration overlay = Duration(milliseconds: 240);

  /// 显式的「关闭」时长。
  static const Duration none = Duration.zero;
}

/// 曲线刻度。
class MotionCurves {
  const MotionCurves._();

  /// 标准缓动：进出都自然。
  static const Curve standard = Curves.easeOutCubic;

  /// 弹入：起步快、收尾稳，适合从屏幕边缘进来。
  static const Curve enter = Curves.easeOutCubic;

  /// 弹出：收尾快，适合消失。
  static const Curve exit = Curves.easeInCubic;

  /// 有弹性的强调（庆祝、徽章）。减少动效时**不**使用。
  static const Curve emphasis = Curves.elasticOut;
}

/// 当前上下文应使用的动效参数。
@immutable
class Motion {
  const Motion._(this.reduce);

  /// 是否应当减少动效。
  final bool reduce;

  /// 从上下文读取。系统开了「移除动画」时为 true。
  factory Motion.of(BuildContext context) =>
      Motion._(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  /// 纯函数版本，方便测试与无 context 场景。
  factory Motion.reduce(bool reduce) => Motion._(reduce);

  /* ---------------- 时长 ---------------- */

  /// 微交互时长。减少动效时归零（立即到位）。
  Duration get micro => reduce ? Duration.zero : MotionDurations.micro;

  /// 容器变化时长。
  Duration get short => reduce ? Duration.zero : MotionDurations.short;

  /// 转场时长。
  Duration get medium => reduce ? Duration.zero : MotionDurations.medium;

  /// 弹窗时长。
  Duration get overlay => reduce ? Duration.zero : MotionDurations.overlay;

  /* ---------------- 位移 / 缩放 ---------------- */

  /// 位移。减少动效时归零（元素直接就位，不做滑入）。
  Offset slide(Offset offset) => reduce ? Offset.zero : offset;

  /// 缩放。减少动效时恒为 1（不放大也不缩小）。
  double scale(double value) => reduce ? 1.0 : value;

  /// 透明度动画在减少动效时**保留**——淡入淡出不会引起前庭不适，
  /// 而且是「内容出现」的必要提示。这里只是把时长压短。
  double get fadeKeep => 1.0;

  /* ---------------- 装饰性动画 ---------------- */

  /// 是否播放**装饰性**的持续/循环动画（光斑漂移、星星闪烁、
  /// 抽卡粒子）。这些纯粹为了好看，去掉不影响信息传达，
  /// 应当完全停掉而不是加快。
  bool get playDecorative => !reduce;

  /// 是否播放庆祝动画（徽章解锁、抽卡）。减少动效时**降级**为
  /// 一次静态展示，而不是直接跳过——用户仍需要知道「拿到了什么」。
  bool get playCelebration => !reduce;

  /// 给 [AnimatedFoo] 组件用的曲线。减少动效时用线性（配合零时长，
  /// 实际效果就是瞬间切换）。
  Curve get curve => reduce ? Curves.linear : MotionCurves.standard;
}

/// [BuildContext] 快捷入口。
extension MotionContext on BuildContext {
  /// 当前应使用的动效参数。
  Motion get motion => Motion.of(this);
}

/// `MediaQuery.disableAnimations` 的空安全读取。
///
/// Flutter 只提供 `MediaQuery.of(context).disableAnimations`（必填字段），
/// 这里包一层 `maybe` 语义，避免在没有 MediaQuery 的极端场景（纯组件测试）
/// 抛异常。
extension _MediaQueryMotion on MediaQuery {
  static bool? maybeDisableAnimationsOf(BuildContext context) {
    final data = MediaQuery.maybeOf(context);
    return data?.disableAnimations;
  }
}

extension MediaQueryMotionX on BuildContext {
  /// `MediaQuery.disableAnimations`，没有 MediaQuery 时返回 null。
  bool? get maybeDisableAnimations => _MediaQueryMotion.maybeDisableAnimationsOf(this);
}
