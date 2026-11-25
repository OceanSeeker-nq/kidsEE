// 阶段 3：成长小屋 / 徽章 / 启蒙报告的数据模型。

int gInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.round();
  return int.tryParse('$v') ?? fallback;
}

String gStr(dynamic v, [String fallback = '']) {
  if (v == null) return fallback;
  return '$v';
}

bool gBool(dynamic v, [bool fallback = false]) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v == '1' || v.toLowerCase() == 'true';
  return fallback;
}

class GrowthBadge {
  const GrowthBadge({
    required this.id,
    required this.code,
    required this.title,
    required this.description,
    required this.icon,
    required this.earned,
    this.earnedAt,
  });

  final String id;
  final String code;
  final String title;
  final String description;
  final String icon;
  final bool earned;
  final String? earnedAt;

  factory GrowthBadge.fromJson(Map<String, dynamic> json) => GrowthBadge(
        id: gStr(json['id']),
        code: gStr(json['code']),
        title: gStr(json['title']),
        description: gStr(json['description']),
        icon: gStr(json['icon'], '🏅'),
        earned: gBool(json['earned']),
        earnedAt: json['earnedAt'] as String?,
      );
}

class GrowthHouse {
  const GrowthHouse({
    required this.treeLevel,
    required this.treeExp,
    required this.expInLevel,
    required this.expToNext,
    required this.coins,
    required this.maxLevel,
    required this.progressPct,
    required this.badges,
    required this.earnedBadges,
    required this.totalBadges,
  });

  final int treeLevel;
  final int treeExp;
  final int expInLevel;
  final int expToNext;
  final int coins;
  final int maxLevel;
  final int progressPct;
  final List<GrowthBadge> badges;
  final int earnedBadges;
  final int totalBadges;

  bool get isMaxLevel => treeLevel >= maxLevel;

  factory GrowthHouse.fromJson(Map<String, dynamic> json) => GrowthHouse(
        treeLevel: gInt(json['treeLevel'], 1),
        treeExp: gInt(json['treeExp']),
        expInLevel: gInt(json['expInLevel']),
        expToNext: gInt(json['expToNext'], 100),
        coins: gInt(json['coins']),
        maxLevel: gInt(json['maxLevel'], 20),
        progressPct: gInt(json['progressPct']),
        badges: (json['badges'] as List? ?? [])
            .map((e) => GrowthBadge.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        earnedBadges: gInt(json['earnedBadges']),
        totalBadges: gInt(json['totalBadges']),
      );
}

class LearningDay {
  const LearningDay({
    required this.date,
    required this.wordsLearned,
    required this.wordsMastered,
    required this.wordsDue,
    required this.recordings,
    required this.avgScore,
    required this.bestScore,
    required this.tasksDone,
    required this.tasksTotal,
    required this.interaction,
  });

  final String date;
  final int wordsLearned;
  final int wordsMastered;
  final int wordsDue;
  final int recordings;
  final int avgScore;
  final int bestScore;
  final int tasksDone;
  final int tasksTotal;
  final int interaction;

  factory LearningDay.fromJson(Map<String, dynamic> json) => LearningDay(
        date: gStr(json['date']),
        wordsLearned: gInt(json['wordsLearned']),
        wordsMastered: gInt(json['wordsMastered']),
        wordsDue: gInt(json['wordsDue']),
        recordings: gInt(json['recordings']),
        avgScore: gInt(json['avgScore']),
        bestScore: gInt(json['bestScore']),
        tasksDone: gInt(json['tasksDone']),
        tasksTotal: gInt(json['tasksTotal']),
        interaction: gInt(json['interaction']),
      );
}

class LearningTotals {
  const LearningTotals({
    required this.wordsLearned,
    required this.wordsMastered,
    required this.recordings,
    required this.interaction,
    required this.avgScore,
  });

  final int wordsLearned;
  final int wordsMastered;
  final int recordings;
  final int interaction;
  final int avgScore;

