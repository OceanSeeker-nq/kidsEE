/// 单机版本地数据库 schema —— 第 2 版新增的表。
///
/// 从 `server/src/db.js` 与 `server/src/routes.js` 复刻，同样去掉
/// `family_id`（单机只有一个家庭）。
///
/// 这批表是 §12「未移植清单」需要的：
///   * 内容收藏        favorites
///   * 主题合集        collections / collection_items
///   * 播单           playlists / playlist_items
///   * 晋级挑战        level_challenges
///   * 测级结果        placement_results
///   * 配音作品        dubbing_works
///   * 多版本媒体      episode_media
///   * 课包           courses / course_steps / course_progress
///   * 内容收藏之外还需要「禁看限制」 content_restrictions
///
/// 命名与 `schema.dart` 保持一致（snake_case，时间用 TEXT ISO8601）。
library;

/// v2 建表语句。在 v1 的 [kCreateStatements] 之后执行。
const List<String> kCreateStatementsV2 = <String>[
  // ============ 内容收藏与限制 ============

  '''
  CREATE TABLE favorites (
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    content_id TEXT NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
    created_at TEXT NOT NULL,
    PRIMARY KEY (profile_id, content_id)
  )
  ''',

  '''
  CREATE TABLE content_restrictions (
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    content_id TEXT NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
    reason TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL,
    PRIMARY KEY (profile_id, content_id)
  )
  ''',

  // ============ 主题合集 ============

  '''
  CREATE TABLE collections (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    subtitle TEXT NOT NULL DEFAULT '',
    description TEXT NOT NULL DEFAULT '',
    cover_url TEXT NOT NULL DEFAULT '',
    icon TEXT NOT NULL DEFAULT '',
    sort INTEGER NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'active',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',

  '''
  CREATE TABLE collection_items (
    id TEXT PRIMARY KEY,
    collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
    content_id TEXT REFERENCES contents(id) ON DELETE CASCADE,
    episode_id TEXT REFERENCES episodes(id) ON DELETE CASCADE,
    sort INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL
  )
  ''',

  // ============ 播单 ============

  '''
  CREATE TABLE playlists (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    cover_url TEXT NOT NULL DEFAULT '',
    locked INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',

  '''
  CREATE TABLE playlist_items (
    playlist_id TEXT NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
    episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
    sort INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    PRIMARY KEY (playlist_id, episode_id)
  )
  ''',

  // ============ 晋级挑战 ============

  '''
  CREATE TABLE level_challenges (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    from_level_id INTEGER NOT NULL REFERENCES levels(id),
    to_level_id INTEGER NOT NULL REFERENCES levels(id),
    status TEXT NOT NULL DEFAULT 'pending',
    trigger_reason TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL,
    decided_at TEXT,
    UNIQUE (profile_id, from_level_id)
  )
  ''',

  // ============ 测级 ============

  '''
  CREATE TABLE placement_results (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    suggested_level_id INTEGER NOT NULL REFERENCES levels(id),
    correct INTEGER NOT NULL DEFAULT 0,
    total INTEGER NOT NULL DEFAULT 0,
    percent INTEGER NOT NULL DEFAULT 0,
    detail TEXT NOT NULL DEFAULT '[]',
    created_at TEXT NOT NULL
  )
  ''',

  // ============ 配音作品 ============

  '''
  CREATE TABLE dubbing_works (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
    title TEXT NOT NULL DEFAULT '',
    start_sec REAL NOT NULL DEFAULT 0,
    end_sec REAL NOT NULL DEFAULT 0,
    audio_path TEXT NOT NULL DEFAULT '',
    duration_ms INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL
  )
  ''',

  // ============ 多版本媒体 ============

  '''
  CREATE TABLE episode_media (
    id TEXT PRIMARY KEY,
    episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
    line_no INTEGER NOT NULL DEFAULT 1,
    line_name TEXT NOT NULL DEFAULT '',
    quality TEXT NOT NULL DEFAULT 'auto',
    width_px INTEGER NOT NULL DEFAULT 0,
    height_px INTEGER NOT NULL DEFAULT 0,
    bitrate_kbps INTEGER NOT NULL DEFAULT 0,
    audio_track TEXT NOT NULL DEFAULT '',
    audio_track_name TEXT NOT NULL DEFAULT '',
    media_path TEXT,
    media_url TEXT,
    is_default INTEGER NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'active',
    created_at TEXT NOT NULL
  )
  ''',

  // ============ 课包 ============

  '''
  CREATE TABLE courses (
    id TEXT PRIMARY KEY,
    content_id TEXT NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    unlock_mode TEXT NOT NULL DEFAULT 'sequential',
    status TEXT NOT NULL DEFAULT 'active',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',

  '''
  CREATE TABLE course_steps (
    id TEXT PRIMARY KEY,
    course_id TEXT NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
    step_no INTEGER NOT NULL DEFAULT 1,
    title TEXT NOT NULL,
    episode_id TEXT REFERENCES episodes(id) ON DELETE SET NULL,
    quiz_json TEXT NOT NULL DEFAULT '',
    pass_score INTEGER NOT NULL DEFAULT 60,
    sort INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL
  )
  ''',

  '''
  CREATE TABLE course_progress (
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    course_id TEXT NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
    step_no INTEGER NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'in_progress',
    score INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (profile_id, course_id)
  )
  ''',

  // ============ 索引 ============

  'CREATE INDEX ix_favorites_profile ON favorites(profile_id, created_at)',
  'CREATE INDEX ix_collection_items_col ON collection_items(collection_id, sort)',
  'CREATE INDEX ix_playlist_items_pl ON playlist_items(playlist_id, sort)',
  'CREATE INDEX ix_placement_profile ON placement_results(profile_id, created_at)',
  'CREATE INDEX ix_dubbing_profile ON dubbing_works(profile_id, created_at)',
  'CREATE INDEX ix_episode_media_ep ON episode_media(episode_id, is_default)',
  'CREATE INDEX ix_course_steps_course ON course_steps(course_id, step_no)',
];

/// 已有的旧库（v1）升级到 v2 时需要跑的语句 —— 与 v2 建表完全一致。
///
/// 分开写是为了将来 v2 → v3 时，迁移只需要追加新的 `ALTER/CREATE`，
/// 而不用动这个列表。
const List<String> kMigrateV1ToV2 = kCreateStatementsV2;
