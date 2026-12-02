import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';

/// 晋级挑战弹窗：孩子达成当前级别目标时，由家长决定是否升级。
class AlertDialogQ extends StatelessWidget {
  const AlertDialogQ({super.key, required this.challenge, required this.onDecide});

  final LevelChallenge challenge;
  final void Function(bool accept) onDecide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return Dialog(
      backgroundColor: p.surfaceRaised,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: p.isDark ? 0.18 : 0.28),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.emoji_events_rounded,
                      color: p.dataGoldStrong,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('晋级挑战', style: theme.textTheme.headlineSmall),
                        const SizedBox(height: 3),
                        Text(
                          '${challenge.fromLevelCode ?? '当前级别'} → ${challenge.toLevelCode ?? '下一级'}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: p.brandPrimary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(challenge.triggerReason, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.surfaceSecondary,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '升级后，每日计划会换成下一级别的内容。'
                  '如果孩子还想多巩固一下当前级别，可以先留在这里，之后在小屋页也能随时升级。',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => onDecide(false),
                      child: const Text('再练一练'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => onDecide(true),
                      icon: const Icon(Icons.rocket_launch_rounded, size: 18),
                      label: const Text('升级'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
