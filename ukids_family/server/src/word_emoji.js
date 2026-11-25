/**
 * 单词配图（emoji）映射。
 *
 * 为什么用 emoji 而不是真实图片：
 *   家庭私有部署不该依赖外部图床，也没有素材制作能力。
 *   emoji 是系统字体自带的矢量图形，零素材、零网络、跨平台一致。
 *   对孩子来说「有个图能指着认」比「空白方块」强得多。
 *
 * 家长上传了真实 `image_url` 时，前端优先用素材图，emoji 只做兜底。
 */

/** 常见启蒙词 → emoji。覆盖不到时按类别兜底。 */
const WORD_EMOJI = {
  // 自然
  seed: '🌱',
  garden: '🌷',
  flower: '🌸',
  rain: '🌧️',
  rainbow: '🌈',
  sun: '☀️',
  moon: '🌙',
  star: '⭐',
  tree: '🌳',
  leaf: '🍃',
  cloud: '☁️',
  snow: '❄️',
  wind: '💨',

  // 动物
  bird: '🐦',
  wing: '🪽',
  fish: '🐟',
  whale: '🐋',
  cat: '🐱',
  dog: '🐶',
  duck: '🦆',
  bear: '🐻',
  rabbit: '🐰',
  elephant: '🐘',
  monkey: '🐵',
  tiger: '🐯',

  // 动作
  fly: '🕊️',
  swim: '🏊',
  run: '🏃',
  jump: '🤸',
  eat: '🍽️',
  drink: '🥤',
  sleep: '😴',
  sing: '🎤',
  dance: '💃',
  read: '📖',
  write: '✍️',
  play: '🎈',

  // 情绪
  happy: '😊',
  sad: '😢',
  angry: '😠',
  brave: '🦁',
  scared: '😨',
  love: '❤️',

  // 食物
  apple: '🍎',
  bread: '🍞',
  milk: '🥛',
  water: '💧',
  banana: '🍌',
  cake: '🍰',
  egg: '🥚',
  orange: '🍊',

  // 生活
  market: '🏪',
  friend: '👫',
  family: '👨‍👩‍👧',
  home: '🏠',
  school: '🏫',
  ball: '⚽',
  book: '📚',
  car: '🚗',
  bus: '🚌',
  train: '🚂',
  plane: '✈️',
  boat: '⛵',
  clock: '⏰',
  phone: '📱',

  // 身体
  hand: '✋',
  eye: '👁️',
  ear: '👂',
  nose: '👃',
  mouth: '👄',
  head: '🙂',
  foot: '🦶',

  // 颜色
  red: '🔴',
  blue: '🔵',
  green: '🟢',
  yellow: '🟡',
  black: '⚫',
  white: '⚪',
  pink: '🩷',
  purple: '🟣',
};

/** 类别兜底：词里包含某类关键词时给的 emoji。 */
const CATEGORY_EMOJI = [
  { words: ['bird', 'duck', 'wing', 'fly'], emoji: '🐦' },
  { words: ['fish', 'whale', 'swim', 'ocean', 'sea'], emoji: '🐟' },
  { words: ['tree', 'leaf', 'garden', 'flower', 'seed'], emoji: '🌿' },
  { words: ['rain', 'snow', 'cloud', 'wind'], emoji: '🌧️' },
  { words: ['apple', 'bread', 'milk', 'cake', 'egg'], emoji: '🍎' },
  { words: ['market', 'shop', 'buy'], emoji: '🏪' },
  { words: ['happy', 'sad', 'angry', 'brave'], emoji: '😊' },
  { words: ['run', 'jump', 'walk', 'play'], emoji: '🏃' },
];

/**
 * 给单词找一个 emoji。
 * 优先精确匹配，其次按包含关键词的类别兜底，最后给一个通用图标。
 *
 * @param {string} text 单词或句子
 * @param {string} kind 'word' | 'sentence'
 */
export function emojiFor(text, kind = 'word') {
  const lower = String(text || '').toLowerCase().trim();

  // 句子：挑句子里第一个认得的词
  if (kind === 'sentence' || lower.includes(' ')) {
    const words = lower.replace(/[^a-z\s]/g, '').split(/\s+/);
    for (const w of words) {
      if (WORD_EMOJI[w]) return WORD_EMOJI[w];
    }
    return '💬';
  }

  if (WORD_EMOJI[lower]) return WORD_EMOJI[lower];

  for (const group of CATEGORY_EMOJI) {
    if (group.words.some((w) => lower.includes(w))) return group.emoji;
  }

  return '📘';
}

/** 供回填脚本用：返回所有已定义的词，便于检查覆盖率。 */
export function allMappedWords() {
  return Object.keys(WORD_EMOJI);
}
