import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../adaptive_overlays.dart';
import '../app_scope.dart';
import '../errors.dart';
import '../local/local_app.dart';
import '../local/local_mode.dart';
import '../models.dart';
import '../motion.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';

/* -------------------------------------------------------------------------- */
/* Plan templates                                                             */
/* -------------------------------------------------------------------------- */

class ParentPlanScreen extends StatefulWidget {
  const ParentPlanScreen({super.key, this.embedded = false});
  final bool embedded;

  @override
  State<ParentPlanScreen> createState() => _ParentPlanScreenState();
}

class _ParentPlanScreenState extends State<ParentPlanScreen> {
  List<Level> _levels = [];
  final Map<int, List<Map<String, dynamic>>> _templates = {};
  int _levelId = 1;
  String _templateName = '';
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;
  String? _error;
  bool _started = false;
  bool _levelInitialized = false;

  Level? get _level {
    for (final level in _levels) {
      if (level.id == _levelId) return level;
    }
    return null;
  }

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
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final levels = await state.loadLevels();
      final byLevel = <int, List<Map<String, dynamic>>>{};
      final names = <int, String>{};
      // 单机：模板存在 `app_settings['template_<levelId>']`。
      // 那里只是 items 数组（没有 name 字段），名字由级别代号推导。
      {
        final templates = await (await localApp(context)).settings.templates();
        for (final raw in (templates['items'] as List? ?? [])) {
          final item = Map<String, dynamic>.from(raw as Map);
          final levelId = asInt(item['levelId']);
          final rows = (item['items'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          if (rows.isEmpty) continue;
          byLevel[levelId] = rows;
          names[levelId] = '${asString(item['levelCode'], 'P$levelId')} 每日计划';
        }
      }
      if (!mounted) return;
      if (!_levelInitialized) {
        _levelInitialized = true;
        final preferred =
            state.activeProfile?.currentLevelId ??
            (state.profiles.isNotEmpty
                ? state.profiles.first.currentLevelId
                : 1);
        if (levels.any((level) => level.id == preferred)) _levelId = preferred;
      }
      setState(() {
        _levels = levels;
        _templates
          ..clear()
          ..addAll(byLevel);
        _templateName = names[_levelId] ?? '';
        _items = _copyItems(byLevel[_levelId] ?? []);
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

  List<Map<String, dynamic>> _copyItems(List<Map<String, dynamic>> source) {
    if (source.isEmpty) {
      return [
        {
          'mediaType': 'video',
          'role': 'core',
          'required': true,
          'count': 1,
          'targetMin': 10,
        },
        {
          'mediaType': 'audio',
          'role': 'core',
          'required': false,
          'count': 1,
          'targetMin': 10,
        },
      ];
    }
    return source
        .map(
          (e) => {
            'mediaType': asString(e['mediaType'], 'video'),
            'role': asString(e['role'], 'core'),
            'required': asBool(e['required'], true),
            'count': asInt(e['count'], 1),
            'targetMin': asInt(e['targetMin'], 10),
          },
        )
        .toList();
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty) return true;
    return showConfirmDialog(
      context,
      title: '放弃未保存的修改？',
      message: '切换级别会载入该级别的计划模板，当前修改不会保存。',
      confirmLabel: '放弃修改',
    );
  }

  Future<void> _selectLevel(int id) async {
    if (id == _levelId) return;
    if (!await _confirmDiscard()) return;
    if (!mounted) return;
    final template = _templates[id];
    setState(() {
      _levelId = id;
      _templateName = '';
      _items = _copyItems(template ?? []);
      _dirty = false;
    });
  }

  void _addItem() {
    setState(() {
      _items.add({
        'mediaType': 'video',
        'role': 'core',
        'required': true,
        'count': 1,
        'targetMin': 10,
      });
      _dirty = true;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_items.isEmpty) {
      showAppSnack(context, '至少保留一个计划项', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final name = _templateName.isEmpty
          ? '${_level?.code ?? 'P$_levelId'} 每日计划'
          : _templateName;
      // 单机：模板只存 items，名字由级别代号推导（见 _load）。
      await (await localApp(context)).settings.updateTemplate(_levelId, {
        'name': name,
        'items': _items,
      });
      if (!mounted) return;
      _templates[_levelId] = _items
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _templateName = name;
      setState(() => _dirty = false);
      showAppSnack(context, '计划模板已保存，从现在起生成的新计划会使用它');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = Responsive.of(context);
    final content = ListView(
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
                  Text('每日计划模板', style: theme.textTheme.displaySmall),
                  const SizedBox(height: 4),
                  Text(
                    '每个级别有独立的每日任务结构。修改只影响之后生成的计划，不改写历史。',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            AsyncActionButton(
              label: '保存模板',
              icon: Icons.save_rounded,
              onPressed: _loading || _saving ? null : _save,
            ),
          ],
        ),
        const SizedBox(height: 16),
        SoftCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('选择级别', style: theme.textTheme.labelMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (_levels.isEmpty)
                    for (var i = 1; i <= 24; i++)
                      ChoiceChip(
                        label: Text('P$i'),
                        selected: _levelId == i,
                        onSelected: (_) => _selectLevel(i),
                      )
                  else
                    for (final level in _levels)
                      ChoiceChip(
                        label: Text(level.code),
                        selected: _levelId == level.id,
                        onSelected: (_) => _selectLevel(level.id),
                      ),
                ],
              ),
              if (_level != null) ...[
                SizedBox(height: 10),
                Text(
                  '${_level!.name} · ${_level!.ageRange} · 每日参考 视频 ${_level!.targetVideoMin} 分钟 / 音频 ${_level!.targetAudioMin} 分钟 · 当前有 ${_level!.contentCount} 条可用内容',
                  style: theme.textTheme.labelSmall,
                ),
                if (_level!.contentCount == 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '这个级别还没有已上架内容。生成计划时会从其他级别借用相近内容；建议先在内容库补充本级别资源。',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: context.palette.dataGoldStrong,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_loading)
          const SoftCard(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 70),
              child: LoadingView(message: '正在读取计划模板…'),
            ),
          )
        else if (_error != null)
          SoftCard(
            child: ErrorView(message: _error!, onRetry: _load),
          )
        else ...[
          SoftCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(
                  title: '计划结构',
                  subtitle: '决定每天生成几个必做/拓展任务，以及每个任务的目标时长',
                  icon: Icons.event_note_rounded,
                  action: TextButton.icon(
                    onPressed: _addItem,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('添加一项'),
                  ),
                ),
                const SizedBox(height: 14),
                for (var i = 0; i < _items.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _PlanItemEditor(
                      index: i,
                      item: _items[i],
                      onChanged: () => setState(() => _dirty = true),
                      onRemove: () {
                        setState(() {
                          _items.removeAt(i);
                          _dirty = true;
                        });
                      },
                    ),
                  ),
                SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 17,
                      color: context.palette.textSecondary,
                    ),
                    SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '视频任务通常按动画实际时长完成；音频任务按目标分钟数取较小值。必做任务全部完成后，当天计划才算完成。',
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(height: 14),
          SoftCard(
            color: context.palette.brandSubtle,
            border: Border.all(color: context.palette.success.withValues(alpha: 0.35)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      color: context.palette.brandPrimary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Text('生成逻辑', style: theme.textTheme.titleSmall),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '服务端按级别、内容角色、最近 7 天是否出现过、距离目标时长等因素评分，优先选当前级别、未重复的核心内容。切换孩子级别后，第二天会自动使用新级别的模板。',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ],
    );

    if (widget.embedded) return PageFrame(padded: false, child: content);
    return Scaffold(body: PageFrame(child: content));
  }
}

class _PlanItemEditor extends StatelessWidget {
  const _PlanItemEditor({
    required this.index,
    required this.item,
    required this.onChanged,
    required this.onRemove,
  });

  final int index;
  final Map<String, dynamic> item;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mediaType = asString(item['mediaType'], 'video');
    final role = asString(item['role'], 'core');
    final targetMin = asInt(item['targetMin'], 10);
    final targetOptions = <int>{
      5,
      10,
      15,
      20,
      25,
      30,
      40,
      45,
      60,
      targetMin,
    }.toList()..sort();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.palette.surfaceSecondary,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.palette.borderDefault),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: mediaColor(mediaType).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  mediaIcon(mediaType),
                  size: 16,
                  color: context.palette.textPrimary,
                ),
              ),
              SizedBox(width: 8),
              Text('计划项 ${index + 1}', style: theme.textTheme.titleSmall),
              Spacer(),
              IconButton(
                tooltip: '删除这一项',
                onPressed: onRemove,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: context.palette.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 620;
              final fields = [
                DropdownButtonFormField<String>(
                  initialValue: mediaType,
                  decoration: const InputDecoration(labelText: '媒体'),
                  items: const [
                    DropdownMenuItem(value: 'video', child: Text('视频')),
                    DropdownMenuItem(value: 'audio', child: Text('音频')),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    item['mediaType'] = value;
                    onChanged();
                  },
                ),
                DropdownButtonFormField<String>(
                  initialValue: role,
                  decoration: const InputDecoration(labelText: '角色'),
                  items: const [
                    DropdownMenuItem(value: 'core', child: Text('核心')),
                    DropdownMenuItem(value: 'expand', child: Text('拓展')),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    item['role'] = value;
                    onChanged();
                  },
                ),
                DropdownButtonFormField<int>(
                  initialValue: asInt(item['count'], 1).clamp(1, 3),
                  decoration: const InputDecoration(labelText: '数量'),
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('1 个')),
                    DropdownMenuItem(value: 2, child: Text('2 个')),
                    DropdownMenuItem(value: 3, child: Text('3 个')),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    item['count'] = value;
                    onChanged();
                  },
                ),
                DropdownButtonFormField<int>(
                  initialValue: targetMin,
                  decoration: const InputDecoration(labelText: '目标时长'),
                  items: [
                    for (final minutes in targetOptions)
                      DropdownMenuItem(
                        value: minutes,
                        child: Text('$minutes 分钟'),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    item['targetMin'] = value;
                    onChanged();
                  },
                ),
              ];
              if (wide) {
                return Row(
                  children: [
                    for (var i = 0; i < fields.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(child: fields[i]),
                    ],
                  ],
                );
              }
              return Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: fields[0]),
                      const SizedBox(width: 8),
                      Expanded(child: fields[1]),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: fields[2]),
                      const SizedBox(width: 8),
                      Expanded(child: fields[3]),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 6),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: asBool(item['required'], true),
            onChanged: (value) {
              item['required'] = value;
              onChanged();
            },
            title: const Text('必做任务'),
            subtitle: const Text('必做任务全部完成，才算完成当天计划'),
          ),
        ],
      ),
    );
  }
}

