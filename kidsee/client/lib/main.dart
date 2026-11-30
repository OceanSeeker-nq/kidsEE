import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_scope.dart';
import 'app_state.dart';
import 'audio_handler.dart';
import 'local/local_app.dart';
import 'local/local_db.dart';
import 'local/local_mode.dart';
import 'motion.dart';
import 'parent_gate.dart';
import 'responsive.dart';
import 'screens/explore_screen.dart';
import 'screens/profile_picker_screen.dart';
import 'screens/home_screen.dart';
import 'screens/parent_screens.dart';
import 'theme.dart';
import 'widgets.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 单机模式：先把本地库开起来，再 runApp。
  //
  // 为什么必须在这里做：
  //   `flutter_cache_manager`（图片缓存）也会抢 sqflite 去建自己的库。
  //   两边同时 `BEGIN EXCLUSIVE` 会报 `SQLITE_BUSY: database is locked`。
  //   在 runApp 之前初始化，就错开了窗口。
  //
  // 失败不阻塞启动：宁可首页报「数据库不可用」，也不要白屏。
  if (kLocalMode) {
    try {
      await LocalDb.open();
    } catch (e, st) {
      debugPrint('[local] 本地库初始化失败: $e\n$st');
    }
  }

  runApp(const SproutApp());
}

class SproutApp extends StatefulWidget {
  const SproutApp({super.key});

  @override
  State<SproutApp> createState() => _SproutAppState();
}

class _SproutAppState extends State<SproutApp> {
  late final AppState _state;

  @override
  void initState() {
    super.initState();
    _state = AppState();
    _state.boot();
    // 阶段 C1：后台音频服务。
    //
    // 必须等数据库就绪后再起，不能和 boot() 并发。原因：
    // AudioService.init → flutter_cache_manager（audio_service 的传递依赖）
    // 会在它自己的 CacheObjectProvider.open() 里先开一个 sqflite 库，
    // 而 sqflite 在 Android 上对同一进程的打开是串行的，两个
    // openDatabase 同时跑就会互相抢锁，抛：
    //   DatabaseException(database is locked (code 5 SQLITE_BUSY))
    //     sql 'BEGIN EXCLUSIVE'
    // 这是未捕获异常，会直接把当前帧打白（家长中心切 Tab 必现白屏）。
    //
    // 仍然不 await：音频服务要注册前台服务，慢一点不该拖住首屏。
    unawaited(_initAudioAfterBoot());
  }

  /// 等本地库开完再拉起后台音频，避免与 sqflite 的打开事务抢锁。
  Future<void> _initAudioAfterBoot() async {
    try {
      await LocalApp.instance();
    } catch (e) {
      // 库打不开就别再碰音频了，交给页面自己的错误分支。
      debugPrint('[audio] 跳过初始化（数据库不可用）：$e');
      return;
    }
    await AudioHandlerHolder.init();
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: _state,
      child: AnimatedBuilder(
        animation: _state,
        builder: (context, _) {
          // 形态维度：TV 优先，其次是窗口宽度决定的平板。
          //
          // 「TV」不能靠宽度判断 —— 一台接鼠标的大屏平板逻辑宽也可能过 960dp。
          // 这里用 tvMode 开关（产品显式声明）+ 宽度双重判定：
          // 开了 TV 模式就是 TV，否则按宽度区分手机/平板。
          //
          // 用 `windowSizeForWidth` 而不是 `Responsive.of(context)`：
          // 后者内部依赖这个 context 的 MediaQuery，而 MaterialApp 上方的
          // context 在窗口尺寸变化时不一定重建；显式取宽度更直白。
          final window = windowSizeForWidth(MediaQuery.sizeOf(context).width);
          final formFactor = _state.useTvLayout
              ? FormFactor.tv
              : window.index >= WindowSize.expanded.index
                  ? FormFactor.tablet
                  : FormFactor.mobile;
          return MaterialApp(
            title: '小芽成长',
            debugShowCheckedModeBanner: false,
            // 明暗双主题：跟随系统。
            // design.md 缺口 #1（无深色主题）由此关闭。
            theme: buildTheme(formFactor: formFactor),
            darkTheme: buildTheme(formFactor: formFactor, brightness: Brightness.dark),
            themeMode: ThemeMode.system,
            scrollBehavior: const _AppScrollBehavior(),
            builder: (context, child) {
              final media = MediaQuery.of(context);
              return TvFormFactor(
                // 向整个子树广播形态，PageFrame 据此加 TV 安全区。
                isTv: _state.useTvLayout,
                child: MediaQuery(
                  data: media.copyWith(
                    // 字号缩放已由 buildTheme 里的 FormFactor.scale 处理，
                    // 这里不再叠一层 TextScaler，否则 TV 会被放大两遍（1.08²）。
                    viewInsets: media.viewInsets,
                  ),
                  child: TvNavigationScope(child: child ?? const SizedBox.shrink()),
                ),
              );
            },
            home: const RootGate(),
          );
        },
      ),
    );
  }
}

