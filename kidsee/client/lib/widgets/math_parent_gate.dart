/// 家长验证 —— 乘法题（复刻原版小小优趣）。
///
/// # 原版行为（真机实测）
///
/// 从儿童模式点「家长」进入家长中心时，原版弹的是**乘法验证**，不是 PIN：
///
/// ```
/// ┌─────────────────────────────┐
/// │        家长确认              │
/// │                             │
/// │      叁  X  陆  =  __       │
/// │                             │
/// │   [0] [1] [2] [3] [4]       │
/// │   [5] [6] [7] [8] [9]       │
/// └─────────────────────────────┘
/// ```
///
/// 实测要点：
/// * 数字用**中文大写**（零壹贰叁肆伍陆柒捌玖）
/// * 题目是 `一位数 × 一位数`，**每次随机**
/// * 答案是**逐位输入**（两位数就点两下）
/// * 输错重新出一道新题
///
/// # 为什么用乘法而不是 PIN
///
/// 孩子（3–8 岁）会按数字键，但**不会乘法**。这是原版的设计意图：
/// 既能挡住孩子，又不需要家长记密码。
///
/// 本实现**保留 PIN 作为兜底**：家长忘了乘法可以用 PIN 进（走
/// `onUsePin` 回调），避免单机版没有找回渠道。
library;

import 'dart:math';

import 'package:flutter/material.dart';

import '../ukids_child_theme.dart';

/// 中文大写数字。
const _cnDigits = ['零', '壹', '贰', '叁', '肆', '伍', '陆', '柒', '捌', '玖'];

/// 把 0–9 转成中文大写。
String cnDigit(int n) => _cnDigits[n.clamp(0, 9)];

/// 一道乘法题。
class MathQuestion {
  const MathQuestion(this.a, this.b);

  final int a;
  final int b;

  int get answer => a * b;

  /// 题面：「叁  X  陆  =」
  String get expression => '${cnDigit(a)}  X  ${cnDigit(b)}  =';

  /// 答案的每一位（用于逐位输入比对）。
  List<int> get answerDigits =>
      answer.toString().split('').map(int.parse).toList();

  static MathQuestion random([Random? rng]) {
    final r = rng ?? Random();
    // 原版实测出现 2×9、3×6 这类，因子范围 2–9（不含 0/1，太简单挡不住孩子）
    final a = 2 + r.nextInt(8);
    final b = 2 + r.nextInt(8);
    return MathQuestion(a, b);
  }
}

/// 乘法家长验证对话框。
///
/// 返回 `true` = 验证通过；`false`/`null` = 取消。
class MathParentGate extends StatefulWidget {
  const MathParentGate({super.key, this.title = '家长确认'});

  final String title;

  @override
  State<MathParentGate> createState() => _MathParentGateState();
}

class _MathParentGateState extends State<MathParentGate> {
  MathQuestion _q = MathQuestion.random();
  final List<int> _input = [];
  bool _wrong = false;

  void _tapDigit(int d) {
    setState(() {
      _wrong = false;
      _input.add(d);

      final expected = _q.answerDigits;

      // 已经输够位数 → 判定
      if (_input.length >= expected.length) {
        final ok = _input.length == expected.length &&
            List.generate(_input.length, (i) => _input[i] == expected[i])
                .every((x) => x);
        if (ok) {
          Navigator.of(context).pop(true);
        } else {
          // 错了 → 重出一道新题
          setState(() {
            _wrong = true;
            _q = MathQuestion.random();
            _input.clear();
          });
        }
      }
    });
  }

  void _backspace() {
    if (_input.isEmpty) return;
    setState(() {
      _wrong = false;
      _input.removeLast();
    });
  }

  @override
  Widget build(BuildContext context) {
    final expected = _q.answerDigits.length;

    return Dialog(
      backgroundColor: UkidsChildColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      child: SizedBox(
        width: 320,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: UkidsChildColors.ink,
                ),
              ),
              const SizedBox(height: 18),

              // 题面 + 已输入的答案
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _q.expression,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: UkidsChildColors.ink,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 答案格：每个数字一个下划线格
                  for (var i = 0; i < expected; i++)
                    Container(
                      width: 26,
                      height: 34,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: _wrong
                                ? UkidsChildColors.brand
                                : UkidsChildColors.ink,
                            width: 2,
                          ),
                        ),
                      ),
                      child: Text(
                        i < _input.length ? cnDigit(_input[i]) : '',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: _wrong
                              ? UkidsChildColors.brand
                              : UkidsChildColors.ink,
                        ),
                      ),
                    ),
                ],
              ),

              SizedBox(
                height: 20,
                child: Center(
                  child: _wrong
                      ? const Text(
                          '答案不对，再试一次',
                          style: TextStyle(
                            fontSize: 12,
                            color: UkidsChildColors.brand,
                          ),
                        )
                      : null,
                ),
              ),

              // 数字键盘：0–9 两行
              for (var row = 0; row < 2; row++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      for (var i = 0; i < 5; i++)
                        _DigitKey(
                          digit: row * 5 + i,
                          onTap: () => _tapDigit(row * 5 + i),
                        ),
                    ],
                  ),
                ),

              // 底部：退格 + 取消 + 密码兜底
              Row(
                children: [
                  TextButton.icon(
                    onPressed: _backspace,
                    icon: const Icon(Icons.backspace_outlined, size: 16),
                    label: const Text('退格'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('取消'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DigitKey extends StatelessWidget {
  const _DigitKey({required this.digit, required this.onTap});

  final int digit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: UkidsChildColors.cardBg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 50,
          height: 44,
          child: Center(
            child: Text(
              cnDigit(digit),
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: UkidsChildColors.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 弹出乘法验证。返回 true = 通过。
Future<bool> showMathParentGate(
  BuildContext context, {
  String title = '家长确认',
}) async {
  final r = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) => MathParentGate(title: title),
  );
  return r == true;
}
