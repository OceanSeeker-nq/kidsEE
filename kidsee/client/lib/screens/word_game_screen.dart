import 'dart:math';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../responsive.dart';
import '../speech.dart';
import '../theme.dart';
import '../widgets.dart';

/// 单词游戏（P0）。
///
/// 原版的游戏化闭环是「学 → 玩 → 币 → 扭蛋」，我们之前断在「玩」：
/// 学完单词没有地方巩固，孩子也就没有主动打开 App 的理由。
///
/// 三种题型，全部来自库里现成的 22 个词 + 22 个 emoji + 系统 TTS，
/// **不依赖任何素材制作**：
///   1. 听音选图 —— 听发音，从 4 个 emoji 里选对的
///   2. 看图选词 —— 看 emoji，从 4 个单词里选对的
///   3. 拼字母   —— 打乱的字母，点选复原
///
/// 一局 8 题。答对 70% 给 3 币，全对给 5 币（服务端按天去重）。
class WordGameScreen extends StatefulWidget {
  const WordGameScreen({super.key, this.roundSize = 8});

  final int roundSize;

  @override
  State<WordGameScreen> createState() => _WordGameScreenState();
}

enum _GameKind { listenPickImage, imagePickWord, buildWord }

class _Question {
  _Question({
    required this.kind,
    required this.answer,
    required this.options,
  });

  final _GameKind kind;

  /// 正确答案
  final WordItem answer;

  /// 选项（含正确答案，已打乱）
  final List<WordItem> options;
}

class _WordGameScreenState extends State<WordGameScreen> {
  final Random _random = Random();

  bool _loading = true;
  String? _error;
  List<WordItem> _pool = [];
  List<_Question> _questions = [];

  int _index = 0;
  int _correct = 0;
  int? _pickedIndex;
  bool _answered = false;
  bool _finished = false;
  bool _submitting = false;
  bool _needMoreWords = false;
  Map<String, dynamic>? _reward;

  /// 本局答错的词（用于交卷时提前排进待复习）。
  final Set<String> _wrongWordIds = <String>{};

