import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import 'media_url.dart';
import 'models.dart';
import 'speech.dart';
import 'theme.dart';

/// 单词配图。
///
/// 三种来源，优先级从高到低：
///   1. 家长上传的真实图片（`imageUrl` 是普通路径）
///   2. emoji 占位（`imageUrl` 形如 `emoji:🌱`）
///   3. 都没有 → 首个字母的色块
///
/// 为什么要区分 emoji 前缀：家庭私有部署没有图床，
/// 但「有个图能指着认」对孩子很重要，emoji 是零成本方案。
class WordVisual extends StatelessWidget {
  const WordVisual({
    super.key,
    required this.word,
    this.size = 96,
    this.radius = 24,
  });

  final WordItem word;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final raw = word.imageUrl.trim();

    // 1. emoji 占位
    if (raw.startsWith('emoji:')) {
      final emoji = raw.substring(6);
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              context.palette.brandSubtle,
              context.palette.success.withValues(alpha: 0.1),
            ],
          ),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: context.palette.borderDefault),
        ),
        child: Text(
          emoji,
          style: TextStyle(fontSize: size * 0.52),
        ),
      );
    }

    // 2. 真实图片
    if (raw.isNotEmpty) {
      final url = absoluteMediaUrl(raw);
      final isFile = url.startsWith('file://') || url.startsWith('/');
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: isFile
            // 本地素材（离线包导入）是 file:// 路径，Image.network 打不开，
            // 必须用 Image.file，否则永远退回首字母色块。
            ? Image.file(
                File(url.startsWith('file://') ? Uri.parse(url).toFilePath() : url),
                width: size,
                height: size,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) => _fallback(context),
              )
            : Image.network(
                url,
                width: size,
                height: size,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) => _fallback(context),
              ),
      );
    }

    // 3. 字母色块
    return _fallback(context);
  }

  Widget _fallback(BuildContext context) {
    final letter = word.text.isNotEmpty ? word.text[0].toUpperCase() : '?';
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.palette.surfaceSecondary,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: context.palette.borderDefault),
      ),
      child: Text(
        letter,
        style: TextStyle(
          fontSize: size * 0.42,
          fontWeight: FontWeight.w900,
          color: context.palette.success,
        ),
      ),
    );
  }
}

/// 单词发音按钮。
///
/// 优先播家长上传的素材音频，没有则用系统 TTS。
/// 两者都不可用时按钮变灰 + 提示，不留「点了没反应」的空壳。
class WordSpeakButton extends StatefulWidget {
  const WordSpeakButton({
    super.key,
    required this.word,
    this.size = 40,
    this.label,
  });

  final WordItem word;
  final double size;
  final String? label;

  @override
  State<WordSpeakButton> createState() => _WordSpeakButtonState();
}

class _WordSpeakButtonState extends State<WordSpeakButton> {
  bool _busy = false;

  Future<void> _speak() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ok = await speakWordWithContext(context, widget.word);
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('这台设备没有语音引擎，暂时读不出来')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasLabel = widget.label != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: _busy ? null : _speak,
        child: Container(
          height: widget.size,
          padding: EdgeInsets.symmetric(horizontal: hasLabel ? 14 : 0),
          constraints: BoxConstraints(minWidth: widget.size),
          decoration: BoxDecoration(
            color: context.palette.brandPrimary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: context.palette.brandPrimary.withValues(alpha: 0.28)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_busy)
                SizedBox(
                  width: widget.size * 0.42,
                  height: widget.size * 0.42,
                  child: const CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(
                  Icons.volume_up_rounded,
                  size: widget.size * 0.48,
                  color: context.palette.brandPrimary,
                ),
              if (hasLabel) ...[
                const SizedBox(width: 6),
                Text(
                  widget.label!,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.palette.brandPrimary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 真正执行朗读：素材音频优先，否则 TTS。需要在有 context 的地方调用。
Future<bool> speakWordWithContext(BuildContext context, WordItem word) async {
  // 1. 素材音频
  final audio = word.audioUrl.trim();
  if (audio.isNotEmpty) {
    final url = absoluteMediaUrl(audio);
    final player = AudioPlayer();
    try {
      await player.setUrl(url);
      // 短音频播完即释放，避免连续点词时多个音轨叠在一起。
      player.playerStateStream.listen((state) {
        if (state.processingState == ProcessingState.completed) {
          player.dispose();
        }
      });
      await player.play();
      return true;
    } catch (_) {
      await player.dispose();
      // 素材放失败就走 TTS
    }
  }
  // 2. TTS
  return SpeechService.speakWord(word.text);
}
