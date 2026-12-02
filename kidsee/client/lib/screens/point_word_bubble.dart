import 'package:flutter/material.dart';

import '../motion.dart';
import '../theme.dart';

/// 点读词气泡（阶段 1.6）。
///
/// 播放到某个词的 atSec 附近时，画面右下角浮出一个小气泡，
/// 显示单词本身；点一下展开释义 + 发音按钮。
///
/// 设计取舍：
///   - 默认只显示单词，不显示释义 —— 屏幕上信息太多会干扰看动画，
///     但孩子对「这里有个词可以点」这件事很敏感，给个提示就够了
///   - 已掌握的词不弹（后端已过滤 mastered），避免打扰
///   - 一个词只弹一次，孩子主动关掉后不再出现
class PointWordBubble extends StatefulWidget {
  const PointWordBubble({
    super.key,
    required this.word,
    required this.onDismiss,
    this.onSpeak,
  });

  final Map<String, dynamic> word;
  final VoidCallback onDismiss;

  /// 点击发音
  final VoidCallback? onSpeak;

  @override
  State<PointWordBubble> createState() => _PointWordBubbleState();
}

class _PointWordBubbleState extends State<PointWordBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  bool _expanded = false;

  /// 系统「移除动画」开关的当前值。
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 气泡滑入是展示新内容的入场动画。
    // 减少动效时直接到终态 1.0（气泡完整出现并且不透明）；
    // 停在 0 会让这个点读气泡完全看不见，等于丢掉功能。
    final reduce = context.motion.reduce;
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;
    if (reduce) {
      _c.value = 1.0;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  String get _text => (widget.word['text'] ?? '').toString();
  String get _phonetic => (widget.word['phonetic'] ?? '').toString();
  String get _meaning => (widget.word['meaning'] ?? '').toString();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = Curves.easeOutBack.transform(_c.value);
        return Transform.translate(
          offset: Offset(20 * (1 - t), 0),
          child: Opacity(
            opacity: _c.value.clamp(0.0, 1.0),
            child: child,
          ),
        );
      },
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => setState(() => _expanded = !_expanded),
          child: AnimatedContainer(
            // 展开/收起时的尺寸变化。减少动效时零时长，立即到位。
            duration: context.motion.medium,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              // 播放器上的悬浮词卡：不透明底（要盖住视频帧），
              // 但颜色必须跟主题走 —— 深色下纯白会变成刺眼的亮块。
              color: p.surfaceRaised.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: p.accent.withValues(alpha: 0.7),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: p.accent.withValues(alpha: p.isDark ? 0.18 : 0.28),
                  blurRadius: 18,
                  spreadRadius: 1,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _text,
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w900,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (_phonetic.isNotEmpty)
                      Text(
                        _phonetic,
                        style: TextStyle(fontSize: 11, color: p.textSecondary),
                      ),
                    const SizedBox(width: 8),
                    InkResponse(
                      onTap: widget.onSpeak,
                      radius: 18,
                      child: Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: p.brandPrimary.withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.volume_up_rounded,
                          size: 16,
                          color: p.brandPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    InkResponse(
                      onTap: widget.onDismiss,
                      radius: 16,
                      child: Icon(
                        Icons.close_rounded,
                        size: 15,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ),
                if (_expanded && _meaning.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    _meaning,
                    style: TextStyle(fontSize: 13, color: p.textPrimary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '点单词可收起，点喇叭听发音',
                    style: TextStyle(fontSize: 10, color: p.textSecondary),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 判断当前播放位置是否「该弹这个词」了。
///
/// 窗口：词的时间点前后 2 秒内。窗口太窄会一闪而过来不及点，
/// 太宽会同时堆好几个气泡。
bool shouldShowPointWord(
  Map<String, dynamic> word,
  int positionSec,
  Set<String> dismissed,
) {
  final id = (word['id'] ?? '').toString();
  if (id.isEmpty || dismissed.contains(id)) return false;
  final at = (word['atSec'] as num?)?.toInt() ?? 0;
  if (at <= 0) return false; // atSec=0 表示整部通用，不做时间点弹窗
  return (positionSec - at).abs() <= 2;
}