  // 拼字母题的状态
  List<String> _letters = [];
  List<int> _letterOrder = [];
  final List<int> _chosen = [];
  bool _letterWrong = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading && _questions.isEmpty && _error == null) _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) {
      setState(() {
        _loading = false;
        _error = '先选一个孩子才能玩游戏。';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _needMoreWords = false;
    });
    try {
      // 单机：直接从本地词库取（上限按孩子当前级别）。
      final data = await (await LocalApp.instance()).wordList(
        profileId: profile.id,
        levelMax: profile.currentLevelId,
        limit: 60,
      );
      final items = (data['items'] as List? ?? [])
          .map((e) => WordItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList()
          // 只有带配图（emoji）的单字才能出「选图」题
          .where((w) => !w.isSentence)
          .toList();
      if (!mounted) return;

      if (items.length < 4) {
        setState(() {
          _loading = false;
          _needMoreWords = true;
        });
        return;
      }

      setState(() {
        _pool = items;
        _questions = _buildQuestions(items, widget.roundSize);
        _index = 0;
        _correct = 0;
        _finished = false;
        _loading = false;
      });
      _prepareCurrent();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(e);
      });
    }
  }

  /// 生成一局题目。三种题型轮流出，答案不重复。
  List<_Question> _buildQuestions(List<WordItem> pool, int count) {
    final shuffled = [...pool]..shuffle(_random);
    final kinds = [
      _GameKind.listenPickImage,
      _GameKind.imagePickWord,
      _GameKind.buildWord,
    ];
    final questions = <_Question>[];
    for (var i = 0; i < count; i++) {
      final answer = shuffled[i % shuffled.length];
      final kind = kinds[i % kinds.length];
      questions.add(_Question(
        kind: kind,
        answer: answer,
        options: _buildOptions(pool, answer),
      ));
    }
    return questions;
  }

  /// 4 个选项：正确答案 + 3 个干扰项（同名/同义的去重）。
  List<WordItem> _buildOptions(List<WordItem> pool, WordItem answer) {
    final others = pool
        .where((w) => w.id != answer.id && w.text.toLowerCase() != answer.text.toLowerCase())
        .toList()
      ..shuffle(_random);
    final opts = <WordItem>[answer, ...others.take(3)];
    opts.shuffle(_random);
    return opts;
  }

  _Question? get _current =>
      _index < _questions.length ? _questions[_index] : null;

  void _prepareCurrent() {
    final q = _current;
    _pickedIndex = null;
    _answered = false;
    _letterWrong = false;
    _chosen.clear();

    if (q == null) return;

    if (q.kind == _GameKind.listenPickImage) {
      // 听音选图：自动播一次发音
      SpeechService.speakWord(q.answer.text);
    } else if (q.kind == _GameKind.buildWord) {
      _letters = q.answer.text.toLowerCase().split('');
      _letterOrder = List<int>.generate(_letters.length, (i) => i)..shuffle(_random);
    }
  }

  void _pickOption(int i) {
    if (_answered) return;
    final q = _current;
    if (q == null) return;
    final isCorrect = q.options[i].id == q.answer.id;
    setState(() {
      _pickedIndex = i;
      _answered = true;
      if (isCorrect) {
        _correct++;
      } else {
        _wrongWordIds.add(q.answer.id);
      }
    });
    if (isCorrect) {
      SpeechService.speakWord(q.answer.text);
    }
  }

  void _pickLetter(int originalIndex) {
    if (_answered || _chosen.contains(originalIndex)) return;
    setState(() {
      _chosen.add(originalIndex);
      _letterWrong = false;
    });
    final built = _chosen.map((i) => _letters[i]).join();
    final target = (_current?.answer.text ?? '').toLowerCase();
    if (built.length == target.length) {
      final ok = built == target;
      setState(() {
        _answered = true;
        _letterWrong = !ok;
        if (ok) {
          _correct++;
        } else {
          _wrongWordIds.add(_current!.answer.id);
        }
      });
      if (ok) SpeechService.speakWord(_current!.answer.text);
    }
  }

  void _undoLetter() {
    if (_answered || _chosen.isEmpty) return;
    setState(() => _chosen.removeLast());
  }

  void _next() {
    if (_index + 1 >= _questions.length) {
      _finish();
    } else {
      setState(() => _index++);
      _prepareCurrent();
    }
  }

  Future<void> _finish() async {
    setState(() {
      _finished = true;
      _submitting = true;
    });
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) {
      setState(() => _submitting = false);
      return;
    }
    try {
      final local = await LocalApp.instance();
      // 先把本局答错的词提前排进待复习（只动 next_review_date，不改掌握度）。
      // 失败不影响发币，所以单独 try 包一层，不拖垮结算。
      if (_wrongWordIds.isNotEmpty) {
        try {
          await local.words.markWrongForReview(profile.id, _wrongWordIds);
        } catch (_) {}
      }
      // 单机：本地按正确率发成长币（当日同档去重）。
      final data = await local
          .growth
          .grantGameCoins(profile.id, correct: _correct, total: _questions.length);
      if (!mounted) return;
      setState(() {
        _reward = data;
        _submitting = false;
      });
      // 成长币变了，刷新一下家庭状态让扭蛋机按钮跟着亮
      if (asInt(data['coinsGained']) > 0) {
        try {
          await AppScope.read(context).loadHome(silent: true);
        } catch (_) {}
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = friendlyError(e);
      });
    }
  }

  void _restart() {
    setState(() {
      _questions = _buildQuestions(_pool, widget.roundSize);
      _index = 0;
      _correct = 0;
      _wrongWordIds.clear();
      _finished = false;
      _reward = null;
      _error = null;
    });
    _prepareCurrent();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    // 页面边距改由统一自适应体系给出，不再用 `width >= 900 ? 34 : 18` 的魔法数字。
    final pad = Responsive.of(context).pagePadding;

    return PageFrame(
      child: Padding(
        padding: EdgeInsets.fromLTRB(pad, 22, pad, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: '返回',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '单词游戏',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (!_finished && _questions.isNotEmpty)
                  Pill(
                    label: '${_index + 1} / ${_questions.length}',
                    color: p.brandPrimary,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Expanded(child: LoadingView(message: '正在准备题目…'))
            else if (_needMoreWords)
              Expanded(
                child: EmptyState(
                  title: '单词还太少',
                  message: '先去词句库学几个词，再回来玩吧。',
                  icon: Icons.abc_rounded,
                  action: FilledButton.icon(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.menu_book_rounded, size: 18),
                    label: const Text('去词句库'),
                  ),
                ),
              )
            else if (_error != null)
              Expanded(child: ErrorView(message: _error!, onRetry: _load))
            else if (_finished)
              Expanded(child: _buildResult(theme))
            else
              Expanded(child: _buildQuestion(theme, context)),
          ],
        ),
      ),
    );
  }

  Widget _buildQuestion(ThemeData theme, BuildContext context) {
    final q = _current;
    if (q == null) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppProgressBar(
          value: (_index + (_answered ? 1 : 0)) / _questions.length,
          height: 8,
          color: context.palette.brandPrimary,
        ),
        const SizedBox(height: 18),
        Expanded(
          child: switch (q.kind) {
            _GameKind.listenPickImage => _buildListenPickImage(theme, q),
            _GameKind.imagePickWord => _buildImagePickWord(theme, q),
            _GameKind.buildWord => _buildBuildWord(theme, q),
          },
        ),
        if (_answered) ...[
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _next,
            icon: Icon(_index + 1 >= _questions.length
                ? Icons.flag_rounded
                : Icons.arrow_forward_rounded),
            label: Text(_index + 1 >= _questions.length ? '看看成绩' : '下一题'),
          ),
        ],
      ],
    );
  }

  /// 题型 1：听发音，选对应的图
  Widget _buildListenPickImage(ThemeData theme, _Question q) {
    return Column(
      children: [
        Text('听一听，选出对应的图', style: theme.textTheme.titleMedium),
        const SizedBox(height: 16),
        TvFocus(
          borderRadius: 24,
          onTap: () => SpeechService.speakWord(q.answer.text),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 20),
            decoration: BoxDecoration(
              color: context.palette.surfaceSecondary,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: context.palette.borderDefault),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.volume_up_rounded,
                  color: context.palette.brandPrimary,
                  size: 34,
                ),
                const SizedBox(width: 10),
                Text('再听一次', style: theme.textTheme.titleSmall),
              ],
            ),
          ),
        ),
        const SizedBox(height: 22),
        Expanded(
          child: GridView.count(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            children: [
              for (var i = 0; i < q.options.length; i++)
                _OptionTile(
                  label: q.options[i].imageUrl,
                  isImage: true,
                  state: _optionState(q, i),
                  onTap: () => _pickOption(i),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 题型 2：看图，选对应的单词
  Widget _buildImagePickWord(ThemeData theme, _Question q) {
    return Column(
      children: [
        Text('这是哪个词？', style: theme.textTheme.titleMedium),
        const SizedBox(height: 16),
        Text(q.answer.imageUrl, style: const TextStyle(fontSize: 82)),
        const SizedBox(height: 22),
        Expanded(
          child: ListView(
            children: [
              for (var i = 0; i < q.options.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _OptionTile(
                    label: q.options[i].text,
                    isImage: false,
                    state: _optionState(q, i),
                    onTap: () => _pickOption(i),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 题型 3：拼字母
  Widget _buildBuildWord(ThemeData theme, _Question q) {
    final target = q.answer.text.toLowerCase();
    final built = _chosen.map((i) => _letters[i]).join();

    return Column(
      children: [
        Text('拼出这个单词', style: theme.textTheme.titleMedium),
        const SizedBox(height: 10),
        Text(q.answer.imageUrl, style: const TextStyle(fontSize: 72)),
        const SizedBox(height: 6),
        Text(q.answer.meaning.isEmpty ? '' : q.answer.meaning, style: theme.textTheme.labelMedium),
        const SizedBox(height: 18),
        // 已拼的格子：用 Wrap 自动换行，长词/小屏也不溢出。
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var i = 0; i < target.length; i++)
              Container(
                width: 44,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: i < built.length && _answered && !_letterWrong
                      ? context.palette.brandSubtle
                      : context.palette.surfacePrimary,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _answered && _letterWrong
                        ? context.palette.error
                        : context.palette.borderDefault,
                    width: 2,
                  ),
                ),
                child: Text(
                  i < built.length ? built[i] : '',
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        if (!_answered)
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final idx in _letterOrder)
                  TvFocus(
                    borderRadius: 12,
                    onTap: _chosen.contains(idx) ? null : () => _pickLetter(idx),
                    child: Opacity(
                      opacity: _chosen.contains(idx) ? 0.25 : 1,
                      child: Container(
                        width: 52,
                        height: 52,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: context.palette.surfaceSecondary,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: context.palette.borderDefault),
                        ),
                        child: Text(
                          _letters[idx],
                          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          )
        else
          Text(
            _letterWrong ? '再想想，正确的是 ${q.answer.text}' : '拼对啦！',
            style: theme.textTheme.titleSmall?.copyWith(
              color: _letterWrong
                  ? context.palette.error
                  : context.palette.brandPrimary,
              fontWeight: FontWeight.w800,
            ),
          ),
        if (!_answered && _chosen.isNotEmpty)
          TextButton.icon(
            onPressed: _undoLetter,
            icon: const Icon(Icons.backspace_outlined, size: 18),
            label: const Text('删掉一个'),
          ),
      ],
    );
  }

  _OptionState _optionState(_Question q, int i) {
    if (!_answered) return _OptionState.idle;
    if (q.options[i].id == q.answer.id) return _OptionState.correct;
    if (i == _pickedIndex) return _OptionState.wrong;
    return _OptionState.dimmed;
  }

  Widget _buildResult(ThemeData theme) {
    final total = _questions.length;
    final pct = total == 0 ? 0 : (_correct / total * 100).round();
    final coins = asInt(_reward?['coinsGained']);
    final tier = asString(_reward?['tier']);

    String headline;
    if (pct >= 100) {
      headline = '全对！太厉害了';
    } else if (pct >= 70) {
      headline = '玩得不错！';
    } else {
      headline = '再来一局会更好';
    }

    return Center(
      child: SingleChildScrollView(
        child: Column(
          children: [
            Text(
              pct >= 100 ? '🏆' : pct >= 70 ? '🌟' : '🌱',
              style: const TextStyle(fontSize: 64),
            ),
            const SizedBox(height: 10),
            Text(headline, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text('答对 $_correct / $total 题', style: theme.textTheme.bodyMedium),
            const SizedBox(height: 18),
            if (_submitting)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: CircularProgressIndicator(),
              )
            else if (coins > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                decoration: BoxDecoration(
                  color: context.palette.surfaceSecondary,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: context.palette.accent.withValues(alpha: 0.6),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.monetization_on_rounded,
                      color: context.palette.accent,
                      size: 26,
                    ),
                    const SizedBox(width: 9),
                    Text(
                      '+$coins 成长币',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: context.palette.textPrimary,
                      ),
                    ),
                  ],
                ),
              )
            else if (tier == 'none')
              Text(
                '答对 70% 以上才能拿到成长币，再试一次？',
                style: theme.textTheme.bodySmall,
              )
            else if (_reward != null)
              Text(
                '今天的这一档奖励已经领过啦，明天再来',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 26),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _restart,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('再来一局'),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('回去啦'),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Text(
                _error!,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: context.palette.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

enum _OptionState { idle, correct, wrong, dimmed }

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.label,
    required this.isImage,
    required this.state,
    required this.onTap,
  });

  final String label;
  final bool isImage;
  final _OptionState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pal = context.palette;
    Color border = pal.borderDefault;
    Color bg = pal.surfacePrimary;
    switch (state) {
      case _OptionState.correct:
        border = pal.brandPrimary;
        bg = pal.brandSubtle.withValues(alpha: pal.isDark ? 1 : 0.4);
        break;
      case _OptionState.wrong:
        border = pal.error;
        bg = pal.error.withValues(alpha: 0.12);
        break;
      case _OptionState.dimmed:
        break;
      case _OptionState.idle:
        break;
    }

    return Opacity(
      opacity: state == _OptionState.dimmed ? 0.45 : 1,
      child: TvFocus(
        borderRadius: 18,
        onTap: state == _OptionState.idle ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: border, width: 2),
          ),
          child: Center(
            child: isImage
                ? Text(label, style: const TextStyle(fontSize: 46))
                : Text(
                    label,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                  ),
          ),
        ),
      ),
    );
  }
}
