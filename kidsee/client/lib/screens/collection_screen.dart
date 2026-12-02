import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'content_detail_screen.dart';

/// 主题合集详情：一个主题下的内容/单集列表。
class CollectionScreen extends StatefulWidget {
  const CollectionScreen({
    super.key,
    required this.collectionId,
    this.initialSummary,
  });

  final String collectionId;
  final CollectionSummary? initialSummary;

  @override
  State<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends State<CollectionScreen> {
  CollectionDetail? _detail;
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
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return;
    setState(() {
      _loading = _detail == null;
      _error = null;
    });
    try {
      // 单机：本地 collections 表拼出详情（按孩子权限过滤条目）。
      final data = await (await LocalApp.instance()).collections.detail(
            widget.collectionId,
            profile: <String, Object?>{
              'id': profile.id,
              'current_level_id': profile.currentLevelId,
            },
          );
      if (data == null) throw LocalPlayException('NOT_FOUND', '这个合集不在了');
      if (!mounted) return;
      setState(() {
        _detail = CollectionDetail.fromJson(data);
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

  Future<void> _openItem(CollectionItem item) async {
    final profile = AppScope.read(context).activeProfile;
    if (profile == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ContentDetailScreen(
          contentId: item.contentId,
          profileId: profile.id,
        ),
      ),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 页面边距改由统一自适应体系给出，不再用 `width >= 900 ? 34 : 18` 的魔法数字。
    final pad = Responsive.of(context).pagePadding;
    final detail = _detail;
    final summary = detail?.summary ?? widget.initialSummary;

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
        title: Text(summary?.title ?? '主题', style: theme.textTheme.headlineSmall),
      ),
      body: _loading && detail == null
          ? const LoadingView(message: '正在打开主题…')
          : _error != null && detail == null
              ? ErrorView(message: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(pad, 8, pad, 40),
                    children: [
                      if (summary != null) _Header(summary: summary),
                      const SizedBox(height: 18),
                      if (detail == null || detail.items.isEmpty)
                        const EmptyState(
                          title: '这个主题还没有内容',
                          message: '家长可以在内容管理里往主题里添加动画或音频。',
                          icon: Icons.collections_bookmark_outlined,
                        )
                      else
                        for (final item in detail.items)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _ItemTile(item: item, onTap: () => _openItem(item)),
                          ),
                    ],
                  ),
                ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.summary});
  final CollectionSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              // 浅紫 → 浅绿的封面渐变：深色下换成低饱和的深紫 → 品牌浅底，
              // 免得亮粉色块在深底上完全脱离层级。
              gradient: LinearGradient(
                colors: p.isDark
                    ? [const Color(0xFF2E2A44), p.brandSubtle]
                    : [AppColors.softLilac, context.palette.brandSubtle],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
            ),
            child: summary.icon.isNotEmpty
                ? Text(summary.icon, style: TextStyle(fontSize: 30))
                : Icon(
                    Icons.collections_bookmark_rounded,
                    color: p.categoryPurple,
                    size: 30,
                  ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(summary.title, style: theme.textTheme.headlineSmall),
                if (summary.subtitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(summary.subtitle, style: theme.textTheme.bodySmall),
                ],
                const SizedBox(height: 8),
                Pill(
                  label: '${summary.itemCount} 个内容',
                  color: p.brandPrimary,
                  compact: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.item, required this.onTap});
  final CollectionItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return TvFocus(
      borderRadius: 18,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: p.surfacePrimary,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: p.borderDefault.withValues(alpha: p.isDark ? 1 : 0.85),
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: SizedBox(
                width: 84,
                height: 62,
                child: NetworkCover(
                  url: item.coverUrl,
                  radius: 13,
                  icon: mediaIcon(item.mediaType),
                ),
              ),
            ),
            const SizedBox(width: 14),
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
                  SizedBox(height: 4),
                  Row(
                    children: [
                      if (item.levelCode.isNotEmpty) ...[
                        Pill(label: item.levelCode, compact: true),
                        SizedBox(width: 6),
                      ],
                      if (item.category.isNotEmpty)
                        Pill(
                          label: item.category,
                          // 分类紫是内容语义分类色；深色下由语义槽自动提亮。
                          color: p.categoryPurple,
                          compact: true,
                        ),
                      const Spacer(),
                      if (item.durationSec > 0)
                        Text(
                          item.isVideo
                              ? '${(item.durationSec / 60).ceil()} 分钟'
                              : '${(item.durationSec / 60).ceil()} 分钟音频',
                          style: theme.textTheme.labelSmall,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right_rounded, color: p.textSecondary),
          ],
        ),
      ),
    );
  }
}
