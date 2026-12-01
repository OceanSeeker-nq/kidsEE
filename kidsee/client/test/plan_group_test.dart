import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/models.dart';
import 'package:kidsee/widgets/today_plan_mosaic.dart';

/// 今日页分组逻辑的回归测试。
///
/// 这里挡的是两个已经出过的事故：
/// 1. 一集一张卡 —— 三集同系列视频变成三张一模一样的「成长计划」；
/// 2. 排序乱 —— 卡片顺序跟原版对不上。
void main() {
  PlanTask task(
    String id, {
    String role = 'core',
    String taskKind = 'watch',
    String mediaType = 'video',
    String title = 'Super Simple Songs · Where Is Baby',
    bool completed = false,
  }) =>
      PlanTask(
        id: id,
        mediaType: mediaType,
        role: role,
        contentId: 'c-$id',
        episodeId: 'e-$id',
        title: title,
        coverUrl: '',
        targetSec: 300,
        required: taskKind == 'watch' || taskKind == 'listen',
        status: completed ? 'completed' : 'pending',
        progressSec: 0,
        progressPct: 0,
        canSwap: true,
        swapCount: 0,
        taskKind: taskKind,
      );

  test('同一个分类的多集聚成一张卡', () {
    final groups = PlanGroup.fromTasks([
      task('1'),
      task('2'),
      task('3'),
    ]);

    expect(groups.length, 1);
    expect(groups.first.kind, 'growth');
    expect(groups.first.count, 3);
  });

  test('没有的分类不会凭空出现', () {
    final groups = PlanGroup.fromTasks([task('1')]);
    expect(groups.map((g) => g.kind).toList(), ['growth']);
  });

  test('顺序固定为 成长/拓展/熏听/开口/词汇', () {
    final groups = PlanGroup.fromTasks([
      task('w', taskKind: 'word'),
      task('s', taskKind: 'speak', mediaType: 'audio'),
      task('l', taskKind: 'listen', mediaType: 'audio'),
      task('e', role: 'expand'),
      task('g'),
    ]);

    expect(
      groups.map((g) => g.kind).toList(),
      ['growth', 'expand', 'listen', 'speak', 'word'],
    );
    expect(
      groups.map((g) => g.title).toList(),
      ['成长计划', '拓展动画', '熏听复习', '开口挑战', '词汇练习'],
    );
  });

  test('开口挑战不会被误判成拓展动画', () {
    // speak 任务的 role 也是 expand（见 repo_plan 的开口任务），
    // 分类必须按 taskKind 优先，否则会掉进拓展动画里。
    final groups = PlanGroup.fromTasks([
      task('s', taskKind: 'speak', role: 'expand', mediaType: 'audio'),
    ]);

    expect(groups.single.kind, 'speak');
  });

  test('代表任务优先取没看完的那一条', () {
    final groups = PlanGroup.fromTasks([
      task('done', completed: true),
      task('next'),
    ]);

    expect(groups.single.lead.done, isFalse);
    expect(groups.single.lead.id, 'next');
  });

  test('全部看完时退回第一条，不会崩', () {
    final groups = PlanGroup.fromTasks([
      task('a', completed: true),
      task('b', completed: true),
    ]);

    expect(groups.single.lead.id, 'a');
  });
}
