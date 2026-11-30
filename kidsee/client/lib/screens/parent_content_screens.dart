import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'parent_course_screens.dart';

/* -------------------------------------------------------------------------- */
/* Content library                                                            */
/* -------------------------------------------------------------------------- */

class ParentContentScreen extends StatefulWidget {
  const ParentContentScreen({super.key, this.embedded = false});
  final bool embedded;

  @override
  State<ParentContentScreen> createState() => _ParentContentScreenState();
}

class _ParentContentScreenState extends State<ParentContentScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  Map<String, dynamic>? _overview;
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;
  String? _status = 'all';
  String? _type;
  String _query = '';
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
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // 已有数据时走静默刷新（不清空列表、不闪白），用顶部条件提示代替整块 loading。
    final hasData = _items.isNotEmpty;
    setState(() {
      _loading = true;
      if (!hasData) _error = null;
    });
    try {
      // 单机：本地内容库的管理端视图（含已下架）。
      final data = await (await LocalApp.instance()).adminContents(
        q: _query,
        status: _status,
        type: _type,
      );
      if (!mounted) return;
      setState(() {
        _overview = Map<String, dynamic>.from(data['overview'] as Map? ?? {});
        _items = (data['items'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(error);
      });
    }
  }

  void _onSearch(String value) {
    _query = value.trim();
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  Future<void> _openEditor([String? contentId]) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ContentEditScreen(
          contentId: contentId,
          initialType: _type ?? 'video',
        ),
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = Responsive.of(context);
    final stats = _overview?['stats'] is Map
        ? Map<String, dynamic>.from(_overview!['stats'] as Map)
        : <String, dynamic>{};
    final storage = _overview?['storage'] is Map
        ? Map<String, dynamic>.from(_overview!['storage'] as Map)
        : <String, dynamic>{};

    final content = RefreshIndicator(
      onRefresh: _load,
      color: context.palette.success,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          widget.embedded ? r.pagePadding : 18,
          widget.embedded ? 24 : 12,
          widget.embedded ? r.pagePadding : 18,
          36,
        ),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!widget.embedded) ...[
                IconButton(
                  tooltip: '返回',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('内容库', style: theme.textTheme.displaySmall),
                    const SizedBox(height: 4),
                    Text(
                      '上传自己的动画和音频，设置级别、类别与上架状态。',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: () => _openEditor(),
                icon: const Icon(Icons.add_rounded, size: 19),
                label: const Text('新建内容'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          StatGrid(
            minTileWidth: 110,
            children: [
              StatTile(
                value: '${asInt(stats['activeContents'])}',
                label: '已上架内容',
                icon: Icons.movie_rounded,
                compact: true,
              ),
              StatTile(
                value: '${asInt(stats['allContents'])}',
                label: '全部内容',
                icon: Icons.video_library_rounded,
                compact: true,
              ),
              StatTile(
                value: '${asInt(stats['activeEpisodes'])}',
                label: '可用节目',
                icon: Icons.playlist_play_rounded,
                compact: true,
              ),
              StatTile(
                value: '${asDouble(stats['mediaHours']).toStringAsFixed(1)} 小时',
                label: '媒体总时长',
                icon: Icons.schedule_rounded,
                compact: true,
                color: context.palette.error,
              ),
              StatTile(
                value: asBool(storage['configured']) ? 'OSS' : '本机',
                label: '媒体存储',
                icon: Icons.cloud_rounded,
                compact: true,
                color: asBool(storage['configured'])
                    ? context.palette.brandPrimary
                    : AppColors.chartVideo,
              ),
            ],
          ),
          const SizedBox(height: 16),
          SoftCard(
            padding: const EdgeInsets.all(14),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 280,
                  child: TextField(
                    controller: _search,
                    onChanged: _onSearch,
                    decoration: const InputDecoration(
                      hintText: '搜索标题或副标题',
                      prefixIcon: Icon(Icons.search_rounded),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: DropdownButtonFormField<String>(
                    initialValue: _status,
                    decoration: const InputDecoration(
                      labelText: '状态',
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'all', child: Text('全部状态')),
                      DropdownMenuItem(value: 'active', child: Text('已上架')),
                      DropdownMenuItem(value: 'draft', child: Text('草稿')),
                      DropdownMenuItem(value: 'archived', child: Text('已下架')),
                    ],
                    onChanged: (value) {
                      setState(() => _status = value);
                      _load();
                    },
                  ),
                ),
                SegmentedButton<String?>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: null, label: Text('全部')),
                    ButtonSegment(value: 'video', label: Text('动画')),
                    ButtonSegment(value: 'audio', label: Text('音频')),
                  ],
                  selected: {_type},
                  onSelectionChanged: (values) {
                    setState(() => _type = values.first);
                    _load();
                  },
                ),
                TextButton.icon(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('刷新'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_loading && _items.isEmpty)
            const SoftCard(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 64),
                child: LoadingView(message: '正在读取内容库…'),
              ),
            )
          else if (_error != null)
            SoftCard(
              child: ErrorView(message: _error!, onRetry: _load),
            )
          else if (_items.isEmpty)
            SoftCard(
              child: EmptyState(
                title: '没有找到内容',
                message: _query.isEmpty
                    ? '新建第一条内容，上传封面和节目后即可出现在孩子端。'
                    : '换一个关键词或筛选条件试试。',
                icon: Icons.video_library_outlined,
                action: FilledButton.icon(
                  onPressed: () => _openEditor(),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('新建内容'),
                ),
              ),
            )
          else
            for (final item in _items)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _AdminContentRow(
                  item: item,
                  onTap: () => _openEditor(asString(item['id'])),
                ),
              ),
        ],
      ),
    );

    if (widget.embedded) return PageFrame(padded: false, child: content);
    return Scaffold(body: PageFrame(child: content));
  }
}

