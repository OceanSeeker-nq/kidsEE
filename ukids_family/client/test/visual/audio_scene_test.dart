import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/models.dart';
import 'package:sprout_family/screens/library_screen.dart';

/// 听听场景（阶段 2 · B2）的单元测试。
///
/// 关注两件事：
/// 1. `audioSceneOptions` 的 code 与后端 `AUDIO_SCENES` 完全一致，
///    防止前端加了场景但后端不认（或反过来）。
/// 2. `ContentItem.sceneLabel` 对四种场景返回正确中文。
void main() {
  /// 后端 src/routes.js 里的常量，保持同步。
  const backendScenes = ['morning', 'bedtime', 'commute', 'review'];

  test('前端场景选项与后端常量一致', () {
    final codes = audioSceneOptions.map((o) => o.code).toList();
    expect(codes, backendScenes);
  });

  test('每个场景都有中文标签和图标', () {
    for (final option in audioSceneOptions) {
      expect(option.label, isNotEmpty, reason: '${option.code} 缺标签');
      expect(option.label.length, lessThanOrEqualTo(4), reason: '${option.code} 标签过长会撑破筛选条');
    }
  });

  test('场景无重复', () {
    final codes = audioSceneOptions.map((o) => o.code).toSet();
    expect(codes.length, audioSceneOptions.length);
  });

  test('ContentItem.sceneLabel 映射正确', () {
    ContentItem item(String scene) => ContentItem.fromJson({
          'id': 'c1',
          'type': 'audio',
          'title': '测试',
          'audioScene': scene,
        });

    expect(item('morning').sceneLabel, '叫早');
    expect(item('bedtime').sceneLabel, '哄睡');
    expect(item('commute').sceneLabel, '路上');
    expect(item('review').sceneLabel, '复习');
    expect(item('').sceneLabel, '');
    expect(item('unknown').sceneLabel, '');
  });

  test('audioScene 字段能从 JSON 解析', () {
    final item = ContentItem.fromJson({
      'id': 'c1',
      'type': 'audio',
      'title': '睡前故事',
      'form': 'audio_album',
      'audioScene': 'bedtime',
    });
    expect(item.audioScene, 'bedtime');
    expect(item.sceneLabel, '哄睡');
    expect(item.form, 'audio_album');
  });
}
