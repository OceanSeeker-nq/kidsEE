import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { config, DB_PATH, DATA_DIR } from './config.js';
import { hashSecret } from './auth.js';
import { nowIso } from './time.js';

export const db = new DatabaseSync(DB_PATH);
db.exec('PRAGMA journal_mode = WAL;');
db.exec('PRAGMA foreign_keys = ON;');
db.exec('PRAGMA busy_timeout = 5000;');

db.exec(`
CREATE TABLE IF NOT EXISTS families (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  pin_hash TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  username TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  display_name TEXT NOT NULL,
  role TEXT NOT NULL DEFAULT 'parent',
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS levels (
  id INTEGER PRIMARY KEY,
  external_code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  stage TEXT NOT NULL,
  age_min INTEGER NOT NULL,
  age_max INTEGER NOT NULL,
  difficulty INTEGER NOT NULL,
  target_video_min INTEGER NOT NULL,
  target_audio_min INTEGER NOT NULL,
  word_target INTEGER NOT NULL DEFAULT 0,
  hours_target INTEGER NOT NULL DEFAULT 0,
  description TEXT NOT NULL,
  sort INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS profiles (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  avatar TEXT NOT NULL DEFAULT '🌱',
  color TEXT NOT NULL DEFAULT '#F4A261',
  birth_date TEXT,
  current_level_id INTEGER NOT NULL REFERENCES levels(id),
  stars INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS settings (
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  key TEXT NOT NULL,
  value TEXT NOT NULL,
  PRIMARY KEY (family_id, key)
);

CREATE TABLE IF NOT EXISTS profile_settings (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  key TEXT NOT NULL,
  value TEXT NOT NULL,
  PRIMARY KEY (profile_id, key)
);

CREATE TABLE IF NOT EXISTS contents (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  type TEXT NOT NULL CHECK(type IN ('video','audio')),
  title TEXT NOT NULL,
  subtitle TEXT NOT NULL DEFAULT '',
  description TEXT NOT NULL DEFAULT '',
  cover_url TEXT NOT NULL DEFAULT '',
  level_id INTEGER NOT NULL REFERENCES levels(id),
  content_role TEXT NOT NULL DEFAULT 'core' CHECK(content_role IN ('core','expand')),
  age_min INTEGER NOT NULL DEFAULT 2,
  age_max INTEGER NOT NULL DEFAULT 12,
  language TEXT NOT NULL DEFAULT 'zh',
  difficulty INTEGER NOT NULL DEFAULT 3,
  category TEXT NOT NULL DEFAULT '启蒙',
  tags TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('draft','active','archived')),
  featured INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS episodes (
  id TEXT PRIMARY KEY,
  content_id TEXT NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  episode_no INTEGER NOT NULL DEFAULT 1,
  duration_sec INTEGER NOT NULL DEFAULT 0,
  media_path TEXT,
  media_url TEXT,
  cover_url TEXT,
  subtitle_url TEXT,
  sort INTEGER NOT NULL DEFAULT 1,
  status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','archived')),
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS plan_templates (
  id TEXT PRIMARY KEY,
  level_id INTEGER NOT NULL REFERENCES levels(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  weekday_type TEXT NOT NULL DEFAULT 'all' CHECK(weekday_type IN ('all','weekday','weekend')),
  active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS plan_template_items (
  id TEXT PRIMARY KEY,
  template_id TEXT NOT NULL REFERENCES plan_templates(id) ON DELETE CASCADE,
  media_type TEXT NOT NULL CHECK(media_type IN ('video','audio')),
  role TEXT NOT NULL DEFAULT 'core' CHECK(role IN ('core','expand')),
  required INTEGER NOT NULL DEFAULT 1,
  count INTEGER NOT NULL DEFAULT 1,
  target_min INTEGER NOT NULL DEFAULT 10,
  sort INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE IF NOT EXISTS daily_plans (
  id TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  plan_date TEXT NOT NULL,
  level_id INTEGER NOT NULL REFERENCES levels(id),
  status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','in_progress','completed','expired')),
  rewarded INTEGER NOT NULL DEFAULT 0,
  generated_at TEXT NOT NULL,
  completed_at TEXT,
  UNIQUE(profile_id, plan_date)
);

CREATE TABLE IF NOT EXISTS daily_tasks (
  id TEXT PRIMARY KEY,
  plan_id TEXT NOT NULL REFERENCES daily_plans(id) ON DELETE CASCADE,
  media_type TEXT NOT NULL CHECK(media_type IN ('video','audio')),
  role TEXT NOT NULL DEFAULT 'core',
  content_id TEXT REFERENCES contents(id) ON DELETE SET NULL,
  episode_id TEXT REFERENCES episodes(id) ON DELETE SET NULL,
  title_snapshot TEXT NOT NULL,
  cover_snapshot TEXT NOT NULL DEFAULT '',
  target_sec INTEGER NOT NULL DEFAULT 0,
  required INTEGER NOT NULL DEFAULT 1,
  status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','in_progress','completed','skipped','expired')),
  completed_at TEXT,
  completed_by TEXT,
  swap_count INTEGER NOT NULL DEFAULT 0,
  progress_sec INTEGER NOT NULL DEFAULT 0,
  repeat_count INTEGER NOT NULL DEFAULT 0,
  sort INTEGER NOT NULL DEFAULT 0,
  reason TEXT NOT NULL DEFAULT '',
  star_awarded INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS quota_rules (
  id TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  media_type TEXT NOT NULL CHECK(media_type IN ('video','audio')),
  daily_sec INTEGER NOT NULL DEFAULT 1800,
  session_sec INTEGER NOT NULL DEFAULT 900,
  quiet_start TEXT,
  quiet_end TEXT,
  require_tasks_first INTEGER NOT NULL DEFAULT 0,
  free_play_enabled INTEGER NOT NULL DEFAULT 1,
  UNIQUE(profile_id, media_type)
);

CREATE TABLE IF NOT EXISTS quota_usage (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  usage_date TEXT NOT NULL,
  media_type TEXT NOT NULL CHECK(media_type IN ('video','audio')),
  used_sec INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY(profile_id, usage_date, media_type)
);

CREATE TABLE IF NOT EXISTS quota_overrides (
  id TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  usage_date TEXT NOT NULL,
  media_type TEXT NOT NULL CHECK(media_type IN ('video','audio')),
  extra_sec INTEGER NOT NULL,
  reason TEXT NOT NULL DEFAULT '',
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS play_sessions (
  id TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  device_id TEXT,
  episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
  task_id TEXT REFERENCES daily_tasks(id) ON DELETE SET NULL,
  media_type TEXT NOT NULL CHECK(media_type IN ('video','audio')),
  started_at TEXT NOT NULL,
  last_heartbeat_at TEXT,
  ended_at TEXT,
  effective_sec INTEGER NOT NULL DEFAULT 0,
  position_sec INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','ended','locked')),
  locked_reason TEXT,
  last_seq INTEGER NOT NULL DEFAULT 0,
  completion_counted INTEGER NOT NULL DEFAULT 0,
  limit_bonus_sec INTEGER NOT NULL DEFAULT 0,
  usage_date TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS watch_progress (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
  position_sec INTEGER NOT NULL DEFAULT 0,
  duration_sec INTEGER NOT NULL DEFAULT 0,
  completed INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL,
  PRIMARY KEY(profile_id, episode_id)
);

CREATE TABLE IF NOT EXISTS content_progress (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  content_id TEXT NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
  view_count INTEGER NOT NULL DEFAULT 0,
  last_viewed_at TEXT,
  PRIMARY KEY(profile_id, content_id)
);

CREATE TABLE IF NOT EXISTS favorites (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  content_id TEXT NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY(profile_id, content_id)
);

CREATE TABLE IF NOT EXISTS history (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
  position_sec INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL,
  PRIMARY KEY(profile_id, episode_id)
);

CREATE TABLE IF NOT EXISTS devices (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  platform TEXT NOT NULL DEFAULT 'web',
  last_seen TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS content_restrictions (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  content_id TEXT NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
  reason TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL,
  PRIMARY KEY(profile_id, content_id)
);

CREATE TABLE IF NOT EXISTS episode_subtitles (
  id TEXT PRIMARY KEY,
  episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
  lang TEXT NOT NULL DEFAULT 'zh',
  label TEXT NOT NULL DEFAULT '',
  url TEXT NOT NULL,
  is_default INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS playlists (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  cover_url TEXT NOT NULL DEFAULT '',
  locked INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS playlist_items (
  playlist_id TEXT NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
  episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
  sort INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  PRIMARY KEY(playlist_id, episode_id)
);

CREATE TABLE IF NOT EXISTS star_ledger (
  id TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  reason TEXT NOT NULL,
  ref_id TEXT NOT NULL,
  amount INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE(profile_id, reason, ref_id)
);

CREATE TABLE IF NOT EXISTS audit_log (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL,
  user_id TEXT,
  action TEXT NOT NULL,
  detail TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL
);

-- 阶段 1：单词卡 / 词句库
-- 阶段 2：季（一部内容可拆多季）
CREATE TABLE IF NOT EXISTS seasons (
  id TEXT PRIMARY KEY,
  content_id TEXT NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
  season_no INTEGER NOT NULL DEFAULT 1,
  title TEXT NOT NULL,
  cover_url TEXT NOT NULL DEFAULT '',
  description TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','archived')),
  created_at TEXT NOT NULL,
  UNIQUE(content_id, season_no)
);

-- 阶段 2：主题合集（可跨级别、可挂内容或单集）
CREATE TABLE IF NOT EXISTS collections (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  subtitle TEXT NOT NULL DEFAULT '',
  description TEXT NOT NULL DEFAULT '',
  cover_url TEXT NOT NULL DEFAULT '',
  icon TEXT NOT NULL DEFAULT '',
  sort INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','archived')),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS collection_items (
  id TEXT PRIMARY KEY,
  collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
  content_id TEXT REFERENCES contents(id) ON DELETE CASCADE,
  episode_id TEXT REFERENCES episodes(id) ON DELETE CASCADE,
  sort INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

-- 阶段 2：剧集多版本媒体（多音轨 / 清晰度 / 线路）
CREATE TABLE IF NOT EXISTS episode_media (
  id TEXT PRIMARY KEY,
  episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
  -- line: 线路编号（1 为主线路，失败可切）；同一线路下可有多个清晰度
  line_no INTEGER NOT NULL DEFAULT 1,
  line_name TEXT NOT NULL DEFAULT '',
  quality TEXT NOT NULL DEFAULT 'auto',
  width_px INTEGER NOT NULL DEFAULT 0,
  height_px INTEGER NOT NULL DEFAULT 0,
  bitrate_kbps INTEGER NOT NULL DEFAULT 0,
  -- audio_track: zh / en / original，空表示跟随视频
  audio_track TEXT NOT NULL DEFAULT '',
  audio_track_name TEXT NOT NULL DEFAULT '',
  media_path TEXT,
  media_url TEXT,
  is_default INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','archived')),
  created_at TEXT NOT NULL
);

-- 阶段 2：课包（一组剧集 + 顺序解锁 + 课后小测）
CREATE TABLE IF NOT EXISTS courses (
  id TEXT PRIMARY KEY,
  content_id TEXT NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  unlock_mode TEXT NOT NULL DEFAULT 'sequential' CHECK(unlock_mode IN ('sequential','free')),
  status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','archived')),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS course_steps (
  id TEXT PRIMARY KEY,
  course_id TEXT NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
  step_no INTEGER NOT NULL DEFAULT 1,
  title TEXT NOT NULL,
  episode_id TEXT REFERENCES episodes(id) ON DELETE SET NULL,
  -- 课后小测：引用一个单词任务或自定义问题（JSON）
  quiz_json TEXT NOT NULL DEFAULT '',
  pass_score INTEGER NOT NULL DEFAULT 60,
  sort INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

-- 孩子课包进度
CREATE TABLE IF NOT EXISTS course_progress (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  course_id TEXT NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
  step_no INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'in_progress' CHECK(status IN ('in_progress','completed')),
  score INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (profile_id, course_id)
);

-- 阶段 3：成长小屋（树等级 / 成长币 / 装饰）
CREATE TABLE IF NOT EXISTS growth_house (
  profile_id TEXT PRIMARY KEY REFERENCES profiles(id) ON DELETE CASCADE,
  tree_level INTEGER NOT NULL DEFAULT 1,
  tree_exp INTEGER NOT NULL DEFAULT 0,
  coins INTEGER NOT NULL DEFAULT 0,
  decoration TEXT NOT NULL DEFAULT '',
  updated_at TEXT NOT NULL
);

-- 阶段 3：徽章定义与获得记录
CREATE TABLE IF NOT EXISTS badges (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  code TEXT NOT NULL,
  title TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  icon TEXT NOT NULL DEFAULT '',
  rule_type TEXT NOT NULL DEFAULT 'manual',
  rule_value INTEGER NOT NULL DEFAULT 0,
  sort INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS profile_badges (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  badge_id TEXT NOT NULL REFERENCES badges(id) ON DELETE CASCADE,
  earned_at TEXT NOT NULL,
  PRIMARY KEY (profile_id, badge_id)
);

-- 阶段 3：装饰品定义
CREATE TABLE IF NOT EXISTS decorations (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  code TEXT NOT NULL,
  name TEXT NOT NULL,
  emoji TEXT NOT NULL DEFAULT '🎁',
  rarity TEXT NOT NULL DEFAULT 'common' CHECK(rarity IN ('common','rare','epic')),
  cost_coins INTEGER NOT NULL DEFAULT 10,
  weight INTEGER NOT NULL DEFAULT 100,
  sort INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  UNIQUE(family_id, code)
);

-- 孩子已拥有的装饰
CREATE TABLE IF NOT EXISTS profile_decorations (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  decoration_id TEXT NOT NULL REFERENCES decorations(id) ON DELETE CASCADE,
  obtained_at TEXT NOT NULL,
  PRIMARY KEY (profile_id, decoration_id)
);

-- 扭蛋抽取记录
CREATE TABLE IF NOT EXISTS gacha_pulls (
  id TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  decoration_id TEXT NOT NULL REFERENCES decorations(id) ON DELETE CASCADE,
  cost_coins INTEGER NOT NULL DEFAULT 0,
  is_new INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

-- 阶段 3：成长币流水（去重）
CREATE TABLE IF NOT EXISTS coin_ledger (
  id TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  reason TEXT NOT NULL,
  ref_id TEXT NOT NULL,
  amount INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE(profile_id, reason, ref_id)
);

CREATE TABLE IF NOT EXISTS words (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  kind TEXT NOT NULL DEFAULT 'word' CHECK(kind IN ('word','sentence')),
  text TEXT NOT NULL,
  phonetic TEXT NOT NULL DEFAULT '',
  meaning TEXT NOT NULL DEFAULT '',
  example TEXT NOT NULL DEFAULT '',
  example_meaning TEXT NOT NULL DEFAULT '',
  image_url TEXT NOT NULL DEFAULT '',
  audio_url TEXT NOT NULL DEFAULT '',
  level_id INTEGER REFERENCES levels(id),
  content_id TEXT REFERENCES contents(id) ON DELETE SET NULL,
  episode_id TEXT REFERENCES episodes(id) ON DELETE SET NULL,
  at_sec INTEGER NOT NULL DEFAULT 0,
  category TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','archived')),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS word_progress (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  word_id TEXT NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  seen_count INTEGER NOT NULL DEFAULT 0,
  correct_count INTEGER NOT NULL DEFAULT 0,
  review_stage INTEGER NOT NULL DEFAULT 0,
  next_review_date TEXT,
  mastered INTEGER NOT NULL DEFAULT 0,
  first_seen_at TEXT,
  last_seen_at TEXT,
  PRIMARY KEY (profile_id, word_id)
);

CREATE TABLE IF NOT EXISTS word_favorites (
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  word_id TEXT NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  PRIMARY KEY (profile_id, word_id)
);

-- 阶段 1：跟读录音
CREATE TABLE IF NOT EXISTS recordings (
  id TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  word_id TEXT REFERENCES words(id) ON DELETE SET NULL,
  episode_id TEXT REFERENCES episodes(id) ON DELETE SET NULL,
  target_text TEXT NOT NULL DEFAULT '',
  file_path TEXT NOT NULL DEFAULT '',
  duration_ms INTEGER NOT NULL DEFAULT 0,
  score INTEGER NOT NULL DEFAULT 0,
  score_detail TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL
);

-- 阶段 1：晋级挑战
CREATE TABLE IF NOT EXISTS level_challenges (
  id TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  from_level_id INTEGER NOT NULL REFERENCES levels(id),
  to_level_id INTEGER NOT NULL REFERENCES levels(id),
  status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','accepted','declined','expired')),
  trigger_reason TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL,
  decided_at TEXT,
  UNIQUE(profile_id, from_level_id)
);

CREATE INDEX IF NOT EXISTS ix_contents_level ON contents(level_id, status, content_role, type);
CREATE INDEX IF NOT EXISTS ix_episodes_content ON episodes(content_id, sort);
CREATE INDEX IF NOT EXISTS ix_tasks_plan ON daily_tasks(plan_id, status);
CREATE INDEX IF NOT EXISTS ix_sessions_profile_time ON play_sessions(profile_id, started_at);
CREATE INDEX IF NOT EXISTS ix_history_profile_time ON history(profile_id, updated_at);
CREATE INDEX IF NOT EXISTS ix_overrides_profile_date ON quota_overrides(profile_id, usage_date, media_type);
CREATE INDEX IF NOT EXISTS ix_restrictions_profile ON content_restrictions(profile_id);
CREATE INDEX IF NOT EXISTS ix_subtitles_episode ON episode_subtitles(episode_id, is_default DESC, created_at);
CREATE INDEX IF NOT EXISTS ix_playlist_items ON playlist_items(playlist_id, sort);
CREATE INDEX IF NOT EXISTS ix_words_family ON words(family_id, status, level_id);
CREATE INDEX IF NOT EXISTS ix_words_content ON words(content_id);
-- 阶段 6：词与阶段的多对多（一个词可能在多个阶段都要学）
-- words.level_id 保留为「首次出现的阶段」，这张表记录全部出现过的阶段。
CREATE TABLE IF NOT EXISTS word_levels (
  word_id TEXT NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  level_id INTEGER NOT NULL REFERENCES levels(id) ON DELETE CASCADE,
  PRIMARY KEY (word_id, level_id)
);
CREATE INDEX IF NOT EXISTS ix_word_levels_level ON word_levels(level_id);
CREATE INDEX IF NOT EXISTS ix_word_progress_review ON word_progress(profile_id, next_review_date);
CREATE INDEX IF NOT EXISTS ix_recordings_profile ON recordings(profile_id, created_at);
CREATE INDEX IF NOT EXISTS ix_challenges_profile ON level_challenges(profile_id, status);

-- 资源源：用户导入的资源清单（manifest）来源
-- 软件为「空架子」设计，内容全部由用户导入
CREATE TABLE IF NOT EXISTS resource_sources (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  kind TEXT NOT NULL DEFAULT 'remote' CHECK(kind IN ('upload','remote')),
  url TEXT NOT NULL DEFAULT '',
  base_url TEXT NOT NULL DEFAULT '',
  last_synced_at TEXT,
  last_error TEXT NOT NULL DEFAULT '',
  content_count INTEGER NOT NULL DEFAULT 0,
  episode_count INTEGER NOT NULL DEFAULT 0,
  word_count INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','archived')),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS ix_resource_sources_family ON resource_sources(family_id, status);
`);

