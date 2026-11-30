import 'dart:async';

import 'package:flutter/material.dart';

import '../downloads.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';

/// 我的下载（阶段 2.1 / C2）。
///
/// 列出已下载 / 下载中 / 失败的条目，支持单条删除与一键清空。
/// 播放器会优先读这里的本地文件，断网也能看。
class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  List<DownloadItem> _items = [];
  StreamSubscription<List<DownloadItem>>? _sub;
  int _totalBytes = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
    _sub = DownloadService.changes.listen((_) => _refresh());
  }

  Future<void> _refresh() async {
    final items = DownloadService.all();
    if (!mounted) return;
    setState(() {
      _items = items;
      _totalBytes = DownloadService.totalBytes();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  String _sizeText(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
    return '${mb.toStringAsFixed(mb >= 10 ? 0 : 1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 原为 `width >= 760 ? 26 : 14`，改由统一自适应体系给出，避免 760 这个孤立阈值。
    final pad = Responsive.of(context).pagePadding;

    final p = context.palette;
    return Scaffold(
      backgroundColor: p.backgroundPrimary,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
          icon: Icon(Icons.arrow_back_rounded, color: p.textPrimary),
        ),
        title: Text('我的下载', style: theme.textTheme.headlineSmall),
        actions: [
          if (_items.isNotEmpty)
            TextButton.icon(
              onPressed: () async {
                final ok = await showConfirmDialog(
                  context,
                  title: '清空所有下载',
                  message: '会删掉已下载的视频，下次看需要重新下载。',
                  confirmLabel: '清空',
                  dangerous: true,
                );
                if (!ok || !mounted) return;
                try {
                  await DownloadService.clearAll();
                  if (mounted) showAppSnack(context, '已清空全部下载');
                } catch (e) {
                  if (mounted) showAppSnack(context, friendlyError(e), error: true);
                }
              },
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
              label: const Text('清空'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: _items.isEmpty
          ? const PageFrame(
              child: EmptyState(
                title: '还没有下载',
                message: '在内容详情页点「下载」，断网时也能看。',
                icon: Icons.download_outlined,
              ),
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(pad, 10, pad, 30),
              children: [
                // 容量概览
                SoftCard(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: context.palette.categoryPurple.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.sd_storage_rounded,
                          size: 20,
                          color: context.palette.categoryPurple,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('已用空间', style: theme.textTheme.labelSmall),
                            Text(
                              _sizeText(_totalBytes),
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text('${_items.length} 项', style: theme.textTheme.labelSmall),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                for (final item in _items) _DownloadRow(item: item, onChanged: _refresh),
              ],
            ),
    );
  }
}

class _DownloadRow extends StatelessWidget {
  const _DownloadRow({required this.item, required this.onChanged});

  final DownloadItem item;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = item.status == DownloadStatus.done;
    final failed = item.status == DownloadStatus.failed;

    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SoftCard(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: p.surfaceSecondary,
                borderRadius: BorderRadius.circular(12),
              ),
              clipBehavior: Clip.antiAlias,
              child: item.coverUrl.isEmpty
                  ? Icon(Icons.movie_outlined, size: 22, color: p.textSecondary)
                  : NetworkCover(url: item.coverUrl, radius: 12),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  SizedBox(height: 3),
                  if (done)
                    Text(
                      '已下载 · ${item.sizeLabel}',
                      style: theme.textTheme.labelSmall?.copyWith(color: context.palette.success),
                    )
                  else if (failed)
                    Text(
                      '下载失败，点重试',
                      style: theme.textTheme.labelSmall?.copyWith(color: context.palette.error),
                    )
                  else
                    Row(
                      children: [
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 6),
                        Text('下载中…', style: theme.textTheme.labelSmall),
                      ],
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: '删除',
              onPressed: () async {
                final ok = await showConfirmDialog(
                  context,
                  title: '删除这个下载？',
                  message: '会删掉「${item.title}」的本地文件，下次看需要重新下载。',
                  confirmLabel: '删除',
                  dangerous: true,
                );
                if (!ok || !context.mounted) return;
                await DownloadService.remove(item.episodeId);
                onChanged();
              },
              icon: const Icon(Icons.delete_outline_rounded, size: 19),
            ),
          ],
        ),
      ),
    );
  }
}