/* -------------------------------------------------------------------------- */
/* Settings                                                                   */
/* -------------------------------------------------------------------------- */

class ParentSettingsScreen extends StatefulWidget {
  const ParentSettingsScreen({
    super.key,
    this.embedded = false,
    this.active = true,
  });
  final bool embedded;
  final bool active;

  @override
  State<ParentSettingsScreen> createState() => _ParentSettingsScreenState();
}

class _ParentSettingsScreenState extends State<ParentSettingsScreen> {
  final _familyName = TextEditingController();
  final _videoDaily = TextEditingController();
  final _videoSession = TextEditingController();
  final _audioDaily = TextEditingController();
  final _audioSession = TextEditingController();
  final _quietStart = TextEditingController();
  final _quietEnd = TextEditingController();
  final _weekdayStart = TextEditingController();
  final _weekdayEnd = TextEditingController();
  final _weekendStart = TextEditingController();
  final _weekendEnd = TextEditingController();
  bool _useSplitQuiet = false;
  String _lockMode = 'hard';

  Map<String, dynamic> _settings = {};
  QuotaPair? _quota;
  String? _childId;
  Map<String, dynamic> _profileSettings = {};
  List<Map<String, dynamic>> _restrictions = [];
  List<PlaylistSummary> _playlists = [];
  bool _childExtrasLoading = false;
  bool _savingProfileSettings = false;
  bool _exporting = false;
  bool _importing = false;
  bool _requireVideo = false;
  bool _requireAudio = false;
  bool _freeVideo = true;
  bool _freeAudio = true;
  bool _loading = true;
  bool _quotaLoading = false;
  bool _savingFamily = false;
  bool _savingQuota = false;
  bool _savingWeeklyGoal = false;
  String? _error;
  bool _started = false;
  int _group = 0;

  // 由 build 构建，供 _groupBody 按分组取用。
  Widget? _familyCard;
  Widget? _rulesCard;
  Widget? _childrenCard;
  Widget? _stagesCard;
  Widget? _limitsCard;
  Widget? _playbackCard;
  Widget? _playerCard;
  Widget? _notifyCard;
  Widget? _restrictionsCard;
  Widget? _accountCard;
  Widget? _dataCard;
  Widget? _aboutCard;

  /// 与原版家长设置体系一致的八个分组。
  static const _settingsGroups = [
    (Icons.lock_outline_rounded, '模式与解锁'),
    (Icons.translate_rounded, '语言环境'),
    (Icons.play_circle_outline_rounded, '播放'),
    (Icons.timer_outlined, '时长管控'),
    (Icons.stairs_rounded, '成长设置'),
    (Icons.family_restroom_rounded, '家庭与孩子'),
    (Icons.notifications_none_rounded, '通知'),
    (Icons.settings_outlined, '设备与数据'),
  ];

  Profile? get _child {
    final state = AppScope.of(context);
    for (final profile in state.profiles) {
      if (profile.id == _childId) return profile;
    }
    return state.profiles.isEmpty ? null : state.profiles.first;
  }

