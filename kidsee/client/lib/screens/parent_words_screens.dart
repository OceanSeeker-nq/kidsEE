import 'package:flutter/material.dart';

import '../adaptive_overlays.dart';
import '../app_scope.dart';
import '../local/local_mode.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';

/// 家长端：单词卡管理（列表 + 新建/编辑/归档）。
class ParentWordsScreen extends StatefulWidget {
  const ParentWordsScreen({super.key, this.embedded = false, this.active = true});

  final bool embedded;
  final bool active;

  @override
  State<ParentWordsScreen> createState() => _ParentWordsScreenState();
}

class _ParentWordsScreenState extends State<ParentWordsScreen> {
  final _search = TextEditingController();
  List<WordItem> _items = [];
  List<Level> _levels = [];
  bool _loading = true;
  String? _error;
  String _query = '';
  int? _levelId;
  String? _kind;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant ParentWordsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _load(silent: true);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    final state = AppScope.read(context);
    final local = await localApp(context);
    if (!mounted) return;
    if (!silent) {
      setState(() {
        _loading = _items.isEmpty;
        _error = null;
      });
    }
    try {
      final levels = await state.loadLevels();
      // 单机：走 WordRepo.adminList（对齐后端 /admin/words 的筛选口径）。
      // 它直接返回 WordItem，不需要再经 fromJson 绕一圈。
      final Map<String, dynamic> data = await local.adminWordList(
        levelId: _levelId,
        kind: _kind,
        q: _query,
      );
      final List<WordItem> rows = (data['items'] as List? ?? const <dynamic>[])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where((e) => _kind == null || asString(e['kind']) == _kind)
          .map(WordItem.fromJson)
          .toList();
      if (!mounted) return;
      setState(() {
        _levels = levels;
        _items = rows;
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

  Future<void> _openEditor([WordItem? word]) async {
    await showAppDialog<void>(
      context: context,
      builder: (_) => WordEditDialog(word: word, levels: _levels),
    );
    if (mounted) _load(silent: true);
  }

  Future<void> _archive(WordItem word) async {
    final ok = await showConfirmDialog(
      context,
      title: '归档「${word.text}」？',
      message: '归档后孩子端看不到这个单词，历史复习记录会保留。',
      confirmLabel: '归档',
      dangerous: true,
    );
    if (!ok || !mounted) return;
    try {
      await (await localApp(context)).archiveWord(word.id);
      if (!mounted) return;
      showAppSnack(context, '已归档');
      _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = Responsive.of(context);

    return ListView(
      padding: EdgeInsets.fromLTRB(r.pagePadding, 20, r.pagePadding, 36),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('单词卡', style: theme.textTheme.displaySmall),
                  const SizedBox(height: 4),
                  Text(
                    '把动画里出现的词录进来，孩子就能在「练」和「说」里用到。',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: () => _openEditor(),
              icon: const Icon(Icons.add_rounded, size: 19),
              label: const Text('新建单词'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        SoftCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _search,
                  decoration: const InputDecoration(
                    hintText: '搜索单词或释义',
                    prefixIcon: Icon(Icons.search_rounded),
                    isDense: true,
                  ),
                  onChanged: (v) {
                    _query = v.trim();
                    _load();
                  },
                ),
              ),
              const SizedBox(width: 10),
              PopupMenuButton<int?>(
                tooltip: '按级别筛选',
                onSelected: (v) {
                  setState(() => _levelId = v);
                  _load();
                },
                itemBuilder: (context) => [
                  const PopupMenuItem<int?>(value: null, child: Text('全部级别')),
                  for (final level in _levels)
                    PopupMenuItem<int?>(
                      value: level.id,
                      child: Text('${level.code} · ${level.name}'),
                    ),
                ],
                child: _FilterLabel(
                  label: _levelId == null ? '全部级别' : 'P$_levelId',
                  active: _levelId != null,
                ),
              ),
              const SizedBox(width: 8),
              PopupMenuButton<String?>(
                tooltip: '按类型筛选',
                onSelected: (v) {
                  setState(() => _kind = v);
                  _load();
                },
                itemBuilder: (context) => const [
                  PopupMenuItem<String?>(value: null, child: Text('全部类型')),
                  PopupMenuItem<String?>(value: 'word', child: Text('单词')),
                  PopupMenuItem<String?>(value: 'sentence', child: Text('句型')),
                ],
                child: _FilterLabel(
                  label: _kind == null ? '全部类型' : (_kind == 'word' ? '单词' : '句型'),
                  active: _kind != null,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_loading)
          const SoftCard(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 50),
              child: LoadingView(message: '正在读取单词…'),
            ),
          )
        else if (_error != null)
          SoftCard(child: ErrorView(message: _error!, onRetry: _load))
        else if (_items.isEmpty)
          SoftCard(
            child: EmptyState(
              title: _query.isEmpty ? '还没有单词' : '没有找到',
              message: _query.isEmpty
                  ? '点右上角「新建单词」，把第一课的词录进来。'
                  : '换个关键词或清空筛选试试。',
              icon: Icons.abc_rounded,
              action: FilledButton(onPressed: () => _openEditor(), child: const Text('新建单词')),
            ),
          )
        else
          for (final word in _items)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _AdminWordTile(
                word: word,
                onEdit: () => _openEditor(word),
                onArchive: () => _archive(word),
              ),
            ),
      ],
    );
  }
}

class _FilterLabel extends StatelessWidget {
  const _FilterLabel({required this.label, required this.active});
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: active ? context.palette.brandSubtle : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: active ? context.palette.success.withValues(alpha: 0.45) : context.palette.borderDefault),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: active ? FontWeight.w800 : FontWeight.w600,
              color: active ? context.palette.brandPrimary : context.palette.textSecondary,
            ),
          ),
          Icon(Icons.arrow_drop_down_rounded, size: 18, color: context.palette.textSecondary),
        ],
      ),
    );
  }
}

