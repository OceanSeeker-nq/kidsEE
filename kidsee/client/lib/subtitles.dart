/// 字幕解析（单机版）。
///
/// 支持两种现实中的字幕形态，播放器对二者一视同仁：
///
///  1. **分离轨**：一集挂 `zh.srt` + `en.srt` 两条轨，各自是单语言字幕。
///  2. **单文件双语混排**：只有一份 `.srt`，一条 cue 里中英各占一行
///     （如 `迪迪\nee,`）。真实动画字幕大多是这种。
///
/// 为了让「中文 / 英文 / 双语 / 无」四档在两种形态下都可用，这里在解析时就
/// 把每条 cue 的正文**按行判定语言**并拆成 [SubtitleCue.zhText] 与
/// [SubtitleCue.enText]；播放器再按当前档位取对应字段即可，无需关心来源形态。
library;

/// 字幕语言档（渲染用）。与播放器的 `SubtitleMode` 一一对应，但只关心
/// “显示哪种文字”，不含“关闭”。
enum CueLang {
  /// 只显示中文行。
  zh,

  /// 只显示英文行。
  en,

  /// 中英两行都显示。
  bilingual,
}

class SubtitleCue {
  const SubtitleCue({
    required this.start,
    required this.end,
    required this.text,
    this.zhText = '',
    this.enText = '',
  });

  final Duration start;
  final Duration end;

  /// 原始正文（保留原始换行，供“全部/未知语言”兜底显示）。
  final String text;

  /// 拆出来的中文行（多行用 `\n` 连接）。没有则空串。
  final String zhText;

  /// 拆出来的英文行（多行用 `\n` 连接）。没有则空串。
  final String enText;

  bool contains(int milliseconds) =>
      milliseconds >= start.inMilliseconds && milliseconds < end.inMilliseconds;

  /// 按档位取应显示的正文。
  ///
  /// - [CueLang.zh]：优先中文行；没有中文行时退回原文（避免整条消失）
  /// - [CueLang.en]：优先英文行；没有英文行时退回原文
  /// - [CueLang.bilingual]：中英都有则两行拼接；只有一种则显示那一种；都没有则原文
  String textFor(CueLang lang) {
    final zh = zhText.trim();
    final en = enText.trim();
    switch (lang) {
      case CueLang.zh:
        return zh.isNotEmpty ? zh : text.trim();
      case CueLang.en:
        return en.isNotEmpty ? en : text.trim();
      case CueLang.bilingual:
        if (zh.isNotEmpty && en.isNotEmpty) return '$zh\n$en';
        if (zh.isNotEmpty) return zh;
        if (en.isNotEmpty) return en;
        return text.trim();
    }
  }

  /// 是否含中文行。
  bool get hasChinese => zhText.trim().isNotEmpty;

  /// 是否含英文行。
  bool get hasEnglish => enText.trim().isNotEmpty;
}

/// 一条 cue 拆中英行后的结果。
class _SplitLines {
  const _SplitLines(this.zh, this.en);
  final String zh;
  final String en;
}

/// 判定一段文本是否为「中文行」。
///
/// 判据：含 CJK 统一表意文字即为中文行。纯英文/数字/标点视为非中文。
bool _isChineseLine(String line) {
  for (final rune in line.runes) {
    // CJK 统一表意文字（基本区 + 扩展 A）
    if ((rune >= 0x4E00 && rune <= 0x9FFF) ||
        (rune >= 0x3400 && rune <= 0x4DBF) ||
        // CJK 符号和标点（、。《》等）
        (rune >= 0x3000 && rune <= 0x303F) ||
        // 全角标点/字母
        (rune >= 0xFF00 && rune <= 0xFFEF)) {
      return true;
    }
  }
  return false;
}

/// 把一条 cue 的原始正文按行拆成中文行集合与英文行集合。
///
/// 规则：
///   - 逐行判定，含 CJK 的行归入中文行；否则归入英文行；
///   - 全是中文 → 只有 zh；全是英文 → 只有 en；
///   - 混排（如 `迪迪\nee,`）→ zh=`迪迪`，en=`ee,`；
///   - 多行中文 / 多行英文分别用 `\n` 连接。
_SplitLines _splitBilingual(String body) {
  final lines = body
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) return const _SplitLines('', '');
  final zh = <String>[];
  final en = <String>[];
  for (final line in lines) {
    if (_isChineseLine(line)) {
      zh.add(line);
    } else {
      en.add(line);
    }
  }
  return _SplitLines(zh.join('\n'), en.join('\n'));
}

/// Parses both WebVTT and SubRip (SRT). Keeps only text and timings so the
/// player can render a simple, consistent caption layer on every platform.
///
/// 每条 cue 额外把正文拆成 [SubtitleCue.zhText] / [SubtitleCue.enText]，
/// 这样无论字幕是分离轨还是单文件双语，四档都能正确渲染。
List<SubtitleCue> parseSubtitleCues(String raw) {
  final text = raw
      .replaceFirst('\uFEFF', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final blocks = text.split(RegExp(r'\n{2,}'));
  final cues = <SubtitleCue>[];
  for (final block in blocks) {
    final lines = block.split('\n').where((l) => l.trim().isNotEmpty).toList();
    if (lines.isEmpty) continue;
    if (lines.first.trim().toUpperCase().startsWith('WEBVTT')) continue;
    if (lines.first.trim().toUpperCase().startsWith('NOTE')) continue;
    final timingIndex = lines.indexWhere((l) => l.contains('-->'));
    if (timingIndex < 0) continue;
    final timing = lines[timingIndex].split('-->');
    if (timing.length < 2) continue;
    final start = _parseTime(timing[0]);
    final end = _parseTime(timing[1].trim().split(RegExp(r'\s+')).first);
    if (start == null || end == null || end <= start) continue;
    final body = lines
        .skip(timingIndex + 1)
        .join('\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll(RegExp(r'\{\\[^}]*\}'), '')
        .trim();
    if (body.isEmpty) continue;
    final split = _splitBilingual(body);
    cues.add(SubtitleCue(
      start: start,
      end: end,
      text: body,
      zhText: split.zh,
      enText: split.en,
    ));
  }
  cues.sort((a, b) => a.start.compareTo(b.start));
  return cues;
}

Duration? _parseTime(String value) {
  final cleaned = value.trim().replaceAll(',', '.');
  final match =
      RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\.(\d{1,3}))?$').firstMatch(cleaned);
  if (match == null) return null;
  final first = int.parse(match.group(1)!);
  final second = int.parse(match.group(2)!);
  final third = match.group(3) != null ? int.parse(match.group(3)!) : null;
  final fraction = match.group(4);
  final millis = fraction == null
      ? 0
      : int.parse(fraction.padRight(3, '0').substring(0, 3));
  // 两种时间戳格式：
  //   MM:SS        → third == null：first=分 second=秒 hours=0
  //   HH:MM:SS     → third != null：first=时 second=分 third=秒
  final int hours;
  final int minutes;
  final int seconds;
  if (third == null) {
    hours = 0;
    minutes = first;
    seconds = second;
  } else {
    hours = first;
    minutes = second;
    seconds = third;
  }
  return Duration(hours: hours, minutes: minutes, seconds: seconds, milliseconds: millis);
}
