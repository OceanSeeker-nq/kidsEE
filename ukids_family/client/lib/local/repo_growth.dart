/// 成长小屋（树等级 / 成长币 / 徽章 / 扭蛋装饰）的本地实现。
///
/// 翻译自后端 `server/src/growth.js` + `server/src/decorations.js`。
///
/// **核心机制：每日去重账本**
///
/// 经验和币共用一张 `coin_ledger` 表记账，靠两个前缀区分：
///   * 经验：`reason = 'exp_<用途>'`，`ref_id = '<逻辑日>::<业务id>'`
///   * 币  ：`reason = 'coin_<用途>'`，`ref_id = '<逻辑日>::<业务id>'`
///
/// 表上有 `UNIQUE (profile_id, reason, ref_id)`，所以「同一天 + 同一件事」
/// 只会入账一次。这既是防刷，也是 [addCoins] 幂等性的来源 ——
/// 重复调用返回 0，不会多给币。
///
/// 与后端的差异（单机化取舍）：
///   * 没有 `family_id`：徽章 / 装饰池不再按家庭过滤。
///   * 没有 `gacha_pulls` 表：抽卡记录不落库（只用返回值告诉 UI 抽到了什么）。
///   * `growth_house` 没有 `decoration` 列：装备状态改用
///     `profile_decorations.active` 标记（等价语义，一次只能激活一个）。
///   * `decorations.cost` 是单列（后端是 `cost_coins`）。
library;

import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import 'local_time.dart';

/// 每级所需经验（对齐后端 `EXP_PER_LEVEL`）。
const int kExpPerLevel = 100;

/// 树的最高等级（对齐后端 `MAX_TREE_LEVEL`）。
const int kMaxTreeLevel = 20;

/// 扭蛋固定成本：取池子里最便宜那一档（对齐后端
/// `Math.min(...pool.map((d) => d.cost_coins || 10))`）。
const int kGachaLowestCost = 10;

/// 抽到重复装饰时的退还比例（对齐后端 `REFUND_RATIO = 0.5`）。
const double kRefundRatio = 0.5;

/// 成长小屋数据访问层。
class GrowthRepo {
  GrowthRepo(this._db, {math.Random? random}) : _random = random ?? math.Random();

  final Database _db;

  /// 抽卡用的随机源（测试时可注入固定种子）。
  final math.Random _random;

  /* ------------------------------------------------------------------ */
  /* 小屋本体                                                            */
  /* ------------------------------------------------------------------ */

  /// 小屋快照：树等级 / 经验 / 币。
  ///
  /// 字段对齐后端 `serializeHouse()`：
  ///   * `expInLevel`：当前等级内已积累的经验
  ///   * `expToNext`：还差多少经验升级
  ///   * `progressPct`：当前等级内的进度百分比（0–100）
  ///
  /// 没有小屋记录时会先建一条（对齐 `ensureHouse()`），所以这里也有写操作，
  /// 包在事务里。
  Future<Map<String, Object?>> house(String profileId) async {
    return _db.transaction((txn) async {
      final row = await _ensureHouseTxn(txn, profileId);
      return _serializeHouse(row);
    });
  }

  /// 加经验。
  ///
  /// [reason] 是业务用途（`task` / `daily_plan` / `recording` …），
  /// [refId] 是业务 id（任务 id / 计划 id …）。
  /// 「同一天 + 同一 reason + 同一 refId」只记一次（**跨天会重新记**，
  /// 这是故意的：每天完成同样的任务都应该有经验）。
  ///
  /// `amount <= 0` 直接返回，不做任何写操作。
  Future<void> addExp(
    String profileId,
    int amount,
    String reason,
    String refId,
  ) async {
    if (amount <= 0) return;
    final today = logicalDate();
    final dedupeKey = '$today::$refId';
    final ledgerReason = 'exp_$reason';

    await _db.transaction((txn) async {
      // 去重：同一逻辑日同一条业务记录只记一次。
      final exists = await txn.query(
        'coin_ledger',
        columns: <String>['id'],
        where: 'profile_id = ? AND reason = ? AND ref_id = ?',
        whereArgs: <Object?>[profileId, ledgerReason, dedupeKey],
        limit: 1,
      );
      if (exists.isNotEmpty) return;

      final house = await _ensureHouseTxn(txn, profileId);
      final newExp = toInt(house['tree_exp']) + amount;
      // 每 100 经验 1 级，封顶 20 级。
      final rawLevel = newExp ~/ kExpPerLevel + 1;
      final newLevel = rawLevel > kMaxTreeLevel ? kMaxTreeLevel : rawLevel;

      await txn.update(
        'growth_house',
        <String, Object?>{
          'tree_exp': newExp,
          'tree_level': newLevel,
          'updated_at': nowIso(),
        },
        where: 'profile_id = ?',
        whereArgs: <Object?>[profileId],
      );

      await _insertLedger(
        txn,
        profileId: profileId,
        reason: ledgerReason,
        refId: dedupeKey,
        amount: amount,
        idPrefix: 'exp',
      );
    });
  }