class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) {
    return child;
  }
}

class RootGate extends StatelessWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.booting) return const SplashScreen();
    if (state.bootError != null && !state.isLoggedIn) {
      return BootErrorScreen(message: state.bootError!);
    }
    // 单机模式没有登录页，isLoggedIn 恒为 true，直接进选孩子。
    if (state.activeProfile == null) return const ProfilePickerScreen();
    return const ChildShell();
  }
}

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  // LOGO 呼吸是纯粹的装饰，减少动效时应当完全不跑（而不是变快）。
  // 启动页本身没有进度含义，停在终态即可：缩放回落到 1.0（见 build 里的判断）。
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  /// 系统「移除动画」开关的当前值。
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // AnimationController 在 initState 里创建时读不到 MediaQuery，
    // 只有 didChangeDependencies 能安全拿到 context.motion；
    // 系统无障碍设置变化时这里也会被再次调用。
    final reduce = context.motion.reduce;
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;
    if (reduce) {
      // 循环呼吸动画：停掉即可。value 停在 0 不会让 LOGO 消失——
      // build 里 reduce 时直接用静态 scale 1.0，不走 Tween。
      _controller.stop();
    } else {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: p.isDark
                ? const [Color(0xFF141C18), Color(0xFF18211C), Color(0xFF161F1A)]
                : const [Color(0xFFFDF8EC), Color(0xFFF3EEDD), Color(0xFFE8F1E4)],
          ),
        ),
        child: Stack(
          children: [
            // 启动页光斑：深色下降低透明度并换成墨绿，避免刺眼。
            Positioned(
              top: -120,
              right: -80,
              child: _Glow(
                size: 380,
                color: p.isDark ? const Color(0x1A4A6B57) : const Color(0x44F7C357),
              ),
            ),
            Positioned(
              bottom: -160,
              left: -100,
              child: _Glow(
                size: 420,
                color: p.isDark ? const Color(0x183E5B49) : const Color(0x3A93C47D),
              ),
            ),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ScaleTransition(
                    scale: _reduceMotion
                        // 减少动效：固定在中值 1.0，LOGO 正常大小、不呼吸。
                        ? const AlwaysStoppedAnimation<double>(1.0)
                        : Tween<double>(begin: 0.96, end: 1.03).animate(
                            CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
                          ),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(34),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.ink.withValues(alpha: 0.16),
                            blurRadius: 44,
                            offset: const Offset(0, 20),
                          ),
                          // ↑ logo 投影是品牌固定值（图标自带浅色底），不随主题切。
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Image.asset(
                        'assets/branding/app-icon.png',
                        width: 132,
                        height: 132,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(height: 26),
                  const BrandMark(size: 46, compact: false),
                  const SizedBox(height: 14),
                  Text(
                    '每天一点点，长成自己的样子',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: p.textSecondary,
                          letterSpacing: 1.2,
                        ),
                  ),
                  const SizedBox(height: 38),
                  const SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(strokeWidth: 2.6),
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

class _Glow extends StatelessWidget {
  const _Glow({required this.size, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class BootErrorScreen extends StatelessWidget {
  const BootErrorScreen({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Scaffold(
      body: PageFrame(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SoftCard(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandMark(size: 48),
                  const SizedBox(height: 28),
                  Icon(Icons.cloud_off_rounded, size: 52, color: context.palette.error),
                  const SizedBox(height: 16),
                  Text('暂时连不上服务器', style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                  const SizedBox(height: 10),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '服务器地址：${state.serverUrl}',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  const SizedBox(height: 24),
                  AsyncActionButton(
                    label: '重新连接',
                    icon: Icons.refresh_rounded,
                    expand: true,
                    onPressed: () => state.boot(),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    style: ButtonStyle(
                      minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
                    ),
                    onPressed: () => state.logout(),
                    child: const Text('换一个家庭账号'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ChildShell extends StatefulWidget {
  const ChildShell({super.key});

  @override
  State<ChildShell> createState() => _ChildShellState();
}

class _ChildShellState extends State<ChildShell> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_handleKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      final state = AppScope.read(context);
      if (state.childTab != 0) {
        state.setChildTab(0);
        return true;
      }
    }
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      AppScope.read(context).refreshHomeSilently();
    }
  }

  Future<void> _openParent(BuildContext context) async {
    final allowed = await ensureParentAccess(context);
    if (!allowed || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ParentShell()),
    );
    if (context.mounted) {
      AppScope.read(context).refreshHomeSilently();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    // 导航形态（侧栅栏 / 底栏）由统一断点决定，与家长端保持一致。
    // 原为 `width >= 900`：900 不在任何标准档位上，
    // 导致孩子端与家长端在同一台设备上可能出现「一边侧栏一边底栏」。
    final wide = Responsive.of(context).useSideNav;
    final pages = const [
      HomeScreen(),
      ExploreScreen(),
    ];
    final body = IndexedStack(index: state.childTab, children: pages);
    final subtitle = state.home?.level.name ?? state.activeProfile?.level?.name ?? '';

    return Scaffold(
      body: wide
          ? Row(
              children: [
                _ChildRail(
                  selected: state.childTab,
                  onSelect: state.setChildTab,
                  profileName: state.displayName,
                  levelName: subtitle,
                  onParent: () => _openParent(context),
                  tv: state.useTvLayout,
                ),
                Expanded(child: body),
              ],
            )
          : body,
      bottomNavigationBar: wide
          ? null
          : _ChildBottomNav(
              selected: state.childTab,
              onSelect: state.setChildTab,
              onParent: () => _openParent(context),
              tv: state.useTvLayout,
            ),
    );
  }
}

class _NavItem {
  const _NavItem(this.icon, this.selectedIcon, this.label);
  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

const _childNavItems = [
  _NavItem(Icons.wb_sunny_outlined, Icons.wb_sunny_rounded, '今日'),
  _NavItem(Icons.explore_outlined, Icons.explore_rounded, '探索'),
];

class _ChildRail extends StatelessWidget {
  const _ChildRail({
    required this.selected,
    required this.onSelect,
    required this.profileName,
    required this.levelName,
    required this.onParent,
    required this.tv,
  });

  final int selected;
  final ValueChanged<int> onSelect;
  final String profileName;
  final String levelName;
  final VoidCallback onParent;
  final bool tv;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final p = context.palette;
    return Container(
      width: tv ? 236 : 214,
      decoration: BoxDecoration(
        color: p.surfacePrimary,
        border: Border(right: BorderSide(color: p.borderDefault)),
      ),
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(18, 22, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: BrandMark(size: 40),
              ),
              const SizedBox(height: 28),
              Expanded(
                child: ListView(
                  children: [
                    for (var i = 0; i < _childNavItems.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _RailItem(
                          icon: _childNavItems[i].icon,
                          selectedIcon: _childNavItems[i].selectedIcon,
                          label: _childNavItems[i].label,
                          selected: selected == i,
                          tv: tv,
                          onTap: () => onSelect(i),
                        ),
                      ),
                  ],
                ),
              ),
              const Divider(height: 24),
              _ProfileChip(
                name: profileName,
                levelName: levelName,
                avatar: state.activeProfile?.avatar ?? '🌱',
                color: state.activeProfile?.color ?? context.palette.accent,
                onTap: onParent,
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: onParent,
                icon: const Icon(Icons.lock_outline_rounded, size: 17),
                label: const Text('家长中心'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.tv,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool tv;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = selected ? p.brandPrimary : p.textSecondary;
    return TvFocus(
      borderRadius: 16,
      onTap: onTap,
      // 侧边导航是「当前在哪一页」的核心信息，必须带 selected 状态；
      // 文案说明去哪（「今日」「探索」），不描述图标。
      semanticLabel: label,
      semanticSelected: selected,
      semanticHint: selected ? null : '回车进入$label',
      child: AnimatedContainer(
        // 时长走统一刻度：减少动效时归零，选中态瞬间切换（颜色/底色仍可见）。
        duration: context.motion.short,
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: tv ? 17 : 14),
        decoration: BoxDecoration(
          color: selected ? p.brandSubtle : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Icon(selected ? selectedIcon : icon, size: tv ? 25 : 22, color: fg),
            ),
            const SizedBox(width: 13),
            Text(
              label,
              style: TextStyle(
                fontSize: tv ? 16 : 15,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: fg,
              ),
            ),
            const Spacer(),
            if (selected)
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProfileChip extends StatelessWidget {
  const _ProfileChip({
    required this.name,
    required this.levelName,
    required this.avatar,
    required this.color,
    required this.onTap,
  });

  final String name;
  final String levelName;
  final String avatar;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 读成「当前孩子 朵朵，级别 L2。可切换孩子」——把右上角的箭头
    // 从「一个图标」变成一句可理解的动作。
    final label = levelName.isEmpty ? '当前孩子 $name' : '当前孩子 $name，$levelName';
    final p = context.palette;
    return TvFocus(
      borderRadius: 16,
      onTap: onTap,
      semanticLabel: label,
      semanticHint: '切换孩子或进入家长中心',
      child: Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 19,
              // 头像圆底：深色下不能是纯白（会变成一块亮斑）。
              backgroundColor: p.surfaceSecondary,
              child: Text(avatar, style: const TextStyle(fontSize: 20)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall),
                  if (levelName.isNotEmpty)
                    Text(
                      levelName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                ],
              ),
            ),
            ExcludeSemantics(
              child: Icon(Icons.swap_horiz_rounded, size: 18, color: p.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChildBottomNav extends StatelessWidget {
  const _ChildBottomNav({
    required this.selected,
    required this.onSelect,
    required this.onParent,
    required this.tv,
  });

  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onParent;
  final bool tv;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: p.surfacePrimary,
        border: Border(top: BorderSide(color: p.borderDefault)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: tv ? 78 : 68,
          child: Row(
            children: [
              for (var i = 0; i < _childNavItems.length; i++)
                Expanded(
                  child: TvFocus(
                    borderRadius: 14,
                    onTap: () => onSelect(i),
                    // 底部导航只有图标 + 小字，合并读成「今日，已选中」。
                    semanticLabel: _childNavItems[i].label,
                    semanticSelected: selected == i,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            selected == i ? _childNavItems[i].selectedIcon : _childNavItems[i].icon,
                            size: tv ? 27 : 23,
                            color: selected == i ? p.brandPrimary : p.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _childNavItems[i].label,
                          style: TextStyle(
                            fontSize: tv ? 13 : 11,
                            fontWeight: selected == i ? FontWeight.w800 : FontWeight.w600,
                            color: selected == i ? p.brandPrimary : p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: TvFocus(
                  borderRadius: 14,
                  onTap: onParent,
                  semanticLabel: '家长',
                  semanticHint: '需要家长验证',
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ExcludeSemantics(
                        child: Icon(
                          Icons.lock_outline_rounded,
                          size: tv ? 25 : 21,
                          color: p.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '家长',
                        style: TextStyle(
                          fontSize: tv ? 13 : 11,
                          fontWeight: FontWeight.w600,
                          color: p.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
