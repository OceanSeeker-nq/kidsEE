import 'package:flutter/material.dart';
import 'package:kidsee/app_scope.dart';
import 'package:kidsee/app_state.dart';
import 'package:kidsee/models.dart';
import 'package:kidsee/theme.dart';

/// 构造已登录的 AppState，用来渲染需要登录态的页面。
///
/// 不调用 boot()：避免真实网络请求和 SharedPreferences。
/// 直接给字段赋值即可，因为 AppState 的字段都是 public 可写的。
AppState loggedInState({
  String profileName = '朵朵',
  int levelId = 5,
  bool tvMode = false,
  bool parentVerified = false,
}) {
  final state = AppState();
  state.booting = false;
  state.bootError = null;
  state.token = 'test-token';
  state.user = {
    'id': 'user_parent',
    'displayName': '家长',
    'role': 'parent',
  };
  state.family = {'id': 'fam_family', 'name': '我们的家'};
  state.familySettings = {
    'only_english': '0',
    'weekly_goal_min': '150',
    'limit_level_browse': '0',
    'max_devices': '4',
  };
  state.levels = mockLevels();
  final profile = mockProfile(name: profileName, levelId: levelId);
  state.profiles = [profile];
  state.activeProfile = profile;
  state.tvMode = tvMode;
  state.parentVerified = parentVerified;
  state.home = mockHome(profile);
  return state;
}

/// 未登录状态（登录页用）。
AppState loggedOutState() {
  final state = AppState();
  state.booting = false;
  state.bootError = null;
  state.token = null;
  return state;
}

/// 把 state 包进 AppScope，便于直接 pump。
///
/// 注意：必须提供 Scaffold。页面内部的 PopupMenuButton / InkWell 需要
/// Material 祖先，否则会渲染异常并报出离奇的溢出错误。
Widget wrapWithScope(
  AppState state,
  Widget child, {
  bool scaffold = true,
}) {
  return AppScope(
    state: state,
    child: MaterialApp(
      // 带上真实主题：否则 `context.palette` 会退化成 Material 默认色，
      // 深色/三形态的回归完全测不到。
      theme: buildTheme(),
      darkTheme: buildTheme(brightness: Brightness.dark),
      themeMode: ThemeMode.light,
      home: scaffold ? Scaffold(body: child) : child,
      debugShowCheckedModeBanner: false,
    ),
  );
}

/// 直接把页面包在**深色**主题里（深色回归用）。
Widget wrapWithDarkScope(
  AppState state,
  Widget child, {
  bool scaffold = true,
  FormFactor formFactor = FormFactor.mobile,
}) {
  return AppScope(
    state: state,
    child: MaterialApp(
      theme: buildTheme(formFactor: formFactor, brightness: Brightness.dark),
      home: scaffold ? Scaffold(body: child) : child,
      debugShowCheckedModeBanner: false,
    ),
  );
}

Level mockLevel({int id = 5, String code = 'P5', String name = '快乐日常'}) {
  return Level.fromJson({
    'id': id,
    'code': code,
    'name': name,
    'stage': '入门',
    'ageMin': 4,
    'ageMax': 6,
    'difficulty': 2,
    'targetVideoMin': 15,
    'targetAudioMin': 15,
    'wordTarget': 500,
    'hoursTarget': 150,
    'description': '用短句描述一天的生活，开始理解连续对话。',
    'sort': id,
  });
}

List<Level> mockLevels() {
  return List.generate(24, (i) {
    final id = i + 1;
    return mockLevel(id: id, code: 'P$id', name: '级别 $id');
  });
}

Map<String, dynamic> _levelJson(int id) => {
      'id': id,
      'code': 'P$id',
      'name': id == 5 ? '快乐日常' : '级别 $id',
      'stage': '入门',
      'ageMin': 4,
      'ageMax': 6,
      'difficulty': 2,
      'targetVideoMin': 15,
      'targetAudioMin': 15,
      'wordTarget': 500,
      'hoursTarget': 150,
      'description': '用短句描述一天的生活，开始理解连续对话。',
      'sort': id,
    };

