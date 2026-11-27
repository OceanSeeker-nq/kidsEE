import 'package:flutter/material.dart';

import '../local/local_app.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import '../word_visual.dart';
import 'recorder_widget.dart';
import 'word_feedback.dart';

/// 单词卡详情：词、音标、释义、例句、配图 + 复习 + 跟读。
class WordCardScreen extends StatefulWidget {
  const WordCardScreen({
    super.key,
    required this.profileId,
    required this.wordId,
    this.initial,
    this.onScored,
  });

  final String profileId;
  final String wordId;
  final WordItem? initial;

  /// 跟读打完分后的回调。用于「说」任务回写完成。
  final void Function(int score)? onScored;

  @override
  State<WordCardScreen> createState() => _WordCardScreenState();
}

class _WordCardScreenState extends State<WordCardScreen> {
  WordItem? _word;
  bool _loading = false;
  bool _busy = false;
  bool _revealed = false;
  int? _lastScore;

  /// 阶段 1.4：本次进入页面后的连续答对数，用于「连续 N 个」反馈
  int _combo = 0;

  @override
  void initState() {
    super.initState();
    _word = widget.initial;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      // 单机：直接读本地词的进度 / 收藏。
      final detail = await (await LocalApp.instance())
          .wordDetail(widget.profileId, widget.wordId);
      if (detail == null) {
        // 本地查不到（被下架 / 删了）：退回到传入的 initial，把页面留住。
        if (!mounted) return;
        setState(() => _loading = false);
        return;
      }
      final data = detail;
      if (!mounted) return;
      setState(() {
        _word = WordItem.fromJson(data);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  Future<void> _review({required bool correct}) async {
    if (_busy || _word == null) return;
    setState(() => _busy = true);
    try {
      // 单机：本地推进间隔重复（stage ±1、下次复习日）。
      final data = await (await LocalApp.instance())
          .reviewWord(widget.profileId, widget.wordId, correct: correct);
      if (!mounted) return;
      setState(() {
        _word = _word!.copyWith(
          reviewStage: asInt(data['reviewStage']),
          mastered: asBool(data['mastered']),
        );
        _revealed = false;
        _busy = false;
        _combo = correct ? _combo + 1 : 0;
      });
      // 阶段 1.4：视觉 + 触感反馈，不再只用一句 snackbar
      if (correct) {
        WordFeedback.showCorrect(context, combo: _combo);
      } else {
        WordFeedback.showRetry(context);
      }
      final stage = asInt(data['reviewStage']);
      final next = data['nextReviewDate'];
      showAppSnack(
        context,
        correct ? '记住了！下次复习：$next' : '没关系，${_intervalLabel(stage)}后再看一次',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  String _intervalLabel(int stage) {
    const days = [1, 2, 4, 7, 15, 30];
    return '${days[stage.clamp(0, days.length - 1)]} 天';
  }

  Future<void> _toggleFavorite() async {
    if (_word == null) return;
    final next = !_word!.favorite;
    setState(() => _word = _word!.copyWith(favorite: next));
    try {
      await (await LocalApp.instance()).favoriteWord(
            widget.profileId,
            widget.wordId,
            favorite: next,
          );
    } catch (e) {
      if (!mounted) return;
      setState(() => _word = _word!.copyWith(favorite: !next));
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final word = _word;
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
        ),
        actions: [
          IconButton(
            tooltip: word?.favorite == true ? '取消收藏' : '收藏',
            onPressed: _toggleFavorite,
            icon: Icon(
              word?.favorite == true ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              color: word?.favorite == true ? AppColors.coral : AppColors.inkSoft,
            ),
          ),
        ],
      ),
      body: _loading && word == null
          ? const LoadingView(message: '正在打开单词卡…')
          : word == null
              ? const EmptyState(
                  title: '没有找到这个单词',
                  message: '它可能已经被归档了。',
                  icon: Icons.help_outline_rounded,
                )
              : Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 620),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SoftCard(
                            padding: const EdgeInsets.all(26),
                            child: Column(
                              children: [
                                // 配图：真实图片 / emoji 占位 / 首字母色块，
                                // 由 WordVisual 内部按优先级选择
                                WordVisual(word: word, size: 160, radius: 28),
                                const SizedBox(height: 18),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (word.isSentence)
                                      const Padding(
                                        padding: EdgeInsets.only(right: 6),
                                        child: Icon(
                                          Icons.format_quote_rounded,
                                          color: AppColors.inkSoft,
                                        ),
                                      ),
                                    Flexible(
                                      child: Text(
                                        word.text,
                                        textAlign: TextAlign.center,
                                        style: theme.textTheme.displaySmall?.copyWith(
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                    // 发音按钮：点一下就能听到单词怎么读
                                    const SizedBox(width: 10),
                                    WordSpeakButton(word: word, size: 44),
                                  ],
                                ),
                                if (word.phonetic.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    word.phonetic,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      color: AppColors.inkSoft,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 14),
                                Text(
                                  word.meaning.isEmpty ? '（暂无释义）' : word.meaning,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.titleMedium,
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    Pill(label: 'P${word.levelId}', compact: true),
                                    if (word.category.isNotEmpty)
                                      Pill(
                                        label: word.category,
                                        color: AppColors.lilac,
                                        compact: true,
                                      ),
                                    if (word.mastered)
                                      const Pill(
                                        label: '已掌握',
                                        color: AppColors.forest,
                                        compact: true,
                                      )
                                    else
                                      Pill(
                                        label: '复习第 ${word.reviewStage + 1} 阶',
                                        color: AppColors.coral,
                                        compact: true,
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (word.example.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            SoftCard(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.format_quote_rounded,
                                        size: 18,
                                        color: AppColors.forest,
                                      ),
                                      const SizedBox(width: 6),
                                      Text('例句', style: theme.textTheme.titleSmall),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Text(word.example, style: theme.textTheme.bodyMedium),
                                  if (word.exampleMeaning.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      word.exampleMeaning,
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          // 跟读
                          SoftCard(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.mic_rounded,
                                      size: 18,
                                      color: AppColors.forest,
                                    ),
                                    const SizedBox(width: 6),
                                    Text('跟我读', style: theme.textTheme.titleSmall),
                                    const Spacer(),
                                    if (_lastScore != null)
                                      Pill(
                                        label: '上次 $_lastScore 分',
                                        color: AppColors.forest,
                                        compact: true,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                RecorderWidget(
                                  targetText: word.text,
                                  wordId: word.id,
                                  onScored: (score) {
                                    if (!mounted) return;
                                    setState(() => _lastScore = score);
                                    widget.onScored?.call(score);
                                  },
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          // 复习
                          SoftCard(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.school_rounded,
                                      size: 18,
                                      color: AppColors.forest,
                                    ),
                                    const SizedBox(width: 6),
                                    Text('复习一下', style: theme.textTheme.titleSmall),
                                    // 阶段 1.4：连击 ≥2 才显示
                                    if (_combo >= 2) ...[
                                      const Spacer(),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.coral.withValues(alpha: 0.14),
                                          borderRadius: BorderRadius.circular(99),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Text('🔥', style: TextStyle(fontSize: 11)),
                                            const SizedBox(width: 3),
                                            Text(
                                              '连续 $_combo',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w800,
                                                color: AppColors.coral,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 12),
                                if (!_revealed)
                                  SizedBox(
                                    width: double.infinity,
                                    child: OutlinedButton(
                                      onPressed: () => setState(() => _revealed = true),
                                      child: const Text('我记住了吗？点开看释义'),
                                    ),
                                  )
                                else ...[
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: AppColors.cream,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          word.text,
                                          style: theme.textTheme.titleMedium?.copyWith(
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(word.meaning.isEmpty ? '（暂无释义）' : word.meaning),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed: _busy ? null : () => _review(correct: false),
                                          icon: const Icon(Icons.refresh_rounded, size: 18),
                                          label: const Text('还没记住'),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: FilledButton.icon(
                                          onPressed: _busy ? null : () => _review(correct: true),
                                          icon: const Icon(Icons.check_rounded, size: 18),
                                          label: const Text('记住了'),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
    );
  }
}
