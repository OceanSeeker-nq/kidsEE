import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../adaptive_overlays.dart';
import '../app_scope.dart';
import '../local/local_app.dart';
import '../models_growth.dart';
import '../motion.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'badge_unlock.dart';
import 'gacha_reveal.dart';

/// 成长小屋：树等级、成长币、扭蛋、装饰、徽章墙。
///
/// 家庭版只做正向激励：币只能靠学习获得，不能充值；
/// 装饰只做展示，不影响任何功能。
class HouseScreen extends StatefulWidget {
  const HouseScreen({super.key});

  @override
  State<HouseScreen> createState() => _HouseScreenState();
}

class _HouseScreenState extends State<HouseScreen> {
  GrowthHouse? _house;
  List<HouseDecoration> _decorations = [];
  HouseDecoration? _equipped;

  /// 阶段 1.2：本次新解锁的徽章 code，用于徽章墙高亮
  Set<String> _newBadgeCodes = {};
  bool _badgeDialogShowing = false;
  bool _loading = true;
  bool _pulling = false;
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
      _loading = _house == null;
      _error = null;
    });
    try {
      final local = await LocalApp.instance();
      // 阶段 1.2：checkBadges 会返回本次新解锁的徽章，
      // 拿下来排队弹窗；同时把 code 记下来，让徽章墙高亮。
      //
      // 单机版直接调本地 `checkAutoBadges`：统计数据（完成任务数 /
      // 掌握词数 / 录音数）都从本地库现算。
      List<GrowthBadge> newBadges = [];
      try {
        final List<GrowthBadge> awarded;
        {
          final codes = await local.growth.checkAutoBadges(
            profile.id,
            totalTasksDone: await _localTasksDone(profile.id),
            masteredWords: (await local.wordStats(profile.id, profile.currentLevelId))['mastered'] as int? ?? 0,
          );
          final all = await local.growth.badges(profile.id);
          awarded = all
              .where((b) => codes.contains('${b["code"]}'))
              .map((b) => GrowthBadge.fromJson(Map<String, dynamic>.from(b)))
              .toList();
        }
        newBadges = awarded;
      } catch (_) {}

      // 单机版小屋快照需要把「徽章墙」一起带回来（页面用 house.badges 渲染）。
      final Map<String, dynamic> data;
      {
        final house = await local.growth.house(profile.id);
        final badges = await local.growth.badges(profile.id);
        final earned = badges.where((b) => b['earned'] == true || b['earned'] == 1).length;
        data = <String, dynamic>{
          ...Map<String, dynamic>.from(house),
          'badges': badges,
          'earnedBadges': earned,
          'totalBadges': badges.length,
        };
      }

      List<HouseDecoration> decos = [];
      HouseDecoration? equipped;
      try {
        final all = await local.growth.decorations();
        final active = await local.growth.equippedDecoration(profile.id);
        decos = all
            .map((e) => HouseDecoration.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        // 「当前展示」用 active 标记反推（单机只有一个装备位）。
        for (final d in decos) {
          if (d.equipped) equipped = d;
        }
        if (equipped == null && active != null) {
          for (final d in decos) {
            if (d.code == active) equipped = d;
          }
        }
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _house = GrowthHouse.fromJson(data);
        _decorations = decos;
        _equipped = equipped;
        _newBadgeCodes = newBadges.map((b) => b.code).toSet();
        _loading = false;
      });
      // 新徽章排队弹窗（不阻塞加载，弹完自动消失）
      if (newBadges.isNotEmpty) {
        unawaited(_showBadgeUnlocks(newBadges));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(e);
      });
    }
  }

  /// 单机版：累计完成了多少个活动任务（自动徽章的「坚持 N 天 / 第一步」用）。
  ///
  /// 后端是 `stats.totalTasksDone`；本地没有汇总表，直接数
  /// `daily_tasks` 里已完成的条数即可（一个任务一行，天然等于累计数）。
  Future<int> _localTasksDone(String profileId) async {
    final local = await LocalApp.instance();
    final rows = await local.db.rawQuery(
      '''
      SELECT COUNT(1) AS n FROM daily_tasks t
      JOIN daily_plans p ON p.id = t.plan_id
      WHERE p.profile_id = ? AND t.status = 'completed'
      ''',
      <Object?>[profileId],
    );
    return (rows.first['n'] as int?) ?? 0;
  }

  /// 依次弹出新解锁的徽章，一个一个来。
  ///
  /// 一次性弹多个会变成弹窗灾，孩子看不清哪个是哪个，
  /// 所以排队：点「太棒了」才弹下一个，并提示还剩几个。
  Future<void> _showBadgeUnlocks(List<GrowthBadge> badges) async {
    if (_badgeDialogShowing) return;
    _badgeDialogShowing = true;
    try {
      for (var i = 0; i < badges.length; i++) {
        if (!mounted) return;
        await showAppDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => BadgeUnlockDialog(
            badge: badges[i],
            remaining: badges.length - i - 1,
          ),
        );
      }
    } finally {
      _badgeDialogShowing = false;
    }
  }

  /// 扭蛋：消耗成长币抽一个装饰。
  Future<void> _pull() async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null || _pulling) return;
    // 抽卡是不可逆扣币，先确认。
    final ok = await showConfirmDialog(
      context,
      title: '抽取一个装饰？',
      message: '会消耗 10 成长币，抽到的装饰可以用来装扮小屋。',
      confirmLabel: '抽一个',
    );
    if (!ok || !mounted) return;
    setState(() => _pulling = true);
    try {
      final local = await LocalApp.instance();
      final data = await local.growth.pullGacha(profile.id);
      final error = data['error']?.toString() ?? '';
      if (error == 'NOT_ENOUGH_COINS') {
        if (mounted) showAppSnack(context, '成长币还不够，先去完成今天的计划吧', error: true);
        return;
      }
      if (error == 'POOL_EMPTY') {
        if (mounted) showAppSnack(context, '扭蛋池是空的，等家长导入装饰后再试', error: true);
        return;
      }
      final result = GachaPullResult.fromJson(data);
      await _load();
      if (!mounted) return;
      await _showPullResult(result);
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _pulling = false);
    }
  }

  Future<void> _showPullResult(GachaPullResult result) async {
    // showAppDialog 没有 barrierColor 参数（统一遮罩），这里不再传。
    await showAppDialog<void>(
      context: context,
      builder: (context) => GachaRevealDialog(result: result),
    );
  }

  /// 装备 / 取消装备装饰。
  String? _equippingId;
  Future<void> _toggleEquip(HouseDecoration d) async {
    final state = AppScope.read(context);
    final profile = state.activeProfile;
    if (profile == null) return;
    if (_equippingId != null) return; // 防连点
    if (!d.owned) {
      showAppSnack(context, '还没有这个装饰，先去扭蛋试试');
      return;
    }
    setState(() => _equippingId = d.id);
    try {
      // 单机：本地 `equipDecoration` 用 profile_decorations.active 表达装备位，
      // 传空串＝取消全部装备；否则按装饰 id 装备。
      final local = await LocalApp.instance();
      await local.growth.equipDecoration(profile.id, d.equipped ? '' : d.id);
      await _load();
    } catch (e) {
      if (!mounted) return;
      showAppSnack(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _equippingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 页面边距改由统一自适应体系给出，不再用 `width >= 900 ? 34 : 18` 的魔法数字。
    final pad = Responsive.of(context).pagePadding;
    final house = _house;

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
        title: Text('成长小屋', style: theme.textTheme.headlineSmall),
      ),
      body: _loading && house == null
          ? const LoadingView(message: '正在打开小屋…')
          : _error != null && house == null
              ? ErrorView(message: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(pad, 8, pad, 40),
                    children: [
                      if (house != null) ...[
                        _TreeCard(house: house, equipped: _equipped),
                        const SizedBox(height: 16),
                        _StatsRow(house: house),
                        const SizedBox(height: 16),
                        _GachaCard(coins: house.coins, pulling: _pulling, onPull: _pull),
                        const SizedBox(height: 22),
                        SectionHeader(
                          title: '我的装饰',
                          subtitle: _equipped == null
                              ? '点一下就能换到小屋上'
                              : '正在展示：${_equipped!.emoji} ${_equipped!.name}',
                          icon: Icons.auto_awesome_rounded,
                        ),
                        const SizedBox(height: 12),
                        _DecorationGrid(decorations: _decorations, onTap: _toggleEquip),
                        const SizedBox(height: 22),
                        SectionHeader(
                          title: '徽章墙',
                          subtitle: '${house.earnedBadges}/${house.totalBadges} 已获得',
                          icon: Icons.military_tech_rounded,
                        ),
                        const SizedBox(height: 12),
                        _BadgeGrid(badges: house.badges, newCodes: _newBadgeCodes),
                      ],
                    ],
                  ),
                ),
    );
  }
}

