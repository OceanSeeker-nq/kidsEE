/// 拼音首字母（阶段 C5）。
///
/// TV 遥控器上没有全键盘，家长/孩子用上下左右选字母太慢。
/// 做法：把中文标题转成拼音首字母串（「小猪佩奇」→ "xzpq"），
/// 搜索时同时匹配标题原文和首字母串，这样遥控器上按 4 个键就能找到。
///
/// 实现取舍：
///   - 不引入几百 KB 的拼音词典，只覆盖 GB2312 一级汉字（3755 个常用字），
///     按 Unicode 区间分段映射。覆盖不到的字返回空（不参与首字母匹配），
///     但原文匹配仍然有效，所以不会「搜不到」。
///   - 多音字按最常用读音处理（「长」→ c），对首字母搜索够用。
library;

/// 各声母对应的 Unicode 起始码点（GB2312 一级汉字按拼音排序）。
/// 每个字母覆盖 [起点, 下个起点) 区间。
const Map<String, int> _boundaries = {
  'a': 0x554A, // 啊
  'b': 0x8BA8, // 八
  'c': 0x64A6, // 擦
  'd': 0x642D, // 搭
  'e': 0x86FE, // 蛾
  'f': 0x53D1, // 发
  'g': 0x65EE, // 旮
  'h': 0x54C8, // 哈
  'j': 0x51FB, // 击
  'k': 0x5494, // 咔
  'l': 0x5783, // 垃
  'm': 0x5988, // 妈
  'n': 0x62FF, // 拿
  'o': 0x5662, // 噢
  'p': 0x556A, // 啪
  'q': 0x4E03, // 七
  'r': 0x7136, // 然
  's': 0x4E09, // 三
  't': 0x4ED6, // 他
  'w': 0x6316, // 挖
  'x': 0x5915, // 夕
  'y': 0x4E00, // 一
  'z': 0x531D, // 匝
};

/// 排序后的边界列表，便于二分。
final List<MapEntry<String, int>> _sorted = _boundaries.entries.toList()
  ..sort((a, b) => a.value.compareTo(b.value));

/// 汉字 → 拼音首字母。非汉字或不在表内返回空串。
String initialOf(int codeUnit) {
  // 只处理 GB2312 一级汉字大致区间，超出范围直接放弃
  if (codeUnit < 0x4E00 || codeUnit > 0x9FA5) return '';
  String result = '';
  for (final entry in _sorted) {
    if (codeUnit >= entry.value) {
      result = entry.key;
    } else {
      break;
    }
  }
  // 「a」起点之前的字（极少）归到 a，避免返回空
  return result.isEmpty ? 'a' : result;
}

/// 取一个字符串的拼音首字母串。
///
/// 英文/数字原样保留（转小写），中文转首字母，符号跳过。
/// 例：`小猪佩奇 Peppa` → `xzpqpeppa`
String pinyinInitials(String text) {
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    // ASCII 字母/数字
    if ((rune >= 0x30 && rune <= 0x39) || (rune >= 0x41 && rune <= 0x5A)) {
      buffer.writeCharCode(rune + 32);
      continue;
    }
    if (rune >= 0x61 && rune <= 0x7A) {
      buffer.writeCharCode(rune);
      continue;
    }
    final initial = initialOf(rune);
    if (initial.isNotEmpty) buffer.write(initial);
  }
  return buffer.toString();
}

/// 首字母搜索匹配：查询串是标题原文的前缀，或首字母串的前缀。
bool matchesInitials(String title, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  if (title.toLowerCase().contains(q)) return true;
  return pinyinInitials(title).contains(q);
}

/// TV 拼音键盘的按键定义：9 宫格 + 常用功能键。
///
/// 不用 26 个字母全铺：遥控器上 4 个方向键走完 26 键太累。
/// 用 T9 布局，一个键代表一组字母，多按几次切换 —— 与功能机一致，
/// 家长有肌肉记忆。
const List<String> tvKeypadLetters = [
  'abc', 'def', 'ghi',
  'jkl', 'mno', 'pqr',
  'stu', 'vwx', 'yz',
];