class _AdminContentRow extends StatelessWidget {
  const _AdminContentRow({required this.item, required this.onTap});
  final Map<String, dynamic> item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final type = asString(item['type'], 'video');
    final status = asString(item['status'], 'active');
    final statusColor = status == 'active'
        ? context.palette.success
        : status == 'draft'
        ? AppColors.chartVideo
        : context.palette.textSecondary;
    return SoftCard(
      padding: const EdgeInsets.all(12),
      onTap: onTap,
      child: Row(
        children: [
          SizedBox(
            width: 112,
            height: 74,
            child: NetworkCover(
              url: asString(item['coverUrl']),
              radius: 14,
              icon: mediaIcon(type),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Pill(
                      label: asString(item['levelCode'], 'P1'),
                      compact: true,
                    ),
                    SizedBox(width: 6),
                    Pill(
                      label: roleLabel(asString(item['contentRole'], 'core')),
                      compact: true,
                      color: context.palette.categoryPurple,
                    ),
                    const SizedBox(width: 6),
                    Pill(
                      label: statusLabel(status),
                      compact: true,
                      color: statusColor,
                    ),
                    if (asBool(item['featured'])) ...[
                      const SizedBox(width: 6),
                      const Pill(
                        label: '推荐',
                        compact: true,
                        color: AppColors.chartVideo,
                        icon: Icons.star_rounded,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  item['title']?.toString() ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  asString(item['subtitle']).isEmpty
                      ? asString(item['category'], '未分类')
                      : asString(item['subtitle']),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
                SizedBox(height: 5),
                Text(
                  '${type == 'audio' ? '音频' : '动画'} · ${asInt(item['episodeCount'])} 集 · ${durationLabel(asInt(item['totalDurationSec']))} · 看过 ${asInt(item['totalViews'])} 次',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
          SizedBox(width: 10),
          Icon(Icons.chevron_right_rounded, color: context.palette.textSecondary),
        ],
      ),
    );
  }
}

/* -------------------------------------------------------------------------- */
/* Content editor                                                             */
/* -------------------------------------------------------------------------- */

class ContentEditScreen extends StatefulWidget {
  const ContentEditScreen({
    super.key,
    this.contentId,
    this.initialType = 'video',
  });

  final String? contentId;
  final String initialType;

  @override
  State<ContentEditScreen> createState() => _ContentEditScreenState();
}

class _ContentEditScreenState extends State<ContentEditScreen> {
  late final TextEditingController _title;
  late final TextEditingController _subtitle;
  late final TextEditingController _description;
  late final TextEditingController _category;
  late final TextEditingController _tags;
  late final TextEditingController _cover;
  late final TextEditingController _ageMin;
  late final TextEditingController _ageMax;

  String? _currentId;
  String _type = 'video';
  int _levelId = 1;
  String _role = 'core';
  String _status = 'draft';
  String _language = 'zh';
  bool _featured = false;
  bool _loading = false;
  bool _saving = false;
  bool _uploadingCover = false;
  String? _error;
  List<Map<String, dynamic>> _episodes = [];
  List<Level> _levels = [];
  bool _started = false;

  bool get _isNew => _currentId == null;

  /// 课包管理（阶段 2 · B3）：把内容下的节目编排成学习路径。
  /// 任何形式的内容都可以建课包，后端不限制 form。
  void _openCourses() {
    final id = _currentId;
    if (id == null) {
      showAppSnack(context, '请先保存内容，再编排课包', error: true);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ParentCourseManageScreen(
          contentId: id,
          contentTitle: _title.text.trim().isEmpty ? '未命名内容' : _title.text.trim(),
          episodes: _episodes,
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _currentId = widget.contentId;
    _type = widget.initialType;
    _title = TextEditingController();
    _subtitle = TextEditingController();
    _description = TextEditingController();
    _category = TextEditingController(text: '启蒙');
    _tags = TextEditingController();
    _cover = TextEditingController();
    _ageMin = TextEditingController(text: '2');
    _ageMax = TextEditingController(text: '12');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _prepare();
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _subtitle.dispose();
    _description.dispose();
    _category.dispose();
    _tags.dispose();
    _cover.dispose();
    _ageMin.dispose();
    _ageMax.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    final state = AppScope.read(context);
    try {
      final levels = await state.loadLevels();
      if (mounted) setState(() => _levels = levels);
      if (_currentId != null) await _loadDetail();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = friendlyError(error));
    }
  }

  Future<void> _loadDetail() async {
    final id = _currentId;
    if (id == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // 单机：本地内容库的管理端详情（含已下架剧集）。
      final data = await (await LocalApp.instance()).adminContentDetail(id);
      if (!mounted) return;
      final content = Map<String, dynamic>.from(data['content'] as Map? ?? {});
      setState(() {
        _title.text = asString(content['title']);
        _subtitle.text = asString(content['subtitle']);
        _description.text = asString(content['description']);
        _category.text = asString(content['category'], '启蒙');
        _tags.text = stringList(content['tags']).join(', ');
        _cover.text = asString(content['coverUrl']);
        _ageMin.text = asString(content['ageMin'], '2');
        _ageMax.text = asString(content['ageMax'], '12');
        _type = asString(content['type'], 'video');
        _levelId = asInt(content['levelId'], 1);
        _role = asString(content['contentRole'], 'core');
        _status = asString(content['status'], 'draft');
        _language = asString(content['language'], 'zh');
        _featured = asBool(content['featured']);
        _episodes = (content['episodes'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(error);
      });
    }
  }

  Map<String, dynamic> _body() => {
    'type': _type,
    'title': _title.text.trim(),
    'subtitle': _subtitle.text.trim(),
    'description': _description.text.trim(),
    'coverUrl': _cover.text.trim(),
    'levelId': _levelId,
    'contentRole': _role,
    'ageMin': int.tryParse(_ageMin.text.trim()) ?? 2,
    'ageMax': int.tryParse(_ageMax.text.trim()) ?? 12,
    'language': _language,
    'category': _category.text.trim().isEmpty ? '启蒙' : _category.text.trim(),
    'tags': _tags.text.trim(),
    'status': _status,
    'featured': _featured,
  };

  Future<void> _save() async {
    if (_saving) return;
    if (_title.text.trim().isEmpty) {
      showAppSnack(context, '请填写内容标题', error: true);
      return;
    }
    // 年龄校验：填了就必须是数字，且 0≤最小≤最大≤99，不再静默回退。
    final ageMinText = _ageMin.text.trim();
    final ageMaxText = _ageMax.text.trim();
    final ageMin = ageMinText.isEmpty ? null : int.tryParse(ageMinText);
    final ageMax = ageMaxText.isEmpty ? null : int.tryParse(ageMaxText);
    if ((ageMinText.isNotEmpty && ageMin == null) || (ageMaxText.isNotEmpty && ageMax == null)) {
      showAppSnack(context, '适龄范围要填数字', error: true);
      return;
    }
    if ((ageMin != null && (ageMin < 0 || ageMin > 99)) ||
        (ageMax != null && (ageMax < 0 || ageMax > 99))) {
      showAppSnack(context, '适龄范围应在 0–99 之间', error: true);
      return;
    }
    if (ageMin != null && ageMax != null && ageMin > ageMax) {
      showAppSnack(context, '适龄范围的最小年龄不能大于最大年龄', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final local = await LocalApp.instance();
      if (_isNew) {
        final data = await local.createContent(_body());
        final content = Map<String, dynamic>.from(
          data['content'] as Map? ?? {},
        );
        _currentId = asString(content['id']);
        if (!mounted) return;
        showAppSnack(context, '内容已创建，可以继续上传节目');
        await _loadDetail();
      } else {
        await local.updateContent(_currentId!, _body());
        if (!mounted) return;
        showAppSnack(context, '已保存修改');
        await _loadDetail();
      }
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _archiveContent() async {
    final id = _currentId;
    if (id == null) return;
    final ok = await showConfirmDialog(
      context,
      title: '下架这条内容？',
      message: '内容及其全部节目会从孩子端隐藏，已有播放记录会保留。',
      confirmLabel: '下架',
      dangerous: true,
    );
    if (!ok || !mounted) return;
    try {
      await (await LocalApp.instance()).archiveContent(id);
      if (!mounted) return;
      showAppSnack(context, '已下架');
      setState(() => _status = 'archived');
      await _loadDetail();
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _uploadCover() async {
    if (_uploadingCover) return;
    final file = await FilePicker.pickFile(type: FileType.image);
    if (file == null || !mounted) return;
    setState(() => _uploadingCover = true);
    try {
      // 读字节可能因大图/权限/文件被删而抛异常，必须包进 try。
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.isEmpty) {
        showAppSnack(context, '无法读取这张图片，换一张试试', error: true);
        return;
      }
      // 单机：没有上传服务，直接把封面字节写进本地媒体目录。
      final path = await (await LocalApp.instance())
          .saveMediaBytes(file.name, bytes);
      if (!mounted) return;
      setState(() => _cover.text = path);
      showAppSnack(context, '封面已上传');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, '读不到这张图片，换一张试试', error: true);
    } finally {
      if (mounted) setState(() => _uploadingCover = false);
    }
  }

  Future<void> _openUpload() async {
    final id = _currentId;
    if (id == null) {
      showAppSnack(context, '请先保存内容，再上传节目', error: true);
      return;
    }
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.palette.surfaceRaised,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (_) => _EpisodeUploadSheet(
        contentId: id,
        contentType: _type,
        nextNo: _episodes.length + 1,
      ),
    );
    if (changed == true) await _loadDetail();
  }

  Future<void> _openExternalEpisode() async {
    final id = _currentId;
    if (id == null) {
      showAppSnack(context, '请先保存内容，再添加节目', error: true);
      return;
    }
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.palette.surfaceRaised,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (_) => _ExternalEpisodeSheet(
        contentId: id,
        contentType: _type,
        nextNo: _episodes.length + 1,
        coverUrl: _cover.text.trim(),
      ),
    );
    if (changed == true) await _loadDetail();
  }

  Future<void> _manageSubtitles(Map<String, dynamic> episode) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => _SubtitleManagerDialog(episode: episode),
    );
    if (mounted) await _loadDetail();
  }

  Future<void> _editEpisode(Map<String, dynamic> episode) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _EpisodeEditDialog(episode: episode),
    );
    if (changed == true) await _loadDetail();
  }

  Future<void> _archiveEpisode(Map<String, dynamic> episode) async {
    final ok = await showConfirmDialog(
      context,
      title: '下架这个节目？',
      message: '「${asString(episode['title'])}」会从孩子端隐藏。',
      confirmLabel: '下架',
      dangerous: true,
    );
    if (!ok || !mounted) return;
    try {
      await (await LocalApp.instance()).archiveEpisode(asString(episode['id']));
      if (!mounted) return;
      showAppSnack(context, '节目已下架');
      await _loadDetail();
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = Responsive.of(context);
    final hasEpisodes = _episodes.isNotEmpty;

    final form = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '内容信息',
            subtitle: '孩子端会看到标题、封面与类别',
            icon: Icons.edit_note_rounded,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Text('类型', style: theme.textTheme.labelMedium),
              const SizedBox(width: 12),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: 'video',
                    label: Text('动画视频'),
                    icon: Icon(Icons.smart_display_rounded, size: 18),
                  ),
                  ButtonSegment(
                    value: 'audio',
                    label: Text('熏听音频'),
                    icon: Icon(Icons.headphones_rounded, size: 18),
                  ),
                ],
                selected: {_type},
                onSelectionChanged: hasEpisodes
                    ? null
                    : (values) => setState(() => _type = values.first),
              ),
              if (hasEpisodes) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Text('已有节目时不能修改类型', style: theme.textTheme.labelSmall),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _title,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: '标题 *',
              hintText: '例如：森林里的小邮差',
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _subtitle,
            maxLength: 120,
            decoration: const InputDecoration(
              labelText: '副标题',
              hintText: '一句话介绍这个故事',
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _description,
            maxLines: 4,
            maxLength: 2000,
            decoration: const InputDecoration(
              labelText: '简介',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, constraints) {
              final two = constraints.maxWidth >= 560;
              final levelField = DropdownButtonFormField<int>(
                initialValue: _levels.any((l) => l.id == _levelId)
                    ? _levelId
                    : null,
                decoration: const InputDecoration(labelText: '级别'),
                items: [
                  for (final level in _levels)
                    DropdownMenuItem(value: level.id, child: Text(level.title)),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _levelId = value);
                },
              );
              final roleField = DropdownButtonFormField<String>(
                initialValue: _role,
                decoration: const InputDecoration(labelText: '内容角色'),
                items: const [
                  DropdownMenuItem(value: 'core', child: Text('核心内容')),
                  DropdownMenuItem(value: 'expand', child: Text('拓展内容')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _role = value);
                },
              );
              return two
                  ? Row(
                      children: [
                        Expanded(child: levelField),
                        const SizedBox(width: 12),
                        Expanded(child: roleField),
                      ],
                    )
                  : Column(
                      children: [
                        levelField,
                        const SizedBox(height: 12),
                        roleField,
                      ],
                    );
            },
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final two = constraints.maxWidth >= 560;
              final category = TextField(
                controller: _category,
                maxLength: 40,
                decoration: const InputDecoration(
                  labelText: '类别',
                  hintText: '启蒙 / 故事 / 儿歌',
                ),
              );
              final tags = TextField(
                controller: _tags,
                maxLength: 300,
                decoration: const InputDecoration(
                  labelText: '标签',
                  hintText: '用英文逗号分隔',
                ),
              );
              return two
                  ? Row(
                      children: [
                        Expanded(child: category),
                        const SizedBox(width: 12),
                        Expanded(flex: 2, child: tags),
                      ],
                    )
                  : Column(
                      children: [category, const SizedBox(height: 8), tags],
                    );
            },
          ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, constraints) {
              final four = constraints.maxWidth >= 640;
              final ageMin = TextField(
                controller: _ageMin,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '最小年龄'),
              );
              final ageMax = TextField(
                controller: _ageMax,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '最大年龄'),
              );
              final language = DropdownButtonFormField<String>(
                initialValue: _language,
                decoration: const InputDecoration(labelText: '语言'),
                items: const [
                  DropdownMenuItem(value: 'zh', child: Text('中文')),
                  DropdownMenuItem(value: 'en', child: Text('英文')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _language = value);
                },
              );
              final status = DropdownButtonFormField<String>(
                initialValue: _status,
                decoration: const InputDecoration(labelText: '上架状态'),
                items: const [
                  DropdownMenuItem(value: 'draft', child: Text('草稿')),
                  DropdownMenuItem(value: 'active', child: Text('上架')),
                  DropdownMenuItem(value: 'archived', child: Text('下架')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _status = value);
                },
              );
              final children = [ageMin, ageMax, language, status];
              if (four) {
                return Row(
                  children: [
                    for (var i = 0; i < children.length; i++) ...[
                      if (i > 0) const SizedBox(width: 10),
                      Expanded(child: children[i]),
                    ],
                  ],
                );
              }
              return Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: ageMin),
                      const SizedBox(width: 10),
                      Expanded(child: ageMax),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: language),
                      const SizedBox(width: 10),
                      Expanded(child: status),
                    ],
                  ),
                ],
              );
            },
          ),
          SizedBox(height: 10),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _featured,
            onChanged: (value) => setState(() => _featured = value),
            title: const Text('在首页推荐'),
            subtitle: const Text('推荐内容会优先出现在孩子的发现页。'),
            secondary: Icon(
              Icons.star_outline_rounded,
              color: context.palette.brandPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text('封面', style: theme.textTheme.labelMedium),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 112,
                height: 74,
                child: NetworkCover(
                  url: _cover.text,
                  radius: 14,
                  icon: mediaIcon(_type),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _cover,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: '封面地址',
                    hintText: '可填外链，或点右侧上传',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _uploadingCover ? null : _uploadCover,
                icon: _uploadingCover
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.upload_rounded, size: 18),
                label: Text(_uploadingCover ? '上传中' : '上传'),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: AsyncActionButton(
                  label: _isNew ? '创建内容' : '保存修改',
                  icon: Icons.save_rounded,
                  expand: true,
                  onPressed: _saving ? null : _save,
                ),
              ),
              if (!_isNew) ...[
                SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: _archiveContent,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: context.palette.error,
                  ),
                  icon: const Icon(Icons.archive_outlined, size: 18),
                  label: const Text('下架'),
                ),
              ],
            ],
          ),
        ],
      ),
    );

    final episodeCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '节目',
            subtitle: _isNew ? '先保存内容，再上传视频或音频' : '${_episodes.length} 个节目',
            icon: Icons.playlist_play_rounded,
            action: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton.icon(
                  onPressed: _isNew ? null : _openExternalEpisode,
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: const Text('外链'),
                ),
                TextButton.icon(
                  onPressed: _isNew ? null : _openUpload,
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  label: const Text('上传'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (_isNew)
            const EmptyState(
              title: '还没有节目',
              message: '创建内容后，可以在这里上传视频或音频文件，服务端会自动探测时长。',
              icon: Icons.cloud_upload_outlined,
            )
          else if (_episodes.isEmpty)
            EmptyState(
              title: '还没有节目',
              message: _status == 'active'
                  ? '内容已上架但暂时没有节目，孩子端不会出现。'
                  : '上传第一个节目后，内容会自动上架。',
              icon: Icons.cloud_upload_outlined,
              action: FilledButton.icon(
                onPressed: _openUpload,
                icon: const Icon(Icons.upload_file_rounded),
                label: const Text('上传节目'),
              ),
            )
          else
            for (final episode in _episodes)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                  decoration: BoxDecoration(
                    color: context.palette.surfaceSecondary,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: mediaColor(_type).withValues(alpha: 0.20),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Center(
                          child: Text(
                            '${asInt(episode['episodeNo'])}',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: context.palette.textPrimary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              asString(episode['title']),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                            Text(
                              [
                                durationLabel(asInt(episode['durationSec'])),
                                statusLabel(asString(episode['status'])),
                                if (!asBool(episode['mediaAvailable'])) '缺媒体文件',
                                if (asBool(episode['isExternal'])) '外链',
                                if ((episode['subtitles'] as List? ?? [])
                                    .isNotEmpty)
                                  '字幕 ${(episode['subtitles'] as List).length}',
                              ].join(' · '),
                              style: theme.textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: '节目操作',
                        onSelected: (value) {
                          if (value == 'edit') _editEpisode(episode);
                          if (value == 'subtitles') _manageSubtitles(episode);
                          if (value == 'archive') _archiveEpisode(episode);
                        },
                        itemBuilder: (context) => [
                          const PopupMenuItem(
                            value: 'edit',
                            child: Text('编辑节目'),
                          ),
                          const PopupMenuItem(
                            value: 'subtitles',
                            child: Text('字幕管理'),
                          ),
                          if (asString(episode['status']) != 'archived')
                            const PopupMenuItem(
                              value: 'archive',
                              child: Text('下架节目'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );

    return Scaffold(
      body: PageFrame(
        child: SafeArea(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              r.pagePadding,
              10,
              r.pagePadding,
              30,
            ),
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
                        Text(
                          _isNew
                              ? '新建内容'
                              : _title.text.isEmpty
                              ? '编辑内容'
                              : _title.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineMedium,
                        ),
                        Text(
                          _isNew
                              ? '创建后会按级别进入计划候选'
                              : asString(_status) == 'active'
                              ? '已上架 · 孩子端可见'
                              : statusLabel(_status),
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!_isNew)
                    TextButton.icon(
                      onPressed: _openCourses,
                      icon: const Icon(Icons.school_outlined, size: 18),
                      label: const Text('课包'),
                    ),
                  const SizedBox(width: 8),
                  AsyncActionButton(
                    label: '保存',
                    icon: Icons.save_rounded,
                    onPressed: _saving ? null : _save,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_error != null) ...[
                SoftCard(
                  child: ErrorView(message: _error!, onRetry: _prepare),
                ),
                const SizedBox(height: 14),
              ],
              if (_loading)
                const SoftCard(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 70),
                    child: LoadingView(message: '正在读取内容…'),
                  ),
                )
              else if (r.useTwoPane)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 6, child: form),
                    const SizedBox(width: 16),
                    Expanded(flex: 5, child: episodeCard),
                  ],
                )
              else ...[
                form,
                const SizedBox(height: 14),
                episodeCard,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/* -------------------------------------------------------------------------- */
/* Episode upload / edit                                                      */
/* -------------------------------------------------------------------------- */

class _EpisodeUploadSheet extends StatefulWidget {
  const _EpisodeUploadSheet({
    required this.contentId,
    required this.contentType,
    required this.nextNo,
  });

  final String contentId;
  final String contentType;
  final int nextNo;

  @override
  State<_EpisodeUploadSheet> createState() => _EpisodeUploadSheetState();
}

class _EpisodeUploadSheetState extends State<_EpisodeUploadSheet> {
  late final TextEditingController _title;
  late final TextEditingController _no;
  late final TextEditingController _duration;
  late final TextEditingController _cover;
  late final TextEditingController _subtitle;
  late final TextEditingController _introEnd;
  late final TextEditingController _outroStart;
  PlatformFile? _file;
  int _sizeBytes = 0;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController();
    _no = TextEditingController(text: '${widget.nextNo}');
    _duration = TextEditingController();
    _cover = TextEditingController();
    _subtitle = TextEditingController();
    _introEnd = TextEditingController();
    _outroStart = TextEditingController();
  }

  @override
  void dispose() {
    _title.dispose();
    _no.dispose();
    _duration.dispose();
    _cover.dispose();
    _subtitle.dispose();
    _introEnd.dispose();
    _outroStart.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final extensions = widget.contentType == 'audio'
        ? ['mp3', 'm4a', 'aac', 'wav', 'ogg']
        : ['mp4', 'm4v', 'webm', 'mov'];
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: extensions,
    );
    if (!mounted || file == null) return;
    int? length;
    try {
      length = await file.length();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _file = file;
      _sizeBytes = length ?? file.lengthSync() ?? 0;
      if (_title.text.isEmpty) _title.text = _stripExtension(file.name);
    });
  }

  String _stripExtension(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  Future<void> _upload() async {
    final file = _file;
    if (file == null) {
      setState(() => _error = '请选择视频或音频文件');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // 单机：没有上传服务，直接把文件写进本地媒体目录，再把路径存进剧集。
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final path = await (await LocalApp.instance())
          .saveMediaBytes(file.name, bytes);
      if (!mounted) return;
      await (await LocalApp.instance()).addEpisode(
        widget.contentId,
        title: _title.text.trim().isEmpty
            ? _stripExtension(file.name)
            : _title.text.trim(),
        mediaUrl: path,
        episodeNo: int.tryParse(_no.text.trim()),
        durationSec: int.tryParse(_duration.text.trim()) ?? 0,
        coverUrl: _cover.text.trim(),
        introEndSec: int.tryParse(_introEnd.text.trim()),
        outroStartSec: int.tryParse(_outroStart.text.trim()),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sizeMb = _file == null ? 0.0 : _sizeBytes / (1024 * 1024);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.upload_file_rounded,
                    color: context.palette.brandPrimary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('上传节目', style: theme.textTheme.headlineSmall),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              Text(
                widget.contentType == 'audio'
                    ? '支持 mp3 / m4a / aac / wav / ogg'
                    : '支持 mp4 / m4v / webm / mov',
                style: theme.textTheme.labelSmall,
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: _busy ? null : _pick,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(54),
                ),
                icon: const Icon(Icons.folder_open_rounded),
                label: Text(
                  _file == null
                      ? '选择文件'
                      : '${_file!.name} · ${sizeMb.toStringAsFixed(1)} MB',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _title,
                decoration: const InputDecoration(
                  labelText: '节目标题',
                  hintText: '默认使用文件名',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _no,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '集数'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _duration,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '时长（秒，可留空）'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _cover,
                decoration: const InputDecoration(
                  labelText: '节目封面（可留空）',
                  hintText: '留空时使用内容封面',
                  prefixIcon: Icon(Icons.image_outlined),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _subtitle,
                decoration: const InputDecoration(
                  labelText: '默认字幕地址（可留空）',
                  hintText: 'https://… 或稍后在字幕管理里添加',
                  prefixIcon: Icon(Icons.subtitles_outlined),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _introEnd,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '片头结束（秒）'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _outroStart,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '片尾开始（秒）'),
                    ),
                  ),
                ],
              ),
              SizedBox(height: 8),
              Text(
                '留空时长时，服务端会尝试用 ffprobe 探测；片头/片尾用于播放器的一键跳过，填 0 或留空表示不处理。上传大文件请保持页面打开。',
                style: theme.textTheme.labelSmall,
              ),
              if (_error != null) ...[
                SizedBox(height: 10),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.palette.error,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: AsyncActionButton(
                      label: _busy ? '正在上传…' : '开始上传',
                      icon: Icons.cloud_upload_rounded,
                      expand: true,
                      onPressed: _busy ? null : _upload,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExternalEpisodeSheet extends StatefulWidget {
  const _ExternalEpisodeSheet({
    required this.contentId,
    required this.contentType,
    required this.nextNo,
    required this.coverUrl,
  });

  final String contentId;
  final String contentType;
  final int nextNo;
  final String coverUrl;

  @override
  State<_ExternalEpisodeSheet> createState() => _ExternalEpisodeSheetState();
}

class _ExternalEpisodeSheetState extends State<_ExternalEpisodeSheet> {
  late final TextEditingController _title;
  late final TextEditingController _url;
  late final TextEditingController _duration;
  late final TextEditingController _no;
  late final TextEditingController _cover;
  late final TextEditingController _introEnd;
  late final TextEditingController _outroStart;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController();
    _url = TextEditingController();
    _duration = TextEditingController();
    _no = TextEditingController(text: '${widget.nextNo}');
    _cover = TextEditingController();
    _introEnd = TextEditingController();
    _outroStart = TextEditingController();
  }

  @override
  void dispose() {
    _title.dispose();
    _url.dispose();
    _duration.dispose();
    _no.dispose();
    _cover.dispose();
    _introEnd.dispose();
    _outroStart.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final url = _url.text.trim();
    final duration = int.tryParse(_duration.text.trim()) ?? 0;
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      setState(() => _error = '请填写 http:// 或 https:// 开头的媒体地址');
      return;
    }
    if (duration <= 0) {
      setState(() => _error = '请填写节目时长（秒），外链无法自动探测');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final no = int.tryParse(_no.text.trim());
      await (await LocalApp.instance()).addEpisode(
        widget.contentId,
        title: _title.text.trim().isEmpty
            ? '第 ${no ?? widget.nextNo} 集'
            : _title.text.trim(),
        mediaUrl: url,
        durationSec: duration,
        episodeNo: no,
        coverUrl: _cover.text.trim(),
        introEndSec: int.tryParse(_introEnd.text.trim()),
        outroStartSec: int.tryParse(_outroStart.text.trim()),
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.link_rounded, color: context.palette.brandPrimary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('添加外链节目', style: theme.textTheme.headlineSmall),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              Text(
                '适合已经托管在 OSS 或 CDN 上的 ${widget.contentType == 'audio' ? '音频' : '视频'}。播放器会直接访问该地址，请确认外链允许跨域并支持分段请求。',
                style: theme.textTheme.labelSmall,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _title,
                decoration: const InputDecoration(
                  labelText: '节目标题',
                  hintText: '留空自动使用集数',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '媒体直链 *',
                  hintText: 'https://example.com/video.mp4',
                  prefixIcon: Icon(Icons.public_rounded),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _no,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '集数'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _duration,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '时长（秒）*'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _cover,
                decoration: InputDecoration(
                  labelText: '节目封面（可留空）',
                  hintText: widget.coverUrl.isEmpty
                      ? '留空使用内容封面'
                      : '留空使用内容封面：${widget.coverUrl}',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _introEnd,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '片头结束（秒）'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _outroStart,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '片尾开始（秒）'),
                    ),
                  ),
                ],
              ),
              if (_error != null) ...[
                SizedBox(height: 10),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.palette.error,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: AsyncActionButton(
                      label: _busy ? '正在保存…' : '添加节目',
                      icon: Icons.add_link_rounded,
                      expand: true,
                      onPressed: _busy ? null : _save,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubtitleManagerDialog extends StatefulWidget {
  const _SubtitleManagerDialog({required this.episode});

  final Map<String, dynamic> episode;

  @override
  State<_SubtitleManagerDialog> createState() => _SubtitleManagerDialogState();
}

class _SubtitleManagerDialogState extends State<_SubtitleManagerDialog> {
  late final TextEditingController _url;
  late final TextEditingController _label;
  late List<Map<String, dynamic>> _tracks;
  String _lang = 'zh';
  bool _isDefault = false;
  bool _busy = false;
  bool _changed = false;
  String? _error;

  String get _episodeId => asString(widget.episode['id']);

  @override
  void initState() {
    super.initState();
    _url = TextEditingController();
    _label = TextEditingController();
    _tracks = (widget.episode['subtitles'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  void dispose() {
    _url.dispose();
    _label.dispose();
    super.dispose();
  }

  void _applyTracks(dynamic raw) {
    setState(() {
      _tracks = (raw as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _busy = false;
      _error = null;
      _changed = true;
    });
  }

  Future<void> _addLink() async {
    final url = _url.text.trim();
    if (!RegExp(r'^(https?://|/media/)', caseSensitive: false).hasMatch(url)) {
      setState(() => _error = '请填写 http(s) 字幕地址，或上传 VTT/SRT 文件');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await (await LocalApp.instance()).addSubtitle(
        _episodeId,
        url: url,
        lang: _lang,
        label: _label.text.trim(),
        isDefault: _isDefault,
      );
      _url.clear();
      _label.clear();
      _isDefault = false;
      _applyTracks(data['subtitles']);
      if (mounted) showAppSnack(context, '字幕链接已添加');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyError(error);
      });
    }
  }

  Future<void> _uploadFile() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['vtt', 'srt'],
    );
    if (!mounted || file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    if (bytes.isEmpty) {
      setState(() => _error = '无法读取字幕文件');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // 单机：没有上传服务，先把字幕文件写进本地媒体目录，再登记成一条轨道。
      final path = await (await LocalApp.instance())
          .saveMediaBytes(file.name, bytes);
      if (!mounted) return;
      final data = await (await LocalApp.instance()).addSubtitle(
        _episodeId,
        url: path,
        lang: _lang,
        label: _label.text.trim(),
        isDefault: _isDefault,
      );
      _label.clear();
      _isDefault = false;
      _applyTracks(data['subtitles']);
      if (mounted) showAppSnack(context, '字幕文件已上传');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyError(error);
      });
    }
  }

  Future<void> _deleteTrack(Map<String, dynamic> track) async {
    final id = asString(track['id']);
    if (id.isEmpty) return;
    final ok = await showConfirmDialog(
      context,
      title: '删除这条字幕？',
      message:
          '将从「${asString(widget.episode['title'])}」移除 ${asString(track['label'], '字幕')}。',
      confirmLabel: '删除',
      dangerous: true,
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (id.startsWith('legacy_')) {
        await (await LocalApp.instance())
            .updateEpisode(_episodeId, {'subtitleUrl': ''});
        setState(() {
          _tracks.removeWhere((t) => asString(t['id']) == id);
          _busy = false;
          _changed = true;
        });
      } else {
        final data = await (await LocalApp.instance()).deleteSubtitle(id);
        _applyTracks(data['subtitles']);
      }
      if (mounted) showAppSnack(context, '字幕已删除');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = friendlyError(error);
      });
    }
  }

  String _langLabel(String lang) => switch (lang) {
    'en' => '英文',
    'bilingual' => '中英双语',
    'other' => '其他',
    _ => '中文',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.subtitles_rounded, color: context.palette.brandPrimary),
          const SizedBox(width: 8),
          Expanded(child: Text('字幕 · ${asString(widget.episode['title'])}')),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_busy) const LinearProgressIndicator(minHeight: 2),
              if (_tracks.isEmpty)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Text('还没有字幕。可以上传 VTT/SRT 文件，或填写字幕外链。'),
                )
              else
                for (final track in _tracks)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(
                      Icons.closed_caption_rounded,
                      color: context.palette.brandPrimary,
                    ),
                    title: Text(
                      '${asString(track['label'], _langLabel(asString(track['lang'])))}'
                      '${asBool(track['isDefault']) ? ' · 默认' : ''}',
                    ),
                    subtitle: Text(
                      '${_langLabel(asString(track['lang']))} · ${asString(track['url'])}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      tooltip: '删除字幕',
                      onPressed: _busy ? null : () => _deleteTrack(track),
                      icon: const Icon(Icons.delete_outline_rounded, size: 19),
                    ),
                  ),
              const Divider(height: 24),
              Text('添加字幕', style: theme.textTheme.titleSmall),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _lang,
                      decoration: const InputDecoration(labelText: '语言'),
                      items: const [
                        DropdownMenuItem(value: 'zh', child: Text('中文')),
                        DropdownMenuItem(value: 'en', child: Text('英文')),
                        DropdownMenuItem(
                          value: 'bilingual',
                          child: Text('中英双语'),
                        ),
                        DropdownMenuItem(value: 'other', child: Text('其他')),
                      ],
                      onChanged: _busy
                          ? null
                          : (value) {
                              if (value != null) setState(() => _lang = value);
                            },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _label,
                      decoration: const InputDecoration(labelText: '显示名称（可留空）'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '字幕外链',
                  hintText: 'https://example.com/subtitle.vtt',
                  prefixIcon: Icon(Icons.link_rounded),
                ),
              ),
              CheckboxListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _isDefault,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _isDefault = value ?? false),
                title: const Text('设为默认字幕'),
                controlAffinity: ListTileControlAffinity.leading,
              ),
              if (_error != null) ...[
                SizedBox(height: 6),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.palette.error,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _uploadFile,
                      icon: const Icon(Icons.upload_file_rounded, size: 18),
                      label: const Text('上传 VTT/SRT'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _addLink,
                      icon: const Icon(Icons.add_link_rounded, size: 18),
                      label: const Text('添加外链'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '字幕会以普通文本渲染。支持 WebVTT 和 SRT；外链需要允许浏览器跨域读取。',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, _changed),
          child: const Text('完成'),
        ),
      ],
    );
  }
}

