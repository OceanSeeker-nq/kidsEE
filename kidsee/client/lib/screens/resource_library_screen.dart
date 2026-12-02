import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../adaptive_overlays.dart';
import '../app_scope.dart';
import '../local/local_resources.dart';
import '../local/resource_package.dart';
import '../local/resource_validate.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';

/// 资源库（空架子设计）。
///
/// 软件本身不带任何内容。家长在这里导入自己的素材：
///   - 上传一份 manifest（JSON 文件）
///   - 或填一个 manifest 的 URL，系统去拉
///
/// manifest 里的路径可以是相对路径（拼 baseUrl）或完整 URL，
/// 所以素材放 NAS、网盘、局域网服务都能用。
class ResourceLibraryScreen extends StatefulWidget {
  const ResourceLibraryScreen({super.key});

  @override
  State<ResourceLibraryScreen> createState() => _ResourceLibraryScreenState();
}

class _ResourceLibraryScreenState extends State<ResourceLibraryScreen> {
  Map<String, dynamic>? _overview;
  List<Map<String, dynamic>> _sources = [];
  bool _loading = true;
  String? _error;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_overview == null && _error == null) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final svc = await LocalResources.instance();
      final overview = await svc.overview();
      final sources = await svc.listSources();
      if (!mounted) return;
      setState(() {
        _overview = Map<String, dynamic>.from(overview);
        _sources = sources.map((e) => Map<String, dynamic>.from(e)).toList();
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

  /* ---------------- 导入 ---------------- */

  /// 导入离线资源包（`.kidsee`，本质是 zip）。
  ///
  /// 流程：选文件 → 解压到临时目录 → 普查（最大程度接受）→ 预览清单
  /// → 用户确认 → 导入数据库 + 把临时目录改名成源目录。
  ///
  /// 解压可能比较慢（几百 MB 的包），所以整个过程中页面显示进度遮罩。
  Future<void> _importFromPackage() async {
    if (_busy) return;
    // 先上闸再选文件：避免选文件期间连点两次挂起两个解压。
    setState(() => _busy = true);

    // 关键：`.kidsee` 是自定义后缀，Android 系统选择器按 MIME 判定会把
    // 它当未知类型而变成不可选（灰掉）。所以用 FileType.any 放开，
    // 具体是不是合法资源包交给后续 inspectPackage 解压校验。
    final file = await FilePicker.pickFile(type: FileType.any);
    if (file == null) {
      if (mounted) setState(() => _busy = false);
      return;
    }

    final path = file.path;
    if (path == null || path.isEmpty) {
      if (mounted) {
        setState(() => _busy = false);
        showAppSnack(context, '读不到这个文件，换一个试试', error: true);
      }
      return;
    }

    try {
      final svc = await LocalResources.instance();

      // 1) 解压 + 普查
      final inspected = await svc.inspectPackage(path);
      if (!mounted) return;

      final extract = inspected.extract;
      final audit = inspected.audit;

      // 2) 解压失败 / 没有可用内容 → 直接把问题摆出来
      if (!extract.ok || !audit.ok) {
        await _showPackageProblems(extract, audit);
        return;
      }

      // 3) 预览
      final confirmed = await _showPackagePreview(extract, audit, file.name);
      if (confirmed != true || !mounted) return;

      // 4) 导入
      final result = await svc.importPackage(
        extract: extract,
        audit: audit,
        name: _nameFromFile(file.name),
      );
      if (!mounted) return;

      final st = result.stats;
      if (!mounted) return;
      showAppSnack(
        context,
        '导入成功：${st.contents} 部 / ${st.episodes} 集 / ${st.words} 词',
      );
      await _load();
      // 通知孩子端刷新（今日页/探索页），否则要重启才看得到新内容。
      if (mounted) {
        try {
          await AppScope.read(context).loadHome(silent: true);
        } catch (_) {}
      }
      if (mounted) AppScope.read(context).bumpContentVersion();
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 解压后展示：将要导入什么 + 哪些被跳过。
  Future<bool?> _showPackagePreview(
    PackageExtractResult extract,
    ResourceAudit audit,
    String fileName,
  ) {
    return showAppDialog<bool>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return AlertDialog(
          title: const Text('确认导入资源包'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_nameFromFile(fileName),
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Text(audit.summary,
                      style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 14),
                  _auditSection(
                    theme,
                    icon: Icons.check_circle_rounded,
                    color: context.palette.brandPrimary,
                    title: '将导入',
                    lines: [
                      for (final c in audit.contents)
                        '${c.title}（${c.episodes.length} 集）',
                    ],
                  ),
                  if (audit.rejected.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _auditSection(
                      theme,
                      icon: Icons.remove_circle_rounded,
                      color: context.palette.error,
                      title: '将跳过 ${audit.rejected.length} 项',
                      lines: [
                        for (final r in audit.rejected.take(12)) r.toString(),
                        if (audit.rejected.length > 12)
                          '…还有 ${audit.rejected.length - 12} 项',
                      ],
                    ),
                  ],
                  if (audit.missingFiles.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _auditSection(
                      theme,
                      icon: Icons.info_outline_rounded,
                      color: context.palette.warning,
                      title: '缺 ${audit.missingFiles.length} 个文件（不影响导入）',
                      lines: [
                        for (final f in audit.missingFiles.take(8)) f,
                        if (audit.missingFiles.length > 8)
                          '…还有 ${audit.missingFiles.length - 8} 个',
                      ],
                    ),
                  ],
                  if (extract.warnings.isNotEmpty || audit.warnings.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _auditSection(
                      theme,
                      icon: Icons.warning_amber_rounded,
                      color: context.palette.warning,
                      title: '提醒',
                      lines: [
                        ...extract.warnings,
                        ...audit.warnings,
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text('导入 ${audit.keptEpisodes} 集'),
            ),
          ],
        );
      },
    );
  }

  /// 解压失败 / 全部不可用时的提示。
  Future<void> _showPackageProblems(
    PackageExtractResult extract,
    ResourceAudit audit,
  ) {
    final lines = <String>[
      ...extract.errors,
      for (final r in audit.rejected.take(10)) r.toString(),
    ];
    return showAppDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('这个资源包用不了'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Text(lines.isEmpty ? '未知错误' : lines.join('\n')),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Widget _auditSection(
    ThemeData theme, {
    required IconData icon,
    required Color color,
    required String title,
    required List<String> lines,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Text(title,
                style: theme.textTheme.labelLarge
                    ?.copyWith(fontWeight: FontWeight.w800, color: color)),
          ],
        ),
        const SizedBox(height: 4),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(left: 22, bottom: 2),
            child: Text(l,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: context.palette.textSecondary)),
          ),
      ],
    );
  }

  String _nameFromFile(String fileName) => fileName
      .replaceAll(RegExp(r'\.(kidsee|ukids|zip|json)$', caseSensitive: false), '')
      .trim();

  Future<void> _importFromFile() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (file == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) throw Exception('文件是空的');
      final text = utf8.decode(bytes);
      if (!mounted) return;
      await _previewThenImport(text: text, name: file.name.replaceAll('.json', ''));
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFromUrl() async {
    if (_busy) return;
    final controller = TextEditingController();
    final url = await showAppDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('从网络地址导入'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '填 manifest 的地址（http/https）。素材可以放在 NAS、网盘或局域网服务上。',
              style: TextStyle(fontSize: 12.5, height: 1.5),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'https://nas.local/kidsee/manifest.json',
                prefixIcon: Icon(Icons.link_rounded),
              ),
              onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (url == null || url.isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      await _previewThenImport(url: url, name: _nameFromUrl(url));
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _nameFromUrl(String url) {
    try {
      final segs = Uri.parse(url).pathSegments;
      if (segs.isEmpty) return '网络资源';
      return segs.last.replaceAll('.json', '');
    } catch (_) {
      return '网络资源';
    }
  }

  /// 先预览，把问题摆给用户看，确认后再导入。
  ///
  /// [url] 是清单的来源地址。它不只是用来「拉一次文本」，后面还要
  /// 传进解析器推导素材根目录 + 存进 `resource_sources.url`（同步要用），
  /// 所以整条链路都得带着它，不能拉完就丢。
  Future<void> _previewThenImport({String? text, String? url, String? name}) async {
    // 单机版：先拿到 manifest 文本（上传的已有，URL 的拉一次）。
    String manifestText = text ?? '';
    final sourceUrl = (url ?? '').trim();
    if (manifestText.isEmpty && sourceUrl.isNotEmpty) {
      try {
        final res = await http.get(Uri.parse(sourceUrl)).timeout(const Duration(seconds: 20));
        if (res.statusCode != 200) {
          throw StateError('HTTP ${res.statusCode}');
        }
        // 有的 CDN 不把 charset 写进 Content-Type，http 包默认按 latin1 解，
        // 中文标题会变乱码。UTF-8 优先，失败再退回默认。
        manifestText = utf8.decode(res.bodyBytes, allowMalformed: true);
      } catch (e) {
        if (mounted) showAppSnack(context, '拉取 manifest 失败：$e', error: true);
        return;
      }
    }

    final svc = await LocalResources.instance();
    final preview = svc.preview(manifestText, sourceUrl: sourceUrl.isEmpty ? null : sourceUrl);
    if (!mounted) return;

    final ok = preview.ok;
    final stats = preview.stats;

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ok ? '确认导入' : 'manifest 有问题'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (ok) ...[
                  Text(
                    '将导入：',
                    style: Theme.of(ctx).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  _kv('内容', '${stats['contents'] ?? 0}'),
                  _kv('剧集', '${stats['episodes'] ?? 0}'),
                  _kv('词卡', '${stats['words'] ?? 0}'),
                  _kv('排课', '${stats['schedule'] ?? 0}'),
                  // 字幕单独列一行：导入后播放器不显示字幕时，
                  // 第一个要确认的就是“字幕到底有没有进来”。
                  _kv('字幕', '${stats['subtitles'] ?? 0}'),
                  if (preview.baseUrl.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      '素材地址：${preview.baseUrl}',
                      style: TextStyle(fontSize: 11.5, color: context.palette.textSecondary),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
                if (preview.errors.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('错误：',
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: context.palette.error)),
                  for (final e in preview.errors.take(8))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('· $e', style: const TextStyle(fontSize: 12)),
                    ),
                ],
                if (preview.warnings.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text('提醒：',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                  for (final w in preview.warnings.take(6))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('· $w',
                          style: TextStyle(fontSize: 12, color: context.palette.textSecondary)),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          if (ok)
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认导入')),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final result = await svc.import(
        manifestText,
        name: name ?? (sourceUrl.isNotEmpty ? _nameFromUrl(sourceUrl) : null),
        sourceUrl: sourceUrl.isEmpty ? null : sourceUrl,
      );
      if (!mounted) return;
      final st = result.stats;
      showAppSnack(
        context,
        '导入完成：${st.contents} 内容 / ${st.episodes} 集 / ${st.words} 词',
      );
      await _load();
      try {
        await AppScope.read(context).loadHome(silent: true);
      } catch (_) {}
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Row(
          children: [
            SizedBox(width: 60, child: Text(k, style: const TextStyle(fontSize: 12.5))),
            Text(v,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
          ],
        ),
      );

  /* ---------------- 资源源管理 ---------------- */

  Future<void> _syncSource(Map<String, dynamic> s) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final svc = await LocalResources.instance();
      final st = await svc.syncSource('${s['id']}');
      if (!mounted) return;
      showAppSnack(
        context,
        '同步完成：${st.contents} 内容 / ${st.episodes} 集 / ${st.words} 词',
      );
      await _load();
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeSource(Map<String, dynamic> s) async {
    final purge = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除这个资源源？'),
        content: const Text('可以选择是否同时删除它导入的内容。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('只移除源'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: context.palette.error),
            child: const Text('连内容一起删'),
          ),
        ],
      ),
    );
    if (purge == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final svc = await LocalResources.instance();
      await svc.deleteSource('${s['id']}', purge: purge);
      if (!mounted) return;
      showAppSnack(context, purge ? '已移除并删除内容' : '已移除资源源');
      await _load();
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /* ---------------- 构建 ---------------- */

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                    '资源库',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(right: 12),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '软件本身不带内容。导入你自己的素材（视频、字幕、词卡），放 NAS、网盘或本机都行。',
              style: theme.textTheme.bodySmall?.copyWith(color: context.palette.textSecondary),
            ),
            const SizedBox(height: 18),

            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 60),
                child: LoadingView(message: '正在读取资源库…'),
              )
            else if (_error != null)
              ErrorView(message: _error!, onRetry: _load)
            else ...[
              _buildOverview(theme),
              const SizedBox(height: 20),
              _buildImportActions(theme),
              const SizedBox(height: 22),
              _buildSources(theme),
              const SizedBox(height: 22),
              _buildManifestHelp(theme),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildOverview(ThemeData theme) {
    final o = _overview ?? const {};
    final contents = o['contents'] ?? 0;
    final episodes = o['episodes'] ?? 0;
    final words = o['words'] ?? 0;
    final withMedia = o['withMedia'] ?? 0;
    final withSub = o['withSubtitle'] ?? 0;

    final empty = (contents as num) == 0 && (words as num) == 0;

    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.folder_open_rounded, color: context.palette.brandPrimary),
              const SizedBox(width: 8),
              Text('当前资源',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              const Spacer(),
              if (empty)
                Pill(label: '空库', color: context.palette.error, compact: true),
            ],
          ),
          const SizedBox(height: 14),
          StatGrid(
            minTileWidth: 90,
            children: [
              StatTile(value: '$contents', label: '内容', icon: Icons.video_library_rounded, color: context.palette.brandPrimary),
              StatTile(value: '$episodes', label: '剧集', icon: Icons.movie_rounded, color: context.palette.textSecondary),
              StatTile(value: '$words', label: '词卡', icon: Icons.abc_rounded, color: context.palette.error),
              StatTile(value: '$withMedia', label: '有媒体', icon: Icons.play_circle_rounded, color: AppColors.chartVideo),
              StatTile(value: '$withSub', label: '有字幕', icon: Icons.subtitles_rounded, color: context.palette.success),
            ],
          ),
          if (empty) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: context.palette.surfaceSecondary,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: context.palette.borderDefault),
              ),
              child: Row(
                children: [
                  Icon(Icons.lightbulb_outline_rounded,
                      size: 18, color: context.palette.textSecondary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '还没有任何内容。先导入一份资源清单（manifest），孩子端才会有东西可看。',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildImportActions(ThemeData theme) {
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('导入资源',
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('离线包放本机整套使用；清单 + 网址适合素材在 NAS / 网盘。',
              style: theme.textTheme.bodySmall?.copyWith(color: context.palette.textSecondary)),
          const SizedBox(height: 14),
          // 离线资源包（.kidsee）：这种方式素材随包带来，完全不需要网络。
          TvFocus(
            borderRadius: 14,
            onTap: _busy ? null : _importFromPackage,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
              decoration: BoxDecoration(
                color: context.palette.accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: context.palette.accent.withValues(alpha: 0.55)),
              ),
              child: Column(
                children: [
                  Icon(Icons.inventory_2_rounded,
                      color: context.palette.warning, size: 26),
                  const SizedBox(height: 6),
                  Text('导入离线资源包',
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text('选 .kidsee / .zip 压缩包，整套素材存本机',
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: context.palette.textSecondary)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TvFocus(
                  borderRadius: 14,
                  onTap: _busy ? null : _importFromFile,
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
                    decoration: BoxDecoration(
                      color: context.palette.brandPrimary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: context.palette.brandPrimary.withValues(alpha: 0.35)),
                    ),
                    child: Column(
                      children: [
                        Icon(Icons.upload_file_rounded,
                            color: context.palette.brandPrimary, size: 26),
                        const SizedBox(height: 6),
                        Text('上传清单文件',
                            style: theme.textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 2),
                        Text('选一个 .json',
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: context.palette.textSecondary)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TvFocus(
                  borderRadius: 14,
                  onTap: _busy ? null : _importFromUrl,
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
                    decoration: BoxDecoration(
                      color: context.palette.brandSubtle.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: context.palette.brandSubtle.withValues(alpha: 0.35)),
                    ),
                    child: Column(
                      children: [
                        Icon(Icons.cloud_download_rounded,
                            color: context.palette.brandPrimary, size: 26),
                        const SizedBox(height: 6),
                        Text('从网址导入',
                            style: theme.textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 2),
                        Text('填 manifest 地址',
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: context.palette.textSecondary)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSources(ThemeData theme) {
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('资源源',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(width: 8),
              Text('${_sources.length}',
                  style: theme.textTheme.labelSmall?.copyWith(color: context.palette.textSecondary)),
            ],
          ),
          const SizedBox(height: 4),
          Text('从网址导入过的清单会记在这里，可以随时重新同步。',
              style: theme.textTheme.bodySmall?.copyWith(color: context.palette.textSecondary)),
          const SizedBox(height: 12),
          if (_sources.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text('还没有资源源',
                  style: theme.textTheme.bodySmall?.copyWith(color: context.palette.textSecondary)),
            )
          else
            for (final s in _sources) _sourceRow(theme, s),
        ],
      ),
    );
  }

  Widget _sourceRow(ThemeData theme, Map<String, dynamic> s) {
    // 注意：listSources() 直接返回数据库原始行（下划线列名）。
    // 之前误读驼峰 key（contentCount/lastError/lastSyncedAt），导致永远显示 0。
    final lastError = (s['last_error'] ?? '').toString();
    final synced = (s['last_synced_at'] ?? '').toString();
    final subtitle = StringBuffer();
    subtitle.write('${s['content_count'] ?? 0} 内容 / ${s['episode_count'] ?? 0} 集 / ${s['word_count'] ?? 0} 词');
    if (synced.isNotEmpty) subtitle.write(' · 上次同步 ${_relTime(synced)}');

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.palette.surfacePrimary,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: context.palette.borderDefault),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  (s['kind'] == 'upload')
                      ? Icons.upload_file_rounded
                      : Icons.cloud_rounded,
                  size: 18,
                  color: context.palette.brandPrimary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${s['name']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  tooltip: '同步',
                  onPressed: _busy ? null : () => _syncSource(s),
                  icon: const Icon(Icons.sync_rounded, size: 19),
                ),
                IconButton(
                  tooltip: '移除',
                  onPressed: _busy ? null : () => _removeSource(s),
                  icon: const Icon(Icons.delete_outline_rounded, size: 19),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 26),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(subtitle.toString(),
                      style: theme.textTheme.labelSmall?.copyWith(color: context.palette.textSecondary)),
                  if ((s['url'] ?? '').toString().isNotEmpty)
                    Text(
                      '${s['url']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: context.palette.textSecondary),
                    ),
                  if (lastError.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '上次失败：$lastError',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(color: context.palette.error),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _relTime(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return iso;
    final diff = DateTime.now().difference(t);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  }

  Widget _buildManifestHelp(ThemeData theme) {
    return SoftCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: context.palette.textSecondary),
              const SizedBox(width: 8),
              Text('清单格式',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '一份 JSON 描述「有哪些内容、文件在哪」。路径可以是相对（拼 baseUrl）或完整 URL。',
            style: theme.textTheme.bodySmall?.copyWith(color: context.palette.textSecondary),
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F7F5),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: context.palette.borderDefault),
            ),
            child: SelectableText(
              _manifestSample,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.5,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton.icon(
                onPressed: () => _copySample(),
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('复制模板'),
              ),
              const SizedBox(width: 8),
              if (!kIsWeb)
                TextButton.icon(
                  onPressed: () => _saveSample(),
                  icon: const Icon(Icons.save_alt_rounded, size: 16),
                  label: const Text('保存为文件'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static const _manifestSample = '''{
  "version": 1,
  "name": "我家的资源库",
  "baseUrl": "https://nas.local/kidsee/",
  "contents": [
    {
      "id": "sss-s1",
      "title": "Super Simple Songs",
      "subtitle": "第1阶",
      "type": "video",
      "language": "en",
      "level": 1,
      "cover": "covers/sss-s1.jpg",
      "episodes": [
        {
          "title": "Baby Shark",
          "video": "videos/babyshark.mp4",
          "subtitle": "subs/babyshark.srt"
        }
      ]
    }
  ],
  "words": [
    {
      "text": "four",
      "meaning": "四",
      "level": 1,
      "image": "words/four.png",
      "audio": "words/four.mp3"
    }
  ],
  "schedule": [
    { "level": 1, "day": 1, "seq": 1, "episode": "Baby Shark" }
  ]
}''';

  Future<void> _copySample() async {
    await showAppDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清单模板'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(child: SelectableText(_manifestSample)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('关闭')),
        ],
      ),
    );
  }

  Future<void> _saveSample() async {
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: '保存清单模板',
        fileName: 'kidsee-manifest.json',
        bytes: utf8.encode(_manifestSample),
        mimeType: 'application/json',
      );
      if (!mounted) return;
      if (path != null) showAppSnack(context, '已保存到 $path');
    } catch (e) {
      if (mounted) showAppSnack(context, friendlyError(e), error: true);
    }
  }
}