Profile mockProfile({String name = '朵朵', int levelId = 5}) {
  return Profile.fromJson({
    'id': 'child_duoduo',
    'name': name,
    'avatar': '🌼',
    'color': '#F4A261',
    'birthDate': '2021-06-01',
    'currentLevelId': levelId,
    'stars': 12,
    'level': _levelJson(levelId),
  });
}

Map<String, dynamic> mockTaskJson({
  String id = 'task_1',
  String kind = 'watch',
  String title = '蓝鸟学飞 · 第1集 风里的方向',
  bool required = true,
  bool done = false,
  int wordCount = 0,
}) {
  return {
    'id': id,
    'mediaType': kind == 'listen' || kind == 'speak' ? 'audio' : 'video',
    'taskKind': kind,
    'role': required ? 'core' : 'expand',
    'contentId': 'cnt_little-blue-bird',
    'episodeId': 'ep_little-blue-bird-1',
    'title': title,
    'coverUrl': '',
    'targetSec': 24,
    'wordCount': wordCount,
    'passScore': 60,
    'required': required,
    'status': done ? 'completed' : 'pending',
    'progressSec': 0,
    'progressPct': 0,
    'canSwap': !done,
    'swapCount': 0,
    'reason': '',
  };
}

HomeData mockHome(Profile profile) {
  return HomeData.fromJson({
    'profile': {
      'id': profile.id,
      'name': profile.name,
      'avatar': profile.avatar,
      'color': profile.colorValue,
      'currentLevelId': profile.currentLevelId,
      'stars': profile.stars,
    },
    'level': _levelJson(profile.currentLevelId),
    'plan': {
      'id': 'plan_1',
      'date': '2026-11-24',
      'status': 'pending',
      'requiredDone': 0,
      'requiredCount': 3,
      'progressPct': 0,
      'enabledStages': ['watch', 'listen', 'word', 'speak'],
      'tasks': [
        mockTaskJson(id: 'task_watch', kind: 'watch'),
        mockTaskJson(id: 'task_listen', kind: 'listen', title: '动物乐队 · 第1首 动物乐队 2'),
        mockTaskJson(id: 'task_word', kind: 'word', title: '词汇练习 · 5 个词', wordCount: 5),
        mockTaskJson(
          id: 'task_speak',
          kind: 'speak',
          title: '开口挑战 · This is my garden.',
          required: false,
        ),
      ],
    },
    'quota': {
      'date': '2026-11-24',
      'video': {
        'mediaType': 'video',
        'dailySec': 1800,
        'sessionSec': 900,
        'usedSec': 600,
        'remainingSec': 1200,
        'bonusSec': 0,
        'dailyMin': 30,
        'remainingMin': 20,
        'unlimited': false,
        'quietStart': '21:00',
        'quietEnd': '07:00',
        'quietNow': false,
        'requireTasksFirst': false,
        'freePlayEnabled': true,
      },
      'audio': {
        'mediaType': 'audio',
        'dailySec': 1200,
        'sessionSec': 1200,
        'usedSec': 300,
        'remainingSec': 900,
        'bonusSec': 0,
        'dailyMin': 20,
        'remainingMin': 15,
        'unlimited': false,
        'quietStart': '21:00',
        'quietEnd': '07:00',
        'quietNow': false,
        'requireTasksFirst': false,
        'freePlayEnabled': true,
      },
    },
    'progress': {
      'level': _levelJson(profile.currentLevelId),
      'coreCount': 12,
      'targetViews': 36,
      'views': 9,
      'percent': 25,
    },
    'streak': 3,
    'recommendations': [],
    'favoritesCount': 2,
    'playlists': [],
    'wordStats': {
      'total': 22,
      'mastered': 3,
      'learning': 5,
      'due': 2,
    },
    'pendingChallenge': null,
  });
}
