class SubtitleCue {
  const SubtitleCue({required this.start, required this.end, required this.text});

  final Duration start;
  final Duration end;
  final String text;

  bool contains(int milliseconds) =>
      milliseconds >= start.inMilliseconds && milliseconds < end.inMilliseconds;
}

/// Parses both WebVTT and SubRip (SRT). Keeps only text and timings so the
/// player can render a simple, consistent caption layer on every platform.
List<SubtitleCue> parseSubtitleCues(String raw) {
  final text = raw.replaceFirst('﻿', '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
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
    cues.add(SubtitleCue(start: start, end: end, text: body));
  }
  cues.sort((a, b) => a.start.compareTo(b.start));
  return cues;
}

Duration? _parseTime(String value) {
  final cleaned = value.trim().replaceAll(',', '.');
  final match = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\.(\d{1,3}))?$').firstMatch(cleaned);
  if (match == null) return null;
  final first = int.parse(match.group(1)!);
  final second = int.parse(match.group(2)!);
  final third = match.group(3) != null ? int.parse(match.group(3)!) : null;
  final fraction = match.group(4);
  final millis = fraction == null
      ? 0
      : int.parse(fraction.padRight(3, '0').substring(0, 3));
  final hours = third == null ? 0 : first;
  final minutes = third == null ? first : second;
  final seconds = third == null ? second : third;
  return Duration(hours: hours, minutes: minutes, seconds: seconds, milliseconds: millis);
}
