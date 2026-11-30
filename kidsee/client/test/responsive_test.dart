import 'package:flutter_test/flutter_test.dart';
import 'package:kidsee/responsive.dart';

/// 自适应体系的护栏测试。
///
/// 这套断点是全应用布局的唯一真源，一旦被改错，
/// 表现是「某些设备上布局突然跳变」——很难在开发机上发现。
/// 所以把边界值钉死在这里。
void main() {
  group('windowSizeForWidth — 档位边界', () {
    test('compact：< 600dp', () {
      expect(windowSizeForWidth(320), WindowSize.compact);
      expect(windowSizeForWidth(411), WindowSize.compact); // 1080x2400@420dpi
      expect(windowSizeForWidth(440), WindowSize.compact); // 1240x2772@451dpi
      expect(windowSizeForWidth(599), WindowSize.compact);
    });

    test('medium：600–839dp', () {
      expect(windowSizeForWidth(600), WindowSize.medium);
      expect(windowSizeForWidth(760), WindowSize.medium);
      expect(windowSizeForWidth(839), WindowSize.medium);
    });

    test('expanded：840–1199dp', () {
      expect(windowSizeForWidth(840), WindowSize.expanded);
      expect(windowSizeForWidth(900), WindowSize.expanded);
      expect(windowSizeForWidth(1024), WindowSize.expanded);
      expect(windowSizeForWidth(1199), WindowSize.expanded);
    });

    test('large：1200–1599dp', () {
      expect(windowSizeForWidth(1200), WindowSize.large);
      expect(windowSizeForWidth(1440), WindowSize.large);
      expect(windowSizeForWidth(1599), WindowSize.large);
    });

    test('xlarge：>= 1600dp', () {
      expect(windowSizeForWidth(1600), WindowSize.xlarge);
      expect(windowSizeForWidth(2560), WindowSize.xlarge);
    });
  });

  group('关键设备不跨档', () {
    test('主流手机都在 compact（不会因分辨率差异跳档）', () {
      // 逻辑宽度接近的一批真机，应该落在同一档。
      // 这正是「换台手机布局就变样」问题的根源，钉死它。
      const phones = <String, double>{
        'Pixel 6 (1080x2400@420)': 411,
        'realme GT Neo5 (1240x2772@451)': 440,
        'iPhone 14 Pro (393pt)': 393,
        '小屏 Android (720x1280@320)': 360,
      };
      for (final e in phones.entries) {
        expect(
          windowSizeForWidth(e.value),
          WindowSize.compact,
          reason: '${e.key} 应该落在 compact',
        );
      }
    });

    test('手机横屏通常落在 medium 或 expanded', () {
      // 440dp 宽的手机横过来 ≈ 940dp（按 2772/451*... 估算）
      expect(windowSizeForWidth(915), WindowSize.expanded);
    });
  });

  group('Responsive 派生值', () {
    test('pagePadding 随档位单调递增，且不无限增长', () {
      final values = WindowSize.values
          .map((s) => Responsive.fromWidth(_widthOf(s)).pagePadding)
          .toList();
      for (var i = 1; i < values.length; i++) {
        expect(values[i], greaterThanOrEqualTo(values[i - 1]),
            reason: '边距不应随档位变小');
      }
      // 封顶：再宽的屏幕也不该让内容被边距吃掉
      expect(values.last, lessThanOrEqualTo(48));
    });

    test('gridColumns 随档位单调递增', () {
      final values = WindowSize.values
          .map((s) => Responsive.fromWidth(_widthOf(s)).gridColumns)
          .toList();
      for (var i = 1; i < values.length; i++) {
        expect(values[i], greaterThanOrEqualTo(values[i - 1]));
      }
      expect(values.first, 2);
      expect(values.last, lessThanOrEqualTo(6));
    });

    test('contentMaxWidth：手机不限，宽屏封顶', () {
      expect(
        Responsive.fromWidth(_widthOf(WindowSize.compact)).contentMaxWidth,
        double.infinity,
      );
      final wide = Responsive.fromWidth(_widthOf(WindowSize.xlarge));
      expect(wide.contentMaxWidth.isFinite, isTrue);
      expect(wide.contentMaxWidth, lessThanOrEqualTo(1440));
    });

    test('useSideNav / useTwoPane 从 expanded 起为真', () {
      expect(Responsive.fromWidth(_widthOf(WindowSize.compact)).useSideNav, isFalse);
      expect(Responsive.fromWidth(_widthOf(WindowSize.medium)).useSideNav, isFalse);
      expect(Responsive.fromWidth(_widthOf(WindowSize.expanded)).useSideNav, isTrue);
      expect(Responsive.fromWidth(_widthOf(WindowSize.large)).useTwoPane, isTrue);
    });

    test('atLeast 语义正确', () {
      final r = Responsive.fromWidth(900); // expanded
      expect(r.atLeast(WindowSize.compact), isTrue);
      expect(r.atLeast(WindowSize.expanded), isTrue);
      expect(r.atLeast(WindowSize.large), isFalse);
    });

    test('isCompact / isExpanded 互斥且准确', () {
      final c = Responsive.fromWidth(400);
      expect(c.isCompact, isTrue);
      expect(c.isExpanded, isFalse);

      final e = Responsive.fromWidth(900);
      expect(e.isCompact, isFalse);
      expect(e.isExpanded, isTrue);
    });
  });

  group('TV 安全区', () {
    // 电视有过扫描（overscan），面板会切掉画面外沿。
    // SafeArea 只管系统栏，管不到这个 —— 必须额外留白。
    test('TV 下左右 48dp / 上下 27dp', () {
      final r = Responsive.fromWidth(960); // 1080p 电视典型逻辑宽
      expect(r.tvSafeHorizontal(true), 48);
      expect(r.tvSafeVertical(true), 27);
    });

    test('非 TV 形态不加额外边距', () {
      final r = Responsive.fromWidth(960);
      expect(r.tvSafeHorizontal(false), 0);
      expect(r.tvSafeVertical(false), 0);
    });

    test('安全区与档位无关（任何宽度下的 TV 都是同一套）', () {
      for (final w in [960.0, 1280.0, 1920.0]) {
        final r = Responsive.fromWidth(w);
        expect(r.tvSafeHorizontal(true), 48, reason: '宽度 $w 下的 TV 左右安全区');
        expect(r.tvSafeVertical(true), 27, reason: '宽度 $w 下的 TV 上下安全区');
      }
    });
  });
}

/// 取某一档位的代表宽度。
double _widthOf(WindowSize s) => switch (s) {
      WindowSize.compact => 400,
      WindowSize.medium => 700,
      WindowSize.expanded => 900,
      WindowSize.large => 1300,
      WindowSize.xlarge => 1800,
    };