/// 成长树卡片（阶段 1.2）。
///
/// 升级时播放「跃迁动画」：
///   - 树本体：缩放弹跳 + 旋转
///   - 升级光波：一圈从树心扩散的金色圆环
///   - 触感：heavyImpact
///
/// 没有升级时只有微弱的呼吸感，不抢镜头。
class _TreeCard extends StatefulWidget {
  const _TreeCard({required this.house, this.equipped});
  final GrowthHouse house;
  final HouseDecoration? equipped;

  @override
  State<_TreeCard> createState() => _TreeCardState();
}

class _TreeCardState extends State<_TreeCard> with TickerProviderStateMixin {
  late final AnimationController _levelUp;
  late final AnimationController _idle;
  int? _lastLevel;
  bool _showLevelUpBadge = false;

  /// 系统「移除动画」开关的当前值。
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _levelUp = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    // 不要在这里就 repeat：可否播放要等 didChangeDependencies 读到
    // MediaQuery.disableAnimations 才知道。
    _idle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    );
    _lastLevel = widget.house.treeLevel;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 成长树的 idle 摆动是纯装饰循环，能否播放取决于系统的「移除动画」。
    // initState 里读不到 MediaQuery，必须在这里判断；
    // 系统无障碍设置变化时这里也会被再次调用。
    final reduce = context.motion.reduce;
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;
    if (reduce) {
      // 装饰性循环：直接停掉，不要变快。停在 0 时摆动角度为 0（竖直不动）。
      _idle.stop();
      _idle.value = 0.0;
    } else {
      _idle.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant _TreeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newLevel = widget.house.treeLevel;
    if (_lastLevel != null && newLevel > _lastLevel!) {
      HapticFeedback.heavyImpact();
      // 升级是一次性庆祝动画。减少动效时直接跳到终态 1.0；
      // 同时仍弹「升级！第 N 级」徽标，只是没有弹跳与扩散光环。
      if (_reduceMotion) {
        _levelUp.value = 1.0;
      } else {
        _levelUp.forward(from: 0);
      }
      setState(() => _showLevelUpBadge = true);
      Future.delayed(const Duration(milliseconds: 2400), () {
        if (mounted) setState(() => _showLevelUpBadge = false);
      });
    }
    _lastLevel = newLevel;
  }

  @override
  void dispose() {
    _levelUp.dispose();
    _idle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final house = widget.house;
    final equipped = widget.equipped;
    return SoftCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        children: [
          // 升级光波：从树心扩散的金色圆环（只在升级时出现）
          AnimatedBuilder(
            animation: _levelUp,
            builder: (context, child) {
              final t = _levelUp.value;
              if (t == 0 || t >= 1) return child!;
              return Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  child!,
                  // 扩散圆环
                  Container(
                    width: 110 + 140 * Curves.easeOut.transform(t),
                    height: 110 + 140 * Curves.easeOut.transform(t),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: context.palette.accent.withValues(alpha: (1 - t) * 0.85),
                        width: 4 * (1 - t) + 1,
                      ),
                    ),
                  ),
                  // 等级提示徽标
                  if (_showLevelUpBadge)
                    Positioned(
                      top: -6,
                      child: Opacity(
                        opacity: Curves.easeOut.transform(t.clamp(0.0, 1.0)),
                        child: Transform.translate(
                          offset: Offset(0, -20 * Curves.easeOut.transform(t)),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            decoration: BoxDecoration(
                              color: context.palette.accent,
                              borderRadius: BorderRadius.circular(99),
                              boxShadow: [
                                BoxShadow(
                                  color: context.palette.accent.withValues(alpha: 0.5),
                                  blurRadius: 16,
                                  spreadRadius: 2,
                                ),
                              ],
                            ),
                            child: Text(
                              '升级！第 ${house.treeLevel} 级',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w900,
                                // 徽标底是 accent，文字用 onAccent 保证对比度。
                                color: context.palette.onAccent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.9, end: 1.0),
              // 减少动效时零时长：立即到 end=1.0，树保持正常大小。
              duration: context.motion.medium,
              curve: Curves.easeOutBack,
              builder: (context, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: AnimatedBuilder(
                animation: _levelUp,
                builder: (context, child) {
                  final t = _levelUp.value;
                  final bounce =
                      t == 0 ? 1.0 : 1.0 + 0.28 * math.sin(t * math.pi * 2) * (1 - t);
                  return Transform.scale(scale: bounce, child: child);
                },
                child: Container(
                  width: 110,
                  height: 110,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    // 小树晕环：brandSubtle → success 的浅底色，深色下自动变暗。
                    gradient: LinearGradient(
                      colors: [
                        context.palette.brandSubtle,
                        context.palette.success.withValues(alpha: 0.18),
                      ],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
                    shape: BoxShape.circle,
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Text(
                        _treeEmoji(house.treeLevel),
                        style: TextStyle(fontSize: 30 + (house.treeLevel * 1.6)),
                      ),
                      // 装备的装饰叠在树的右下角
                      if (equipped != null)
                        Positioned(
                          right: 4,
                          bottom: 8,
                          child: Text(equipped.emoji, style: const TextStyle(fontSize: 28)),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '第 ${house.treeLevel} 级',
            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            house.isMaxLevel ? '已经长成大树啦' : '再得 ${house.expToNext} 经验升级',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          AppProgressBar(value: house.progressPct / 100, height: 10),
          const SizedBox(height: 8),
          Text('${house.expInLevel} / 100 经验', style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }

  static String _treeEmoji(int level) {
    if (level >= 18) return '🌳';
    if (level >= 12) return '🌲';
    if (level >= 8) return '🌿';
    if (level >= 4) return '🌱';
    return '🌰';
  }
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.house});
  final GrowthHouse house;

  @override
  Widget build(BuildContext context) {
    return StatGrid(
      children: [
        StatTile(
          value: '${house.coins}',
          label: '成长币',
          icon: Icons.savings_rounded,
          // 金色是「币」的内容语义色，图表金已 CVD 验证，深浅共用。
          color: AppColors.chartVideo,
        ),
        StatTile(
          value: '${house.treeExp}',
          label: '累计经验',
          icon: Icons.bolt_rounded,
          // 不传 color，StatTile 默认读 palette.brandPrimary
        ),
        StatTile(
          value: '${house.earnedBadges}',
          label: '获得徽章',
          icon: Icons.emoji_events_rounded,
          color: context.palette.error,
        ),
      ],
    );
  }
}

/// 扭蛋卡片：显示余额 + 抽取按钮。
class _GachaCard extends StatelessWidget {
  const _GachaCard({required this.coins, required this.pulling, required this.onPull});

  final int coins;
  final bool pulling;
  final VoidCallback onPull;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canPull = coins >= 10;
    return SoftCard(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [AppColors.celebrateSoft, AppColors.celebrateStrong],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Text('🥚', style: TextStyle(fontSize: 28)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('扭蛋机', style: theme.textTheme.titleMedium),
                const SizedBox(height: 3),
                Text(
                  canPull ? '花 10 成长币抽一个装饰' : '还差 ${10 - coins} 成长币',
                  style: theme.textTheme.labelSmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: (!canPull || pulling) ? null : onPull,
            child: pulling
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: context.palette.onBrandPrimary,
                    ),
                  )
                : const Text('抽一次'),
          ),
        ],
      ),
    );
  }
}

class _DecorationGrid extends StatelessWidget {
  const _DecorationGrid({required this.decorations, required this.onTap});
  final List<HouseDecoration> decorations;
  final void Function(HouseDecoration) onTap;

  @override
  Widget build(BuildContext context) {
    if (decorations.isEmpty) {
      return const EmptyState(
        title: '还没有装饰',
        message: '用成长币去扭蛋机抽一个吧。',
        icon: Icons.auto_awesome_outlined,
      );
    }
    // 装饰网格是「纯展示」网格，比内容网格多铺一列更紧凑：
    // 统一体系的 gridColumns + 1，并 clamp 到 [3, 6] 避免极端宽度下碎成一条。
    final r = Responsive.of(context);
    final columns = (r.gridColumns + 1).clamp(3, 6);
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.92,
      ),
      itemCount: decorations.length,
      itemBuilder: (context, index) => _DecorationTile(
        decoration: decorations[index],
        onTap: () => onTap(decorations[index]),
      ),
    );
  }
}

class _DecorationTile extends StatelessWidget {
  const _DecorationTile({required this.decoration, required this.onTap});
  final HouseDecoration decoration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final owned = decoration.owned;
    final equipped = decoration.equipped;
    final color = equipped
        ? p.brandPrimary
        : (owned ? p.success : p.textSecondary);

    return TvFocus(
      borderRadius: 16,
      onTap: onTap,
      child: Opacity(
        opacity: owned ? 1 : 0.45,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: p.surfacePrimary,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: equipped
                  ? p.success.withValues(alpha: 0.6)
                  : p.borderDefault,
              width: equipped ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                owned ? decoration.emoji : '❔',
                style: const TextStyle(fontSize: 28),
              ),
              const SizedBox(height: 6),
              Text(
                decoration.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                equipped ? '展示中' : (owned ? '点击展示' : decoration.rarityLabel),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(fontSize: 10, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BadgeGrid extends StatelessWidget {
  const _BadgeGrid({required this.badges, this.newCodes = const {}});
  final List<GrowthBadge> badges;

  /// 刚解锁的徽章 code，加光晕
  final Set<String> newCodes;

  @override
  Widget build(BuildContext context) {
    if (badges.isEmpty) {
      return const EmptyState(
        title: '还没有徽章',
        message: '完成每日任务、坚持学习就能获得徽章。',
        icon: Icons.military_tech_outlined,
      );
    }
    // 徽章墙与内容网格同档：直接用统一体系的列数（compact 2 → xlarge 6）。
    final columns = Responsive.of(context).gridColumns;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 1.05,
      ),
      itemCount: badges.length,
      itemBuilder: (context, index) => _BadgeTile(
        badge: badges[index],
        isNew: newCodes.contains(badges[index].code),
      ),
    );
  }
}

/// 徽章瓦片（阶段 1.2）。
///
/// 未获得的徽章不直接显示 🔒，而是显示「剪影 + 问号」：
/// 剪影保留徽章图标形状，孩子能看出「这里有一个东西还没拿到」，
/// 比一个锁更有悬念，也不会把成就提前泄底。
class _BadgeTile extends StatelessWidget {
  const _BadgeTile({required this.badge, this.isNew = false});
  final GrowthBadge badge;

  /// 刚解锁的徽章加一圈光晕
  final bool isNew;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final earned = badge.earned;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: earned ? p.surfacePrimary : p.surfaceSecondary,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: earned
              ? (isNew ? p.accent : p.success.withValues(alpha: 0.45))
              : p.borderDefault,
          width: isNew ? 2.5 : 1,
        ),
        boxShadow: isNew
            ? [
                BoxShadow(
                  color: p.accent.withValues(alpha: 0.45),
                  blurRadius: 18,
                  spreadRadius: 2,
                ),
              ]
            : null,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (earned)
            Text(badge.icon, style: const TextStyle(fontSize: 28))
          else
            // 剪影：同形状但只剩深色轮廓
            ColorFiltered(
              colorFilter: ColorFilter.mode(
                p.textPrimary.withValues(alpha: 0.16),
                BlendMode.srcIn,
              ),
              child: Text(badge.icon, style: const TextStyle(fontSize: 28)),
            ),
          const SizedBox(height: 8),
          Text(
            earned ? badge.title : '？',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: earned ? p.textPrimary : p.textSecondary,
            ),
          ),
          const SizedBox(height: 3),
          Flexible(
            child: Text(
              earned ? badge.description : '继续努力就能解锁',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall?.copyWith(
                color: earned ? null : p.textSecondary.withValues(alpha: 0.7),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
