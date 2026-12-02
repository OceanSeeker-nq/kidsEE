import 'dart:async';

import 'package:flutter/material.dart';

import '../adaptive_overlays.dart';
import '../app_scope.dart';
import '../local/local_app.dart';
import '../models.dart';
import '../motion.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import '../search_history.dart';
import 'content_detail_screen.dart';
import 'tv_keyboard.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    this.initialForm,
    this.initialType,
    this.initialAudioScene,
    this.title,
  });

  final String? initialForm;
  final String? initialType;

  /// 听听场景（morning/bedtime/commute/review）。传入后直接进对应场景。
  final String? initialAudioScene;

  final String? title;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<ContentItem> _items = [];
  List<Level> _levels = [];
  List<Map<String, dynamic>> _categories = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _favoriteOnly = false;
  String? _error;
  String? _type;
  String? _form;
  int? _levelId;
  String? _category;
  String? _audioScene;
  String _query = '';
  int _offset = 0;
  bool _hasMore = false;
  bool _started = false;

  /// 阶段 2.2：搜索历史（本地）
  List<String> _history = [];

  /// 阶段 2.2：结果按类型分 Tab。null = 全部
  String? _resultTab;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType;
    _form = widget.initialForm;
    _audioScene = widget.initialAudioScene;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
      _loadFilters();
      _loadHistory();
    }
  }

  /// 阶段 2.2：读本地搜索历史。
  Future<void> _loadHistory() async {
    final items = await SearchHistory.load();
    if (!mounted) return;
    setState(() => _history = items);
  }

  /// 执行搜索并记入历史。
  Future<void> _submitSearch(String keyword) async {
    final k = keyword.trim();
    setState(() {
      _query = k;
      _resultTab = null;
    });
    _load();
    if (k.isNotEmpty) {
      final next = await SearchHistory.add(k);
      if (!mounted) return;
      setState(() => _history = next);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadFilters() async {
    final state = AppScope.read(context);
    try {
      final levelsFuture = state.loadLevels();
      // 单机：分类直接扫本地 contents 表（带条数）。
      final categoriesFuture = (await LocalApp.instance()).categories();
      final results = await Future.wait<dynamic>([levelsFuture, categoriesFuture]);
      if (!mounted) return;
      setState(() {
        _levels = results[0] as List<Level>;
        final data = results[1] as Map<String, dynamic>;
        _categories = (data['items'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .where((e) => (e['category']?.toString() ?? '').isNotEmpty)
            .toList();
      });
    } catch (_) {}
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
    if (append) {
      setState(() => _loadingMore = true);
    }
    try {
      // 单机：本地内容库，筛选参数语义与后端保持一致（见 LocalApp.contentList）。
      final local = await LocalApp.instance();
      final data = await local.contentList(
        profileId: profile.id,
        type: _type,
        form: _form,
        levelId: _levelId,
        category: _category,
        audioScene: _audioScene,
        q: _query,
        favorite: _favoriteOnly,
        limit: 30,
        offset: append ? _offset : 0,
      );
      if (!mounted) return;
      final fetched = (data['items'] as List? ?? [])
          .map((e) => ContentItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      setState(() {
        _items = append ? [..._items, ...fetched] : fetched;
        _offset = append ? _offset + fetched.length : fetched.length;
        _hasMore = asBool(data['hasMore']);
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

  Future<void> _openTvKeyboard() async {
    final result = await showAppSheet<String?>(
      context: context,
      isScrollControlled: true,
      fallbackTitle: '拼音首字母搜索',
      builder: (sheetContext) {
        var draft = _query;
        return Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '拼音首字母搜索',
                      style: Theme.of(sheetContext).textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('取消'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              StatefulBuilder(
                builder: (context, setSheetState) => TvSearchKeyboard(
                  onChanged: (value) {
                    draft = value;
                    setSheetState(() {});
                  },
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => Navigator.pop(sheetContext, draft),
                  icon: const Icon(Icons.search_rounded, size: 18),
                  label: const Text('搜这个'),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (result == null || !mounted) return;
    _search.text = result;
    await _submitSearch(result);
  }

  /// 阶段 2.2：按 Tab 筛选后的结果。
  /// 搜索时才分 Tab，平时浏览保持原样。
  List<ContentItem> get _visibleItems {
    if (_query.isEmpty || _resultTab == null) return _items;
    return _items.where((c) {
      if (_resultTab == 'video') return c.type == 'video';
      if (_resultTab == 'audio') return c.type == 'audio';
      return true;
    }).toList();
  }

  int _countOf(String type) =>
      _items.where((c) => type == 'all' || c.type == type).length;

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 380), () {
      if (!mounted) return;
      setState(() {
        _query = value.trim();
        _resultTab = null;
      });
      _load();
    });
  }

  void _setType(String? type) {
    setState(() => _type = type);
    _load();
  }

  void _setLevel(int? levelId) {
    setState(() => _levelId = levelId);
    _load();
  }

  void _setCategory(String? category) {
    setState(() => _category = category);
    _load();
  }

  void _setAudioScene(String? scene) {
    setState(() => _audioScene = scene);
    _load();
  }

  void _setFavorite(bool value) {
    setState(() => _favoriteOnly = value);
    _load();
  }

  void _clearFilters() {
    _search.clear();
    setState(() {
      _type = null;
      _form = null;
      _levelId = null;
      _category = null;
      _audioScene = null;
      _query = '';
      _favoriteOnly = false;
    });
    _load();
  }

  Future<void> _open(ContentItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ContentDetailScreen(
          contentId: item.id,
          profileId: AppScope.read(context).activeProfile?.id,
          initial: item,
        ),
      ),
    );
    if (mounted) _load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final r = Responsive.of(context);
    final columns = r.gridColumns;
    return PageFrame(
      padded: false,
      child: RefreshIndicator(
        onRefresh: () => _load(silent: true),
        color: context.palette.success,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(r.pagePadding, 20, r.pagePadding, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('发现好内容', style: theme.textTheme.displaySmall),
                              const SizedBox(height: 5),
                              Text(
                                '按 ${state.activeProfile?.name ?? '孩子'} 的当前级别排序，也可以自己探索',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        Pill(
                          label: '${state.activeProfile?.levelCode ?? ''} ${state.home?.level.name ?? ''}'.trim(),
                          icon: Icons.stairs_rounded,
                          color: context.palette.brandPrimary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    SoftCard(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          // TV 模式：遥控器上弹系统软键盘极难用，
                          // 换成拼音首字母九宫格（C5）。
                          if (state.useTvLayout)
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _query.isEmpty ? '搜索动画、儿歌、故事…' : '搜索：$_query',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodyMedium?.copyWith(
                                          color: _query.isEmpty
                                              ? context.palette.textSecondary
                                              : context.palette.textPrimary,
                                          fontWeight: _query.isEmpty ? FontWeight.w400 : FontWeight.w800,
                                        ),
                                      ),
                                      if (_query.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        TextButton.icon(
                                          onPressed: () {
                                            setState(() => _query = '');
                                            _load();
                                          },
                                          icon: const Icon(Icons.close_rounded, size: 16),
                                          label: const Text('清空搜索'),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                FilledButton.icon(
                                  onPressed: _openTvKeyboard,
                                  icon: const Icon(Icons.keyboard_rounded, size: 18),
                                  label: const Text('搜索'),
                                ),
                              ],
                            )
                          else
                            TextField(
                              controller: _search,
                              textInputAction: TextInputAction.search,
                              onChanged: _onSearchChanged,
                              onSubmitted: (value) {
                                _submitSearch(value);
                              },
                              decoration: InputDecoration(
                                hintText: '搜索动画、儿歌、故事…',
                                prefixIcon: const Icon(Icons.search_rounded),
                                suffixIcon: _query.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: '清空',
                                        onPressed: () {
                                          _search.clear();
                                          setState(() => _query = '');
                                          _load();
                                        },
                                        icon: const Icon(Icons.close_rounded),
                                      ),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                            ),
                          // 阶段 2.2：搜索历史（无搜索词且有历史时显示）
                          if (_query.isEmpty && _history.isNotEmpty) ...[
                            const Divider(height: 14),
                            Row(
                              children: [
                                Icon(
                                  Icons.history_rounded,
                                  size: 15,
                                  color: context.palette.textSecondary,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: SizedBox(
                                    height: 32,
                                    child: ListView(
                                      scrollDirection: Axis.horizontal,
                                      children: [
                                        for (final h in _history)
                                          Padding(
                                            padding: const EdgeInsets.only(right: 6),
                                            // 搜索历史标签：读屏只说「搜索 佩奇」，
                                            // 看不出这是一个可复用的搜索词。
                                            child: Semantics(
                                              container: true,
                                              button: true,
                                              label: '搜索 $h',
                                              onTap: () {
                                                _search.text = h;
                                                _submitSearch(h);
                                              },
                                              excludeSemantics: true,
                                              child: GestureDetector(
                                                onTap: () {
                                                  _search.text = h;
                                                  _submitSearch(h);
                                                },
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(
                                                    horizontal: 11,
                                                    vertical: 5,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: context.palette.surfaceSecondary,
                                                    borderRadius: BorderRadius.circular(99),
                                                    border: Border.all(
                                                      color: context.palette.borderDefault,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    h,
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: context.palette.textSecondary,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                InkResponse(
                                  onTap: () async {
                                    final ok = await showConfirmDialog(
                                      context,
                                      title: '清空搜索历史？',
                                      message: '会删除全部搜索记录，不影响收藏和内容。',
                                      confirmLabel: '清空',
                                      dangerous: true,
                                    );
                                    if (!ok || !mounted) return;
                                    await SearchHistory.clear();
                                    if (!mounted) return;
                                    setState(() => _history = []);
                                    showAppSnack(context, '搜索历史已清空');
                                  },
                                  radius: 16,
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: Icon(
                                      Icons.delete_sweep_outlined,
                                      size: 16,
                                      color: context.palette.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          const Divider(height: 14),
                          SizedBox(
                            height: 38,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              children: [
                                _FilterChip(
                                  label: '全部',
                                  selected: _type == null && !_favoriteOnly,
                                  onTap: () {
                                    if (_favoriteOnly) _setFavorite(false);
                                    _setType(null);
                                  },
                                ),
                                const SizedBox(width: 7),
                                _FilterChip(
                                  label: '动画',
                                  icon: Icons.ondemand_video_rounded,
                                  selected: _type == 'video',
                                  onTap: () {
                                    if (_favoriteOnly) _setFavorite(false);
                                    _setType('video');
                                  },
                                ),
                                const SizedBox(width: 7),
                                _FilterChip(
                                  label: '音频',
                                  icon: Icons.headphones_rounded,
                                  selected: _type == 'audio',
                                  onTap: () {
                                    if (_favoriteOnly) _setFavorite(false);
                                    _setType('audio');
                                  },
                                ),
                                const SizedBox(width: 7),
                                _FilterChip(
                                  label: '我的收藏',
                                  icon: Icons.favorite_rounded,
                                  selected: _favoriteOnly,
                                  onTap: () => _setFavorite(true),
                                ),
                                const SizedBox(width: 7),
                                _LevelFilter(
                                  levels: _levels,
                                  selectedId: _levelId,
                                  currentId: state.activeProfile?.currentLevelId,
                                  onSelected: _setLevel,
                                ),
                                if (_categories.isNotEmpty) ...[
                                  const SizedBox(width: 7),
                                  _CategoryFilter(
                                    categories: _categories,
                                    selected: _category,
                                    onSelected: _setCategory,
                                  ),
                                ],
                                if (_type != null || _levelId != null || _category != null || _audioScene != null || _favoriteOnly || _query.isNotEmpty) ...[
                                  const SizedBox(width: 7),
                                  TextButton.icon(
                                    onPressed: _clearFilters,
                                    icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
                                    label: const Text('重置'),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          // 听听场景：只在音频内容下出现，避免在动画列表里干扰。
                          if (_type == 'audio') ...[
                            const Divider(height: 14),
                            SizedBox(
                              height: 38,
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                children: [
                                  _FilterChip(
                                    label: '全部场景',
                                    icon: Icons.headphones_rounded,
                                    selected: _audioScene == null,
                                    onTap: () => _setAudioScene(null),
                                  ),
                                  for (final scene in audioSceneOptions) ...[
                                    const SizedBox(width: 7),
                                    _FilterChip(
                                      label: scene.label,
                                      icon: scene.icon,
                                      selected: _audioScene == scene.code,
                                      onTap: () => _setAudioScene(scene.code),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Text(
                          _favoriteOnly ? '我的收藏' : (widget.title ?? '内容库'),
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _loading ? '' : '共 ${_items.length}${_hasMore ? '+' : ''} 个',
                          style: theme.textTheme.labelSmall,
                        ),
                        const Spacer(),
                        if (_loading)
                          const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                      ],
                    ),
                    // 阶段 2.2：搜索结果分 Tab（只在搜索时出现）
                    if (_query.isNotEmpty && _items.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: [
                          _FilterChip(
                            label: '全部 ${_countOf('all')}',
                            selected: _resultTab == null,
                            onTap: () => setState(() => _resultTab = null),
                          ),
                          if (_countOf('video') > 0)
                            _FilterChip(
                              label: '动画 ${_countOf('video')}',
                              icon: Icons.ondemand_video_rounded,
                              selected: _resultTab == 'video',
                              onTap: () => setState(() => _resultTab = 'video'),
                            ),
                          if (_countOf('audio') > 0)
                            _FilterChip(
                              label: '音频 ${_countOf('audio')}',
                              icon: Icons.headphones_rounded,
                              selected: _resultTab == 'audio',
                              onTap: () => setState(() => _resultTab = 'audio'),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
            if (_error != null && _items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: ErrorView(message: _error!, onRetry: _load),
              )
            else if (_loading && _items.isEmpty)
              const SliverFillRemaining(hasScrollBody: false, child: LoadingView(message: '正在翻找内容库…'))
            else if (_items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  title: _favoriteOnly ? '还没有收藏' : '没有找到内容',
                  message: _favoriteOnly
                      ? '在内容详情里点一下爱心，就会出现在这里。'
                      : '试试换一个关键词或级别，家长也可以上传新的内容。',
                  icon: _favoriteOnly ? Icons.favorite_border_rounded : Icons.search_off_rounded,
                  action: FilledButton(onPressed: _clearFilters, child: const Text('重置筛选')),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(r.pagePadding, 0, r.pagePadding, 12),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 14,
                    childAspectRatio: 0.78,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => ContentGridCard(
                      item: _visibleItems[index],
                      onTap: () => _open(_visibleItems[index]),
                    ),
                    childCount: _visibleItems.length,
                  ),
                ),
              ),
            if (_items.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 30),
                  child: Center(
                    child: _hasMore
                        ? OutlinedButton.icon(
                            onPressed: _loadingMore ? null : () => _load(append: true),
                            icon: _loadingMore
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.expand_more_rounded, size: 19),
                            label: Text(_loadingMore ? '正在加载' : '加载更多'),
                          )
                        : Text('已经看到全部内容啦', style: theme.textTheme.labelSmall),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 听听场景选项。后端 `AUDIO_SCENES` 与之对应，
/// 只作为前端展示与筛选入口，新增场景需两边同步。
const List<AudioSceneOption> audioSceneOptions = [
  AudioSceneOption('morning', '叫早', Icons.wb_sunny_rounded),
  AudioSceneOption('bedtime', '哄睡', Icons.nightlight_round),
  AudioSceneOption('commute', '路上', Icons.directions_car_rounded),
  AudioSceneOption('review', '复习', Icons.replay_rounded),
];

class AudioSceneOption {
  const AudioSceneOption(this.code, this.label, this.icon);
  final String code;
  final String label;
  final IconData icon;
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TvFocus(
      borderRadius: 99,
      onTap: onTap,
      child: AnimatedContainer(
        // 筛选胶囊选中态切换（底色/描边）。减少动效时零时长、即时生效。
        duration: context.motion.micro,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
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
            if (icon != null) ...[
              Icon(icon, size: 15, color: selected ? p.brandPrimary : p.textSecondary),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? p.brandPrimary : p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LevelFilter extends StatelessWidget {
  const _LevelFilter({
    required this.levels,
    required this.selectedId,
    required this.currentId,
    required this.onSelected,
  });

  final List<Level> levels;
  final int? selectedId;
  final int? currentId;
  final ValueChanged<int?> onSelected;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    var label = selectedId == null ? '全部级别' : 'P$selectedId';
    if (selectedId != null) {
      for (final level in levels) {
        if (level.id == selectedId) {
          label = level.code;
          break;
        }
      }
    }
    return PopupMenuButton<int?>(
      tooltip: '按级别筛选',
      onSelected: onSelected,
      itemBuilder: (context) => [
        const PopupMenuItem<int?>(value: null, child: Text('全部级别')),
        for (final level in levels)
          PopupMenuItem<int?>(
            value: level.id,
            child: Row(
              children: [
                Text(level.code, style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(width: 8),
                Expanded(child: Text(level.name)),
                if (level.id == currentId)
                  Pill(label: '当前', color: context.palette.success, compact: true),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: selectedId != null ? p.brandSubtle : p.surfacePrimary,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selectedId != null
                ? p.success.withValues(alpha: 0.45)
                : p.borderDefault,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.stairs_rounded,
              size: 15,
              color: selectedId != null ? p.brandPrimary : p.textSecondary,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selectedId != null ? FontWeight.w800 : FontWeight.w600,
                color: selectedId != null ? p.brandPrimary : p.textSecondary,
              ),
            ),
            Icon(Icons.arrow_drop_down_rounded, size: 18, color: p.textSecondary),
          ],
        ),
      ),
    );
  }
}

class _CategoryFilter extends StatelessWidget {
  const _CategoryFilter({required this.categories, required this.selected, required this.onSelected});
  final List<Map<String, dynamic>> categories;
  final String? selected;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unique = <String>[];
    for (final row in categories) {
      final value = row['category']?.toString() ?? '';
      if (value.isNotEmpty && !unique.contains(value)) unique.add(value);
    }
    return PopupMenuButton<String?>(
      tooltip: '按主题筛选',
      onSelected: onSelected,
      itemBuilder: (context) => [
        const PopupMenuItem<String?>(value: null, child: Text('全部主题')),
        ...unique.map((c) => PopupMenuItem<String?>(value: c, child: Text(c))),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: selected != null ? p.brandSubtle : p.surfacePrimary,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected != null
                ? p.success.withValues(alpha: 0.45)
                : p.borderDefault,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.sell_outlined,
              size: 15,
              color: selected != null ? p.brandPrimary : p.textSecondary,
            ),
            const SizedBox(width: 5),
            Text(
              selected ?? '全部主题',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected != null ? FontWeight.w800 : FontWeight.w600,
                color: selected != null ? p.brandPrimary : p.textSecondary,
              ),
            ),
            Icon(Icons.arrow_drop_down_rounded, size: 18, color: p.textSecondary),
          ],
        ),
      ),
    );
  }
}

class ContentGridCard extends StatelessWidget {
  const ContentGridCard({super.key, required this.item, required this.onTap});
  final ContentItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return TvFocus(
      borderRadius: 20,
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: p.surfacePrimary,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: p.borderDefault.withValues(alpha: p.isDark ? 1 : 0.85),
          ),
          boxShadow: [
            BoxShadow(
              color: p.isDark
                  ? const Color(0x33000000)
                  : context.palette.textPrimary.withValues(alpha: 0.04),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  NetworkCover(url: item.coverUrl, radius: 0, icon: mediaIcon(item.type)),
                  Positioned(
                    left: 9,
                    top: 9,
                    child: Pill(
                      label: item.levelCode,
                      color: p.brandPrimary,
                      // 封面上的浮标：底必须是「不透明表面色」，否则深色下白底。
                      background: p.surfaceRaised.withValues(alpha: 0.9),
                      compact: true,
                    ),
                  ),
                  Positioned(
                    right: 9,
                    top: 9,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.35),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        item.favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                        size: 14,
                        // 这里是叠在封面图上的「深色遮罩小圆」上的图标，
                        // 底色永远是半透黑（图片内容，不跟主题），所以保持白色。
                        color: item.favorite ? p.error : Colors.white,
                      ),
                    ),
                  ),
                  Positioned(
                    left: 9,
                    bottom: 9,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.42),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Icon(mediaIcon(item.type), size: 12, color: Colors.white),
                          const SizedBox(width: 4),
                          Text(
                            item.isVideo ? '动画' : '音频',
                            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 10, 11, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.subtitle.isNotEmpty ? item.subtitle : '${item.episodeCount} 集',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Pill(
                        label: item.isCore ? '核心' : '拓展',
                        color: item.isCore
                            ? p.brandPrimary
                            : p.categoryPurple,
                        background: (item.isCore
                                ? (p.isDark ? p.success : AppColors.lime)
                                : p.categoryPurple)
                            .withValues(alpha: 0.14),
                        compact: true,
                      ),
                      const Spacer(),
                      if (item.viewCount > 0)
                        Text('已学 ${item.viewCount}', style: theme.textTheme.labelSmall),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
