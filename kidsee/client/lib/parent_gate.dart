import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'adaptive_overlays.dart';
import 'app_scope.dart';
import 'config.dart';
import 'errors.dart';
import 'theme.dart';
import 'widgets.dart';
import 'widgets/math_parent_gate.dart';

/// Asks for the family parent PIN and verifies it with the server.
/// Returns true when a parent token is available.
Future<bool> requestParentPin(
  BuildContext context, {
  String title = '家长验证',
  String message = '请输入家长密码，和家长一起管理今天的屏幕时间。',
  bool allowCancel = true,
}) async {
  final state = AppScope.read(context);
  final controller = TextEditingController();
  final formKey = GlobalKey<FormState>();
  var busy = false;
  String? error;
  var obscure = true;

  final result = await showAppDialog<bool>(
    context: context,
    barrierDismissible: allowCancel,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          Future<void> submit() async {
            if (busy) return;
            if (!(formKey.currentState?.validate() ?? false)) return;
            setDialogState(() {
              busy = true;
              error = null;
            });
            try {
              await state.unlockParent(controller.text);
              if (dialogContext.mounted) Navigator.pop(dialogContext, true);
            } on ApiException catch (e) {
              setDialogState(() {
                busy = false;
                error = e.message;
              });
            } catch (e) {
              setDialogState(() {
                busy = false;
                error = '验证失败：$e';
              });
            }
          }

          return AlertDialog(
            titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
            contentPadding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
            actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            title: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: context.palette.accent.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.lock_outline_rounded,
                    color: context.palette.brandPrimary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Text(title),
              ],
            ),
            content: SizedBox(
              width: 340,
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(message, style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: controller,
                      autofocus: true,
                      obscureText: obscure,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.password],
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(8),
                      ],
                      onFieldSubmitted: (_) => submit(),
                      decoration: InputDecoration(
                        labelText: '家长密码',
                        hintText: kDemoMode ? '默认 1234' : null,
                        prefixIcon: const Icon(Icons.password_rounded),
                        suffixIcon: IconButton(
                          tooltip: obscure ? '显示密码' : '隐藏密码',
                          onPressed: () =>
                              setDialogState(() => obscure = !obscure),
                          icon: Icon(
                            obscure
                                ? Icons.visibility_off_rounded
                                : Icons.visibility_rounded,
                          ),
                        ),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) return '请输入家长密码';
                        return null;
                      },
                    ),
                    if (error != null) ...[
                      SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            size: 17,
                            color: context.palette.error,
                          ),
                          SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              error!,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: context.palette.error),
                            ),
                          ),
                        ],
                      ),
                    ],
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: busy
                            ? null
                            : () async {
                                final reset = await showResetParentPinDialog(
                                  dialogContext,
                                );
                                if (reset && dialogContext.mounted) {
                                  Navigator.pop(dialogContext, true);
                                }
                              },
                        icon: const Icon(Icons.help_outline_rounded, size: 17),
                        label: const Text('忘记家长密码？'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              if (allowCancel)
                TextButton(
                  onPressed: busy
                      ? null
                      : () => Navigator.pop(dialogContext, false),
                  child: const Text('取消'),
                ),
              FilledButton(
                onPressed: busy ? null : submit,
                child: busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('进入家长中心'),
              ),
            ],
          );
        },
      );
    },
  );
  controller.dispose();
  return result == true;
}

