import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_family/models.dart';

void main() {
  test('quota snapshot exposes minutes and progress', () {
    final quota = Quota.fromJson({
      'mediaType': 'video',
      'dailySec': 1800,
      'sessionSec': 900,
      'usedSec': 600,
      'remainingSec': 1200,
      'bonusSec': 600,
      'dailyMin': 30,
      'remainingMin': 20,
      'unlimited': false,
    });
    expect(quota.usedMin, 10);
    expect(quota.sessionMin, 15);
    expect(quota.allowanceMin, 40);
    expect(quota.progress, closeTo(0.25, 0.001));
  });

  test('monthly report totals are parsed', () {
    final report = MonthlyReport.fromJson({
      'month': '2026-11',
      'days': [
        {
          'date': '2026-11-01',
          'videoMin': 12,
          'audioMin': 8,
          'requiredDone': 2,
          'requiredCount': 2,
          'planStatus': 'completed',
        },
      ],
      'totals': {
        'videoMin': 12,
        'audioMin': 8,
        'completionPct': 100,
        'activeDays': 1,
        'completedDays': 1,
      },
      'streak': 3,
    });
    expect(report.days.single.totalMin, 20);
    expect(report.days.single.completed, isTrue);
    expect(report.completionPct, 100);
    expect(report.streak, 3);
  });
}