const LEVEL_ROWS = [
  [1, 'P1', '声音萌芽', '入门', 2, 4, 1, 10, 10, 500, 150, '从声音、节奏和日常声音开始，建立最初的听音习惯。'],
  [2, 'P2', '颜色与形状', '入门', 3, 4, 1, 10, 10, 500, 150, '认识颜色、形状和身边的物品，听懂简单指令。'],
  [3, 'P3', '我的家', '入门', 3, 5, 2, 10, 12, 500, 150, '围绕家庭、食物和日常作息，积累第一批高频词。'],
  [4, 'P4', '动物朋友', '入门', 4, 5, 2, 12, 12, 500, 150, '在动物故事里听懂名字、动作和简单情绪。'],
  [5, 'P5', '快乐日常', '入门', 4, 6, 2, 15, 15, 500, 150, '用短句描述一天的生活，开始理解连续对话。'],
  [6, 'P6', '韵律儿歌', '入门', 5, 6, 2, 15, 15, 500, 150, '通过重复、韵律和动作，把声音和意义连起来。'],
  [7, 'P7', '生活小故事', '提高', 5, 7, 3, 20, 15, 1000, 165, '从短故事中抓住人物、地点和发生了什么。'],
  [8, 'P8', '情绪表达', '提高', 6, 7, 3, 20, 15, 1000, 165, '理解开心、难过、生气等感受，并尝试表达理由。'],
  [9, 'P9', '自然观察', '提高', 6, 8, 3, 20, 20, 1000, 165, '用英文认识自然现象，练习听细节和顺序。'],
  [10, 'P10', '小小探险', '提高', 7, 8, 3, 25, 20, 1000, 165, '跟随角色解决问题，理解简单的因果和转折。'],
  [11, 'P11', '童话世界', '提高', 7, 9, 4, 25, 20, 1000, 165, '在完整故事里理解开头、经过、结尾和角色动机。'],
  [12, 'P12', '科普启蒙', '提高', 8, 9, 4, 25, 20, 1000, 165, '听懂简单的解释和说明，积累学科基础词。'],
  [13, 'P13', '章节故事', '进阶', 8, 10, 4, 30, 20, 2000, 225, '进入分章节内容，练习跨段记忆和信息连接。'],
  [14, 'P14', '世界文化', '进阶', 9, 10, 4, 30, 20, 2000, 225, '认识不同地区的生活方式，理解文化差异。'],
  [15, 'P15', '科学发现', '进阶', 9, 11, 4, 30, 25, 2000, 225, '听懂观察、假设和结论，建立科学表达习惯。'],
  [16, 'P16', '习惯养成', '进阶', 10, 11, 4, 30, 25, 2000, 225, '在情境中理解规则、计划和自我管理。'],
  [17, 'P17', '桥梁阅读', '进阶', 10, 12, 5, 35, 25, 2000, 225, '从动画过渡到长篇叙事，提升持续注意力。'],
  [18, 'P18', '逻辑表达', '进阶', 11, 12, 5, 35, 25, 2000, 225, '练习比较、分类和有条理地说明观点。'],
  [19, 'P19', '长篇故事', '熟练', 11, 13, 5, 40, 30, 3000, 240, '在较长内容中追踪多条线索和人物关系。'],
  [20, 'P20', '自然纪录', '熟练', 12, 13, 5, 40, 30, 3000, 240, '听懂纪录片式解说，理解事实与描述的区别。'],
  [21, 'P21', '人文历史', '熟练', 12, 14, 5, 40, 30, 3000, 240, '接触历史与人文主题，理解时间线和背景信息。'],
  [22, 'P22', '科幻想象', '熟练', 13, 15, 5, 40, 30, 3000, 240, '在想象情境中理解假设、推断和开放结局。'],
  [23, 'P23', '学术启蒙', '熟练', 14, 16, 5, 45, 30, 3000, 240, '练习听讲座式内容，记录关键词和主要观点。'],
  [24, 'P24', '独立阅读', '熟练', 15, 18, 5, 45, 30, 3000, 240, '能独立选择内容，形成稳定的英语输入习惯。'],
];