class _AdminWordTile extends StatelessWidget {
  const _AdminWordTile({required this.word, required this.onEdit, required this.onArchive});

  final WordItem word;
  final VoidCallback onEdit;
  final VoidCallback onArchive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: word.isSentence ? AppColors.peach : context.palette.surfaceSecondary,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              word.isSentence ? Icons.format_quote_rounded : Icons.abc_rounded,
              size: 20,
              color: context.palette.textSecondary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      word.text,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    if (word.phonetic.isNotEmpty) ...[
                      SizedBox(width: 6),
                      Text(word.phonetic, style: theme.textTheme.labelSmall),
                    ],
                    SizedBox(width: 8),
                    Pill(label: 'P${word.levelId}', compact: true),
                    if (word.category.isNotEmpty) ...[
                      SizedBox(width: 5),
                      Pill(label: word.category, color: context.palette.categoryPurple, compact: true),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  word.meaning.isEmpty ? '（暂无释义）' : '${word.meaning}${word.example.isNotEmpty ? ' · ${word.example}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '编辑',
            onPressed: onEdit,
            icon: Icon(Icons.edit_outlined, size: 19),
          ),
          IconButton(
            tooltip: '归档',
            onPressed: onArchive,
            icon: Icon(Icons.archive_outlined, size: 19, color: context.palette.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// 新建 / 编辑单词弹窗。
class WordEditDialog extends StatefulWidget {
  const WordEditDialog({super.key, this.word, required this.levels});

  final WordItem? word;
  final List<Level> levels;

  @override
  State<WordEditDialog> createState() => _WordEditDialogState();
}

class _WordEditDialogState extends State<WordEditDialog> {
  final _text = TextEditingController();
  final _phonetic = TextEditingController();
  final _meaning = TextEditingController();
  final _example = TextEditingController();
  final _exampleMeaning = TextEditingController();
  final _category = TextEditingController();

  String _kind = 'word';
  int _levelId = 5;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final w = widget.word;
    if (w != null) {
      _text.text = w.text;
      _phonetic.text = w.phonetic;
      _meaning.text = w.meaning;
      _example.text = w.example;
      _exampleMeaning.text = w.exampleMeaning;
      _category.text = w.category;
      _kind = w.kind;
      _levelId = w.levelId;
    } else if (widget.levels.isNotEmpty) {
      _levelId = widget.levels.first.id;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _phonetic.dispose();
    _meaning.dispose();
    _example.dispose();
    _exampleMeaning.dispose();
    _category.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_text.text.trim().isEmpty) {
      setState(() => _error = '单词文本不能为空');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final body = {
      'text': _text.text.trim(),
      'phonetic': _phonetic.text.trim(),
      'meaning': _meaning.text.trim(),
      'example': _example.text.trim(),
      'exampleMeaning': _exampleMeaning.text.trim(),
      'category': _category.text.trim(),
      'kind': _kind,
      'levelId': _levelId,
    };
    try {
      final local = await localApp(context);
      if (widget.word == null) {
        await local.createWord(body);
      } else {
        await local.updateWord(widget.word!.id, body);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(widget.word == null ? '新建单词' : '编辑单词'),
      content: SizedBox(
        width: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'word', label: Text('单词')),
                ButtonSegment(value: 'sentence', label: Text('句型')),
              ],
              selected: {_kind},
              onSelectionChanged: (v) => setState(() => _kind = v.first),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _text,
              decoration: const InputDecoration(labelText: '单词 / 句子', isDense: true),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phonetic,
              decoration: const InputDecoration(
                labelText: '音标（选填）',
                hintText: '/siːd/',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _meaning,
              decoration: const InputDecoration(labelText: '释义', isDense: true),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _example,
              decoration: const InputDecoration(labelText: '例句（选填）', isDense: true),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _exampleMeaning,
              decoration: const InputDecoration(labelText: '例句翻译（选填）', isDense: true),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _category,
                    decoration: const InputDecoration(
                      labelText: '分类（选填）',
                      hintText: '自然 / 动物 / 句型',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: _levelId,
                    decoration: const InputDecoration(labelText: '级别', isDense: true),
                    items: [
                      for (final level in widget.levels)
                        DropdownMenuItem(
                          value: level.id,
                          child: Text('${level.code} · ${level.name}'),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _levelId = v);
                    },
                  ),
                ),
              ],
            ),
            if (_error != null) ...[
              SizedBox(height: 12),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(color: context.palette.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? '保存中…' : '保存'),
        ),
      ],
    );
  }
}
