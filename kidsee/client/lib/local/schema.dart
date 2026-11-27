/// 单机版本地数据库 schema。
///
/// 从 `server/src/db.js` 复刻，但做了三处简化：
///
/// 1. **去掉 family_id / 多租户**。单机只有一个家庭，不需要租户隔离。
/// 2. **去掉审计、设备、令牌**。没有账号体系就没有这些。
/// 3. **保留 backup 需要的元信息**（schema_version）。
///
/// 表分三类：
///   - 骨架：levels / badges / decorations（软件内置，不随资源导入变）
///   - 内容：contents / episodes / episode_subtitles / official_schedule
///   - 用户：profile / word_progress / daily_plans / growth...
library;

import 'schema_v2.dart';

/// 当前 schema 版本。改表结构时 +1，并在 [kMigrations] 里加迁移。
///
/// v1 → v2：新增收藏 / 合集 / 播单 / 挑战 / 测级 / 配音 / 多版本媒体 / 课包，
///          见 `schema_v2.dart` 的 [kCreateStatementsV2]。
/// v2 → v3：新增 `content_progress`（内容观看次数，供核心三遍进度与晋级挑战），
///          见 `schema_v2.dart` 的 [kCreateStatementsV3]。
const int kSchemaVersion = 3;

/// 建表语句。按依赖顺序排列（先父表后子表）。
const List<String> kCreateStatements = [
  // ============ 骨架 ============

  // P1–P24 级别定义（软件内置，24 行）
  '''
  CREATE TABLE levels (
    id INTEGER PRIMARY KEY,
    code TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    stage TEXT NOT NULL,
    age_min INTEGER NOT NULL DEFAULT 2,
    age_max INTEGER NOT NULL DEFAULT 18,
    difficulty INTEGER NOT NULL DEFAULT 3,
    target_video_min INTEGER NOT NULL DEFAULT 10,
    target_audio_min INTEGER NOT NULL DEFAULT 10,
    word_target INTEGER NOT NULL DEFAULT 0,
    hours_target INTEGER NOT NULL DEFAULT 0,
    description TEXT NOT NULL DEFAULT '',
    sort INTEGER NOT NULL DEFAULT 0
  )
  ''',

  // 徽章定义（软件内置）
  '''
  CREATE TABLE badges (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL UNIQUE,
    title TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    icon TEXT NOT NULL DEFAULT '🏅',
    rule_type TEXT NOT NULL DEFAULT 'auto',
    rule_value INTEGER NOT NULL DEFAULT 1,
    sort INTEGER NOT NULL DEFAULT 0
  )
  ''',

  // 扭蛋池（软件内置）
  '''
  CREATE TABLE decorations (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    emoji TEXT NOT NULL DEFAULT '🌱',
    rarity TEXT NOT NULL DEFAULT 'common',
    cost INTEGER NOT NULL DEFAULT 10,
    weight INTEGER NOT NULL DEFAULT 100,
    sort INTEGER NOT NULL DEFAULT 0
  )
  ''',

  // ============ 内容 ============

  '''
  CREATE TABLE contents (
    id TEXT PRIMARY KEY,
    type TEXT NOT NULL CHECK(type IN ('video','audio')),
    title TEXT NOT NULL,
    subtitle TEXT NOT NULL DEFAULT '',
    description TEXT NOT NULL DEFAULT '',
    cover_url TEXT NOT NULL DEFAULT '',
    level_id INTEGER NOT NULL REFERENCES levels(id),
    content_role TEXT NOT NULL DEFAULT 'core',
    age_min INTEGER NOT NULL DEFAULT 2,
    age_max INTEGER NOT NULL DEFAULT 12,
    language TEXT NOT NULL DEFAULT 'zh',
    category TEXT NOT NULL DEFAULT '',
    tags TEXT NOT NULL DEFAULT '',
    u_value REAL,
    status TEXT NOT NULL DEFAULT 'active',
    featured INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',

  '''
  CREATE TABLE episodes (
    id TEXT PRIMARY KEY,
    content_id TEXT NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    episode_no INTEGER NOT NULL DEFAULT 1,
    duration_sec INTEGER NOT NULL DEFAULT 0,
    media_url TEXT,
    cover_url TEXT,
    subtitle_url TEXT,
    sort INTEGER NOT NULL DEFAULT 1,
    status TEXT NOT NULL DEFAULT 'active',
    created_at TEXT NOT NULL
  )
  ''',

  '''
  CREATE TABLE episode_subtitles (
    id TEXT PRIMARY KEY,
    episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
    lang TEXT NOT NULL DEFAULT 'zh',
    label TEXT NOT NULL DEFAULT '',
    url TEXT NOT NULL,
    is_default INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL
  )
  ''',

  // 官方排课（manifest 里的 schedule）
  '''
  CREATE TABLE official_schedule (
    level_id INTEGER NOT NULL REFERENCES levels(id),
    day_no INTEGER NOT NULL,
    seq INTEGER NOT NULL,
    episode_id TEXT,
    episode_name TEXT NOT NULL DEFAULT '',
    series TEXT NOT NULL DEFAULT '',
    season TEXT NOT NULL DEFAULT '',
    total_min INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (level_id, day_no, seq)
  )
  ''',

  // 资源源（导入过的 manifest 记录）
  '''
  CREATE TABLE resource_sources (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    kind TEXT NOT NULL DEFAULT 'remote',
    url TEXT NOT NULL DEFAULT '',
    base_url TEXT NOT NULL DEFAULT '',
    last_synced_at TEXT,
    last_error TEXT NOT NULL DEFAULT '',
    content_count INTEGER NOT NULL DEFAULT 0,
    episode_count INTEGER NOT NULL DEFAULT 0,
    word_count INTEGER NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'active',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',

  // ============ 孩子与学习 ============

  '''
  CREATE TABLE profiles (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    avatar TEXT NOT NULL DEFAULT '🌱',
    color TEXT NOT NULL DEFAULT '#3F8B60',
    birth_date TEXT,
    current_level_id INTEGER NOT NULL REFERENCES levels(id),
    stars INTEGER NOT NULL DEFAULT 0,
    archived INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',

  // 孩子级设置（键值对）
  '''
  CREATE TABLE profile_settings (
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    key TEXT NOT NULL,
    value TEXT NOT NULL DEFAULT '',
    PRIMARY KEY (profile_id, key)
  )
  ''',

  // 家庭级设置
  '''
  CREATE TABLE app_settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL DEFAULT ''
  )
  ''',

  // ============ 词库 ============

  '''
  CREATE TABLE words (
    id TEXT PRIMARY KEY,
    kind TEXT NOT NULL DEFAULT 'word',
    text TEXT NOT NULL,
    phonetic TEXT NOT NULL DEFAULT '',
    meaning TEXT NOT NULL DEFAULT '',
    example TEXT NOT NULL DEFAULT '',
    example_meaning TEXT NOT NULL DEFAULT '',
    image_url TEXT NOT NULL DEFAULT '',
    audio_url TEXT NOT NULL DEFAULT '',
    level_id INTEGER REFERENCES levels(id),
    at_sec INTEGER NOT NULL DEFAULT 0,
    category TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'active',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',

  // 词与阶段的多对多
  '''
  CREATE TABLE word_levels (
    word_id TEXT NOT NULL REFERENCES words(id) ON DELETE CASCADE,
    level_id INTEGER NOT NULL REFERENCES levels(id) ON DELETE CASCADE,
    PRIMARY KEY (word_id, level_id)
  )
  ''',

  // 间隔重复进度
  '''
  CREATE TABLE word_progress (
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    word_id TEXT NOT NULL REFERENCES words(id) ON DELETE CASCADE,
    seen_count INTEGER NOT NULL DEFAULT 0,
    correct_count INTEGER NOT NULL DEFAULT 0,
    review_stage INTEGER NOT NULL DEFAULT 0,
    next_review_date TEXT,
    mastered INTEGER NOT NULL DEFAULT 0,
    last_seen_at TEXT,
    PRIMARY KEY (profile_id, word_id)
  )
  ''',

  '''
  CREATE TABLE word_favorites (
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    word_id TEXT NOT NULL REFERENCES words(id) ON DELETE CASCADE,
    created_at TEXT NOT NULL,
    PRIMARY KEY (profile_id, word_id)
  )
  ''',

  // ============ 计划与播放 ============

  '''
  CREATE TABLE daily_plans (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    plan_date TEXT NOT NULL,
    level_id INTEGER NOT NULL REFERENCES levels(id),
    status TEXT NOT NULL DEFAULT 'pending',
    enabled_stages TEXT NOT NULL DEFAULT '[]',
    rewarded INTEGER NOT NULL DEFAULT 0,
    generated_at TEXT NOT NULL,
    completed_at TEXT,
    UNIQUE (profile_id, plan_date)
  )
  ''',

  '''
  CREATE TABLE daily_tasks (
    id TEXT PRIMARY KEY,
    plan_id TEXT NOT NULL REFERENCES daily_plans(id) ON DELETE CASCADE,
    media_type TEXT NOT NULL DEFAULT 'video',
    task_kind TEXT NOT NULL DEFAULT 'watch',
    role TEXT NOT NULL DEFAULT 'core',
    content_id TEXT,
    episode_id TEXT,
    title_snapshot TEXT NOT NULL DEFAULT '',
    cover_snapshot TEXT NOT NULL DEFAULT '',
    target_sec INTEGER NOT NULL DEFAULT 0,
    required INTEGER NOT NULL DEFAULT 1,
    status TEXT NOT NULL DEFAULT 'pending',
    progress_sec INTEGER NOT NULL DEFAULT 0,
    word_count INTEGER NOT NULL DEFAULT 0,
    pass_score INTEGER NOT NULL DEFAULT 60,
    target_text TEXT NOT NULL DEFAULT '',
    sort INTEGER NOT NULL DEFAULT 0,
    reason TEXT NOT NULL DEFAULT '',
    completed_at TEXT,
    created_at TEXT NOT NULL
  )
  ''',

  // 播放进度（续播用）
  '''
  CREATE TABLE watch_progress (
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
    position_sec INTEGER NOT NULL DEFAULT 0,
    duration_sec INTEGER NOT NULL DEFAULT 0,
    completed INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (profile_id, episode_id)
  )
  ''',

  // 最近播放
  '''
  CREATE TABLE history (
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
    position_sec INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (profile_id, episode_id)
  )
  ''',

  // 每日用量（配额）
  '''
  CREATE TABLE quota_usage (
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    usage_date TEXT NOT NULL,
    media_type TEXT NOT NULL,
    used_sec INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (profile_id, usage_date, media_type)
  )
  ''',

  // ============ 录音与成长 ============

  '''
  CREATE TABLE recordings (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    word_id TEXT,
    episode_id TEXT,
    target_text TEXT NOT NULL DEFAULT '',
    file_path TEXT NOT NULL DEFAULT '',
    duration_ms INTEGER NOT NULL DEFAULT 0,
    score INTEGER NOT NULL DEFAULT 0,
    score_detail TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL
  )
  ''',

  '''
  CREATE TABLE growth_house (
    profile_id TEXT PRIMARY KEY REFERENCES profiles(id) ON DELETE CASCADE,
    tree_level INTEGER NOT NULL DEFAULT 1,
    tree_exp INTEGER NOT NULL DEFAULT 0,
    coins INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL
  )
  ''',

  '''
  CREATE TABLE coin_ledger (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    reason TEXT NOT NULL,
    ref_id TEXT NOT NULL,
    amount INTEGER NOT NULL,
    created_at TEXT NOT NULL,
    UNIQUE (profile_id, reason, ref_id)
  )
  ''',

  '''
  CREATE TABLE star_ledger (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    reason TEXT NOT NULL,
    ref_id TEXT NOT NULL,
    amount INTEGER NOT NULL,
    created_at TEXT NOT NULL,
    UNIQUE (profile_id, reason, ref_id)
  )
  ''',

  '''
  CREATE TABLE profile_badges (
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    badge_id TEXT NOT NULL REFERENCES badges(id) ON DELETE CASCADE,
    earned_at TEXT NOT NULL,
    PRIMARY KEY (profile_id, badge_id)
  )
  ''',

  '''
  CREATE TABLE profile_decorations (
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    decoration_id TEXT NOT NULL REFERENCES decorations(id) ON DELETE CASCADE,
    owned_at TEXT NOT NULL,
    active INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (profile_id, decoration_id)
  )
  ''',

  // ============ 索引 ============

  'CREATE INDEX ix_contents_level ON contents(level_id, status)',
  'CREATE INDEX ix_episodes_content ON episodes(content_id, sort)',
  'CREATE INDEX ix_words_level ON words(level_id, status)',
  'CREATE INDEX ix_word_progress_review ON word_progress(profile_id, next_review_date)',
  'CREATE INDEX ix_tasks_plan ON daily_tasks(plan_id, status)',
  'CREATE INDEX ix_history_profile ON history(profile_id, updated_at)',

  // ============ v2 追加（收藏 / 合集 / 播单 / 挑战 / 测级 / 配音 / 媒体 / 课包） ============
  ...kCreateStatementsV2,

  // ============ v3 追加（内容观看次数：核心三遍进度 / 晋级挑战） ============
  ...kCreateStatementsV3,
];

/// 迁移脚本。key 是「目标版本号」，按顺序执行。
///
/// 现有版本：
///   * v1 → v2：新增 §12 那批表，用 `kMigrateV1ToV2`（= `kCreateStatementsV2`）。
///     全部是 `CREATE TABLE/INDEX`，对旧库是纯增量，不会碰已有数据。
///
/// 未来加字段时：
///   1. `kSchemaVersion` +1
///   2. 在这里加 `3: ['ALTER TABLE ...']`
const Map<int, List<String>> kMigrations = <int, List<String>>{
  2: kMigrateV1ToV2,
  3: kMigrateV2ToV3,
};
