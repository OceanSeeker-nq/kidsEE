import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_mode.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';

/// 我的录音：跟读作品列表 + 开口统计。
class SpeakingScreen extends StatefulWidget {
  const SpeakingScreen({super.key});

  @override
  State<SpeakingScreen> createState() => _SpeakingScreenState();
}

class _SpeakingScreenState extends State<SpeakingScreen> {
  List<RecordingItem> _items = [];
  Map<String, dynamic> _stats = {};
  bool _loading = true;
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
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    setState(() {
      _loading = _items.isEmpty;
      _error = null;
    });
    try {
      // 单机：本地 `speaking.list` 直接返回 `List<Map>`（不是 `{items: [...]}`），
      // 这里包一层凑成后端 `/recordings` 的形状，下面的解析代码一行不改。
      //
      // 另外本地录音的 `url` 恒为空串，真实音频在 `filePath`（绝对路径）里，
      // 而 [RecordingItem] 只认 `url`；播放层（openPlayer 系）也是按路径解析，
      // 所以把 `filePath` 提升到 `url`，本地才能放出声。
      final Future<Map<String, dynamic>> recordingsFuture;
      final Future<Map<String, dynamic>> statsFuture;
      {
        final local = await localApp(context);
        recordingsFuture = local.speaking.list(profile.id).then(
          (items) => <String, dynamic>{
            'items': items
                .map(
                  (e) => <String, dynamic>{
                    ...e,
                    'url': (e['filePath'] as String?)?.isNotEmpty == true
                        ? e['filePath']
                        : (e['url'] ?? ''),
                  },
                )
                .toList(growable: false),
          },
        );
        statsFuture = local.speaking.stats(profile.id);
      }
      final results = await Future.wait<Map<String, dynamic>>([
        recordingsFuture,
        statsFuture,
      ]);
      if (!mounted) return;
      setState(() {
        _items = (results[0]['items'] as List? ?? [])
            .map((e) => RecordingItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        _stats = Map<String, dynamic>.from(results[1]);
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

  Future<void> _delete(RecordingItem item) async {
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这段录音？'),
        content: Text('「${item.targetText}」的录音会被永久删除。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await (await localApp(context)).speaking.delete(profile.id, item.id);
      if (!mounted) return;
      setState(() => _items = _items.where((e) => e.id != item.id).toList());
      showAppSnack(context, '已经删掉了');
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final pad = width >= 900 ? 34.0 : 18.0;
    final count = asInt(_stats['count']);
    final avg = asInt(_stats['avgScore']);
    final best = asInt(_stats['bestScore']);

    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
        ),
        title: Text('我的录音', style: theme.textTheme.headlineSmall),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.fromLTRB(pad, 8, pad, 40),
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                StatTile(
                  value: '$count',
                  label: '今日开口',
                  icon: Icons.mic_rounded,
                  color: AppColors.forest,
                ),
                StatTile(
                  value: '$avg',
                  label: '平均分',
                  icon: Icons.grade_rounded,
                  color: AppColors.lilac,
                ),
                StatTile(
                  value: '$best',
                  label: '最好成绩',
                  icon: Icons.emoji_events_rounded,
                  color: AppColors.coral,
                ),
              ],
            ),
            const SizedBox(height: 20),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 60),
                child: LoadingView(message: '正在找你的录音…'),
              )
            else if (_error != null)
              ErrorView(message: _error!, onRetry: _load)
            else if (_items.isEmpty)
              const EmptyState(
                title: '还没有录音',
                message: '在单词卡里点「点我开始读」，读完就会出现在这里。',
                icon: Icons.mic_none_rounded,
              )
            else
              for (final item in _items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _RecordingTile(item: item, onDelete: () => _delete(item)),
                ),
          ],
        ),
      ),
    );
  }
}

class _RecordingTile extends StatelessWidget {
  const _RecordingTile({required this.item, required this.onDelete});
  final RecordingItem item;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final good = item.score >= 60;
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: good ? const Color(0xFFDDEBDD) : AppColors.cream,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              '${item.score}',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 15,
                color: good ? AppColors.forest : AppColors.inkSoft,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.targetText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 3),
                Text(
                  '${item.scoreLabel} · ${(item.durationMs / 1000).toStringAsFixed(1)} 秒',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '删除',
            onPressed: onDelete,
            icon: const Icon(Icons.delete_outline_rounded, size: 20, color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }
}
