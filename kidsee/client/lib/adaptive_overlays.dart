/// 自适应弹层：焦点交接 + TV 形态下的弹层策略。
///
/// ## 解决的两个问题
///
/// ### 缺口 #7：弹窗焦点交接未统一
///
/// design.md §6.3 要求：
/// - 弹窗打开后焦点**进入**弹窗内第一个可交互元素
/// - 弹窗关闭后焦点**返回**触发它的元素
///
/// Flutter 的 `showDialog` 默认会抢焦点，但关闭后**不保证**回到触发点
/// （尤其是用 `Navigator.pop` 之外的路径关闭时）。
///
/// 这里提供 [showAppDialog] / [showAppSheet] / [showAppMenu] 三个统一入口，
/// 内部处理了焦点交接。
///
/// ### 缺口 #8：BottomSheet 在 TV 上是风险项
///
/// design.md §5.D.2 与 §5.5 都指出：底部弹层在遥控器环境下焦点进出无保障。
///
/// 策略：**[showAppSheet] 在 TV / 宽屏形态下自动降级为 Dialog**。
/// 调用方代码不变，只把 `showModalBottomSheet` 换成 `showAppSheet` 即可。
library;

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'responsive.dart';

/// 弹层形态。
enum OverlayKind {
  /// 居中对话框。手机/平板/TV 通用。
  dialog,

  /// 底部弹层。**仅在手机形态使用**。
  sheet,
}

/// 根据当前形态决定弹层应该用什么形态。
///
/// TV 上底部弹层不可用（遥控器焦点无法可靠地在弹层与背景之间移动），
/// 一律降级为 Dialog。
OverlayKind overlayKindFor(BuildContext context) {
  if (TvFormFactor.isTvOf(context)) return OverlayKind.dialog;
  // 宽屏上底部弹层也很尴尬：内容被拉成很宽的一条，
  // 而且用户预期是「弹窗」而不是「从底下抽出来」。
  final r = Responsive.of(context);
  if (r.atLeast(WindowSize.expanded)) return OverlayKind.dialog;
  return OverlayKind.sheet;
}

/// 统一的对话框入口。
///
/// 相比裸 `showDialog`，多做了两件事：
/// 1. **焦点托管**：用 [FocusScope] 包住，保证焦点不会漏到背后的页面。
/// 2. **关闭后恢复焦点**：把触发元素记下来，关闭后还回去。
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  FocusNode? anchorFocusNode,
  bool restoreFocus = true,
}) async {
  final previous = anchorFocusNode ?? FocusManager.instance.primaryFocus;
  final result = await showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    useRootNavigator: true,
    builder: (dialogContext) {
      // 用 FocusScope 把弹窗内容圈起来：方向键在这个 scope 内部做遍历，
      // 不会「跑」到背后的页面。
      return FocusScope(
        debugLabel: 'app-dialog',
        child: builder(dialogContext),
      );
    },
  );
  if (restoreFocus) _restoreFocus(previous);
  return result;
}

/// 统一的底部弹层入口。
///
/// **在 TV / 宽屏上自动降级为 Dialog**（见 [overlayKindFor]）。
/// 调用方不需要自己判断形态。
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool enableDrag = true,
  // 手机底部弹层的拖拽把手。降级为 Dialog 时自动忽略（Dialog 没有拖拽）。
  bool showDragHandle = false,
  FocusNode? anchorFocusNode,
  bool restoreFocus = true,
  /// 降级成 Dialog 时用的标题；不给就只显示内容。
  String? fallbackTitle,
}) async {
  final kind = overlayKindFor(context);

  if (kind == OverlayKind.dialog) {
    // TV / 宽屏 → 用对话框承载同样的内容。
    return showAppDialog<T>(
      context: context,
      anchorFocusNode: anchorFocusNode,
      restoreFocus: restoreFocus,
      builder: (dialogContext) {
        final r = Responsive.of(dialogContext);
        final content = builder(dialogContext);
        // 给内容一个合理宽度上限，避免宽屏上被拉成很远的一条。
        return Dialog(
          backgroundColor: dialogContext.palette.surfaceRaised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: r.isCompact ? double.infinity : 560,
              maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.8,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (fallbackTitle != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                    child: Text(
                      fallbackTitle,
                      style: Theme.of(dialogContext).textTheme.headlineSmall,
                    ),
                  ),
                Flexible(child: content),
              ],
            ),
          ),
        );
      },
    );
  }

  final previous = anchorFocusNode ?? FocusManager.instance.primaryFocus;
  final result = await showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    enableDrag: enableDrag,
    showDragHandle: showDragHandle,
    // design.md §5.D.2：必须显式给背景色，默认的 surface 可能与主题不一致。
    backgroundColor: context.palette.surfaceRaised,
    builder: (sheetContext) => FocusScope(
      debugLabel: 'app-sheet',
      child: builder(sheetContext),
    ),
  );
  if (restoreFocus) _restoreFocus(previous);
  return result;
}

/// 统一弹出菜单。
///
/// 确保关闭后焦点回到原处 —— TV 上尤其重要，否则遥控器会「失去焦点」，
/// 用户发现方向键怎么按都没反应。
Future<T?> showAppMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<PopupMenuEntry<T>> items,
  FocusNode? anchorFocusNode,
  bool restoreFocus = true,
}) async {
  final previous = anchorFocusNode ?? FocusManager.instance.primaryFocus;
  final result = await showMenu<T>(
    context: context,
    position: position,
    items: items,
  );
  if (restoreFocus) _restoreFocus(previous);
  return result;
}

/// 把焦点还给弹窗打开前的元素。
///
/// 为什么不用 `FocusScope.of(context).requestFocus(...)`：
/// 弹窗关闭那一刻原 context 可能已经不在树里（页面被覆盖等），
/// 直接对 FocusNode 请求焦点更稳；节点已销毁时 `requestFocus` 是空操作。
void _restoreFocus(FocusNode? node) {
  if (node == null) return;
  if (!node.canRequestFocus) return;
  // 等一帧：弹窗的退出动画还在跑，立刻请求会被路由的焦点管理覆盖。
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (node.context != null) node.requestFocus();
  });
}