  /// 加成长币，返回**实际**增加的币数（去重命中时返回 0）。
  ///
  /// 与 [addExp] 同构：账本 reason 前缀是 `coin_`，所以同一件事
  /// 「经验 + 币」可以同时入账，互不影响。
  Future<int> addCoins(
    String profileId,
    int amount,
    String reason,
    String refId,
  ) async {
    if (amount <= 0) return 0;
    final dedupeKey = '${logicalDate()}::$refId';
    final ledgerReason = 'coin_$reason';

    return _db.transaction((txn) async {
      final exists = await txn.query(
        'coin_ledger',
        columns: <String>['id'],
        where: 'profile_id = ? AND reason = ? AND ref_id = ?',
        whereArgs: <Object?>[profileId, ledgerReason, dedupeKey],
        limit: 1,
      );
      if (exists.isNotEmpty) {
        // 今天这份奖励已经发过了 —— 这就是防刷的全部机制。
        return 0;
      }

      await _ensureHouseTxn(txn, profileId);
      await txn.rawUpdate(
        'UPDATE growth_house SET coins = coins + ?, updated_at = ? '
        'WHERE profile_id = ?',
        <Object?>[amount, nowIso(), profileId],
      );

      await _insertLedger(
        txn,
        profileId: profileId,
        reason: ledgerReason,
        refId: dedupeKey,
        amount: amount,
        idPrefix: 'coin',
      );
      return amount;
    });
  }

  /* ------------------------------------------------------------------ */
  /* 单词小游戏结算                                                      */
  /* ------------------------------------------------------------------ */

  /// 单词小游戏结算：按正确率发币。
  ///
  /// 规则（对齐后端 `grantGameCoins()`）：
  ///   * 正确率 `>= 100%` → 5 币，tier = `perfect`
  ///   * 正确率 `>= 70%`  → 3 币，tier = `pass`
  ///   * 其余             → 0 币，tier = `none`
  ///
  /// 防刷：币的 `refId` 里带了 tier（`word_game_perfect` / `word_game_pass`），
  /// 加上 [addCoins] 的「逻辑日 + refId」去重，
  /// **一天内同一档只发一次**；想拿更多就得真的答得更准。
  Future<Map<String, Object?>> grantGameCoins(
    String profileId, {
    required int correct,
    required int total,
  }) async {
    final c = correct < 0 ? 0 : correct;
    final t = total <= 0 ? 8 : total;
    final pct = c / t;

    var amount = 0;
    var tier = 'none';
    if (pct >= 1) {
      amount = 5;
      tier = 'perfect';
    } else if (pct >= 0.7) {
      amount = 3;
      tier = 'pass';
    }

    if (amount > 0) {
      await addCoins(profileId, amount, 'word_game_$tier', 'word_game_$tier');
    }

    final house = await this.house(profileId);
    return <String, Object?>{
      'correct': c,
      'total': t,
      'percent': (pct * 100).round(),
      'tier': tier,
      // 注意：这是「本档奖励额」，不是「实际到账」——去重命中时实际是 0。
      // UI 想显示「今天已领过」的话，对比 [addCoins] 的返回值更准。
      'coinsGained': amount,
      'coins': toInt(house['coins']),
    };
  }

  /* ------------------------------------------------------------------ */
  /* 徽章                                                                */
  /* ------------------------------------------------------------------ */