/// Allows the signed-in parent account to replace a forgotten parent PIN with
/// the account password. On success the new parent token is already active, so
/// callers can enter the parent center immediately.
Future<bool> showResetParentPinDialog(BuildContext context) async {
  final state = AppScope.read(context);
  final passwordController = TextEditingController();
  final pinController = TextEditingController();
  final confirmController = TextEditingController();
  final formKey = GlobalKey<FormState>();
  var busy = false;
  var obscure = true;
  String? error;

  final result = await showAppDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        Future<void> submit() async {
          if (busy) return;
          if (!(formKey.currentState?.validate() ?? false)) return;
          setDialogState(() {
            busy = true;
            error = null;
          });
          try {
            await state.resetParentPin(
              password: passwordController.text,
              newPin: pinController.text,
            );
            if (dialogContext.mounted) Navigator.pop(dialogContext, true);
          } on ApiException catch (e) {
            setDialogState(() {
              busy = false;
              error = e.message;
            });
          } catch (e) {
            setDialogState(() {
              busy = false;
              error = friendlyError(e);
            });
          }
        }

        return AlertDialog(
          title: const Text('重设家长密码'),
          content: SizedBox(
            width: 360,
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '输入家庭账号的登录密码，再设置新的 4–8 位数字家长密码。重设后当前设备会直接获得家长权限。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: passwordController,
                    autofocus: true,
                    obscureText: true,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.password],
                    decoration: const InputDecoration(
                      labelText: '登录密码',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                    validator: (value) =>
                        value == null || value.isEmpty ? '请输入登录密码' : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: pinController,
                    obscureText: obscure,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.next,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(8),
                    ],
                    decoration: InputDecoration(
                      labelText: '新家长密码',
                      helperText: '4–8 位数字',
                      prefixIcon: const Icon(Icons.password_rounded),
                      suffixIcon: IconButton(
                        tooltip: obscure ? '显示密码' : '隐藏密码',
                        onPressed: () =>
                            setDialogState(() => obscure = !obscure),
                        icon: Icon(
                          obscure
                              ? Icons.visibility_off_rounded
                              : Icons.visibility_rounded,
                        ),
                      ),
                    ),
                    validator: (value) {
                      if (value == null ||
                          !RegExp(r'^\d{4,8}$').hasMatch(value)) {
                        return '请输入 4–8 位数字';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: confirmController,
                    obscureText: obscure,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(8),
                    ],
                    onFieldSubmitted: (_) => submit(),
                    decoration: const InputDecoration(
                      labelText: '再次输入新密码',
                      prefixIcon: Icon(Icons.verified_user_outlined),
                    ),
                    validator: (value) =>
                        value != pinController.text ? '两次输入的家长密码不一致' : null,
                  ),
                  if (error != null) ...[
                    SizedBox(height: 10),
                    Text(
                      error!,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: context.palette.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy
                  ? null
                  : () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: busy ? null : submit,
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('重设并进入'),
            ),
          ],
        );
      },
    ),
  );
  passwordController.dispose();
  pinController.dispose();
  confirmController.dispose();
  return result == true;
}

/// 进入家长模式的统一入口。
///
/// **只用乘法题**（复刻原版小小优趣）：孩子会按数字键但不会乘法，
/// 既能挡住孩子，家长又不用记密码。
///
/// [force] 为 false 且已验证过 → 直接放行（同一次会话不重复问）。
Future<bool> ensureParentAccess(
  BuildContext context, {
  bool force = false,
}) async {
  final state = AppScope.read(context);
  if (!force && state.parentVerified) return true;

  final ok = await showMathParentGate(context, title: '家长确认');
  // 乘法通过后**必须置位 parentVerified**，否则：
  //   下次进家长区又弹一次，而且 recoverParentAccess 会反复报“已过期”。
  if (ok) state.markParentVerified();
  return ok;
}

/// 家长凭证失效时的重新验证。
///
/// 单机版没有「家长 token」这个概念（全部数据都在本机），
/// 但历史代码里还留着这个分支。仍然用**乘法题**，和主入口保持一致；
/// 不再回退到 PIN（用户明确要求去掉 PIN）。
Future<bool> recoverParentAccess(BuildContext context, Object error) async {
  if (error is ApiException && error.isParentRequired) {
    final ok = await showMathParentGate(context, title: '家长验证已过期');
    if (ok) AppScope.read(context).markParentVerified();
    return ok;
  }
  showAppSnack(context, friendlyError(error), error: true);
  return false;
}

class ParentRequiredException implements Exception {
  const ParentRequiredException();
}