class _EpisodeEditDialog extends StatefulWidget {
  const _EpisodeEditDialog({required this.episode});
  final Map<String, dynamic> episode;

  @override
  State<_EpisodeEditDialog> createState() => _EpisodeEditDialogState();
}

class _EpisodeEditDialogState extends State<_EpisodeEditDialog> {
  late final TextEditingController _title;
  late final TextEditingController _no;
  late final TextEditingController _duration;
  late final TextEditingController _cover;
  late final TextEditingController _mediaUrl;
  late final TextEditingController _introEnd;
  late final TextEditingController _outroStart;
  late String _status;
  late bool _isExternal;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: asString(widget.episode['title']));
    _no = TextEditingController(text: asString(widget.episode['episodeNo']));
    _duration = TextEditingController(
      text: asString(widget.episode['durationSec']),
    );
    _cover = TextEditingController(text: asString(widget.episode['coverUrl']));
    // 回填原有媒体地址，否则编辑外链节目时地址框为空，用户看不见也无法保留原链接。
    _mediaUrl = TextEditingController(text: asString(widget.episode['mediaUrl']));
    _introEnd = TextEditingController(
      text: asString(widget.episode['introEndSec'], '0'),
    );
    _outroStart = TextEditingController(
      text: asString(widget.episode['outroStartSec'], '0'),
    );
    _status = asString(widget.episode['status'], 'active');
    _isExternal = asBool(widget.episode['isExternal']);
  }

  @override
  void dispose() {
    _title.dispose();
    _no.dispose();
    _duration.dispose();
    _cover.dispose();
    _mediaUrl.dispose();
    _introEnd.dispose();
    _outroStart.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) return;
    if (_isExternal &&
        _mediaUrl.text.trim().isNotEmpty &&
        !RegExp(
          r'^https?://',
          caseSensitive: false,
        ).hasMatch(_mediaUrl.text.trim())) {
      showAppSnack(context, '外链地址需要以 http:// 或 https:// 开头', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await (await LocalApp.instance())
          .updateEpisode(asString(widget.episode['id']), {
        'title': _title.text.trim(),
        'episodeNo': int.tryParse(_no.text.trim()),
        'durationSec': int.tryParse(_duration.text.trim()),
        'status': _status,
        'coverUrl': _cover.text.trim(),
        if (_isExternal && _mediaUrl.text.trim().isNotEmpty)
          'mediaUrl': _mediaUrl.text.trim(),
      });
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('编辑节目'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: '标题'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _no,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '集数'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _duration,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '时长（秒）'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _status,
              decoration: const InputDecoration(labelText: '状态'),
              items: const [
                DropdownMenuItem(value: 'active', child: Text('上架')),
                DropdownMenuItem(value: 'archived', child: Text('下架')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _status = value);
              },
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _cover,
              decoration: const InputDecoration(
                labelText: '节目封面地址',
                hintText: '留空时使用内容封面',
              ),
            ),
            if (_isExternal) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _mediaUrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '外链媒体地址',
                  hintText: '留空保持原地址；替换时需以 http(s):// 开头',
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _introEnd,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '片头结束（秒）'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _outroStart,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '片尾开始（秒）'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '片头结束和片尾开始用于一键跳过；0 表示不处理。',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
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