  @override
  void initState() {
    super.initState();
    _quietStart.text = '21:00';
    _quietEnd.text = '07:00';
    _weekdayStart.text = '21:00';
    _weekdayEnd.text = '07:00';
    _weekendStart.text = '22:30';
    _weekendEnd.text = '07:30';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant ParentSettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      final childId = _childId;
      if (childId != null) _loadChildExtras(childId);
    }
  }

  @override
  void dispose() {
    _familyName.dispose();
    _videoDaily.dispose();
    _videoSession.dispose();
    _audioDaily.dispose();
    _audioSession.dispose();
    _quietStart.dispose();
    _quietEnd.dispose();
    _weekdayStart.dispose();
    _weekdayEnd.dispose();
    _weekendStart.dispose();
    _weekendEnd.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // 单机版没有多设备登记（没有 users / devices 表），也不再需要配对码，
      // 所以这里只取家庭设置本身，不再拉 devices。
      final data = await (await localApp(context)).settings.settings();
      final settings = Map<String, dynamic>.from(
        data['settings'] as Map? ?? {},
      );
      if (!mounted) return;
      setState(() {
        _settings = settings;
        if (_childId == null || !state.profiles.any((p) => p.id == _childId)) {
          _childId = state.profiles.isNotEmpty ? state.profiles.first.id : null;
        }
        _familyName.text = asString(state.family?['name'], '我的家庭');
        _loading = false;
      });
      if (_childId != null) {
        await _loadQuota(_childId!);
        await _loadChildExtras(_childId!);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(error);
      });
    }
  }

  Future<void> _loadChildExtras(String profileId) async {
    setState(() => _childExtrasLoading = true);
    try {
      final local = (await localApp(context)).settings;
      final results = await Future.wait<Map<String, dynamic>>([
        local.profileSettings(profileId),
        local.restrictions(profileId),
        (await LocalApp.instance()).playlists.list().then(
              (items) => <String, dynamic>{'items': items},
            ),
      ]);
      if (!mounted || _childId != profileId) return;
      setState(() {
        _profileSettings = Map<String, dynamic>.from(
          results[0]['settings'] as Map? ?? {},
        );
        _restrictions = (results[1]['items'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _playlists = (results[2]['items'] as List? ?? [])
            .map(
              (e) =>
                  PlaylistSummary.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList();
        _childExtrasLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _childExtrasLoading = false);
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  /* ---------------- 单机配额（quota）适配 ------------------------------ */

  /// 读当前配额快照（后端 `GET /profiles/:id/quota` 的等价物）。
  ///
  /// 单机没有 `quota_rules` 表，配额规则存在孩子的 `profile_settings` 里
  /// （`video_daily_sec` / `lock_mode` …，见 `PlanRepo._quota`），
  /// 这里用本地同一套口径拼出 `QuotaPair` 需要的形状。
  Future<QuotaPair> _localQuotaPair(String profileId) async {
    final local = await localApp(context);
    final raw = await local.plans.homeQuota(profileId);
    Map<String, dynamic> one(String key) {
      final value = raw[key];
      return value is Map
          ? Map<String, dynamic>.from(value)
          : <String, dynamic>{};
    }

    // 日期以视频配额里的 `date` 为准（两份快照同一天）。
    return QuotaPair.fromJson(<String, dynamic>{
      'video': one('video'),
      'audio': one('audio'),
      'date': '${one('video')['date'] ?? ''}',
    });
  }

  /// 保存配额（后端 `PUT /profiles/:id/quota` 的等价物）。
  ///
  /// 单机把规则写到孩子的 `profile_settings`（秒）而不是 `quota_rules`，
  /// 键名与 `PlanRepo._quota` 读取的一致。
  Future<QuotaPair> _localUpdateQuota(
    String profileId,
    Map<String, dynamic> body,
  ) async {
    final app = await localApp(context);
    final changes = <String, dynamic>{};

    void apply(String mediaType, Map<String, dynamic> incoming) {
      final dailyMin = incoming['dailyMin'];
      if (dailyMin != null) {
        final n = int.tryParse('$dailyMin');
        if (n != null) changes['${mediaType}_daily_sec'] = n * 60;
      }
      final sessionMin = incoming['sessionMin'];
      if (sessionMin != null) {
        final n = int.tryParse('$sessionMin');
        if (n != null) changes['${mediaType}_session_sec'] = n * 60;
      }
      if (incoming.containsKey('requireTasksFirst')) {
        changes['require_tasks_first'] = incoming['requireTasksFirst'] == true ? '1' : '0';
      }
      if (incoming.containsKey('freePlayEnabled')) {
        changes['free_play_enabled'] = incoming['freePlayEnabled'] == true ? '1' : '0';
      }
    }

    final video = body['video'];
    if (video is Map) apply('video', Map<String, dynamic>.from(video));
    final audio = body['audio'];
    if (audio is Map) apply('audio', Map<String, dynamic>.from(audio));

    // 休息时段和锁定时段由视频规则统一控制（与后端一致）。
    if (video is Map) {
      final v = Map<String, dynamic>.from(video);
      if (v.containsKey('quietStart')) {
        changes['quiet_start'] = v['quietStart'] == null ? '' : '${v['quietStart']}';
      }
      if (v.containsKey('quietEnd')) {
        changes['quiet_end'] = v['quietEnd'] == null ? '' : '${v['quietEnd']}';
      }
      if (v['lockMode'] == 'hard' || v['lockMode'] == 'finish_episode') {
        changes['lock_mode'] = '${v['lockMode']}';
      }
      // 单机暂不支持「工作日/周末分开的休息时段」，这两套字段直接忽略。
    }

    if (changes.isNotEmpty) {
      await app.settings.updateProfileSettings(profileId, changes);
    }
    return _localQuotaPair(profileId);
  }

  Future<void> _loadQuota(String profileId) async {
    setState(() => _quotaLoading = true);
    try {
      final pair = await _localQuotaPair(profileId);
      if (!mounted || _childId != profileId) return;
      setState(() {
        _quota = pair;
        _videoDaily.text = '${pair.video.dailyMin}';
        _videoSession.text = '${pair.video.sessionSec ~/ 60}';
        _audioDaily.text = '${pair.audio.dailyMin}';
        _audioSession.text = '${pair.audio.sessionSec ~/ 60}';
        _quietStart.text = pair.video.quietStart ?? '21:00';
        _quietEnd.text = pair.video.quietEnd ?? '07:00';
        final wds = pair.video.weekdayQuietStart ?? '';
        final wde = pair.video.weekdayQuietEnd ?? '';
        final wes = pair.video.weekendQuietStart ?? '';
        final wee = pair.video.weekendQuietEnd ?? '';
        _useSplitQuiet = wds.isNotEmpty || wes.isNotEmpty;
        _lockMode = pair.video.lockMode;
        _weekdayStart.text = wds.isNotEmpty ? wds : (_quietStart.text);
        _weekdayEnd.text = wde.isNotEmpty ? wde : (_quietEnd.text);
        _weekendStart.text = wes.isNotEmpty ? wes : (_quietStart.text);
        _weekendEnd.text = wee.isNotEmpty ? wee : (_quietEnd.text);
        _requireVideo = pair.video.requireTasksFirst;
        _requireAudio = pair.audio.requireTasksFirst;
        _freeVideo = pair.video.freePlayEnabled;
        _freeAudio = pair.audio.freePlayEnabled;
        _quotaLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _quotaLoading = false);
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  bool _flagValue(dynamic value) =>
      value == true ||
      value == 1 ||
      value == '1' ||
      value == 'true' ||
      value == 'on';

  bool _profileFlag(String key) => _flagValue(_profileSettings[key]);

  static const _stageOptions = [
    ('watch', '看动画', '每天一集核心动画，看满 80% 算完成', Icons.smart_display_rounded),
    ('listen', '听音频', '熏听、儿歌或故事，和视频额度分开计', Icons.headphones_rounded),
    ('word', '词汇练习', '每天 5 个词，优先安排到期复习的词', Icons.abc_rounded),
    ('speak', '开口挑战', '跟读一个词或句子，录音自动打分', Icons.mic_rounded),
  ];

  List<String> get _enabledStages {
    final raw = _profileSettings['daily_stages'];
    if (raw == null || '$raw'.isEmpty) {
      return _stageOptions.map((s) => s.$1).toList();
    }
    try {
      final parsed = raw is String ? (jsonDecode(raw) as List) : (raw as List);
      return parsed.map((e) => '$e').toList();
    } catch (_) {
      return _stageOptions.map((s) => s.$1).toList();
    }
  }

  Future<void> _toggleStage(String stage, bool enabled) async {
    final next = [..._enabledStages];
    if (enabled) {
      if (!next.contains(stage)) next.add(stage);
    } else {
      next.remove(stage);
      // 至少保留一个环节
      if (next.isEmpty) {
        showAppSnack(context, '至少要保留一个环节', error: true);
        return;
      }
    }
    await _updateProfileSettings({'daily_stages': jsonEncode(next)});
  }

  bool _profileDefaultOn(String key) =>
      _profileSettings[key] == null ? true : _flagValue(_profileSettings[key]);

  String _profileSubtitleLang() {
    final value = '${_profileSettings['subtitle_lang'] ?? ''}';
    return const ['zh', 'en', 'bilingual'].contains(value) ? value : '';
  }

  double _profileSpeed() {
    final parsed = double.tryParse(
      '${_profileSettings['default_speed'] ?? ''}',
    );
    if (parsed == null) return 1.0;
    return parsed.clamp(0.75, 1.5).toDouble();
  }

  String _profileRepeat() {
    final value = '${_profileSettings['repeat_mode'] ?? 'off'}';
    return value == 'all' || value == 'one' ? value : 'off';
  }

  Future<void> _updateProfileSettings(Map<String, dynamic> changes) async {
    final child = _child;
    if (child == null || _savingProfileSettings) return;
    final previous = Map<String, dynamic>.from(_profileSettings);
    setState(() {
      _savingProfileSettings = true;
      _profileSettings.addAll(changes);
    });
    try {
      final data = await (await localApp(context)).settings.updateProfileSettings(
        child.id,
        changes,
      );
      if (!mounted) return;
      setState(() {
        _profileSettings = Map<String, dynamic>.from(
          data['settings'] as Map? ?? _profileSettings,
        );
        _savingProfileSettings = false;
      });
      showAppSnack(context, '播放偏好已保存');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _profileSettings = previous;
        _savingProfileSettings = false;
      });
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _setFamilyFlag(String key, bool value) async {
    final state = AppScope.read(context);
    try {
      await state.changeSettings({key: value ? '1' : '0'});
      if (!mounted) return;
      setState(
        () => _settings = Map<String, dynamic>.from(state.familySettings),
      );
      showAppSnack(context, '家庭规则已保存');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _editMaxDevices() async {
    final controller = TextEditingController(
      text: asString(_settings['max_devices'], '4'),
    );
    String? error;
    final value = await showAppDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('设备数量上限'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('通过配对码加入的新设备不能超过这个数量。已登记的旧设备不会被自动移除。'),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: '最多设备数',
                  suffixText: '台',
                ),
              ),
              if (error != null) ...[
                SizedBox(height: 8),
                Text(
                  error!,
                  style: TextStyle(
                    color: context.palette.error,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final parsed = int.tryParse(controller.text.trim());
                if (parsed == null || parsed < 1 || parsed > 20) {
                  setDialogState(() => error = '请输入 1–20 之间的数字');
                  return;
                }
                Navigator.pop(dialogContext, '$parsed');
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    final state = AppScope.read(context);
    try {
      await state.changeSettings({'max_devices': value});
      if (!mounted) return;
      setState(
        () => _settings = Map<String, dynamic>.from(state.familySettings),
      );
      showAppSnack(context, '设备上限已更新为 $value 台');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _pickDailyReminder() async {
    final current = asString(_settings['daily_reminder']);
    final parts = current.split(':');
    final initial = parts.length == 2
        ? TimeOfDay(
            hour: int.tryParse(parts[0]) ?? 19,
            minute: int.tryParse(parts[1]) ?? 30,
          )
        : const TimeOfDay(hour: 19, minute: 30);
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText: '每天几点提醒未完成的计划',
      cancelText: '取消',
      confirmText: '保存',
    );
    if (picked == null || !mounted) return;
    final value = '${pad2(picked.hour)}:${pad2(picked.minute)}';
    final state = AppScope.read(context);
    try {
      await state.changeSettings({'daily_reminder': value});
      if (!mounted) return;
      setState(
        () => _settings = Map<String, dynamic>.from(state.familySettings),
      );
      // 阶段 C4：除了服务端设置，还要在本机排一条系统通知，
      // 否则 App 没打开时收不到提醒。
      final scheduled = await _applySystemReminder(picked.hour, picked.minute);
      if (!mounted) return;
      showAppSnack(
        context,
        scheduled
            ? '每天 $value 会提醒还没完成的计划'
            : '设置已保存；系统通知未开启，只在应用内提醒',
      );
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  /// 在设备本地排期（C4）。返回是否真的排上了。
  Future<bool> _applySystemReminder(int hour, int minute) async {
    final reminder = AppScope.read(context).reminders;
    final granted = await reminder.requestPermission();
    if (!granted && reminder.isSupported) {
      // 拿不到权限时仍尝试排（部分系统初始就是允许的）
      debugPrint('[reminder] permission not granted');
    }
    return reminder.scheduleDaily(hour: hour, minute: minute);
  }

  Future<void> _clearDailyReminder() async {
    final state = AppScope.read(context);
    try {
      await state.changeSettings({'daily_reminder': ''});
      if (!mounted) return;
      setState(
        () => _settings = Map<String, dynamic>.from(state.familySettings),
      );
      await AppScope.read(context).reminders.cancelDaily();
      if (!mounted) return;
      showAppSnack(context, '每日提醒已关闭');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _addRestriction() async {
    final child = _child;
    if (child == null) return;
    setState(() => _childExtrasLoading = true);
    try {
      // 单机：从本地内容库取在架内容作为可选限制项。
      final data = await (await LocalApp.instance()).contentList(limit: 200);
      if (!mounted) return;
      final existing = _restrictions.map((e) => asString(e['id'])).toSet();
      final candidates = (data['items'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where(
            (item) =>
                asString(item['status'], 'active') == 'active' &&
                !existing.contains(asString(item['id'])),
          )
          .toList();
      setState(() => _childExtrasLoading = false);
      if (candidates.isEmpty) {
        showAppSnack(context, '没有可添加的内容');
        return;
      }
      final selected = await showAppSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        fallbackTitle: '限制 ${child.name} 观看的内容',
        builder: (context) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.72,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Text(
                    '限制 ${child.name} 观看的内容',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Text('受限内容不会出现在推荐和自动计划里，也无法直接播放。'),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: candidates.length,
                    itemBuilder: (context, index) {
                      final item = candidates[index];
                      return ListTile(
                        leading: Icon(
                          mediaIcon(asString(item['type'], 'video')),
                          color: context.palette.brandPrimary,
                        ),
                        title: Text(asString(item['title'])),
                        subtitle: Text(
                          '${asString(item['levelCode'], 'P1')} · ${asString(item['category'], '未分类')}',
                        ),
                        trailing: Icon(
                          Icons.block_rounded,
                          color: context.palette.error,
                        ),
                        onTap: () => Navigator.pop(context, item),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (!mounted || selected == null) return;
      setState(() => _childExtrasLoading = true);
      await (await localApp(context)).settings.addRestriction(
        child.id,
        asString(selected['id']),
      );
      await _loadChildExtras(child.id);
      if (mounted) showAppSnack(context, '已限制「${asString(selected['title'])}」');
    } catch (error) {
      if (!mounted) return;
      setState(() => _childExtrasLoading = false);
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _removeRestriction(Map<String, dynamic> item) async {
    final child = _child;
    if (child == null) return;
    try {
      await (await localApp(context)).settings.removeRestriction(
        child.id,
        asString(item['id']),
      );
      await _loadChildExtras(child.id);
      if (mounted) showAppSnack(context, '已解除限制');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _exportData() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final data = await (await localApp(context)).settings.exportData();
      final bytes = Uint8List.fromList(
        utf8.encode(const JsonEncoder.withIndent('  ').convert(data)),
      );
      final uri = await FilePicker.saveFile(
        fileName: 'kidsee-export-${todayIso()}.json',
        bytes: bytes,
        mimeType: 'application/json',
        dialogTitle: '导出家庭数据',
      );
      if (!mounted) return;
      if (uri != null) showAppSnack(context, '家庭数据已导出');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// 导入家庭数据（从 [exportData] 产出的 JSON 恢复）。
  ///
  /// 这是**破坏性操作**：会先清空本机所有孩子档案与进度。所以流程是
  /// 「选文件 → 解析校验 → 把将要发生的事弹给家长看 → 确认后才写库」。
  Future<void> _importData() async {
    if (_importing) return;

    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (file == null) return;

    late Map<String, dynamic> data;
    try {
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) throw const FormatException('文件是空的');
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) throw const FormatException('不是合法的 JSON 对象');
      data = Map<String, dynamic>.from(decoded);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, '读不了这个文件：$e', error: true);
      return;
    }

    if (!mounted) return;

    // ---- 先把「将要发生什么」摆给家长看 ----
    final profiles = data['profiles'];
    final profileCount = profiles is List ? profiles.length : 0;
    final exportedAt = data['exportedAt']?.toString() ?? '未知';
    final names = <String>[];
    if (profiles is List) {
      for (final p in profiles.take(5)) {
        if (p is Map) {
          final n = p['name']?.toString();
          if (n != null && n.isNotEmpty) names.add(n);
        }
      }
    }

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认导入家庭数据？'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('文件：${file.name}',
                  style: Theme.of(ctx).textTheme.labelMedium),
              SizedBox(height: 4),
              Text('导出时间：$exportedAt',
                  style: Theme.of(ctx).textTheme.labelSmall),
              SizedBox(height: 10),
              Text('包含 $profileCount 个孩子档案'
                  '${names.isEmpty ? '' : '（${names.join("、")}${profileCount > names.length ? '…' : ''}）'}'),
              SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: context.palette.error.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: context.palette.error.withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('⚠️ 这是破坏性操作',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(
                      '当前设备上的所有孩子档案、计划、进度、收藏、播单都会被替换。\n'
                      '内容库（视频 / 词卡 / 剧集）不受影响。',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: profileCount == 0
                ? null
                : () => Navigator.of(ctx).pop(true),
            child: const Text('确认导入'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _importing = true);
    try {
      final result = await (await localApp(context)).settings.importData(data);
      if (!mounted) return;

      // 让 AppState 重新读孩子列表，否则界面还显示旧档案。
      await AppScope.read(context).refreshProfiles();
      if (!mounted) return;

      final extra = result.skipped > 0 ? '（${result.skipped} 行因数据不完整被跳过）' : '';
      showAppSnack(context, '已导入：${result.summary}$extra');

      // 重新拉一次本页数据，让额度/设置等显示新值。
      await _load();
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _saveFamilyName() async {
    final name = _familyName.text.trim();
    if (name.isEmpty) {
      showAppSnack(context, '家庭名称不能为空', error: true);
      return;
    }
    setState(() => _savingFamily = true);
    try {
      await AppScope.read(context).renameFamily(name);
      if (!mounted) return;
      showAppSnack(context, '家庭名称已更新');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _savingFamily = false);
    }
  }

  Future<void> _editWeeklyGoal() async {
    if (_savingWeeklyGoal) return;
    final controller = TextEditingController(
      text: asString(_settings['weekly_goal_min'], '150'),
    );
    String? error;
    final value = await showAppDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('调整每周目标'),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('目标是每周视频 + 音频的有效播放总时长，只用于报告里的进度参照。'),
                const SizedBox(height: 14),
                TextField(
                  controller: controller,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: '每周目标',
                    suffixText: '分钟',
                  ),
                ),
                if (error != null) ...[
                  SizedBox(height: 8),
                  Text(
                    error!,
                    style: TextStyle(
                      color: context.palette.error,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final minutes = int.tryParse(controller.text.trim());
                if (minutes == null || minutes < 30 || minutes > 10000) {
                  setDialogState(() => error = '请输入 30–10000 分钟');
                  return;
                }
                Navigator.pop(dialogContext, '$minutes');
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    setState(() => _savingWeeklyGoal = true);
    try {
      final data = await (await localApp(context)).settings.updateSettings(
        {'weekly_goal_min': value},
      );
      if (!mounted) return;
      setState(() {
        _settings = Map<String, dynamic>.from(
          data['settings'] as Map? ?? _settings,
        );
        _savingWeeklyGoal = false;
      });
      showAppSnack(context, '每周目标已更新');
    } catch (error) {
      if (!mounted) return;
      setState(() => _savingWeeklyGoal = false);
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _saveQuota() async {
    final child = _child;
    if (child == null || _savingQuota) return;
    final start = _quietStart.text.trim();
    final end = _quietEnd.text.trim();
    // 分日时段：开启时用工作日/周末两套，关闭时清空让服务端回退到统一时段。
    final wds = _useSplitQuiet ? _weekdayStart.text.trim() : '';
    final wde = _useSplitQuiet ? _weekdayEnd.text.trim() : '';
    final wes = _useSplitQuiet ? _weekendStart.text.trim() : '';
    final wee = _useSplitQuiet ? _weekendEnd.text.trim() : '';
    setState(() => _savingQuota = true);
    try {
      final body = <String, dynamic>{
        'video': {
          'dailyMin': int.tryParse(_videoDaily.text.trim()) ?? 30,
          'sessionMin': int.tryParse(_videoSession.text.trim()) ?? 15,
          'quietStart': start.isEmpty ? null : start,
          'quietEnd': end.isEmpty ? null : end,
          'weekdayQuietStart': wds.isEmpty ? '' : wds,
          'weekdayQuietEnd': wde.isEmpty ? '' : wde,
          'weekendQuietStart': wes.isEmpty ? '' : wes,
          'weekendQuietEnd': wee.isEmpty ? '' : wee,
          'lockMode': _lockMode,
          'requireTasksFirst': _requireVideo,
          'freePlayEnabled': _freeVideo,
        },
        'audio': {
          'dailyMin': int.tryParse(_audioDaily.text.trim()) ?? 20,
          'sessionMin': int.tryParse(_audioSession.text.trim()) ?? 20,
          'quietStart': start.isEmpty ? null : start,
          'quietEnd': end.isEmpty ? null : end,
          'requireTasksFirst': _requireAudio,
          'freePlayEnabled': _freeAudio,
        },
      };
      // 单机没有 quota_rules 表，配额规则写到孩子 profile_settings（见 _localUpdateQuota）。
      final pair = await _localUpdateQuota(child.id, body);
      if (!mounted) return;
      setState(() => _quota = pair);
      showAppSnack(context, '额度与时段已保存');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _savingQuota = false);
    }
  }

  Future<void> _bonus(String mediaType) async {
    final child = _child;
    if (child == null) return;
    try {
      // 单机没有 bonus_quota 表，unlockSession 用「把今天已用时长减回去」
      // 达成同样的效果（见 LocalApp.unlockSession）。
      await (await localApp(context)).unlockSession(
        profileId: child.id,
        mediaType: mediaType,
        minutes: 10,
      );
      if (!mounted) return;
      showAppSnack(context, '已加 10 分钟${mediaType == 'video' ? '视频' : '音频'}额度');
      await _loadQuota(child.id);
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _selectChild(String? id) async {
    if (id == null || id == _childId) return;
    setState(() {
      _childId = id;
      _quota = null;
      _profileSettings = {};
      _restrictions = [];
    });
    await _loadQuota(id);
    await _loadChildExtras(id);
  }

  Future<void> _editChild([Profile? profile]) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ChildProfileEditorScreen(profile: profile),
      ),
    );
    if (!mounted) return;
    if (changed == true) {
      await AppScope.read(context).refreshProfiles();
      if (!mounted) return;
      if (_childId == null && AppScope.read(context).profiles.isNotEmpty) {
        _childId = AppScope.read(context).profiles.first.id;
      }
      if (_childId != null) {
        await _loadQuota(_childId!);
        await _loadChildExtras(_childId!);
      }
      setState(() {});
    }
  }

  Future<void> _archiveChild() async {
    final child = _child;
    if (child == null) return;
    final ok = await showConfirmDialog(
      context,
      title: '归档 ${child.name} 的档案？',
      message: '孩子的播放记录与统计会保留，但档案会从选择列表隐藏。至少需要保留一个孩子。',
      confirmLabel: '归档',
      dangerous: true,
    );
    if (!ok || !mounted) return;
    try {
      // 本地 archiveProfile 会拒绝归档最后一个孩子（返回 error），
      // 与后端的 LAST_PROFILE 语义一致。
      final result = await (await localApp(context)).settings.archiveProfile(
        child.id,
      );
      if (result['error'] != null) {
        throw ApiException(
          400,
          '${result['error']}',
          result['error'] == 'LAST_PROFILE'
              ? '至少需要保留一个孩子档案'
              : '归档失败',
        );
      }
      if (!mounted) return;
      final state = AppScope.read(context);
      await state.refreshProfiles();
      if (!mounted) return;
      setState(() {
        _childId = state.profiles.isNotEmpty ? state.profiles.first.id : null;
        _quota = null;
      });
      if (_childId != null) {
        await _loadQuota(_childId!);
        await _loadChildExtras(_childId!);
      }
      if (!mounted) return;
      showAppSnack(context, '档案已归档');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  Future<void> _clearHistory() async {
    final child = _child;
    if (child == null) return;
    final ok = await showConfirmDialog(
      context,
      title: '清空 ${child.name} 的播放记录？',
      message: '会删除继续观看位置与播放历史，已累计的星星、额度和报告汇总不会回滚。',
      confirmLabel: '清空',
      dangerous: true,
    );
    if (!ok || !mounted) return;
    try {
      await (await localApp(context)).clearHistory(child.id);
      if (!mounted) return;
      await _loadQuota(child.id);
      if (!mounted) return;
      showAppSnack(context, '播放记录已清空');
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  // 单机版没有「多设备登记 / 配对码」这回事（本地库只有一个家庭、一台设备），
  // 也没有登录密码 —— 所以 _removeDevice / _createPairingCode / _changePassword
  // 整块连同对应的 UI 一起移除。家长侧只剩本地 PIN（见 _changeParentPin）。

  Future<void> _changeParentPin() async {
    final oldController = TextEditingController();
    final newController = TextEditingController();
    final confirmController = TextEditingController();
    var busy = false;
    String? error;
    final done = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('修改家长密码'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: oldController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: '原家长密码'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: newController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(8),
                  ],
                  decoration: const InputDecoration(
                    labelText: '新家长密码（4–8 位数字）',
                  ),
                ),
                SizedBox(height: 10),
                TextField(
                  controller: confirmController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: '确认新家长密码'),
                ),
                if (error != null) ...[
                  SizedBox(height: 10),
                  Text(
                    error!,
                    style: TextStyle(
                      color: context.palette.error,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy
                  ? null
                  : () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (!RegExp(r'^\d{4,8}$').hasMatch(newController.text)) {
                        setDialogState(() => error = '新家长密码需要 4–8 位数字');
                        return;
                      }
                      if (newController.text != confirmController.text) {
                        setDialogState(() => error = '两次输入的新家长密码不一致');
                        return;
                      }
                      setDialogState(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        // 单机：PIN 存在 app_settings['parent_pin']，纯本地校验。
                        final result = await (await localApp(context))
                            .settings
                            .setParentPin(
                              oldPin: oldController.text,
                              newPin: newController.text,
                            );
                        final code = result['error']?.toString() ?? '';
                        if (code.isNotEmpty) {
                          setDialogState(() {
                            busy = false;
                            error = code == 'PIN_WRONG'
                                ? '原家长密码不正确'
                                : '新家长密码需要 4–8 位数字';
                          });
                          return;
                        }
                        if (dialogContext.mounted) {
                          Navigator.pop(dialogContext, true);
                        }
                      } catch (e) {
                        setDialogState(() {
                          busy = false;
                          error = friendlyError(e);
                        });
                      }
                    },
              child: Text(busy ? '保存中…' : '保存'),
            ),
          ],
        ),
      ),
    );
    oldController.dispose();
    newController.dispose();
    confirmController.dispose();
    if (done == true && mounted) showAppSnack(context, '家长密码已修改');
  }

  Future<void> _pickQuietTime(TextEditingController controller) async {
    final parts = controller.text.split(':');
    final initial = parts.length == 2
        ? TimeOfDay(
            hour: int.tryParse(parts[0]) ?? 21,
            minute: int.tryParse(parts[1]) ?? 0,
          )
        : const TimeOfDay(hour: 21, minute: 0);
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText: '选择休息时段边界',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child ?? const SizedBox.shrink(),
      ),
    );
    if (picked == null || !mounted) return;
    controller.text = '${pad2(picked.hour)}:${pad2(picked.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = AppScope.of(context);
    final r = Responsive.of(context);
    final child = _child;
    final quota = _quota;

    _familyCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '家庭',
            subtitle: '家庭名称会显示在家长中心与设备上',
            icon: Icons.family_restroom_rounded,
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _familyName,
            maxLength: 40,
            decoration: const InputDecoration(
              labelText: '家庭名称',
              prefixIcon: Icon(Icons.home_outlined),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  '家庭 ID：${asString(state.family?['id'], '—')}',
                  style: theme.textTheme.labelSmall,
                ),
              ),
              AsyncActionButton(
                label: _savingFamily ? '保存中…' : '保存名称',
                icon: Icons.save_rounded,
                onPressed: _savingFamily ? null : _saveFamilyName,
              ),
            ],
          ),
        ],
      ),
    );

    _rulesCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '本机与规则',
            subtitle: '电视大屏模式只影响当前设备',
            icon: Icons.tune_rounded,
          ),
          SizedBox(height: 8),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: state.tvMode,
            onChanged: state.setTvMode,
            title: const Text('电视大屏模式'),
            subtitle: const Text('放大字号与按钮，适合遥控器方向键操作。'),
            secondary: Icon(Icons.tv_rounded, color: context.palette.brandPrimary),
          ),
          Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.schedule_rounded,
              color: context.palette.brandPrimary,
            ),
            title: const Text('每周目标'),
            subtitle: Text(
              '${asString(_settings['weekly_goal_min'], '150')} 分钟 · 用于报告里的目标参照',
            ),
            trailing: TextButton(
              onPressed: _savingWeeklyGoal ? null : _editWeeklyGoal,
              child: Text(_savingWeeklyGoal ? '保存中…' : '调整'),
            ),
          ),
          Divider(),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _flagValue(_settings['limit_level_browse']),
            onChanged: (value) => _setFamilyFlag('limit_level_browse', value),
            title: const Text('孩子不能自行切换级别'),
            subtitle: const Text('关闭后，孩子在首页可以浏览其他级别的内容。'),
            secondary: Icon(
              Icons.stairs_rounded,
              color: context.palette.brandPrimary,
            ),
          ),
          Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.devices_other_rounded,
              color: context.palette.brandPrimary,
            ),
            title: const Text('设备数量上限'),
            subtitle: Text(
              '最多 ${asString(_settings['max_devices'], '4')} 台配对设备',
            ),
            trailing: TextButton(
              onPressed: _editMaxDevices,
              child: const Text('调整'),
            ),
          ),
          Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.lock_outline_rounded,
              color: context.palette.brandPrimary,
            ),
            title: const Text('家长密码保护'),
            subtitle: const Text('额度、内容、模板和家庭设置都需要家长密码。'),
            trailing: Pill(label: '已启用', color: context.palette.success),
          ),
        ],
      ),
    );

    _notifyCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '通知',
            subtitle: '每天定点发一条本机提醒，不接第三方推送',
            icon: Icons.notifications_none_rounded,
          ),
          SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.notifications_active_outlined,
              color: context.palette.brandPrimary,
            ),
            title: const Text('每日学习提醒'),
            subtitle: Text(
              RegExp(r'^\d{2}:\d{2}$').hasMatch(
                    asString(_settings['daily_reminder']),
                  )
                  ? '每天 ${asString(_settings['daily_reminder'])} · 本机通知提醒未完成的计划'
                  : '关闭 · 到点不会提醒',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (RegExp(
                  r'^\d{2}:\d{2}$',
                ).hasMatch(asString(_settings['daily_reminder'])))
                  IconButton(
                    tooltip: '关闭提醒',
                    onPressed: _clearDailyReminder,
                    icon: const Icon(
                      Icons.notifications_off_outlined,
                      size: 19,
                    ),
                  ),
                TextButton(
                  onPressed: _pickDailyReminder,
                  child: Text(
                    RegExp(
                          r'^\d{2}:\d{2}$',
                        ).hasMatch(asString(_settings['daily_reminder']))
                        ? '修改'
                        : '设置',
                  ),
                ),
              ],
            ),
          ),
          Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.info_outline_rounded,
              color: context.palette.textSecondary,
            ),
            title: Text('系统推送'),
            subtitle: Text('家庭版不接入厂商推送服务，提醒只在打开应用时出现。'),
            trailing: Pill(label: '不启用', color: context.palette.textSecondary),
          ),
        ],
      ),
    );

    _childrenCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '孩子档案',
            subtitle: '级别决定每日计划的内容难度',
            icon: Icons.child_care_rounded,
            action: TextButton.icon(
              onPressed: () => _editChild(),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('添加'),
            ),
          ),
          const SizedBox(height: 10),
          if (state.profiles.isEmpty)
            EmptyState(
              title: '还没有孩子档案',
              message: '添加孩子后即可选择级别并生成计划。',
              icon: Icons.child_care_rounded,
            )
          else
            for (final profile in state.profiles)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: _childId == profile.id
                        ? context.palette.brandSubtle
                        : context.palette.surfaceSecondary,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(
                      color: _childId == profile.id
                          ? context.palette.success
                          : context.palette.borderDefault,
                    ),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 21,
                        backgroundColor: profile.color.withValues(alpha: 0.2),
                        child: Text(
                          profile.avatar,
                          style: const TextStyle(fontSize: 21),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              profile.name,
                              style: theme.textTheme.titleSmall,
                            ),
                            Text(
                              '${profile.levelCode} · ${profile.level?.name ?? ''} · ⭐ ${profile.stars}',
                              style: theme.textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () => _selectChild(profile.id),
                        child: Text(_childId == profile.id ? '当前' : '选择'),
                      ),
                      IconButton(
                        tooltip: '编辑档案',
                        onPressed: () => _editChild(profile),
                        icon: const Icon(Icons.edit_outlined, size: 19),
                      ),
                    ],
                  ),
                ),
              ),
          if (child != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _archiveChild,
                  icon: const Icon(Icons.archive_outlined, size: 17),
                  label: Text('归档 ${child.name}'),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: _clearHistory,
                  icon: const Icon(Icons.cleaning_services_outlined, size: 17),
                  label: const Text('清空播放记录'),
                ),
              ],
            ),
          ],
        ],
      ),
    );

    _stagesCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '今日环节',
            subtitle: child == null ? '先添加孩子档案' : '${child.name} · 决定今日计划里有哪几环',
            icon: Icons.checklist_rounded,
          ),
          const SizedBox(height: 8),
          if (child != null) ...[
            const SizedBox(height: 2),
            Text(
              '关闭的环节不会出现在每日计划里，已生成的今日计划需要重新生成才会生效。',
              style: theme.textTheme.labelSmall,
            ),
            SizedBox(height: 10),
            for (final stage in _stageOptions)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _enabledStages.contains(stage.$1),
                onChanged: _savingProfileSettings
                    ? null
                    : (value) => _toggleStage(stage.$1, value),
                title: Text(stage.$2),
                subtitle: Text(stage.$3),
                secondary: Icon(stage.$4, color: context.palette.brandPrimary),
              ),
            if (_enabledStages.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '至少保留一个环节。',
                  style: theme.textTheme.labelSmall?.copyWith(color: context.palette.error),
                ),
              ),
          ],
        ],
      ),
    );

    _limitsCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '额度与休息时段',
            subtitle: child == null ? '先添加孩子档案' : '${child.name} · 每日有效播放时间上限',
            icon: Icons.speed_rounded,
            action: child == null
                ? null
                : AsyncActionButton(
                    label: _savingQuota ? '保存中…' : '保存限制',
                    icon: Icons.save_rounded,
                    onPressed: _savingQuota ? null : _saveQuota,
                  ),
          ),
          if (child != null) ...[
            const SizedBox(height: 8),
            if (_quotaLoading) const LinearProgressIndicator(minHeight: 2),
            if (quota != null) ...[
              const SizedBox(height: 6),
              _QuotaSummaryRow(
                quota: quota.video,
                onBonus: () => _bonus('video'),
              ),
              const SizedBox(height: 8),
              _QuotaSummaryRow(
                quota: quota.audio,
                onBonus: () => _bonus('audio'),
              ),
            ],
            const SizedBox(height: 12),
            Text('视频', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _videoDaily,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: '每日上限',
                      suffixText: '分钟',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _videoSession,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: '单次上限',
                      suffixText: '分钟',
                    ),
                  ),
                ),
              ],
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _requireVideo,
              onChanged: (value) => setState(() => _requireVideo = value),
              title: const Text('视频需要先完成必做任务'),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _freeVideo,
              onChanged: (value) => setState(() => _freeVideo = value),
              title: const Text('允许计划外自由观看'),
            ),
            const Divider(),
            Text('音频', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _audioDaily,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: '每日上限',
                      suffixText: '分钟',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _audioSession,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: '单次上限',
                      suffixText: '分钟',
                    ),
                  ),
                ),
              ],
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _requireAudio,
              onChanged: (value) => setState(() => _requireAudio = value),
              title: const Text('音频需要先完成必做任务'),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _freeAudio,
              onChanged: (value) => setState(() => _freeAudio = value),
              title: const Text('允许计划外自由熏听'),
            ),
            const Divider(),
            Text('额度用完时', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            Text(
              _lockMode == 'finish_episode'
                  ? '看完当前这一集再锁，孩子不会看到一半被打断。'
                  : '立即锁住（到点就停）。',
              style: theme.textTheme.labelSmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('立即锁住'),
                  selected: _lockMode == 'hard',
                  onSelected: (v) => setState(() => _lockMode = 'hard'),
                ),
                ChoiceChip(
                  label: const Text('播完本集再锁'),
                  selected: _lockMode == 'finish_episode',
                  onSelected: (v) => setState(() => _lockMode = 'finish_episode'),
                ),
              ],
            ),
            const Divider(),
            Row(
              children: [
                Expanded(
                  child: Text('休息时段', style: theme.textTheme.titleSmall),
                ),
                Switch.adaptive(
                  value: _useSplitQuiet,
                  onChanged: (v) => setState(() => _useSplitQuiet = v),
                ),
              ],
            ),
            Text(
              _useSplitQuiet ? '工作日和周末分开设置' : '每天使用同一套时段',
              style: theme.textTheme.labelSmall,
            ),
            const SizedBox(height: 10),
            if (!_useSplitQuiet) ...[
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _quietStart,
                      readOnly: true,
                      onTap: () => _pickQuietTime(_quietStart),
                      decoration: const InputDecoration(
                        labelText: '开始',
                        prefixIcon: Icon(Icons.bedtime_outlined),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _quietEnd,
                      readOnly: true,
                      onTap: () => _pickQuietTime(_quietEnd),
                      decoration: const InputDecoration(
                        labelText: '结束',
                        prefixIcon: Icon(Icons.wb_sunny_outlined),
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: context.palette.surfaceSecondary,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.work_outline_rounded, size: 16, color: context.palette.brandPrimary),
                        const SizedBox(width: 6),
                        Text('周一到周五', style: theme.textTheme.labelMedium),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _weekdayStart,
                            readOnly: true,
                            onTap: () => _pickQuietTime(_weekdayStart),
                            decoration: const InputDecoration(labelText: '开始', isDense: true),
                          ),
                        ),
                        SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _weekdayEnd,
                            readOnly: true,
                            onTap: () => _pickQuietTime(_weekdayEnd),
                            decoration: const InputDecoration(labelText: '结束', isDense: true),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 14),
                    Row(
                      children: [
                        Icon(Icons.weekend_outlined, size: 16, color: context.palette.error),
                        const SizedBox(width: 6),
                        Text('周六和周日', style: theme.textTheme.labelMedium),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _weekendStart,
                            readOnly: true,
                            onTap: () => _pickQuietTime(_weekendStart),
                            decoration: const InputDecoration(labelText: '开始', isDense: true),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _weekendEnd,
                            readOnly: true,
                            onTap: () => _pickQuietTime(_weekendEnd),
                            decoration: const InputDecoration(labelText: '结束', isDense: true),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              '休息时段内不能开始新的播放，家长也不能绕过。每天上限填 0 表示不限时；单次上限用于强制分段休息。',
              style: theme.textTheme.labelSmall,
            ),
          ],
        ],
      ),
    );

    _playbackCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '语言环境',
            subtitle: child == null ? '先添加孩子档案' : '${child.name} · 语言与字幕',
            icon: Icons.translate_rounded,
          ),
          if (child != null) ...[
            if (_childExtrasLoading)
              const LinearProgressIndicator(minHeight: 2),
            SizedBox(height: 6),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _profileFlag('only_english'),
              onChanged: _savingProfileSettings
                  ? null
                  : (value) => _updateProfileSettings({
                      'only_english': value ? '1' : '0',
                    }),
              title: const Text('只显示英文内容'),
              subtitle: const Text('中文内容不会出现在推荐、每日计划和播放列表里。'),
              secondary: Icon(
                Icons.translate_rounded,
                color: context.palette.brandPrimary,
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _profileFlag('autoplay_next'),
              onChanged: _savingProfileSettings
                  ? null
                  : (value) => _updateProfileSettings({
                      'autoplay_next': value ? '1' : '0',
                    }),
              title: const Text('自动播放下一集'),
              subtitle: const Text('当前内容播完后，倒计时 3 秒进入下一集。'),
              secondary: Icon(
                Icons.skip_next_rounded,
                color: context.palette.brandPrimary,
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _profileDefaultOn('skip_intro'),
              onChanged: _savingProfileSettings
                  ? null
                  : (value) => _updateProfileSettings({
                      'skip_intro': value ? '1' : '0',
                    }),
              title: const Text('自动跳过片头'),
              subtitle: const Text('内容设置了片头结束时间时，开场自动跳到正片。'),
              secondary: Icon(
                Icons.skip_next_rounded,
                color: context.palette.brandPrimary,
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _profileDefaultOn('skip_outro'),
              onChanged: _savingProfileSettings
                  ? null
                  : (value) => _updateProfileSettings({
                      'skip_outro': value ? '1' : '0',
                    }),
              title: const Text('自动跳过片尾'),
              subtitle: const Text('到达片尾时间点时直接结束本集，进入完成结算。'),
              secondary: Icon(
                Icons.skip_previous_rounded,
                color: context.palette.brandPrimary,
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _profileFlag('show_subtitles'),
              onChanged: _savingProfileSettings
                  ? null
                  : (value) => _updateProfileSettings({
                      'show_subtitles': value ? '1' : '0',
                    }),
              title: const Text('默认显示字幕'),
              subtitle: const Text('内容有字幕轨道时默认打开。'),
              secondary: Icon(
                Icons.subtitles_rounded,
                color: context.palette.brandPrimary,
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _flagValue(
                _profileSettings['allow_subtitle_toggle'] ?? '1',
              ),
              onChanged: _savingProfileSettings
                  ? null
                  : (value) => _updateProfileSettings({
                      'allow_subtitle_toggle': value ? '1' : '0',
                    }),
              title: const Text('允许在播放器里切换字幕'),
              subtitle: const Text('关闭后，字幕开关与轨道选择会隐藏。'),
              secondary: Icon(
                Icons.closed_caption_off_rounded,
                color: context.palette.brandPrimary,
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.subtitles_outlined,
                color: context.palette.brandPrimary,
              ),
              title: const Text('默认字幕语言'),
              subtitle: const Text('打开字幕时优先选择这一条轨道。'),
              trailing: DropdownButton<String>(
                value: _profileSubtitleLang(),
                underline: const SizedBox.shrink(),
                onChanged: _savingProfileSettings
                    ? null
                    : (value) {
                        if (value != null)
                          _updateProfileSettings({'subtitle_lang': value});
                      },
                items: const [
                  DropdownMenuItem(value: '', child: Text('自动')),
                  DropdownMenuItem(value: 'zh', child: Text('中文')),
                  DropdownMenuItem(value: 'en', child: Text('English')),
                  DropdownMenuItem(value: 'bilingual', child: Text('中英双语')),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '专家建议：4 岁以下用无字幕 + 0.8×；5 岁以上用英文字幕；6 岁以上可双语。',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ],
      ),
    );

    _playerCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '播放偏好',
            subtitle: child == null ? '先添加孩子档案' : '${child.name} · 播放器默认行为',
            icon: Icons.play_circle_outline_rounded,
          ),
          if (child != null) ...[
            if (_childExtrasLoading)
              LinearProgressIndicator(minHeight: 2),
            SizedBox(height: 6),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.speed_rounded, color: context.palette.brandPrimary),
              title: const Text('默认播放速度'),
              trailing: DropdownButton<double>(
                value: _profileSpeed(),
                underline: const SizedBox.shrink(),
                onChanged: _savingProfileSettings
                    ? null
                    : (value) {
                        if (value != null)
                          _updateProfileSettings({'default_speed': '$value'});
                      },
                items: const [
                  DropdownMenuItem(value: 0.75, child: Text('0.75×')),
                  DropdownMenuItem(value: 1.0, child: Text('1.0×')),
                  DropdownMenuItem(value: 1.25, child: Text('1.25×')),
                  DropdownMenuItem(value: 1.5, child: Text('1.5×')),
                ],
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.repeat_rounded,
                color: context.palette.brandPrimary,
              ),
              title: const Text('循环模式'),
              trailing: DropdownButton<String>(
                value: _profileRepeat(),
                underline: const SizedBox.shrink(),
                onChanged: _savingProfileSettings
                    ? null
                    : (value) {
                        if (value != null)
                          _updateProfileSettings({'repeat_mode': value});
                      },
                items: const [
                  DropdownMenuItem(value: 'off', child: Text('不循环')),
                  DropdownMenuItem(value: 'all', child: Text('列表循环')),
                  DropdownMenuItem(value: 'one', child: Text('单集循环')),
                ],
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.queue_music_rounded,
                color: context.palette.brandPrimary,
              ),
              title: const Text('首页固定播放列表'),
              subtitle: const Text('孩子首页会显示这个列表的快捷入口。'),
              trailing: DropdownButton<String>(
                value:
                    _playlists.any(
                      (p) =>
                          p.id ==
                          asString(_profileSettings['home_playlist_id']),
                    )
                    ? asString(_profileSettings['home_playlist_id'])
                    : '',
                underline: const SizedBox.shrink(),
                onChanged: _savingProfileSettings
                    ? null
                    : (value) {
                        if (value != null)
                          _updateProfileSettings({'home_playlist_id': value});
                      },
                items: [
                  const DropdownMenuItem(value: '', child: Text('不使用')),
                  for (final playlist in _playlists)
                    DropdownMenuItem(
                      value: playlist.id,
                      child: Text(playlist.name),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );

    _restrictionsCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '内容限制',
            subtitle: child == null ? '先添加孩子档案' : '${child.name} 不能观看的内容',
            icon: Icons.block_rounded,
            action: child == null
                ? null
                : TextButton.icon(
                    onPressed: _childExtrasLoading ? null : _addRestriction,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('添加'),
                  ),
          ),
          if (_childExtrasLoading) const LinearProgressIndicator(minHeight: 2),
          SizedBox(height: 6),
          if (child != null && _restrictions.isEmpty && !_childExtrasLoading)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('还没有受限内容。受限内容不会进入推荐、自动计划，也无法直接播放。'),
            ),
          for (final item in _restrictions)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                mediaIcon(asString(item['type'], 'video')),
                color: context.palette.error,
              ),
              title: Text(asString(item['title'], '未命名内容')),
              subtitle: Text(
                '${asString(item['levelCode'], 'P1')} · ${asString(item['category'], '未分类')}',
              ),
              trailing: IconButton(
                tooltip: '解除限制',
                onPressed: () => _removeRestriction(item),
                icon: const Icon(Icons.lock_open_rounded, size: 19),
              ),
            ),
        ],
      ),
    );

    _dataCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '数据与备份',
            subtitle: '家庭数据始终保存在自己的服务器',
            icon: Icons.inventory_2_outlined,
          ),
          const SizedBox(height: 10),
          Text(
            '导出内容包括孩子档案、级别、额度、计划、播放记录、播放列表和家庭设置；不会导出家长密码。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          AsyncActionButton(
            label: _exporting ? '正在导出…' : '导出家庭数据（JSON）',
            icon: Icons.download_rounded,
            onPressed: _exporting ? null : _exportData,
          ),
          SizedBox(height: 10),
          AsyncActionButton(
            label: _importing ? '正在导入…' : '导入家庭数据（JSON）',
            icon: Icons.upload_file_rounded,
            onPressed: _importing ? null : _importData,
          ),
          SizedBox(height: 6),
          Text(
            '导入会替换本机所有孩子档案与学习进度。适合换手机 / 重装后恢复；'
            '内容库（视频、词卡）不会被动。',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: context.palette.textSecondary),
          ),
        ],
      ),
    );

    // 单机版：没有「已登录设备 / 配对码」这一块（本地只有一个家庭、一台机）。

    _accountCard = SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '账号安全',
            subtitle: '家庭账号与家长密码分开管理',
            icon: Icons.shield_outlined,
          ),
          SizedBox(height: 6),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.person_outline_rounded,
              color: context.palette.brandPrimary,
            ),
            title: Text(asString(state.user?['displayName'], '家庭管理员')),
            subtitle: Text(
              '登录账号：${asString(state.user?['username'], 'parent')}',
            ),
          ),
          // 单机没有登录账号密码，所以「修改登录密码」整行移除。
          Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.lock_reset_rounded,
              color: context.palette.brandPrimary,
            ),
            title: const Text('修改家长密码'),
            subtitle: const Text('用于进入家长中心和解除播放限制。'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: _changeParentPin,
          ),
        ],
      ),
    );

    // 单机版：存储与部署讲的是服务端 OSS，本地没有这一层，整块移除。

    _aboutCard = SoftCard(
      color: context.palette.brandSubtle,
      border: Border.all(color: context.palette.success.withValues(alpha: 0.35)),
      child: Row(
        children: [
          Icon(Icons.eco_rounded, color: context.palette.brandPrimary, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('小芽成长 · 家庭版 1.0.0', style: theme.textTheme.titleSmall),
                const SizedBox(height: 3),
                Text(
                  '私有部署 · 数据保存在自己的服务器 · 不使用第三方广告或推荐流',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final content = ListView(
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
                  Text('家庭设置', style: theme.textTheme.displaySmall),
                  const SizedBox(height: 4),
                  Text(
                    '管理孩子档案、额度、计划模板、设备与账号安全。',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '刷新',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const SoftCard(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 80),
              child: LoadingView(message: '正在读取家庭设置…'),
            ),
          )
        else if (_error != null)
          SoftCard(
            child: ErrorView(message: _error!, onRetry: _load),
          )
        else ...[
          // 按原版家长设置体系分为八组，顺序与原版一致。
          // 0 模式与解锁  1 语言环境  2 播放  3 时长管控
          // 4 成长设置    5 家庭与孩子 6 通知  7 设备/数据/账号/存储
          // 之前这里包了 IntrinsicHeight，本意是让左右两栏等高。代价很大：
          // 它会先跑一遍内在高度测量，把子树放到「高度无界」的约束下探一遍，
          // 左栏 Column(mainAxisSize.max) 在那一刻会被拉成整列高度，
          // InkWell 的命中矩形跟着变形、相邻项互相覆盖 —— 表现就是
          // 左侧分组点了没反应（新增内容前后都一样，与数据无关）。
          //
          // 两栏本来就不需要等高：Row 的 crossAxisAlignment.start
          // 已经能让左栏按自身内容高度靠上对齐。去掉 IntrinsicHeight 既修好了
          // 点击，也省掉一次额外布局。
          if (r.useTwoPane)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SettingsGroupNav(
                  groups: _settingsGroups,
                  selected: _group,
                  onSelect: (index) => setState(() => _group = index),
                ),
                const SizedBox(width: 16),
                Expanded(child: _groupBody(r.width, child, quota)),
              ],
            )
          else ...[
            _SettingsGroupNav(
              groups: _settingsGroups,
              selected: _group,
              onSelect: (index) => setState(() => _group = index),
              horizontal: true,
            ),
            const SizedBox(height: 14),
            _groupBody(r.width, child, quota),
          ],
        ],
      ],
    );

    if (widget.embedded) return PageFrame(padded: false, child: content);
    return Scaffold(body: PageFrame(child: content));
  }

  /// 按原版家长设置的八分组组织内容。
  Widget _groupBody(double width, Profile? child, QuotaPair? quota) {
    const gap = SizedBox(height: 14);
    Widget column(List<Widget?> cards) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) gap,
              if (cards[i] != null) cards[i]!,
            ],
          ],
        );

    switch (_group) {
      case 0: // 模式与解锁：电视模式、家长密码、改密/改 PIN
        return column([_rulesCard, _accountCard]);
      case 1: // 语言环境：仅英文、默认字幕、允许切换字幕 + 内容限制
        return column([_playbackCard, _restrictionsCard]);
      case 2: // 播放：倍速、自动下一集、循环、跳片头尾
        return column([_playerCard]);
      case 3: // 时长管控：每日/单次额度、禁播时段
        return column([_limitsCard]);
      case 4: // 成长设置：级别、今日环节、计划
        return column([_childrenCard, _stagesCard]);
      case 5: // 家庭与孩子：家庭名称
        return column([_familyCard]);
      case 6: // 通知：每日提醒
        return column([_notifyCard]);
      default: // 设备与数据：导出、关于
        return column([_dataCard, _aboutCard]);
    }
  }
}