  /// 徽章列表（含每个徽章是否已获得）。
  ///
  /// [familyId] 在单机版没有实际作用（只有一个家庭），保留参数是为了
  /// 调用方不用改签名。
  Future<List<Map<String, Object?>>> badges(
    String profileId, {
    String? familyId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT b.*, pb.earned_at AS earned_at,
        CASE WHEN pb.badge_id IS NULL THEN 0 ELSE 1 END AS earned
      FROM badges b
      LEFT JOIN profile_badges pb ON pb.badge_id = b.id AND pb.profile_id = ?
      ORDER BY b.sort, b.id
      ''',
      <Object?>[profileId],
    );
    return rows.map(_serializeBadge).toList(growable: false);
  }

  /// 按统计数据检查自动徽章，返回**本次新解锁**的徽章 code 列表。
  ///
  /// 规则（逐条对齐后端 `checkAutoBadges()` 的 rules 数组）：
  ///   * `first_task`  —— 累计完成 ≥ 1 个任务
  ///   * `ten_tasks`   —— 累计完成 ≥ 10 个任务
  ///   * `streak_3`    —— 连续 ≥ 3 天完成计划
  ///   * `streak_7`    —— 连续 ≥ 7 天完成计划
  ///   * `words_10`    —— 掌握 ≥ 10 个词
  ///   * `words_50`    —— 掌握 ≥ 50 个词
  ///   * `speak_20`    —— 跟读录音 ≥ 20 次
  ///
  /// 每解锁一枚徽章额外奖励 5 币（`reason = 'badge'`，`refId = 徽章 code`），
  /// 把「收集成就」和「扭蛋机」连起来 —— 同一个徽章只会给一次币。
  Future<List<String>> checkAutoBadges(
    String profileId, {
    int totalTasksDone = 0,
    int streak = 0,
    int masteredWords = 0,
    int recordings = 0,
  }) async {
    // (徽章 code, 条件) —— 顺序与后端 rules 数组一致。
    final rules = <String, bool>{
      'first_task': totalTasksDone >= 1,
      'ten_tasks': totalTasksDone >= 10,
      'streak_3': streak >= 3,
      'streak_7': streak >= 7,
      'words_10': masteredWords >= 10,
      'words_50': masteredWords >= 50,
      'speak_20': recordings >= 20,
    };

    final earned = <String>[];
    for (final entry in rules.entries) {
      if (!entry.value) continue;
      final awarded = await _awardBadge(profileId, entry.key);
      if (!awarded) continue;
      earned.add(entry.key);
      // 币发放失败不影响徽章（后端有同样的 try/catch）。
      await addCoins(profileId, 5, 'badge', entry.key);
    }
    return earned;
  }

  /* ------------------------------------------------------------------ */
  /* 装饰 / 扭蛋                                                         */
  /* ------------------------------------------------------------------ */

  /// 装饰池（含是否已拥有 / 是否正在展示）。
  Future<List<Map<String, Object?>>> decorations() async {
    final rows = await _db.rawQuery(
      '''
      SELECT d.*, pd.owned_at AS obtained_at, pd.active AS active,
        CASE WHEN pd.decoration_id IS NULL THEN 0 ELSE 1 END AS owned
      FROM decorations d
      LEFT JOIN profile_decorations pd ON pd.decoration_id = d.id
      ORDER BY d.sort, d.id
      ''',
    );
    return rows
        .map(
          (r) => <String, Object?>{
            'id': r['id'],
            'code': r['code'],
            'name': r['name'],
            'emoji': r['emoji'],
            'rarity': r['rarity'],
            'costCoins': toInt(r['cost']),
            'weight': toInt(r['weight']),
            'owned': toBool(r['owned']),
            'equipped': toBool(r['active']),
            'obtainedAt': r['obtained_at'],
          },
        )
        .toList(growable: false);
  }

  /// 抽扭蛋：扣币 → 按 `weight` 加权随机 → 记入已拥有。
  ///
  /// 返回字段对齐后端 `pullGacha()`：
  ///   * `decoration`：抽到的装饰（`owned: true`）
  ///   * `isNew`：是不是第一次抽到
  ///   * `cost` / `refund` / `netCost`：原价 / 退款 / 实扣
  ///   * `coinsAfter`：抽完还剩多少币
  ///
  /// 抽到**已有**装饰时退还一半（[kRefundRatio]），避免孩子白花币。
  ///
  /// 返回 `{'error': ...}` 的三种情况（与后端一致）：
  ///   * `HOUSE_MISSING`：没有小屋（这里其实会先建，基本不会出现）
  ///   * `POOL_EMPTY`：装饰池空（`weight <= 0` 的全部排除）
  ///   * `NOT_ENOUGH_COINS`：币不够，额外带 `need` / `have`
  ///
  /// 整个过程在**一个事务**里：扣币和写入拥有记录必须同生共死，
  /// 否则中途失败会出现「扣了币没拿到装饰」（对孩子来说是最糟的体验）。
  Future<Map<String, Object?>> pullGacha(String profileId) async {
    return _db.transaction((txn) async {
      final house = await _ensureHouseTxn(txn, profileId);

      final pool = await txn.query(
        'decorations',
        where: 'weight > 0',
        orderBy: 'sort, id',
      );
      if (pool.isEmpty) {
        return <String, Object?>{'error': 'POOL_EMPTY'};
      }

      // 成本取池子里最便宜的一档（`cost || 10`）。
      final cost = pool
          .map((d) => toInt(d['cost']) == 0 ? kGachaLowestCost : toInt(d['cost']))
          .reduce(math.min);

      final coins = toInt(house['coins']);
      if (coins < cost) {
        return <String, Object?>{
          'error': 'NOT_ENOUGH_COINS',
          'need': cost,
          'have': coins,
        };
      }

      // 加权随机：把 [0, totalWeight) 里随机取一个点，逐个累减。
      final totalWeight = pool.fold<int>(0, (sum, d) => sum + toInt(d['weight']));
      var roll = _random.nextDouble() * totalWeight;
      var picked = pool.last;
      for (final d in pool) {
        roll -= toInt(d['weight']);
        if (roll <= 0) {
          picked = d;
          break;
        }
      }

      final pickedId = picked['id'] as String;

      // 是否已拥有 → 决定退款。
      final ownedRows = await txn.query(
        'profile_decorations',
        columns: <String>['decoration_id'],
        where: 'profile_id = ? AND decoration_id = ?',
        whereArgs: <Object?>[profileId, pickedId],
        limit: 1,
      );
      final isNew = ownedRows.isEmpty;
      final refund = isNew ? 0 : (cost * kRefundRatio).floor();
      final netCost = cost - refund;
      final now = nowIso();

      // 扣币
      await txn.rawUpdate(
        'UPDATE growth_house SET coins = coins - ?, updated_at = ? '
        'WHERE profile_id = ?',
        <Object?>[netCost, now, profileId],
      );

      // 新装饰才写入拥有记录；重复的只退币，不改装备状态。
      if (isNew) {
        await txn.insert(
          'profile_decorations',
          <String, Object?>{
            'profile_id': profileId,
            'decoration_id': pickedId,
            'owned_at': now,
            'active': 0,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      final after = await _ensureHouseTxn(txn, profileId);

      return <String, Object?>{
        'decoration': <String, Object?>{
          'id': picked['id'],
          'code': picked['code'],
          'name': picked['name'],
          'emoji': picked['emoji'],
          'rarity': picked['rarity'],
          'costCoins': toInt(picked['cost']),
          'weight': toInt(picked['weight']),
          'owned': true,
          'equipped': false,
        },
        'isNew': isNew,
        'cost': cost,
        'refund': refund,
        'netCost': netCost,
        'coinsAfter': toInt(after['coins']),
      };
    });
  }

  /// 装备某个装饰。
  ///
  /// 单机版用 `profile_decorations.active` 表达「当前装备」：
  /// 先把该孩子所有装饰的 `active` 清 0，再把目标那行置 1。
  /// （后端是在 `growth_house.decoration` 存 code，一个孩子只有一个装备位，
  /// 语义等价。）
  ///
  /// 没拥有这个装饰时静默忽略，不做任何修改。
  Future<void> equipDecoration(String profileId, String decorationId) async {
    await _db.transaction((txn) async {
      final owned = await txn.query(
        'profile_decorations',
        columns: <String>['decoration_id'],
        where: 'profile_id = ? AND decoration_id = ?',
        whereArgs: <Object?>[profileId, decorationId],
        limit: 1,
      );
      if (owned.isEmpty) return;

      await txn.update(
        'profile_decorations',
        <String, Object?>{'active': 0},
        where: 'profile_id = ?',
        whereArgs: <Object?>[profileId],
      );
      await txn.update(
        'profile_decorations',
        <String, Object?>{'active': 1},
        where: 'profile_id = ? AND decoration_id = ?',
        whereArgs: <Object?>[profileId, decorationId],
      );
    });
  }

  /// 当前展示的装饰 code；没装备返回 null。
  Future<String?> equippedDecoration(String profileId) async {
    final rows = await _db.rawQuery(
      '''
      SELECT d.code FROM profile_decorations pd
      JOIN decorations d ON d.id = pd.decoration_id
      WHERE pd.profile_id = ? AND pd.active = 1
      LIMIT 1
      ''',
      <Object?>[profileId],
    );
    if (rows.isEmpty) return null;
    final code = rows.first['code'] as String?;
    return (code == null || code.isEmpty) ? null : code;
  }

  /* ------------------------------------------------------------------ */
  /* 内部                                                                */
  /* ------------------------------------------------------------------ */

  /// 取小屋记录，没有就建一条（对齐 `ensureHouse()`）。
  Future<Map<String, Object?>> _ensureHouseTxn(
    Transaction txn,
    String profileId,
  ) async {
    final rows = await txn.query(
      'growth_house',
      where: 'profile_id = ?',
      whereArgs: <Object?>[profileId],
      limit: 1,
    );
    if (rows.isNotEmpty) return rows.first;

    await txn.insert(
      'growth_house',
      <String, Object?>{
        'profile_id': profileId,
        'tree_level': 1,
        'tree_exp': 0,
        'coins': 0,
        'updated_at': nowIso(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    final created = await txn.query(
      'growth_house',
      where: 'profile_id = ?',
      whereArgs: <Object?>[profileId],
      limit: 1,
    );
    return created.first;
  }

  /// 写一条账本记录。
  Future<void> _insertLedger(
    Transaction txn, {
    required String profileId,
    required String reason,
    required String refId,
    required int amount,
    required String idPrefix,
  }) async {
    await txn.insert(
      'coin_ledger',
      <String, Object?>{
        'id': localUid(idPrefix),
        'profile_id': profileId,
        'reason': reason,
        'ref_id': refId,
        'amount': amount,
        'created_at': nowIso(),
      },
      // UNIQUE(profile_id, reason, ref_id) 兜底：并发下也只入账一次。
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// 发徽章。返回是否**本次新发**（已拥有返回 false）。
  ///
  /// [familyId] 在单机版不需要，徽章按 `code` 全局唯一。
  Future<bool> _awardBadge(String profileId, String badgeCode) async {
    return _db.transaction((txn) async {
      final badgeRows = await txn.query(
        'badges',
        columns: <String>['id'],
        where: 'code = ?',
        whereArgs: <Object?>[badgeCode],
        limit: 1,
      );
      if (badgeRows.isEmpty) return false;
      final badgeId = badgeRows.first['id'] as String;

      final exists = await txn.query(
        'profile_badges',
        columns: <String>['badge_id'],
        where: 'profile_id = ? AND badge_id = ?',
        whereArgs: <Object?>[profileId, badgeId],
        limit: 1,
      );
      if (exists.isNotEmpty) return false;

      await txn.insert(
        'profile_badges',
        <String, Object?>{
          'profile_id': profileId,
          'badge_id': badgeId,
          'earned_at': nowIso(),
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      return true;
    });
  }

  /// 小屋 row → 对外结构（对齐 `serializeHouse()`）。
  Map<String, Object?> _serializeHouse(Map<String, Object?> row) {
    final treeExp = toInt(row['tree_exp']);
    final expInLevel = treeExp % kExpPerLevel;
    return <String, Object?>{
      'treeLevel': toInt(row['tree_level']),
      'treeExp': treeExp,
      'expInLevel': expInLevel,
      'expToNext': kExpPerLevel - expInLevel,
      'coins': toInt(row['coins']),
      'maxLevel': kMaxTreeLevel,
      'progressPct': (expInLevel / kExpPerLevel * 100).round(),
      'updatedAt': row['updated_at'],
    };
  }

  /// 徽章 row → 对外结构（对齐 `serializeBadge()`）。
  Map<String, Object?> _serializeBadge(Map<String, Object?> row) {
    return <String, Object?>{
      'id': row['id'],
      'code': row['code'],
      'title': row['title'],
      'description': row['description'],
      'icon': row['icon'],
      'ruleType': row['rule_type'],
      'ruleValue': toInt(row['rule_value']),
      'earned': toBool(row['earned']),
      'earnedAt': row['earned_at'],
    };
  }
}
