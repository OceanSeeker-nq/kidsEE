import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_mode.dart';
import '../local/local_time.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';

/// 入门测级（阶段 E1）。
///
/// 新用户不知道孩子该从哪一级开始。这里用词库里已有的词出一组
/// 从易到难的小题，答完给一个建议级别。
///
/// 注意：测级只给建议，不会自动改孩子级别 —— 家长确认后自己去改，
/// 避免误操作把孩子的进度推偏。
class PlacementScreen extends StatefulWidget {
  const PlacementScreen({super.key});

  @override
  State<PlacementScreen> createState() => _PlacementScreenState();
}

class _PlacementScreenState extends State<PlacementScreen> {
  List<Map<String, dynamic>> _bands = [];
  final Map<String, String> _answers = {};
  Map<String, dynamic>? _result;
  bool _loading = true;
  bool _scoring = false;
  String? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _result = null;
      _answers.clear();
    });
    try {
      // 单机：本地题库（与后端 `/placement/questions` 同形状，不含答案）。
      final bands = await (await localApp(context)).placement.buildQuestions(todayString());
      final data = <String, dynamic>{'bands': bands};
      if (!mounted) return;
      setState(() {
        _bands = (data['bands'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(e);
      });
    }
  }

  List<Map<String, dynamic>> get _allQuestions => _bands
      .expand((b) => (b['questions'] as List? ?? [])
          .map((q) => Map<String, dynamic>.from(q as Map)))
      .toList();

  int get _totalQuestions => _allQuestions.length;

  Future<void> _submit() async {
    if (_answers.length < _totalQuestions) {
      showAppSnack(context, '还有 ${_totalQuestions - _answers.length} 题没答', error: true);
      return;
    }
    setState(() => _scoring = true);
    try {
      final answers = _answers.entries
          .map((e) => <String, dynamic>{'wordId': e.key, 'answer': e.value})
          .toList();
      // 单机：本地阶梯评分（返回 `{suggestedLevelId, correct, total, percent, bands}`）。
      final data = await (await localApp(context)).placement.score(answers);
      if (!mounted) return;
      setState(() {
        _result = data;
        _scoring = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _scoring = false);
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  Future<void> _applyLevel(int levelId) async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    final ok = await showConfirmDialog(
      context,
      title: '切换到建议级别',
      message: '把 ${profile.name} 的当前级别改成这个建议级别。已经学过的内容不受影响。',
      confirmLabel: '改',
    );
    if (!ok || !mounted) return;
    try {
      await (await localApp(context)).settings.updateProfile(
        profile.id,
        {'currentLevelId': levelId},
      );
      if (!mounted) return;
      await state.refreshProfiles();
      // 改级别后必须重载首页，否则回去仍是旧级别的计划。
      try {
        await state.loadHome();
      } catch (_) {}
      if (!mounted) return;
      showAppSnack(context, '已切换级别');
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 原为 `width >= 760 ? 26 : 14`，改由统一自适应体系给出，避免 760 这个孤立阈值。
    final pad = Responsive.of(context).pagePadding;

    return Scaffold(
      body: PageFrame(
        child: SafeArea(
          child: ListView(
            padding: EdgeInsets.fromLTRB(pad, 10, pad, 30),
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: '返回',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('测一测级别', style: theme.textTheme.headlineMedium),
                        Text(
                          '答几道小题，看看从哪一级开始合适',
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                  if (_result == null && !_loading && _totalQuestions > 0)
                    Text('${_answers.length}/$_totalQuestions', style: theme.textTheme.titleMedium),
                ],
              ),
              const SizedBox(height: 14),
              if (_error != null) ...[
                SoftCard(child: ErrorView(message: _error!, onRetry: _load)),
                const SizedBox(height: 14),
              ],
              if (_loading)
                const SoftCard(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 60),
                    child: LoadingView(message: '正在出题…'),
                  ),
                )
              else if (_result != null)
                _ResultCard(
                  result: _result!,
                  onApply: _applyLevel,
                  onRetry: _load,
                )
              else if (_totalQuestions == 0)
                SoftCard(
                  child: EmptyState(
                    title: '词库里还没有词',
                    message: '先在「内容管理 → 单词卡」里添加一些词，才能出题测级。',
                    icon: Icons.abc_rounded,
                    action: FilledButton(onPressed: _load, child: Text('重新检查')),
                  ),
                )
              else ...[
                SoftCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.lightbulb_outline_rounded,
                              size: 18, color: context.palette.success),
                          const SizedBox(width: 8),
                          Text('怎么答', style: theme.textTheme.titleSmall),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '每题给一个英文词，选出它的中文意思。'
                        '不会就随便选，答错不影响孩子现在的级别。',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                for (var bi = 0; bi < _bands.length; bi++)
                  _BandSection(
                    band: _bands[bi],
                    answers: _answers,
                    onSelect: (wordId, value) => setState(() => _answers[wordId] = value),
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _scoring ? null : _submit,
                  icon: _scoring
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.check_rounded, size: 18),
                  label: Text(
                    _answers.length < _totalQuestions
                        ? '还差 ${_totalQuestions - _answers.length} 题'
                        : '看结果',
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BandSection extends StatelessWidget {
  const _BandSection({
    required this.band,
    required this.answers,
    required this.onSelect,
  });

  final Map<String, dynamic> band;
  final Map<String, String> answers;
  final void Function(String wordId, String value) onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final questions = (band['questions'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (questions.isEmpty) return const SizedBox.shrink();
    final label = asString(band['label']);
    final from = asInt(band['from']);
    final to = asInt(band['to']);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: SoftCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  label.isEmpty ? '第 ${from}-${to} 级' : label,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(width: 8),
                Text('$from–$to 级', style: theme.textTheme.labelSmall),
              ],
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < questions.length; i++) ...[
              if (i > 0) const SizedBox(height: 16),
              _QuestionBlock(
                question: questions[i],
                selected: answers[asString(questions[i]['wordId'])],
                onSelect: (v) => onSelect(asString(questions[i]['wordId']), v),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _QuestionBlock extends StatelessWidget {
  const _QuestionBlock({
    required this.question,
    required this.selected,
    required this.onSelect,
  });

  final Map<String, dynamic> question;
  final String? selected;
  final void Function(String) onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final options = (question['options'] as List? ?? []).map((e) => '$e').toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Text(
                asString(question['text']),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
              ),
            ),
            if (asString(question['phonetic']).isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(asString(question['phonetic']), style: theme.textTheme.labelSmall),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in options)
              _OptionChip(
                label: option,
                selected: selected == option,
                onTap: () => onSelect(option),
              ),
          ],
        ),
      ],
    );
  }
}

class _OptionChip extends StatelessWidget {
  const _OptionChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TvFocus(
      borderRadius: 99,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? p.brandPrimary : p.surfacePrimary,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected ? p.brandPrimary : p.borderDefault,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            color: selected ? p.onBrandPrimary : p.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.result,
    required this.onApply,
    required this.onRetry,
  });

  final Map<String, dynamic> result;
  final void Function(int levelId) onApply;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final levelId = asInt(result['suggestedLevelId'], 1);
    final code = asString(result['suggestedLevelCode']);
    final name = asString(result['suggestedLevelName']);
    final percent = asInt(result['percent']);
    final bands = (result['bands'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SoftCard(
          padding: const EdgeInsets.all(22),
          child: Column(
            children: [
              const Text('🎯', style: TextStyle(fontSize: 44)),
              const SizedBox(height: 10),
              Text(
                '建议从 ${code.isEmpty ? levelId : code} 开始',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
              ),
              if (name.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(name, style: theme.textTheme.bodySmall),
              ],
              const SizedBox(height: 12),
              Text(
                '答对 $percent%，共 ${asInt(result['correct'])}/${asInt(result['total'])} 题',
                style: theme.textTheme.labelSmall,
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('重测'),
                  ),
                  FilledButton.icon(
                    onPressed: () => onApply(levelId),
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('用这个级别'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const SectionHeader(
          title: '每档表现',
          subtitle: '从易到难',
          icon: Icons.stacked_bar_chart_rounded,
        ),
        const SizedBox(height: 12),
        SoftCard(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              for (var i = 0; i < bands.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
                _BandResultRow(band: bands[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _BandResultRow extends StatelessWidget {
  const _BandResultRow({required this.band});
  final Map<String, dynamic> band;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final correct = asInt(band['correct']);
    final total = asInt(band['total']);
    final mastery = total == 0 ? 0.0 : correct / total;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 90,
            child: Text(
              asString(band['label']),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          Expanded(child: AppProgressBar(value: mastery, height: 7)),
          const SizedBox(width: 10),
          SizedBox(
            width: 42,
            child: Text(
              '$correct/$total',
              textAlign: TextAlign.right,
              style: theme.textTheme.labelSmall,
            ),
          ),
        ],
      ),
    );
  }
}