  factory LearningTotals.fromJson(Map<String, dynamic> json) => LearningTotals(
        wordsLearned: gInt(json['wordsLearned']),
        wordsMastered: gInt(json['wordsMastered']),
        recordings: gInt(json['recordings']),
        interaction: gInt(json['interaction']),
        avgScore: gInt(json['avgScore']),
      );
}

class LearningTrend {
  const LearningTrend({
    required this.startDate,
    required this.endDate,
    required this.days,
    required this.totals,
  });

  final String startDate;
  final String endDate;
  final List<LearningDay> days;
  final LearningTotals totals;

  factory LearningTrend.fromJson(Map<String, dynamic> json) => LearningTrend(
        startDate: gStr(json['startDate']),
        endDate: gStr(json['endDate']),
        days: (json['days'] as List? ?? [])
            .map((e) => LearningDay.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        totals: LearningTotals.fromJson(
          Map<String, dynamic>.from(json['totals'] as Map? ?? {}),
        ),
      );
}

class LearningSummary {
  const LearningSummary({
    required this.today,
    required this.week,
    required this.wordsTotal,
    required this.wordsMastered,
    required this.wordsLearning,
    required this.speakingTotal,
    required this.speakingAvg,
  });

  final LearningDay today;
  final LearningTrend week;
  final int wordsTotal;
  final int wordsMastered;
  final int wordsLearning;
  final int speakingTotal;
  final int speakingAvg;

  factory LearningSummary.fromJson(Map<String, dynamic> json) {
    final words = Map<String, dynamic>.from(json['words'] as Map? ?? {});
    final speaking = Map<String, dynamic>.from(json['speaking'] as Map? ?? {});
    return LearningSummary(
      today: LearningDay.fromJson(Map<String, dynamic>.from(json['today'] as Map? ?? {})),
      week: LearningTrend.fromJson(Map<String, dynamic>.from(json['week'] as Map? ?? {})),
      wordsTotal: gInt(words['total']),
      wordsMastered: gInt(words['mastered']),
      wordsLearning: gInt(words['learning']),
      speakingTotal: gInt(speaking['total']),
      speakingAvg: gInt(speaking['avgScore']),
    );
  }
}

/* -------------------------------------------------------------------------- */
/* 阶段 3：扭蛋 + 装饰                                                        */
/* -------------------------------------------------------------------------- */

class HouseDecoration {
  const HouseDecoration({
    required this.id,
    required this.code,
    required this.name,
    required this.emoji,
    required this.rarity,
    required this.costCoins,
    required this.owned,
    required this.equipped,
  });

  final String id;
  final String code;
  final String name;
  final String emoji;
  final String rarity;
  final int costCoins;
  final bool owned;
  final bool equipped;

  String get rarityLabel {
    switch (rarity) {
      case 'epic':
        return '传说';
      case 'rare':
        return '稀有';
      default:
        return '普通';
    }
  }

  factory HouseDecoration.fromJson(Map<String, dynamic> json) => HouseDecoration(
        id: gStr(json['id']),
        code: gStr(json['code']),
        name: gStr(json['name']),
        emoji: gStr(json['emoji'], '🎁'),
        rarity: gStr(json['rarity'], 'common'),
        costCoins: gInt(json['costCoins'], 10),
        owned: gBool(json['owned']),
        equipped: gBool(json['equipped']),
      );
}

class GachaPullResult {
  const GachaPullResult({
    required this.decoration,
    required this.isNew,
    required this.cost,
    required this.refund,
    required this.netCost,
    required this.coinsAfter,
  });

  final HouseDecoration decoration;
  final bool isNew;
  final int cost;
  final int refund;
  final int netCost;
  final int coinsAfter;

  factory GachaPullResult.fromJson(Map<String, dynamic> json) => GachaPullResult(
        decoration: HouseDecoration.fromJson(
          Map<String, dynamic>.from(json['decoration'] as Map? ?? {}),
        ),
        isNew: gBool(json['isNew']),
        cost: gInt(json['cost']),
        refund: gInt(json['refund']),
        netCost: gInt(json['netCost']),
        coinsAfter: gInt(json['coinsAfter']),
      );
}
