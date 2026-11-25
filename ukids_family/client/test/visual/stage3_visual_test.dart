import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/models_growth.dart';
import 'package:sprout_family/theme.dart';
import 'package:sprout_family/widgets.dart';


/// 阶段 3 组件级视觉测试：成长小屋 / 启蒙报告的布局在窄屏不溢出。
void main() {
  GrowthHouse buildHouse() => GrowthHouse.fromJson({
        'treeLevel': 5,
        'treeExp': 430,
        'expInLevel': 30,
        'expToNext': 70,
        'coins': 12,
        'maxLevel': 20,
        'progressPct': 30,
        'earnedBadges': 2,
        'totalBadges': 8,
        'badges': [
          {'id': 'b1', 'code': 'first_task', 'title': '第一步', 'description': '完成第一个每日任务', 'icon': '🌱', 'earned': true},
          {'id': 'b2', 'code': 'streak_3', 'title': '连续三天', 'description': '连续 3 天完成每日计划', 'icon': '🔥', 'earned': true},
          {'id': 'b3', 'code': 'streak_7', 'title': '一周不落', 'description': '连续 7 天完成每日计划', 'icon': '⭐', 'earned': false},
          {'id': 'b4', 'code': 'words_10', 'title': '十词小达人', 'description': '掌握 10 个单词', 'icon': '📚', 'earned': false},
        ],
      });

  LearningSummary buildLearning() => LearningSummary.fromJson({
        'today': {
          'date': '2026-11-24',
          'wordsLearned': 3,
          'wordsMastered': 1,
          'wordsDue': 2,
          'recordings': 4,
          'avgScore': 88,
          'bestScore': 95,
          'tasksDone': 2,
          'tasksTotal': 3,
          'interaction': 7,
        },
        'week': {
          'startDate': '2026-11-18',
          'endDate': '2026-11-24',
          'days': List.generate(
            7,
            (i) => {
              'date': '2026-11-${18 + i}',
              'wordsLearned': i,
              'wordsMastered': 0,
              'wordsDue': i,
              'recordings': i,
              'avgScore': 80,
              'bestScore': 90,
              'tasksDone': 1,
              'tasksTotal': 2,
              'interaction': i * 2,
            },
          ),
          'totals': {
            'wordsLearned': 21,
            'wordsMastered': 7,
            'recordings': 28,
            'interaction': 49,
            'avgScore': 85,
          },
        },
        'words': {'total': 22, 'mastered': 5, 'learning': 8},
        'speaking': {'total': 28, 'avgScore': 85},
      });

  test('成长小屋数据解析', () {
    final h = buildHouse();
    expect(h.treeLevel, 5);
    expect(h.expInLevel, 30);
    expect(h.expToNext, 70);
    expect(h.progressPct, 30);
    expect(h.badges.length, 4);
    expect(h.badges.where((b) => b.earned).length, 2);
    expect(h.isMaxLevel, isFalse);
  });

  test('启蒙报告数据解析', () {
    final s = buildLearning();
    expect(s.wordsTotal, 22);
    expect(s.wordsMastered, 5);
    expect(s.speakingTotal, 28);
    expect(s.week.days.length, 7);
    expect(s.week.totals.interaction, 49);
    expect(s.today.recordings, 4);
  });

  testWidgets('成长小屋卡片在窄屏无溢出', (tester) async {
    final house = buildHouse();
    for (final screen in <String, Size>{
      '小型手机 320x568': const Size(320, 568),
      '手机 390x844': const Size(390, 844),
      '电视 1280x720': const Size(1280, 720),
    }.entries) {
      tester.view.physicalSize = screen.value;
      tester.view.devicePixelRatio = 1.0;

      var overflowed = false;
      String? msg;
      final prev = FlutterError.onError;
      FlutterError.onError = (d) {
        if (d.exceptionAsString().contains('overflowed')) {
          overflowed = true;
          msg = d.exceptionAsString();
        }
      };

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  // 复刻小屋头部
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: AppColors.paper,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      children: [
                        Text('第 ${house.treeLevel} 级',
                            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                        const SizedBox(height: 4),
                        Text('再得 ${house.expToNext} 经验升级'),
                        const SizedBox(height: 16),
                        AppProgressBar(value: house.progressPct / 100, height: 10),
                        const SizedBox(height: 8),
                        Text('${house.expInLevel} / 100 经验'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      StatTile(value: '${house.coins}', label: '成长币',
                          icon: Icons.savings_rounded, color: const Color(0xFFB7791F)),
                      StatTile(value: '${house.treeExp}', label: '累计经验',
                          icon: Icons.bolt_rounded, color: AppColors.forest),
                      StatTile(value: '${house.earnedBadges}', label: '获得徽章',
                          icon: Icons.emoji_events_rounded, color: AppColors.coral),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // 徽章格子
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 1.05,
                    ),
                    itemCount: house.badges.length,
                    itemBuilder: (context, i) {
                      final b = house.badges[i];
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.paper,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.line),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(b.earned ? b.icon : '🔒',
                                style: const TextStyle(fontSize: 28)),
                            const SizedBox(height: 8),
                            Text(b.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w800)),
                            const SizedBox(height: 3),
                            Flexible(
                              child: Text(b.description,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      } finally {
        FlutterError.onError = prev;
      }

      expect(overflowed, isFalse, reason: '[成长小屋 · ${screen.key}] $msg');
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  }, timeout: const Timeout(Duration(seconds: 90)));
}
