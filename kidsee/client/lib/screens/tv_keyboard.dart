import 'package:flutter/material.dart';

import '../pinyin.dart';
import '../theme.dart';
import '../widgets.dart';

/// TV 拼音首字母键盘（阶段 C5）。
///
/// 电视上弹系统软键盘很难用：遥控器没有触摸，
/// 软键盘要么不出现，要么要用方向键在 26 个字母间挪。
///
/// 这里换成「T9 九宫格 + 拼音首字母搜索」：
///   - 左中右上下移动选键，一个键代表 3 个字母
///   - 连按同一个键循环切字母（与功能机一致）
///   - 「小猪佩奇」按 x z p q 四个键就能找到
///
/// 只做首字母，不做全拼：家庭场景里搜索目标是「找那个动画」，
/// 首字母命中率足够，且按键次数少一半。
class TvSearchKeyboard extends StatefulWidget {
  const TvSearchKeyboard({
    super.key,
    required this.onChanged,
    this.hint = '按拼音首字母搜索',
    this.autofocus = true,
  });

  final ValueChanged<String> onChanged;
  final String hint;
  final bool autofocus;

  @override
  State<TvSearchKeyboard> createState() => TvSearchKeyboardState();
}

class TvSearchKeyboardState extends State<TvSearchKeyboard> {
  String _query = '';

  /// 上次按的键 + 该键上已按到第几个字母，用于「同键连按切换」。
  int _lastKeyIndex = -1;
  int _letterCursor = 0;

  String get query => _query;

  void _pressLetterKey(int keyIndex) {
    if (_lastKeyIndex == keyIndex) {
      // 同键连按：把上一个字母换成组内下一个
      final group = tvKeypadLetters[keyIndex];
      _letterCursor = (_letterCursor + 1) % group.length;
      _query = _query.substring(0, _query.length - 1) + group[_letterCursor];
    } else {
      _lastKeyIndex = keyIndex;
      _letterCursor = 0;
      _query += tvKeypadLetters[keyIndex][0];
    }
    _emit();
  }

  void _append(String s) {
    _lastKeyIndex = -1;
    _query += s;
    _emit();
  }

  void _backspace() {
    _lastKeyIndex = -1;
    if (_query.isEmpty) return;
    _query = _query.substring(0, _query.length - 1);
    _emit();
  }

  void _clear() {
    _lastKeyIndex = -1;
    _query = '';
    _emit();
  }

  void _emit() {
    setState(() {});
    widget.onChanged(_query);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: p.surfaceRaised,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: p.borderDefault),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 输入区
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: p.surfaceSecondary,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.borderDefault),
            ),
            child: Row(
              children: [
                Icon(Icons.search_rounded, size: 20, color: p.textSecondary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _query.isEmpty ? widget.hint : _query,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _query.isEmpty
                        ? theme.textTheme.bodyMedium?.copyWith(color: p.textSecondary)
                        : theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                            letterSpacing: 4,
                          ),
                  ),
                ),
                if (_query.isNotEmpty)
                  Text(
                    '${_query.length}',
                    style: theme.textTheme.labelSmall,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // T9 九宫格
          for (var row = 0; row < 3; row++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  for (var col = 0; col < 3; col++)
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: col == 2 ? 0 : 8),
                        child: _LetterKey(
                          letters: tvKeypadLetters[row * 3 + col],
                          autofocus: widget.autofocus && row == 0 && col == 0,
                          onTap: () => _pressLetterKey(row * 3 + col),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 6),

          // 功能键
          Row(
            children: [
              Expanded(
                child: _ActionKey(
                  icon: Icons.space_bar_rounded,
                  label: '空格',
                  onTap: () => _append(' '),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ActionKey(
                  icon: Icons.backspace_rounded,
                  label: '删除',
                  onTap: _backspace,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ActionKey(
                  icon: Icons.clear_rounded,
                  label: '清空',
                  onTap: _clear,
                  danger: true,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LetterKey extends StatelessWidget {
  const _LetterKey({
    required this.letters,
    required this.onTap,
    this.autofocus = false,
  });

  final String letters;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return TvFocus(
      borderRadius: 14,
      autofocus: autofocus,
      onTap: onTap,
      child: Container(
        height: 54,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: p.surfacePrimary,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.borderDefault),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              letters.toUpperCase(),
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w900,
                letterSpacing: 3,
                color: p.textPrimary,
              ),
            ),
            Text(
              '${letters.length}',
              style: theme.textTheme.labelSmall?.copyWith(fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionKey extends StatelessWidget {
  const _ActionKey({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = danger ? p.error : p.textSecondary;
    return TvFocus(
      borderRadius: 14,
      onTap: onTap,
      child: Container(
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: p.surfacePrimary,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.borderDefault),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