class _SettingsGroupNav extends StatelessWidget {
  const _SettingsGroupNav({
    required this.groups,
    required this.selected,
    required this.onSelect,
    this.horizontal = false,
  });

  final List<(IconData, String)> groups;
  final int selected;
  final ValueChanged<int> onSelect;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    if (horizontal) {
      return SizedBox(
        height: 40,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: groups.length,
          separatorBuilder: (context, index) => const SizedBox(width: 8),
          itemBuilder: (context, index) => _SettingsNavItem(
            icon: groups[index].$1,
            label: groups[index].$2,
            selected: selected == index,
            onTap: () => onSelect(index),
          ),
        ),
      );
    }
    return SizedBox(
      width: 188,
      child: SoftCard(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        child: Column(
          // 必须是 min：默认的 max 会向父级要「尽量高」，在宽屏（useTwoPane）
          // 贴着其他栏放时，每个导航项会被拉高、InkWell 命中区跟着变宽高，
          // 相邻项重叠后点击就落到错误的项上（或直接落空）。
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < groups.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: _SettingsNavItem(
                  icon: groups[i].$1,
                  label: groups[i].$2,
                  selected: selected == i,
                  onTap: () => onSelect(i),
                  expanded: true,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SettingsNavItem extends StatelessWidget {
  const _SettingsNavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.expanded = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final color = selected ? context.palette.brandPrimary : context.palette.textSecondary;
    return TvFocus(
      borderRadius: 12,
      onTap: onTap,
      child: AnimatedContainer(
        // 设置页侧边导航的折叠/展开宽度变化。减少动效时零时长，直接换宽度。
        duration: context.motion.micro,
        padding: EdgeInsets.symmetric(
          horizontal: expanded ? 10 : 12,
          vertical: expanded ? 9 : 10,
        ),
        decoration: BoxDecoration(
          color: selected ? context.palette.brandSubtle.withValues(alpha: 0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? context.palette.success.withValues(alpha: 0.35) : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuotaSummaryRow extends StatelessWidget {
  const _QuotaSummaryRow({required this.quota, required this.onBonus});
  final Quota quota;
  final VoidCallback onBonus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = quota.mediaType == 'video'
        ? AppColors.chartVideo
        : AppColors.chartAudio;
    return Row(
      children: [
        Icon(mediaIcon(quota.mediaType), color: color, size: 20),
        const SizedBox(width: 7),
        SizedBox(
          width: 60,
          child: Text(quota.label, style: theme.textTheme.labelMedium),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppProgressBar(value: quota.progress, color: color, height: 8),
              const SizedBox(height: 4),
              Text(
                quota.unlimited
                    ? '今日已用 ${quota.usedMin} 分钟 · 不限时'
                    : '今日已用 ${quota.usedMin} / ${quota.dailyMin + (quota.bonusSec / 60).round()} 分钟 · 剩余 ${quota.remainingMin} 分钟',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
        ),
        TextButton.icon(
          onPressed: onBonus,
          icon: const Icon(Icons.add_rounded, size: 16),
          label: const Text('+10 分'),
        ),
      ],
    );
  }
}

/* -------------------------------------------------------------------------- */
/* Child profile editor                                                       */
/* -------------------------------------------------------------------------- */

const _avatarChoices = [
  '🌱',
  '🌼',
  '🚀',
  '🐣',
  '🦊',
  '🐳',
  '🌈',
  '⭐',
  '🍀',
  '🐼',
];
const _colorChoices = [
  '#F4A261',
  '#5C8D89',
  '#7870B0',
  '#D28F49',
  '#3F8B60',
  '#EE896C',
];

class ChildProfileEditorScreen extends StatefulWidget {
  const ChildProfileEditorScreen({super.key, this.profile});
  final Profile? profile;

  @override
  State<ChildProfileEditorScreen> createState() =>
      _ChildProfileEditorScreenState();
}

class _ChildProfileEditorScreenState extends State<ChildProfileEditorScreen> {
  late final TextEditingController _name;
  late final TextEditingController _birthDate;
  late String _avatar;
  late String _color;
  late int _levelId;
  List<Level> _levels = [];
  bool _saving = false;
  bool _started = false;

  bool get _isNew => widget.profile == null;

  @override
  void initState() {
    super.initState();
    final profile = widget.profile;
    _name = TextEditingController(text: profile?.name ?? '');
    _birthDate = TextEditingController(text: profile?.birthDate ?? '');
    _avatar = profile?.avatar ?? '🌱';
    _color = profile?.colorValue ?? '#F4A261';
    _levelId = profile?.currentLevelId ?? 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _loadLevels();
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _birthDate.dispose();
    super.dispose();
  }

  Future<void> _loadLevels() async {
    try {
      final levels = await AppScope.read(context).loadLevels();
      if (mounted) setState(() => _levels = levels);
    } catch (_) {}
  }

  Future<void> _pickBirthDate() async {
    final initial =
        DateTime.tryParse(_birthDate.text) ?? DateTime(DateTime.now().year - 4);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2005),
      lastDate: DateTime.now(),
      helpText: '选择孩子生日',
    );
    if (picked == null || !mounted) return;
    _birthDate.text =
        '${picked.year}-${pad2(picked.month)}-${pad2(picked.day)}';
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_name.text.trim().isEmpty) {
      showAppSnack(context, '请填写孩子昵称', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final body = {
        'name': _name.text.trim(),
        'avatar': _avatar,
        'color': _color,
        'currentLevelId': _levelId,
        'birthDate': _birthDate.text.trim(),
      };
      final settings = (await localApp(context)).settings;
      final result = _isNew
          ? await settings.createProfile(body)
          : await settings.updateProfile(widget.profile!.id, body);
      final code = result['error']?.toString() ?? '';
      if (code.isNotEmpty) {
        throw ApiException(400, code, friendlyLocalProfileError(code));
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, friendlyError(error), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectedLevel = _levels.where((l) => l.id == _levelId).toList();
    return Scaffold(
      body: PageFrame(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 660),
                child: SoftCard(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: '关闭',
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close_rounded),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              _isNew ? '添加孩子' : '编辑孩子档案',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge,
                            ),
                          ),
                          AsyncActionButton(
                            label: _saving ? '保存中…' : '保存',
                            icon: Icons.save_rounded,
                            onPressed: _saving ? null : _save,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Center(
                        child: CircleAvatar(
                          radius: 42,
                          backgroundColor: colorFromHex(
                            _color,
                          ).withValues(alpha: 0.2),
                          child: Text(
                            _avatar,
                            style: const TextStyle(fontSize: 42),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _name,
                        maxLength: 24,
                        decoration: const InputDecoration(
                          labelText: '昵称',
                          hintText: '例如：朵朵',
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text('头像', style: theme.textTheme.labelMedium),
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: [
                          for (final avatar in _avatarChoices)
                            // 头像是一个 emoji，读屏会念出符号本名（如
                            // “西瓜”），所以统一念「头像 N，已选中」。
                            Semantics(
                              container: true,
                              button: true,
                              selected: _avatar == avatar,
                              label:
                                  '头像 ${_avatarChoices.indexOf(avatar) + 1}',
                              onTap: () => setState(() => _avatar = avatar),
                              excludeSemantics: true,
                              child: GestureDetector(
                                onTap: () => setState(() => _avatar = avatar),
                                child: Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: _avatar == avatar
                                        ? context.palette.brandSubtle
                                        : context.palette.surfaceSecondary,
                                    borderRadius: BorderRadius.circular(13),
                                    border: Border.all(
                                      color: _avatar == avatar
                                          ? context.palette.success
                                          : context.palette.borderDefault,
                                      width: _avatar == avatar ? 2 : 1,
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      avatar,
                                      style: const TextStyle(fontSize: 22),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text('颜色', style: theme.textTheme.labelMedium),
                      const SizedBox(height: 7),
                      Wrap(
                        spacing: 9,
                        runSpacing: 9,
                        children: [
                          for (final color in _colorChoices)
                            // 纯色圆点无法用颜色名称描述（违反 WCAG 1.4.1 不得
                            // 仅靠颜色传达信息），所以按序号编号朗读。
                            Semantics(
                              container: true,
                              button: true,
                              selected: _color == color,
                              label:
                                  '主题色 ${_colorChoices.indexOf(color) + 1}',
                              onTap: () => setState(() => _color = color),
                              excludeSemantics: true,
                              child: GestureDetector(
                                onTap: () => setState(() => _color = color),
                                child: Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: colorFromHex(color),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: _color == color
                                          ? context.palette.textPrimary
                                          : Colors.transparent,
                                      width: 2.5,
                                    ),
                                  ),
                                  child: _color == color
                                      ? const Icon(
                                          Icons.check_rounded,
                                          color: Colors.white,
                                          size: 19,
                                        )
                                      : null,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      DropdownButtonFormField<int>(
                        key: ValueKey('level-${_levels.length}-$_levelId'),
                        initialValue: _levels.any((l) => l.id == _levelId)
                            ? _levelId
                            : null,
                        decoration: const InputDecoration(labelText: '当前级别'),
                        items: [
                          for (final level in _levels)
                            DropdownMenuItem(
                              value: level.id,
                              child: Text('${level.title} · ${level.ageRange}'),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => _levelId = value);
                        },
                      ),
                      if (selectedLevel.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          '${selectedLevel.first.description} · 每日参考 视频 ${selectedLevel.first.targetVideoMin} 分钟、音频 ${selectedLevel.first.targetAudioMin} 分钟',
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                      const SizedBox(height: 10),
                      TextField(
                        controller: _birthDate,
                        readOnly: true,
                        onTap: _pickBirthDate,
                        decoration: const InputDecoration(
                          labelText: '生日（可选）',
                          prefixIcon: Icon(Icons.cake_outlined),
                          hintText: '用于参考年龄',
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '级别可以随后调整。切换后，第二天生成的新计划会使用新级别；历史报告不会被改写。',
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 单机建档 / 改档的错误码 → 中文文案。
///
/// 本地 `SettingsRepo.createProfile` / `updateProfile` 不抛异常，
/// 而是返回 `{error: 'CODE'}`（与后端 JSON 形状一致），这里统一翻译一层，
/// 让 [friendlyError] 的输出与联网模式一致。
String friendlyLocalProfileError(String code) {
  switch (code) {
    case 'NAME_REQUIRED':
      return '请填写孩子昵称';
    case 'LEVEL_NOT_FOUND':
      return '这个级别不存在，请重新选择';
    case 'PROFILE_NOT_FOUND':
      return '没有找到这个孩子档案';
    case 'LAST_PROFILE':
      return '至少需要保留一个孩子档案';
    default:
      return '保存失败（$code）';
  }
}
