import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../models.dart';
import '../parent_gate.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'parent_screens.dart';

/// 选孩子页。
///
/// 单机化之后这里同时承担两个职责：
///   * 选一个孩子进入孩子端
///   * 一个孩子都没有时，引导家长先去建一个
///
/// 之前它跟 `LoginScreen` 挤在 `auth_screens.dart` 里，单机版删掉登录后
/// 单独拆出来 —— 这个页面仍然是启动后的第一个界面，不能删。
class ProfilePickerScreen extends StatefulWidget {
  const ProfilePickerScreen({super.key});

  @override
  State<ProfilePickerScreen> createState() => _ProfilePickerScreenState();
}

class _ProfilePickerScreenState extends State<ProfilePickerScreen> {
  String? _busyId;
  String? _error;

  Future<void> _select(Profile profile) async {
    if (_busyId != null) return;
    setState(() {
      _busyId = profile.id;
      _error = null;
    });
    try {
      await AppScope.read(context).selectProfile(profile);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _openParent(BuildContext context) async {
    final allowed = await ensureParentAccess(context, force: true);
    if (!allowed || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ParentShell()),
    );
    if (context.mounted) {
      try {
        await AppScope.read(context).refreshProfiles();
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final r = Responsive.of(context);
    // 原来的断点 1180 / 720 是「3 列 / 2 列 / 1 列」。
    // 这里的卡片是「头像 + 名字 + 两个 Pill + 底部动作行」的高卡片，
    // 不像内容封面那类矮卡片可以铺到 5–6 列，所以在 gridColumns 的
    // 基础上压掉两档：compact 2→1（保证不溢出），medium 3→2，
    // expanded 及以上封顶 3 列。
    final columns = (r.gridColumns - 2).clamp(1, 3);
    return Scaffold(
      body: PageFrame(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const BrandMark(size: 44),
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: () => _openParent(context),
                    icon: const Icon(Icons.lock_outline_rounded, size: 18),
                    label: const Text('家长中心'),
                  ),
                ],
              ),
              const SizedBox(height: 44),
              Text('今天想陪谁一起长大？', style: theme.textTheme.displaySmall),
              const SizedBox(height: 8),
              Text(
                state.family?['name']?.toString() ?? '我的家庭',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: context.palette.textSecondary,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 14),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.palette.error,
                  ),
                ),
              ],
              const SizedBox(height: 28),
              if (state.profiles.isEmpty)
                SoftCard(
                  child: EmptyState(
                    title: '还没有孩子档案',
                    message: '请进入家长中心创建一个档案，设置昵称和起始级别。',
                    icon: Icons.child_care_rounded,
                    action: FilledButton.icon(
                      onPressed: () => _openParent(context),
                      icon: const Icon(Icons.add_rounded, size: 19),
                      label: const Text('去创建'),
                    ),
                  ),
                )
              else
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: state.profiles.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 18,
                    crossAxisSpacing: 18,
                    // 单列（手机）时卡片内容更紧凑，但头像 + 名字 + 两个 Pill
                    // + 底部动作行仍需约 200px；给到 210 避免 390 宽屏溢出。
                    mainAxisExtent: columns == 1 ? 210 : 240,
                  ),
                  itemBuilder: (context, index) {
                    final profile = state.profiles[index];
                    return _ProfileCard(
                      profile: profile,
                      busy: _busyId == profile.id,
                      disabled: _busyId != null && _busyId != profile.id,
                      onTap: () => _select(profile),
                    );
                  },
                ),
              const SizedBox(height: 34),
              Center(
                child: Column(
                  children: [
                    Text(
                      '屏幕时间会按「有效观看」自动记录，暂停、切后台都不计时。',
                      style: theme.textTheme.labelSmall,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.profile,
    required this.busy,
    required this.disabled,
    required this.onTap,
  });

  final Profile profile;
  final bool busy;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final color = profile.color;
    return Opacity(
      opacity: disabled ? 0.55 : 1,
      child: TvFocus(
        borderRadius: 28,
        onTap: disabled ? null : onTap,
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                color.withValues(alpha: p.isDark ? 0.22 : 0.18),
                p.surfacePrimary,
                color.withValues(alpha: p.isDark ? 0.10 : 0.07),
              ],
            ),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: color.withValues(alpha: p.isDark ? 0.40 : 0.25),
            ),
            boxShadow: [
              BoxShadow(
                color: p.isDark
                    ? const Color(0x33000000)
                    : context.palette.textPrimary.withValues(alpha: 0.06),
                blurRadius: 28,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: Stack(
            children: [
              Positioned(
                right: -12,
                top: -18,
                child: Text(
                  profile.avatar,
                  // 装饰性大表情：深色下改成一个「更亮一点的水印」，
                  // 纯白会变成一块刺眼的亮斑。
                  style: TextStyle(
                    fontSize: 104,
                    color: p.isDark
                        ? Colors.white.withValues(alpha: 0.10)
                        : Colors.white.withValues(alpha: 0.65),
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 32,
                    backgroundColor: p.surfaceSecondary,
                    child: Text(profile.avatar, style: const TextStyle(fontSize: 34)),
                  ),
                  const Spacer(),
                  Text(profile.name, style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      Pill(
                        label: '${profile.levelCode} ${profile.level?.name ?? ''}'.trim(),
                        color: p.brandPrimary,
                        background: p.surfacePrimary.withValues(alpha: 0.85),
                        compact: true,
                      ),
                      Pill(
                        label: '⭐ ${profile.stars}',
                        color: p.dataGold,
                        background: p.surfacePrimary.withValues(alpha: 0.85),
                        compact: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text(
                        busy ? '正在生成今天的计划…' : '开始今天的成长',
                        style: theme.textTheme.labelMedium?.copyWith(color: color),
                      ),
                      const SizedBox(width: 6),
                      if (busy)
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: color),
                        )
                      else
                        Icon(Icons.arrow_forward_rounded, size: 16, color: color),
                    ],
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
