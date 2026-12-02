import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'speaking_screen.dart';
import 'word_card_screen.dart';
import 'word_game_screen.dart';

/// 词句库：全部 / 待复习 / 我的收藏 / 今日收获。
///
/// 从今日计划进来时会带上 [taskId]：
///  「练」任务（[taskWordTarget] = 5）完成足够多复习后回写任务完成；
///  「说」任务带 [targetWordText]，打开该词卡跟读，过了及格线就回写。
class WordsScreen extends StatefulWidget {
  const WordsScreen({
    super.key,
    this.initialTab = 0,
    this.taskId,
    this.targetWordText,
    this.taskPassScore = 60,
  });

  final int initialTab;

  /// 今日计划里的任务 id。为空表示从菜单进入，没有任务要回写。
  final String? taskId;

  /// 「说」任务的目标句子/单词，用来直接定位到对应词卡。
  final String? targetWordText;

  /// 「说」任务的及格线（服务端下发的 pass_score）。
  final int taskPassScore;

  @override
  State<WordsScreen> createState() => _WordsScreenState();
}

class _WordsScreenState extends State<WordsScreen> {
  final _search = TextEditingController();
  Timer? _debounce;

  late int _tab;
  List<WordItem> _items = [];
  WordStats? _stats;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  String _query = '';
  int _offset = 0;
  bool _hasMore = false;
  bool _started = false;

  /// 从今日计划进来的任务回写状态（B1）
  bool _taskCompleted = false;
  bool _taskBusy = false;
  int _reviewedCount = 0;

  /// 「练」任务需要复习多少个词才算完成
  static const int _reviewGoal = 5;

  static const _tabs = ['全部', '待复习', '我的收藏', '今日收获'];

