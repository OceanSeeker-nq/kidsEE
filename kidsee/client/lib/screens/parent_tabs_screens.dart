import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../local/local_mode.dart';
import '../models.dart';
import '../motion.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets.dart';
import 'parent_collection_screens.dart';
import 'parent_content_screens.dart';
import 'parent_playlist_screens.dart';
import 'parent_settings_screens.dart';
import 'parent_words_screens.dart';
import 'family_home_screen.dart';
import 'placement_screen.dart';
import 'resource_library_screen.dart';

/* -------------------------------------------------------------------------- */
/* 拓展 Tab：资源货架 + 内容管理 + 播单 + 计划模板                             */
/* -------------------------------------------------------------------------- */

/// 对应原版「拓展」Tab：家长课堂 / 主题 / 英文 / 听听 / 电影资源 + 播单 + 教材伴学。
/// 家庭版把「家长课堂/教材伴学」换成家长自建内容与播单，其余货架保留。
class ParentGrowScreen extends StatefulWidget {
  const ParentGrowScreen({super.key, this.embedded = false});
  final bool embedded;

  @override
  State<ParentGrowScreen> createState() => _ParentGrowScreenState();
}

class _ParentGrowScreenState extends State<ParentGrowScreen> {
  int _section = 1; // 0=计划 1=内容 2=播单

  @override
  Widget build(BuildContext context) {
    final wide = Responsive.of(context).useSideNav;
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(wide ? 32 : 18, wide ? 24 : 16, wide ? 32 : 18, 0),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('拓展', style: Theme.of(context).textTheme.displaySmall),
                    const SizedBox(height: 4),
                    Text(
                      '管理内容库、家庭播单和每日计划模板',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: wide ? 32 : 18),
          child: Wrap(
            spacing: 8,
            children: [
              _SegChip(label: '内容库', icon: Icons.video_library_rounded, selected: _section == 1, onTap: () => setState(() => _section = 1)),
              _SegChip(label: '单词卡', icon: Icons.abc_rounded, selected: _section == 3, onTap: () => setState(() => _section = 3)),
              _SegChip(label: '主题', icon: Icons.collections_bookmark_rounded, selected: _section == 4, onTap: () => setState(() => _section = 4)),
              _SegChip(label: '家庭播单', icon: Icons.queue_music_rounded, selected: _section == 2, onTap: () => setState(() => _section = 2)),
              _SegChip(label: '计划模板', icon: Icons.event_note_rounded, selected: _section == 0, onTap: () => setState(() => _section = 0)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          // 不用 IndexedStack：它会把 5 个页面全部构建，
          // 每个都带自己的 controller 并发请求，切走时容易触发
          // “A TextEditingController was used after being disposed”。
          // 用 KeyedSubtree 只为当前段构建。
          child: KeyedSubtree(
            key: ValueKey('grow-section-$_section'),
            child: switch (_section) {
              0 => const ParentPlanScreen(embedded: true),
              1 => const ParentContentScreen(embedded: true),
              2 => ParentPlaylistScreen(embedded: true, active: true),
              3 => ParentWordsScreen(embedded: true, active: true),
              _ => ParentCollectionsScreen(embedded: true, active: true),
            },
          ),
        ),
      ],
    );
  }
}

