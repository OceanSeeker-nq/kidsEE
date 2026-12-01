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
import 'screens/growth_screen.dart';
import 'screens/home_screen.dart';
import 'screens/me_screen.dart';
import 'screens/parent_screens.dart';
import 'screens/words_screen.dart';
import 'screens/library_screen.dart';
import 'theme.dart';
import 'ukids_child_theme.dart';
import 'widgets.dart';
import 'widgets/child_home_top_bar.dart';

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
            darkTheme: buildTheme(
              formFactor: formFactor,
              brightness: Brightness.dark,
            ),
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
                  child: TvNavigationScope(
                    child: child ?? const SizedBox.shrink(),
                  ),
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
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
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

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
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
                ? const [
                    Color(0xFF141C18),
                    Color(0xFF18211C),
                    Color(0xFF161F1A),
                  ]
                : const [
                    Color(0xFFFDF8EC),
                    Color(0xFFF3EEDD),
                    Color(0xFFE8F1E4),
                  ],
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
                color: p.isDark
                    ? const Color(0x1A4A6B57)
                    : const Color(0x44F7C357),
              ),
            ),
            Positioned(
              bottom: -160,
              left: -100,
              child: _Glow(
                size: 420,
                color: p.isDark
                    ? const Color(0x183E5B49)
                    : const Color(0x3A93C47D),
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
                            CurvedAnimation(
                              parent: _controller,
                              curve: Curves.easeInOut,
                            ),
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
                  Icon(
                    Icons.cloud_off_rounded,
                    size: 52,
                    color: context.palette.error,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '暂时连不上服务器',
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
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
                      minimumSize: const WidgetStatePropertyAll(
                        Size.fromHeight(48),
                      ),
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
    // 儿童模式强制横屏。
    //
    // 原版 `NewChildHomeActivity` 在 Manifest 里是
    // `android:screenOrientation="sensorLandscape"`（0x6），
    // 手机和平板都锁横屏；家长端 `ParentClientHomeActivity` 才是竖屏。
    //
    // Flutter 只有一个 Activity，所以只能运行时切：进入儿童模式锁横屏，
    // 离开时（push 家长端 / 选人页）由对应页面自己恢复。
    _lockLandscape();
  }

  /// 锁横屏（仅 Android 手机 / 平板；TV 本来就是横屏，无副作用）。
  ///
  /// 用 `sensorLandscape` 语义：允许左右两个横向方向，不允许竖屏。
  ///
  /// 同时进入**沉浸式全屏**（`immersiveSticky`）隐藏状态栏 + 导航栏：
  /// 原版儿童模式顶部没有信号 / 时间 / 电量那一行（见 `_compare/orig-today.png`
  /// 顶部全是背景色 #FFFBF4）。孩子专心看，不该被系统栏打断。
  void _lockLandscape() {
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  /// 释放方向锁，恢复四方向可旋转 + 恢复系统栏（离开儿童模式时用）。
  void _unlockLandscape() {
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    WidgetsBinding.instance.removeObserver(this);
    // 释放横屏锁：回到 App 根（选人页 / 家长端）时应恢复可旋转。
    _unlockLandscape();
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
    // 家长端原版是强制竖屏（`ParentClientHomeActivity` 的
    // `screenOrientation="portrait"`）。从横屏的儿童模式进入前，
    // 必须先把方向切成竖屏、恢复状态栏，否则家长端会被迫横屏、布局错乱。
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const ParentShell()));
    // 返回儿童模式时重新锁横屏 + 沉浸式。
    if (mounted) _lockLandscape();
    if (context.mounted) {
      AppScope.read(context).refreshHomeSilently();
    }
  }

  void _openSearch() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const LibraryScreen()));
  }

  /// 头像菜单：原版「头像 → 个人空间」的等价物，
  /// 把词句库 / 成长 / 我的 / 切换孩子这四个入口收在这里，
  /// 避免在今日页堆一排卡片抢占内容。
  Future<void> _handleAvatarMenu(String value) async {
    final state = AppScope.read(context);
    switch (value) {
      case 'words':
        await Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const WordsScreen()));
        break;
      case 'growth':
        await Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const GrowthScreen()));
        break;
      case 'me':
        await Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const MeScreen()));
        break;
      case 'switch':
        state.switchProfile();
        break;
    }
    if (mounted) state.refreshHomeSilently();
  }

  /// 头像菜单项（词句库 / 成长 / 我的 / 切换孩子）。
  List<PopupMenuEntry<String>> _avatarMenuItems(BuildContext context) {
    return const [
      PopupMenuItem<String>(value: 'words', child: Text('词句库')),
      PopupMenuItem<String>(value: 'growth', child: Text('成长')),
      PopupMenuItem<String>(value: 'me', child: Text('我的')),
      PopupMenuDivider(),
      PopupMenuItem<String>(value: 'switch', child: Text('切换孩子')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final pages = const [HomeScreen(), ExploreScreen()];
    final body = IndexedStack(index: state.childTab, children: pages);
    // 原版 `child_activity_level_xt` → `Level X`。
    final levelNumber =
        state.home?.level.id ?? state.activeProfile?.currentLevelId ?? 0;
    final levelLabel = levelNumber > 0 ? 'Level $levelNumber' : '';

    // 原版 `activity_new_children_home_layout.xml`：
    // 全屏 #FFFBF4，顶部悬浮栏（头像 / 胶囊 Tab / 搜索+家长），
    // 下面是内容区。没有底部导航、没有侧栏。
    // 不给顶部加 SafeArea：原版是**全屏绘制 + 沉浸式**，
    // 顶栏直接贴在 y=0（状态栏叠在上面）——
    // 实测原版 Tab 胶囊 y=18，如果套 SafeArea 会被推到 y=58。
    // 只保留左右（刘海屏横屏时两侧有安全区）。
    return Scaffold(
      backgroundColor: UkidsChildColors.bg,
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            ChildHomeTopBar(
              profile: state.activeProfile,
              levelLabel: levelLabel,
              selected: state.childTab,
              onSelect: state.setChildTab,
              onSearch: _openSearch,
              onParent: () => _openParent(context),
              menuBuilder: _avatarMenuItems,
              onAvatarMenuItem: _handleAvatarMenu,
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}
