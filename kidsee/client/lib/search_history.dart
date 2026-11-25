import 'package:shared_preferences/shared_preferences.dart';

/// 搜索历史（阶段 2.2）。
///
/// 存本地 SharedPreferences，不上传服务端 ——
/// 孩子搜过什么属于隐私，没理由发出去。
///
/// 规则：
///   - 最多保留 10 条
///   - 重复搜索会提到最前面（而不是产生两条）
///   - 支持单条删除与全清
class SearchHistory {
  SearchHistory._();

  static const String _key = 'search_history';
  static const int maxItems = 10;

  static Future<List<String>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList(_key) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  static Future<List<String>> add(String keyword) async {
    final k = keyword.trim();
    if (k.isEmpty) return load();
    try {
      final prefs = await SharedPreferences.getInstance();
      final current = prefs.getStringList(_key) ?? <String>[];
      // 去重后插到最前
      final next = <String>[k, ...current.where((e) => e != k)];
      final trimmed = next.take(maxItems).toList();
      await prefs.setStringList(_key, trimmed);
      return trimmed;
    } catch (_) {
      return load();
    }
  }

  static Future<List<String>> remove(String keyword) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final current = prefs.getStringList(_key) ?? <String>[];
      final next = current.where((e) => e != keyword).toList();
      await prefs.setStringList(_key, next);
      return next;
    } catch (_) {
      return load();
    }
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {
      /* 清不掉就算了 */
    }
  }
}