class _SegChip extends StatelessWidget {
  const _SegChip({required this.label, required this.icon, required this.selected, required this.onTap});
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocus(
      borderRadius: 99,
      onTap: onTap,
      child: AnimatedContainer(
        // 分段选择器选中态。减少动效时零时长、即时生效。
        duration: context.motion.micro,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? context.palette.brandSubtle : Colors.white,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: selected ? context.palette.success.withValues(alpha: 0.45) : context.palette.borderDefault),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: selected ? context.palette.brandPrimary : context.palette.textSecondary),
            SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? context.palette.brandPrimary : context.palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/* -------------------------------------------------------------------------- */
/* 攻略 Tab：家长指南（本地文章）                                              */
/* -------------------------------------------------------------------------- */

class ParentGuideScreen extends StatelessWidget {
  const ParentGuideScreen({super.key, this.embedded = false});
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = Responsive.of(context).useSideNav;
    return PageFrame(
      child: ListView(
        padding: EdgeInsets.fromLTRB(wide ? 32 : 18, wide ? 24 : 16, wide ? 32 : 18, 36),
        children: [
          Text('攻略', style: theme.textTheme.displaySmall),
          const SizedBox(height: 5),
          Text('给家长的启蒙方法与产品说明', style: theme.textTheme.bodySmall),
          const SizedBox(height: 20),
          for (final article in _articles)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _ArticleCard(article: article),
            ),
        ],
      ),
    );
  }

  static const _articles = [
    (
      title: '怎么用「今日」页开始',
      icon: Icons.wb_sunny_rounded,
      body: '每天打开应用，先看今日计划。核心任务是必做的，拓展任务是可选的。'
          '点任务卡片直接播放，看到 80% 就算完成，星星自动记上。',
    ),
    (
      title: '视频额度和音频额度是分开的',
      icon: Icons.timelapse_rounded,
      body: '「看动画」和「听音频」各有一套每日额度，互不占用。'
          '只有真正播放的时间才计入，暂停和退到后台都不算。'
          '额度用完会在家长中心提示，可以临时解锁 15 分钟。',
    ),
    (
      title: '级别不是随便选的',
      icon: Icons.stairs_rounded,
      body: 'P1–P24 分四个阶段：入门、提高、进阶、熟练。'
          '级别决定每日计划里推荐什么内容。孩子能轻松看懂当前级别时，'
          '可以在家长中心手动上调一级。',
    ),
    (
      title: '禁看内容和仅英文模式',
      icon: Icons.block_rounded,
      body: '在设置里可以针对某个孩子禁看指定内容：禁看之后，'
          '内容库、搜索、详情、计划、播单和播放授权都会统一过滤掉。'
          '「仅英文」开启后，中文内容同样会被全局屏蔽。',
    ),
    (
      title: '为什么建议先完成计划再自由看',
      icon: Icons.checklist_rounded,
      body: '打开「先完成计划」后，孩子只能从今日计划进入播放，'
          '避免一直在内容库里刷到停不下来。'
          '这个开关默认关闭，因为它对低龄孩子可能太严格。',
    ),
    (
      title: '电视端怎么用',
      icon: Icons.tv_rounded,
      body: '电视端不需要输账号，用家长手机生成 6 位配对码，'
          '在电视上输入即可。遥控器方向键可以操作全部界面，'
          '按返回键或 Esc 回到第一个 Tab。',
    ),
    (
      title: '数据在你手里',
      icon: Icons.storage_rounded,
      body: '所有内容、观看记录、孩子档案都存在你自己的服务器上。'
          '家长中心可以导出完整 JSON，不包含密码和 PIN 的哈希。',
    ),
  ];
}

class _ArticleCard extends StatefulWidget {
  const _ArticleCard({required this.article});
  final ({String title, IconData icon, String body}) article;

  @override
  State<_ArticleCard> createState() => _ArticleCardState();
}