function seedBase() {
  const family = db.prepare('SELECT id FROM families LIMIT 1').get();
  if (!family) {
    const now = nowIso();
    const familyId = 'fam_family';
    db.prepare('INSERT INTO families (id, name, pin_hash, created_at) VALUES (?, ?, ?, ?)').run(
      familyId,
      '我们的家',
      hashSecret(config.familyPin, 32),
      now,
    );
    db.prepare(
      `INSERT INTO users (id, family_id, username, password_hash, display_name, role, created_at)
       VALUES (?, ?, ?, ?, ?, 'parent', ?)`,
    ).run('user_parent', familyId, config.adminUsername, hashSecret(config.adminPassword), '家长', now);
    const settings = {
      only_english: '0',
      default_mode: 'child',
      tv_mode: 'auto',
      weekly_goal_min: '150',
      limit_level_browse: '0',
      max_devices: '4',
      onboarding_done: '1',
    };
    for (const [key, value] of Object.entries(settings)) {
      db.prepare('INSERT INTO settings (family_id, key, value) VALUES (?, ?, ?)').run(familyId, key, value);
    }
  }

  const levelCount = db.prepare('SELECT COUNT(*) AS n FROM levels').get().n;
  if (levelCount === 0) {
    const insertLevel = db.prepare(
      `INSERT INTO levels (id, external_code, name, stage, age_min, age_max, difficulty,
        target_video_min, target_audio_min, word_target, hours_target, description, sort)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    );
    const insertTemplate = db.prepare(
      `INSERT INTO plan_templates (id, level_id, name, weekday_type, active, created_at)
       VALUES (?, ?, ?, 'all', 1, ?)`,
    );
    const insertItem = db.prepare(
      `INSERT INTO plan_template_items (id, template_id, media_type, role, required, count, target_min, sort)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
    );
    const now = nowIso();
    for (const row of LEVEL_ROWS) {
      insertLevel.run(...row, row[0]);
      const templateId = `tpl_level_${row[0]}`;
      insertTemplate.run(templateId, row[0], `${row[1]} 每日基础计划`, now);
      insertItem.run(`tpi_${row[0]}_video`, templateId, 'video', 'core', 1, 1, row[7], 10);
      insertItem.run(`tpi_${row[0]}_audio`, templateId, 'audio', 'core', 1, 1, row[8], 20);
      insertItem.run(
        `tpi_${row[0]}_expand`, templateId, 'video', 'expand', 0, 1, Math.max(8, Math.round(row[7] * 0.6)), 30,
      );
      insertItem.run(
        `tpi_${row[0]}_audio_expand`, templateId, 'audio', 'expand', 0, 1, Math.max(8, Math.round(row[8] * 0.6)), 40,
      );
    }
  }

  const familyRow = db.prepare('SELECT id FROM families LIMIT 1').get();
  if (config.demoProfiles && familyRow && db.prepare('SELECT COUNT(*) AS n FROM profiles').get().n === 0) {
    const now = nowIso();
    const insertProfile = db.prepare(
      `INSERT INTO profiles (id, family_id, name, avatar, color, birth_date, current_level_id, stars, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    );
    insertProfile.run('child_duoduo', familyRow.id, '朵朵', '🌼', '#F4A261', '2021-06-01', 5, 12, now, now);
    insertProfile.run('child_anan', familyRow.id, '安安', '🚀', '#5C8D89', '2019-09-15', 9, 7, now, now);
  }

  const profileCount = db.prepare('SELECT COUNT(*) AS n FROM profiles').get().n;
  if (profileCount > 0) {
    const ruleCount = db.prepare('SELECT COUNT(*) AS n FROM quota_rules').get().n;
    if (ruleCount === 0) {
      const profiles = db.prepare('SELECT id FROM profiles').all();
      for (const p of profiles) {
        db.prepare(
          `INSERT INTO quota_rules (id, profile_id, media_type, daily_sec, session_sec, quiet_start, quiet_end,
            require_tasks_first, free_play_enabled) VALUES (?, ?, 'video', 1800, 900, '21:00', '07:00', 0, 1)`,
        ).run(`rule_${p.id}_video`, p.id);
        db.prepare(
          `INSERT INTO quota_rules (id, profile_id, media_type, daily_sec, session_sec, quiet_start, quiet_end,
            require_tasks_first, free_play_enabled) VALUES (?, ?, 'audio', 1200, 1200, '21:00', '07:00', 0, 1)`,
        ).run(`rule_${p.id}_audio`, p.id);
      }
    }
  }
}

/**
 * 【已停用】原「启动即灌演示内容」。
 *
 * 软件现为「空架子」设计：默认不带任何资源，由用户导入。
 * 保留函数名以兼容可能的旧引用，但**不再做任何事**。
 *
 * 需要演示数据：`node tools/seed-demo-data.mjs --apply`
 */
function seedContent() {
  return;
}

function _legacySeedContent() {
  const count = db.prepare('SELECT COUNT(*) AS n FROM contents').get().n;
  if (count > 0) return;
  const manifestPath = path.join(DATA_DIR, 'content-manifest.json');
  if (!fs.existsSync(manifestPath)) return;
  const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
  const family = db.prepare('SELECT id FROM families LIMIT 1').get();
  if (!family) return;
  const now = nowIso();
  const insertContent = db.prepare(
    `INSERT INTO contents (id, family_id, type, title, subtitle, description, cover_url, level_id,
      content_role, age_min, age_max, language, difficulty, category, tags, status, featured, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', ?, ?, ?)`,
  );
  const insertEpisode = db.prepare(
    `INSERT INTO episodes (id, content_id, title, episode_no, duration_sec, media_path, media_url, cover_url,
      sort, status, created_at) VALUES (?, ?, ?, ?, ?, ?, NULL, ?, ?, 'active', ?)`,
  );
  for (const item of [...manifest.videos, ...manifest.audios]) {
    const contentId = `cnt_${item.slug}`;
    const level = db.prepare('SELECT id, age_min, age_max FROM levels WHERE id = ?').get(item.level);
    if (!level) continue;
    insertContent.run(
      contentId,
      family.id,
      item.type,
      item.title,
      item.title_en,
      item.description,
      `/media/${item.cover}`,
      item.level,
      item.role,
      level.age_min,
      level.age_max,
      item.language || 'zh',
      Math.min(5, Math.max(1, Math.ceil(item.level / 5))),
      item.category,
      '',
      item.role === 'core' ? 1 : 0,
      now,
      now,
    );
    for (const ep of item.episodes) {
      insertEpisode.run(
        `ep_${ep.slug}`,
        contentId,
        ep.title,
        ep.episode_no,
        ep.duration_sec,
        ep.media,
        `/media/${item.cover}`,
        ep.episode_no,
        now,
      );
    }
  }
}

function migrate() {
  const sessionColumns = db.prepare('PRAGMA table_info(play_sessions)').all().map((c) => c.name);
  if (!sessionColumns.includes('usage_date')) {
    db.exec('ALTER TABLE play_sessions ADD COLUMN usage_date TEXT');
    db.exec("UPDATE play_sessions SET usage_date = substr(started_at, 1, 10) WHERE usage_date IS NULL");
  }
  if (!sessionColumns.includes('limit_bonus_sec')) {
    db.exec('ALTER TABLE play_sessions ADD COLUMN limit_bonus_sec INTEGER NOT NULL DEFAULT 0');
  }
  const episodeColumns = db.prepare('PRAGMA table_info(episodes)').all().map((c) => c.name);
  if (!episodeColumns.includes('intro_end_sec')) {
    db.exec('ALTER TABLE episodes ADD COLUMN intro_end_sec INTEGER NOT NULL DEFAULT 0');
  }
  if (!episodeColumns.includes('outro_start_sec')) {
    db.exec('ALTER TABLE episodes ADD COLUMN outro_start_sec INTEGER NOT NULL DEFAULT 0');
  }
  // 阶段 0：内容形态（form）、音频场景、U 值难度
  const contentColumns = db.prepare('PRAGMA table_info(contents)').all().map((c) => c.name);
  if (!contentColumns.includes('form')) {
    db.exec("ALTER TABLE contents ADD COLUMN form TEXT NOT NULL DEFAULT 'series'");
    db.exec("UPDATE contents SET form = 'audio_album' WHERE type = 'audio'");
  }
  if (!contentColumns.includes('audio_scene')) {
    db.exec("ALTER TABLE contents ADD COLUMN audio_scene TEXT NOT NULL DEFAULT ''");
  }
  if (!contentColumns.includes('u_value')) {
    db.exec('ALTER TABLE contents ADD COLUMN u_value REAL');
  }
  if (!contentColumns.includes('u_breakdown')) {
    db.exec("ALTER TABLE contents ADD COLUMN u_breakdown TEXT NOT NULL DEFAULT ''");
  }
  if (!contentColumns.includes('season_count')) {
    db.exec('ALTER TABLE contents ADD COLUMN season_count INTEGER NOT NULL DEFAULT 1');
  }
  db.exec('CREATE INDEX IF NOT EXISTS ix_contents_form ON contents(family_id, status, form, level_id)');
  db.exec('CREATE INDEX IF NOT EXISTS ix_contents_scene ON contents(family_id, status, audio_scene)');

  // 阶段 1：每日环节扩展（看/听/练/说）
  const taskColumns = db.prepare('PRAGMA table_info(daily_tasks)').all().map((c) => c.name);
  if (!taskColumns.includes('task_kind')) {
    db.exec("ALTER TABLE daily_tasks ADD COLUMN task_kind TEXT NOT NULL DEFAULT 'watch'");
    // 存量任务按 media_type 回填
    db.exec("UPDATE daily_tasks SET task_kind = 'watch' WHERE media_type = 'video'");
    db.exec("UPDATE daily_tasks SET task_kind = 'listen' WHERE media_type = 'audio'");
  }
  if (!taskColumns.includes('word_count')) {
    db.exec('ALTER TABLE daily_tasks ADD COLUMN word_count INTEGER NOT NULL DEFAULT 0');
  }
  if (!taskColumns.includes('pass_score')) {
    db.exec('ALTER TABLE daily_tasks ADD COLUMN pass_score INTEGER NOT NULL DEFAULT 60');
  }
  // B1：「说」任务需要知道要读哪个词/句，前端才能直接定位到词卡。
  if (!taskColumns.includes('target_text')) {
    db.exec("ALTER TABLE daily_tasks ADD COLUMN target_text TEXT NOT NULL DEFAULT ''");
    // 存量 speak 任务从 title_snapshot 回填（格式：「开口挑战 · I can fly.」）
    db.exec(
      "UPDATE daily_tasks SET target_text = TRIM(REPLACE(title_snapshot, '开口挑战 · ', '')) " +
        "WHERE task_kind = 'speak' AND title_snapshot LIKE '开口挑战 · %'",
    );
  }
  const planColumns = db.prepare('PRAGMA table_info(daily_plans)').all().map((c) => c.name);
  if (!planColumns.includes('enabled_stages')) {
    db.exec("ALTER TABLE daily_plans ADD COLUMN enabled_stages TEXT NOT NULL DEFAULT ''");
  }
  const profileColumns = db.prepare('PRAGMA table_info(profiles)').all().map((c) => c.name);
  if (!profileColumns.includes('gender')) {
    db.exec("ALTER TABLE profiles ADD COLUMN gender TEXT NOT NULL DEFAULT ''");
  }
  if (!profileColumns.includes('coins')) {
    db.exec('ALTER TABLE profiles ADD COLUMN coins INTEGER NOT NULL DEFAULT 0');
  }

  // 阶段 2：工作日/周末两套禁播时段（NULL 表示沿用旧 quiet_start/quiet_end）
  const ruleColumns = db.prepare('PRAGMA table_info(quota_rules)').all().map((c) => c.name);
  if (!ruleColumns.includes('weekday_quiet_start')) {
    db.exec('ALTER TABLE quota_rules ADD COLUMN weekday_quiet_start TEXT');
  }
  if (!ruleColumns.includes('weekday_quiet_end')) {
    db.exec('ALTER TABLE quota_rules ADD COLUMN weekday_quiet_end TEXT');
  }
  if (!ruleColumns.includes('weekend_quiet_start')) {
    db.exec('ALTER TABLE quota_rules ADD COLUMN weekend_quiet_start TEXT');
  }
  if (!ruleColumns.includes('weekend_quiet_end')) {
    db.exec('ALTER TABLE quota_rules ADD COLUMN weekend_quiet_end TEXT');
  }
  if (!ruleColumns.includes('lock_mode')) {
    db.exec("ALTER TABLE quota_rules ADD COLUMN lock_mode TEXT NOT NULL DEFAULT 'hard'");
  }

  // 阶段 2：剧集关联季
  const epCols2 = db.prepare('PRAGMA table_info(episodes)').all().map((c) => c.name);
  if (!epCols2.includes('season_id')) {
    db.exec('ALTER TABLE episodes ADD COLUMN season_id TEXT');
  }
  db.exec('CREATE INDEX IF NOT EXISTS ix_seasons_content ON seasons(content_id, season_no)');
  db.exec('CREATE INDEX IF NOT EXISTS ix_episodes_season ON episodes(season_id, sort)');
  db.exec('CREATE INDEX IF NOT EXISTS ix_collections_family ON collections(family_id, status, sort)');
  db.exec('CREATE INDEX IF NOT EXISTS ix_collection_items ON collection_items(collection_id, sort)');
  db.exec('CREATE INDEX IF NOT EXISTS ix_episode_media ON episode_media(episode_id, line_no, quality)');
  db.exec('CREATE INDEX IF NOT EXISTS ix_course_steps ON course_steps(course_id, step_no)');
  db.exec('CREATE INDEX IF NOT EXISTS ix_courses_content ON courses(content_id, status)');
  db.exec('CREATE INDEX IF NOT EXISTS ix_badges_family ON badges(family_id, sort)');
  db.exec('CREATE INDEX IF NOT EXISTS ix_coin_ledger_profile ON coin_ledger(profile_id, created_at)');
  db.exec('CREATE INDEX IF NOT EXISTS ix_decorations_family ON decorations(family_id, sort)');
  db.exec('CREATE INDEX IF NOT EXISTS ix_gacha_profile ON gacha_pulls(profile_id, created_at)');

  // 阶段 5 · D6：令牌撤销。签发令牌时把 families.token_version 写进载荷，
  // 校验时比对；递增版本号即可让该家庭已签发的所有 access 令牌立即失效。
  const familyCols = db.prepare('PRAGMA table_info(families)').all().map((c) => c.name);
  if (!familyCols.includes('token_version')) {
    db.exec('ALTER TABLE families ADD COLUMN token_version INTEGER NOT NULL DEFAULT 0');
  }

  // 阶段 5 · D4：意见反馈（本地留存，不联网）
  db.exec(`
    CREATE TABLE IF NOT EXISTS feedback (
      id TEXT PRIMARY KEY,
      family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL,
      category TEXT NOT NULL DEFAULT 'other',
      content TEXT NOT NULL,
      diagnostics TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL
    )`);
  db.exec('CREATE INDEX IF NOT EXISTS ix_feedback_family ON feedback(family_id, created_at)');

  // 阶段 E1：入门测级记录（只建议级别，不改孩子当前级别）
  db.exec(`
    CREATE TABLE IF NOT EXISTS placement_results (
      id TEXT PRIMARY KEY,
      family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
      profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
      suggested_level_id INTEGER NOT NULL,
      correct INTEGER NOT NULL DEFAULT 0,
      total INTEGER NOT NULL DEFAULT 0,
      percent INTEGER NOT NULL DEFAULT 0,
      detail TEXT NOT NULL DEFAULT '[]',
      created_at TEXT NOT NULL
    )`);
  db.exec(
    'CREATE INDEX IF NOT EXISTS ix_placement_profile ON placement_results(profile_id, created_at)',
  );

  // 阶段 1.7：剧情配音作品
  // 一个作品 = 某集的某段 { start_sec, end_sec } + 孩子自己录的音轨。
  // 不存合成后的视频（占空间且 2C4G 服务器合成慢），
  // 而是存「原片区间 + 录音」，播放时由播放器同时拉起两路，
  // 录音作音轨覆盖原声。这样存储成本低、即时可听。
  db.exec(`
    CREATE TABLE IF NOT EXISTS dubbing_works (
      id TEXT PRIMARY KEY,
      profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
      episode_id TEXT NOT NULL REFERENCES episodes(id) ON DELETE CASCADE,
      title TEXT NOT NULL DEFAULT '',
      start_sec INTEGER NOT NULL DEFAULT 0,
      end_sec INTEGER NOT NULL DEFAULT 0,
      audio_path TEXT NOT NULL DEFAULT '',
      duration_ms INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL
    )`);
  db.exec(
    'CREATE INDEX IF NOT EXISTS ix_dubbing_profile ON dubbing_works(profile_id, created_at)',
  );

  const family = db.prepare('SELECT id FROM families LIMIT 1').get();
  if (family) {
    const defaults = {
      limit_level_browse: '0',
      max_devices: '4',
    };
    for (const [key, value] of Object.entries(defaults)) {
      db.prepare('INSERT OR IGNORE INTO settings (family_id, key, value) VALUES (?, ?, ?)').run(family.id, key, value);
    }
  }
}

/**
 * 【已停用】原「启动即灌演示词库」。
 *
 * 软件现为「空架子」设计：词库同样由用户导入。保留函数名以兼容旧引用。
 *
 * 需要演示数据：`node tools/import-word-cards.mjs --apply`
 */
function seedWords() {
  return;
}

function _legacySeedWords() {
  const count = db.prepare('SELECT COUNT(*) AS n FROM words').get().n;
  if (count > 0) return;
  const manifestPath = path.join(DATA_DIR, 'word-manifest.json');
  if (!fs.existsSync(manifestPath)) return;
  const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
  const family = db.prepare('SELECT id FROM families LIMIT 1').get();
  if (!family) return;
  const now = nowIso();
  const insert = db.prepare(
    `INSERT INTO words (id, family_id, kind, text, phonetic, meaning, example, example_meaning,
      image_url, audio_url, level_id, content_id, episode_id, at_sec, category, status, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, '', '', ?, ?, NULL, 0, ?, 'active', ?, ?)`,
  );
  for (const item of manifest.words || []) {
    const level = db.prepare('SELECT id FROM levels WHERE id = ?').get(item.level);
    if (!level) continue;
    const content = item.contentSlug
      ? db.prepare('SELECT id FROM contents WHERE id = ?').get(`cnt_${item.contentSlug}`)
      : null;
    insert.run(
      `w_${(item.text || '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || Math.random().toString(36).slice(2, 8)}`,
      family.id,
      item.kind === 'sentence' ? 'sentence' : 'word',
      item.text,
      item.phonetic || '',
      item.meaning || '',
      item.example || '',
      item.exampleMeaning || '',
      item.level,
      content ? content.id : null,
      item.category || '',
      now,
      now,
    );
  }
}

function seedBadges() {
  const family = db.prepare('SELECT id FROM families LIMIT 1').get();
  if (!family) return;
  const count = db.prepare('SELECT COUNT(*) AS n FROM badges WHERE family_id = ?').get(family.id).n;
  if (count > 0) return;
  const now = nowIso();
  const rows = [
    ['first_task', '第一步', '完成第一个每日任务', '🌱', 1, 10],
    ['ten_tasks', '坚持十天', '累计完成 10 个任务', '🌿', 10, 20],
    ['streak_3', '连续三天', '连续 3 天完成每日计划', '🔥', 3, 30],
    ['streak_7', '一周不落', '连续 7 天完成每日计划', '⭐', 7, 40],
    ['words_10', '十词小达人', '掌握 10 个单词', '📚', 10, 50],
    ['words_50', '词汇探索家', '掌握 50 个单词', '🎓', 50, 60],
    ['speak_20', '开口小勇士', '完成 20 次跟读', '🎤', 20, 70],
    ['level_up', '升级啦', '成功晋升一个级别', '🚀', 1, 80],
  ];
  const stmt = db.prepare(
    `INSERT INTO badges (id, family_id, code, title, description, icon, rule_type, rule_value, sort, created_at)
     VALUES (?, ?, ?, ?, ?, ?, 'auto', ?, ?, ?)`,
  );
  for (const [code, title, desc, icon, value, sort] of rows) {
    stmt.run(`badge_${code}`, family.id, code, title, desc, icon, value, sort, now);
  }
}

export function initializeDatabase() {
  migrate();
  // 骨架：家庭 / 孩子档案 / 级别 / 徽章 / 装饰 / 设置
  seedBase();
  seedBadges();
  seedDecorations();
  // 注意：**不再自动灌内容与词库**。
  // 软件为「空架子」设计：默认不带任何资源，由用户通过「资源导入」自己提供。
  // 原 seedContent() / seedWords() 已移除（读取 data/content-manifest.json
  // 与 word-manifest.json 自动写入内容与词卡）。
  // 如果确实想要演示数据，用 tools/seed-demo-data.mjs 手动导入。
}

/** 阶段 3：默认装饰品（扭蛋池）。权重总和 1000，便于算肤率。 */
function seedDecorations() {
  const family = db.prepare('SELECT id FROM families LIMIT 1').get();
  if (!family) return;
  const count = db.prepare('SELECT COUNT(*) AS n FROM decorations WHERE family_id = ?').get(family.id).n;
  if (count > 0) return;
  const now = nowIso();
  // [code, name, emoji, rarity, cost, weight, sort]
  const rows = [
    ['leaf', '绿叶', '🌿', 'common', 10, 300, 10],
    ['flower', '小花', '🌸', 'common', 10, 250, 20],
    ['mushroom', '蘑菇', '🍄', 'common', 10, 200, 30],
    ['butterfly', '蝴蝶', '🦋', 'rare', 20, 120, 40],
    ['bird', '小鸟', '🐦', 'rare', 20, 80, 50],
    ['star', '星星', '⭐', 'epic', 30, 40, 60],
    ['rainbow', '彩虹', '🌈', 'epic', 30, 10, 70],
  ];
  const stmt = db.prepare(
    `INSERT INTO decorations (id, family_id, code, name, emoji, rarity, cost_coins, weight, sort, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  );
  for (const [code, name, emoji, rarity, cost, weight, sort] of rows) {
    stmt.run(`deco_${code}`, family.id, code, name, emoji, rarity, cost, weight, sort, now);
  }
}

export function getFamily() {
  return db.prepare('SELECT * FROM families LIMIT 1').get();
}

export function getPrimaryUser() {
  return db.prepare("SELECT * FROM users WHERE role = 'parent' ORDER BY created_at LIMIT 1").get();
}
