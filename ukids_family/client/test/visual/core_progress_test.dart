import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/models.dart';

/// 阶段 E2「核心三遍追踪」的数据层测试。
///
/// 关注两件事：
/// 1. 后端返回的 items 能被正确解析（含封顶逻辑字段）
/// 2. 老版本后端没有 items 时不会崩，退化为空列表
void main() {
  test('解析逐项进度', () {
    final p = LevelProgress.fromJson({
      'level': {'id': 5, 'code': 'P5', 'name': '快乐日常'},
      'coreCount': 2,
      'targetViews': 6,
      'views': 4,
      'percent': 67,
      'items': [
        {
          'contentId': 'c1',
          'title': '第一集',
          'coverUrl': '/media/c1.png',
          'viewCount': 3,
          'cappedCount': 3,
          'target': 3,
          'done': true,
        },
        {
          'contentId': 'c2',
          'title': '第二集',
          'viewCount': 1,
          'cappedCount': 1,
          'target': 3,
          'done': false,
        },
      ],
    });

    expect(p.items.length, 2);
    expect(p.coreCount, 2);
    expect(p.percent, 67);

    final first = p.items[0];
    expect(first.contentId, 'c1');
    expect(first.title, '第一集');
    expect(first.viewCount, 3);
    expect(first.cappedCount, 3);
    expect(first.target, 3);
    expect(first.done, isTrue);

    final second = p.items[1];
    expect(second.done, isFalse);
    expect(second.cappedCount, 1);
    expect(second.coverUrl, ''); // 缺省时为空字符串
  });

  test('看超过 3 次时 cappedCount 封顶但 viewCount 保留真实值', () {
    final p = LevelProgress.fromJson({
      'items': [
        {
          'contentId': 'c1',
          'title': '反复看的一集',
          'viewCount': 12,
          'cappedCount': 3,
          'target': 3,
          'done': true,
        },
      ],
    });
    expect(p.items.first.viewCount, 12);
    expect(p.items.first.cappedCount, 3);
  });

  test('老后端没有 items 时退化为空列表', () {
    final p = LevelProgress.fromJson({
      'level': {'id': 3, 'code': 'P3', 'name': '三个级别'},
      'coreCount': 3,
      'targetViews': 9,
      'views': 0,
      'percent': 0,
    });
    expect(p.items, isEmpty);
    expect(p.coreCount, 3);
  });

  test('items 里的字段缺失时有默认值', () {
    final p = LevelProgress.fromJson({
      'items': [
        {'contentId': 'c1'},
      ],
    });
    final item = p.items.first;
    expect(item.title, '');
    expect(item.viewCount, 0);
    expect(item.cappedCount, 0);
    expect(item.target, 3); // 默认 3 遍
    expect(item.done, isFalse);
  });
}