class _ArticleCardState extends State<_ArticleCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: InkWell(
        onTap: () => setState(() => _open = !_open),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(widget.article.icon, size: 20, color: context.palette.brandPrimary),
                SizedBox(width: 10),
                Expanded(
                  child: Text(widget.article.title, style: theme.textTheme.titleMedium),
                ),
                AnimatedRotation(
                  turns: _open ? 0.5 : 0,
                  // 手风琴箭头翻转。减少动效时零时长：箭头仍然会翻到朝上，
                  // 因为「展开/收起」这一状态信息不能丢（只去掉旋转过程）。
                  duration: context.motion.short,
                  child: Icon(Icons.expand_more_rounded, color: context.palette.textSecondary),
                ),
              ],
            ),
            if (_open) ...[
              const SizedBox(height: 10),
              Text(widget.article.body, style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}

/* -------------------------------------------------------------------------- */
/* 我的 Tab：宝贝中心 + 设备 + 设置 + 数据                                      */
/* -------------------------------------------------------------------------- */

class ParentMineScreen extends StatelessWidget {
  const ParentMineScreen({
    super.key,
    required this.onOpenSettings,
    required this.onOpenContent,
  });

  final VoidCallback onOpenSettings;
  final VoidCallback onOpenContent;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final wide = Responsive.of(context).useSideNav;
    final profiles = state.profiles;

    return PageFrame(
      child: ListView(
        padding: EdgeInsets.fromLTRB(wide ? 32 : 18, wide ? 24 : 16, wide ? 32 : 18, 36),
        children: [
          Text('我的', style: theme.textTheme.displaySmall),
          const SizedBox(height: 5),
          Text(
            asString(state.family?['name'], '我的家庭'),
            style: theme.textTheme.bodySmall,
          ),
          SizedBox(height: 16),

          // 家庭主页入口（D2）
          TvFocus(
            borderRadius: 20,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const FamilyHomeScreen()),
            ),
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                // 浅紫 → 品牌浅底的渐变：深色下换成深紫。
                gradient: LinearGradient(
                  colors: [
                    context.palette.isDark
                        ? const Color(0xFF2E2A44)
                        : AppColors.softLilac,
                    context.palette.brandSubtle,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: context.palette.borderDefault),
              ),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(Icons.home_rounded, color: context.palette.categoryPurple, size: 24),
                  ),
                  SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('家庭主页', style: theme.textTheme.titleMedium),
                        SizedBox(height: 3),
                        Text(
                          '一屏看清每个孩子今天学了多久、完成多少',
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: context.palette.textSecondary),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // 宝贝中心
          SectionHeader(
            title: '宝贝中心',
            subtitle: '档案、级别、额度都在这里',
            icon: Icons.child_care_rounded,
            action: TextButton.icon(
              onPressed: onOpenSettings,
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: const Text('管理'),
            ),
          ),
          const SizedBox(height: 12),
          if (profiles.isEmpty)
            const SoftCard(
              child: EmptyState(
                title: '还没有孩子档案',
                message: '先在设置里添加第一个孩子。',
                icon: Icons.child_care_rounded,
              ),
            )
          else
            SoftCard(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  for (var i = 0; i < profiles.length; i++) ...[
                    if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
                    _ChildRow(profile: profiles[i]),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 22),

          // 功能入口
          SectionHeader(
            title: '管理',
            subtitle: '家长设置与设备',
            icon: Icons.settings_rounded,
          ),
          const SizedBox(height: 12),
          SoftCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                _MenuRow(
                  icon: Icons.tune_rounded,
                  title: '家长设置',
                  subtitle: '时长、禁播、内容限制、播单锁、设备',
                  onTap: onOpenSettings,
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _MenuRow(
                  icon: Icons.folder_special_rounded,
                  title: '资源库',
                  subtitle: '导入自己的视频、字幕、词卡（软件本身不带内容）',
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const ResourceLibraryScreen()),
                    );
                  },
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _MenuRow(
                  icon: Icons.video_library_rounded,
                  title: '内容管理',
                  subtitle: '上传、编辑、上下架内容',
                  onTap: onOpenContent,
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _MenuRow(
                  icon: Icons.quiz_rounded,
                  title: '测一测级别',
                  subtitle: '答几道小题，看看从哪一级开始合适',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const PlacementScreen()),
                  ),
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _MenuRow(
                  icon: Icons.download_rounded,
                  title: '导出家庭数据',
                  subtitle: 'JSON，不含密码与 PIN 哈希',
                  onTap: () => _export(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),

          // 关于
          SectionHeader(title: '关于', icon: Icons.info_outline_rounded),
          const SizedBox(height: 12),
          SoftCard(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('小芽成长 · 家庭版', style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(
                  '面向单个家庭使用的儿童英语分级与时长管控应用。'
                  '内容、数据与媒体均由家庭自行提供和保管。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                Text(
                  '服务地址：${state.serverUrl}',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _export(BuildContext context) async {
    try {
      final data = await (await localApp(context)).settings.exportData();
      final bytes = Uint8List.fromList(
        utf8.encode(const JsonEncoder.withIndent('  ').convert(data)),
      );
      final stamp = DateTime.now().toIso8601String().substring(0, 10);
      final uri = await FilePicker.saveFile(
        fileName: 'kidsee-backup-$stamp.json',
        bytes: bytes,
        mimeType: 'application/json',
        dialogTitle: '导出家庭数据',
      );
      if (!context.mounted) return;
      if (uri != null) {
        showAppSnack(context, '已导出家庭数据（${(bytes.length / 1024).toStringAsFixed(1)} KB）');
      }
    } catch (e) {
      if (context.mounted) showAppSnack(context, friendlyError(e), error: true);
    }
  }
}

class _ChildRow extends StatelessWidget {
  const _ChildRow({required this.profile});
  final Profile profile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: profile.color.withValues(alpha: 0.2),
            child: Text(profile.avatar, style: const TextStyle(fontSize: 20)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(profile.name, style: theme.textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  '${profile.levelCode} · ${profile.level?.name ?? ''}',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
          Pill(
            label: '${profile.stars} 星',
            icon: Icons.star_rounded,
            color: AppColors.chartVideo,
            compact: true,
          ),
        ],
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Icon(icon, size: 20, color: context.palette.brandPrimary),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  SizedBox(height: 2),
                  Text(subtitle, style: theme.textTheme.labelSmall),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: context.palette.textSecondary),
          ],
        ),
      ),
    );
  }
}