  bool get _hasTask => (widget.taskId ?? '').isNotEmpty;
  bool get _isSpeakTask => (widget.targetWordText ?? '').isNotEmpty;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, _tabs.length - 1);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
      // B1：「说」任务直接定位到目标词卡
      if (_isSpeakTask) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _openSpeakTarget());
      }
    }
  }

  /// 「说」任务：找到目标词/句，打开词卡跟读。
  Future<void> _openSpeakTarget() async {
    if (_taskCompleted) return;
    final target = (widget.targetWordText ?? '').trim();
    if (target.isEmpty) return;
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return;
    try {
      // 单机：本地词库按关键词搜。
      final data = await (await LocalApp.instance()).wordList(
        profileId: profile.id,
        q: target,
        limit: 10,
      );
      final items = (data['items'] as List? ?? [])
          .map((e) => WordItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      if (!mounted) return;
      final match = items.firstWhere(
        (w) => w.text.toLowerCase() == target.toLowerCase(),
        orElse: () => items.isNotEmpty ? items.first : const WordItem(
          id: '', kind: 'word', text: '', phonetic: '', meaning: '',
          example: '', exampleMeaning: '', imageUrl: '', audioUrl: '',
          levelId: 1, category: '', seenCount: 0, correctCount: 0,
          reviewStage: 0, mastered: false, favorite: false,
        ),
      );
      if (match.id.isEmpty) {
        // 目标词找不到：明确告知（否则任务永远完不成，孩子干瞪眼）。
        if (mounted) {
          showAppSnack(
            context,
            '今天要读的「$target」暂时找不到了，请家长在词句库检查一下',
            error: true,
            long: true,
          );
        }
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => WordCardScreen(
            profileId: profile.id,
            wordId: match.id,
            initial: match,
            onScored: (score) {
              if (score >= widget.taskPassScore) _completeTask('开口挑战完成啦');
            },
          ),
        ),
      );
      if (mounted) _load(silent: true);
    } catch (e) {
      if (mounted) {
        showAppSnack(context, '打开目标词失败：${friendlyError(e)}', error: true);
      }
    }
  }

  /// B1：把「练」「说」任务真的标记完成。
  Future<void> _completeTask(String message) async {
    final taskId = widget.taskId;
    if (taskId == null || taskId.isEmpty || _taskCompleted || _taskBusy) return;
    setState(() => _taskBusy = true);
    try {
      // 单机：直接标本地 daily_tasks（星标 / 经验 / 币的副作用链在本地实现）。
      await (await LocalApp.instance()).plans.completeTask(taskId, by: 'words');
      if (!mounted) return;
      setState(() {
        _taskCompleted = true;
        _taskBusy = false;
      });
      showAppSnack(context, message);
      try {
        await AppScope.read(context).loadHome(silent: true);
      } catch (_) {}
    } catch (e) {
      if (!mounted) return;
      setState(() => _taskBusy = false);
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  /// 「练」任务：复习够 [_reviewGoal] 个词就完成。
  void _noteReview() {
    if (!_hasTask || _isSpeakTask || _taskCompleted) return;
    _reviewedCount++;
    if (_reviewedCount >= _reviewGoal) {
      _completeTask('今天的词汇练习完成啦');
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false, bool silent = false}) async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    if (!append && !silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    if (append) setState(() => _loadingMore = true);

    try {
      final local = await LocalApp.instance();
      final levelMax = profile.currentLevelId;
      if (_tab == 3) {
        final data = await local.wordHarvest(profile.id);
        final items = (data['items'] as List? ?? [])
            .map((e) => WordItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        final stats = await local.wordStats(profile.id, levelMax);
        if (!mounted) return;
        setState(() {
          _items = items;
          _stats = WordStats.fromJson(stats);
          _hasMore = false;
          _loading = false;
          _loadingMore = false;
        });
        return;
      }

      final data = await local.wordList(
        profileId: profile.id,
        q: _query,
        favorite: _tab == 2,
        due: _tab == 1,
        levelMax: levelMax,
        limit: 40,
        offset: append ? _offset : 0,
      );
      final fetched = (data['items'] as List? ?? [])
          .map((e) => WordItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final stats = await local.wordStats(profile.id, levelMax);
      if (!mounted) return;
      setState(() {
        _items = append ? [..._items, ...fetched] : fetched;
        _offset = append ? _offset + fetched.length : fetched.length;
        _hasMore = asBool(data['hasMore']);
        _stats = WordStats.fromJson(stats);
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = friendlyError(e);
      });
    }
  }

  void _setTab(int index) {
    if (_tab == index) return;
    setState(() {
      _tab = index;
      _items = [];
      _offset = 0;
      _error = null; // 切 Tab 时清掉上一个 Tab 的错误，避免闪错误态
    });
    _load();
  }

  void _onSearch(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 380), () {
      if (!mounted) return;
      setState(() => _query = value.trim());
      _load();
    });
  }

  Future<void> _openWord(WordItem word) async {
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WordCardScreen(
          profileId: profile.id,
          wordId: word.id,
          initial: word,
          onScored: _isSpeakTask
              ? (score) {
                  if (score >= widget.taskPassScore) _completeTask('开口挑战完成啦');
                }
              : null,
        ),
      ),
    );
    if (mounted) {
      _load(silent: true);
      // 打开过词卡算一次复习（「练」任务回写依据）
      _noteReview();
    }
  }

  void _openSpeaking() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SpeakingScreen()));
  }

  void _openGame() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WordGameScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    // 页面边距改由统一自适应体系给出，不再用 `width >= 900 ? 34 : 18` 的魔法数字。
    final pad = Responsive.of(context).pagePadding;

    return PageFrame(
      child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.fromLTRB(pad, 22, pad, 40),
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
                    '词句库',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                // P0：单词游戏入口。学完能玩，闭环才成立。
                TvFocus(
                  borderRadius: 99,
                  onTap: _openGame,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: p.isDark ? 0.16 : 0.22),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: p.accent.withValues(alpha: 0.7)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sports_esports_rounded, size: 16, color: p.onAccent),
                        const SizedBox(width: 6),
                        Text(
                          '玩一局',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: p.onAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TvFocus(
                  borderRadius: 99,
                  onTap: _openSpeaking,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    decoration: BoxDecoration(
                      color: p.surfacePrimary,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: p.borderDefault),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.mic_rounded, size: 16, color: p.brandPrimary),
                        const SizedBox(width: 6),
                        Text(
                          '我的录音',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: p.brandPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (_hasTask) ...[
              _TaskProgressBanner(
                speak: _isSpeakTask,
                done: _taskCompleted,
                reviewed: _reviewedCount,
                goal: _reviewGoal,
                busy: _taskBusy,
              ),
              const SizedBox(height: 12),
            ],
            if (_stats != null) _StatsRow(stats: _stats!),
            const SizedBox(height: 16),
            TextField(
              controller: _search,
              onChanged: _onSearch,
              decoration: const InputDecoration(
                hintText: '搜索单词或释义',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              children: [
                for (var i = 0; i < _tabs.length; i++)
                  _TabChip(
                    label: _tabs[i],
                    selected: _tab == i,
                    badge: i == 1 ? (_stats?.due ?? 0) : 0,
                    onTap: () => _setTab(i),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 60),
                child: LoadingView(message: '正在整理单词…'),
              )
            else if (_error != null)
              ErrorView(message: _error!, onRetry: _load)
            else if (_items.isEmpty)
              EmptyState(
                title: _emptyTitle(),
                message: _emptyMessage(),
                icon: Icons.abc_rounded,
                action: FilledButton(onPressed: () => _load(), child: const Text('重新加载')),
              )
            else ...[
              for (final word in _items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _WordTile(word: word, onTap: () => _openWord(word)),
                ),
              if (_hasMore)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Center(
                    child: OutlinedButton.icon(
                      onPressed: _loadingMore ? null : () => _load(append: true),
                      icon: _loadingMore
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.expand_more_rounded, size: 19),
                      label: Text(_loadingMore ? '正在加载' : '加载更多'),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  String _emptyTitle() {
    switch (_tab) {
      case 1:
        return '今天没有要复习的词';
      case 2:
        return '还没有收藏单词';
      case 3:
        return '今天还没有新收获';
      default:
        return _query.isEmpty ? '还没有单词' : '没有找到这个单词';
    }
  }

  String _emptyMessage() {
    switch (_tab) {
      case 1:
        return '学过的词会按 1/2/4/7/15/30 天的间隔安排复习。';
      case 2:
        return '在单词卡里点一下爱心，就会出现在这里。';
      case 3:
        return '完成今天的词汇练习后，这里会显示新学的词。';
      default:
        return _query.isEmpty ? '家长可以在内容管理里添加单词，或者先看动画积累词汇。' : '换个关键词试试。';
    }
  }
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.stats});
  final WordStats stats;

  @override
  Widget build(BuildContext context) {
    return StatGrid(
      children: [
        StatTile(
          value: '${stats.mastered}',
          label: '已掌握',
          icon: Icons.verified_rounded,
          // 不传 color，StatTile 默认读 palette.brandPrimary
        ),
        StatTile(
          value: '${stats.learning}',
          label: '学习中',
          icon: Icons.auto_stories_rounded,
          color: context.palette.categoryPurple,
        ),
        StatTile(
          value: '${stats.due}',
          label: '待复习',
          icon: Icons.alarm_rounded,
          color: context.palette.error,
        ),
        StatTile(
          value: '${stats.total}',
          label: '词库总数',
          icon: Icons.library_books_rounded,
          color: context.palette.textSecondary,
        ),
      ],
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge = 0,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TvFocus(
      borderRadius: 99,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? p.brandSubtle : p.surfacePrimary,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected
                ? p.success.withValues(alpha: 0.45)
                : p.borderDefault,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? p.brandPrimary : p.textSecondary,
              ),
            ),
            if (badge > 0) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: p.error,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '$badge',
                  style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WordTile extends StatelessWidget {
  const _WordTile({required this.word, required this.onTap});
  final WordItem word;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return TvFocus(
      borderRadius: 18,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: p.surfacePrimary,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: p.borderDefault.withValues(alpha: p.isDark ? 1 : 0.85),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                // 已掌握用 brandSubtle，未掌握用 surfaceSecondary。
                color: word.mastered ? p.brandSubtle : p.surfaceSecondary,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                word.isSentence ? Icons.format_quote_rounded : Icons.abc_rounded,
                color: word.mastered ? p.brandPrimary : p.textSecondary,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          word.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (word.phonetic.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(word.phonetic, style: theme.textTheme.labelSmall),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    word.meaning.isEmpty ? '（暂无释义）' : word.meaning,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (word.mastered)
              // 不传 color，Pill 默认读 palette.brandPrimary。
              const Pill(label: '已掌握', compact: true)
            else if (word.isNew)
              Pill(
                label: '新词',
                color: p.error,
                compact: true,
              )
            else
              Pill(
                label: '第 ${word.reviewStage + 1} 阶',
                color: p.categoryPurple,
                compact: true,
              ),
            if (word.favorite) ...[
              const SizedBox(width: 6),
              Icon(
                Icons.favorite_rounded,
                size: 16,
                color: p.error,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 从今日计划进来时的任务横幅：告诉孩子“做到什么算完成”。
class _TaskProgressBanner extends StatelessWidget {
  const _TaskProgressBanner({
    required this.speak,
    required this.done,
    required this.reviewed,
    required this.goal,
    required this.busy,
  });

  final bool speak;
  final bool done;
  final int reviewed;
  final int goal;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    if (done) {
      return Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: p.brandSubtle,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.success.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            Icon(Icons.check_circle_rounded, color: p.brandPrimary, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '今天的这一项完成啦',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: p.brandPrimary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final progress = speak ? 0.0 : (reviewed / goal).clamp(0.0, 1.0);
    final text = speak
        ? '跟读一遍今天的目标词句，过了 60 分就算完成'
        : '打开 $goal 个词卡复习一下就算完成（已看 $reviewed/$goal）';

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: p.surfaceSecondary.withValues(alpha: p.isDark ? 1 : 0.7),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.borderDefault),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                speak ? Icons.record_voice_over_rounded : Icons.auto_stories_rounded,
                color: p.error,
                size: 19,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  text,
                  style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (busy)
                const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (!speak) ...[
            const SizedBox(height: 9),
            AppProgressBar(value: progress, height: 5, color: p.brandPrimary),
          ],
        ],
      ),
    );
  }
}
