import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:localmind/core/theme/colors.dart';
import 'package:localmind/features/chat/data/tools/image/image_tool_provider.dart';
import 'package:localmind/features/chat/providers/tooling_providers.dart';

/// "Upscaling picture 1 ×4 · 40 %" while a picture job runs; nothing
/// otherwise.
class ImageToolProgress extends ConsumerWidget {
  const ImageToolProgress({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(imageToolProviderProvider).status;
    return ValueListenableBuilder<ImageToolStatus?>(
      valueListenable: status,
      builder: (context, value, _) {
        if (value == null) return const SizedBox.shrink();
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final muted = isDark
            ? AppColors.darkMutedText
            : AppColors.lightMutedText;
        final fraction = value.fraction;
        final percent = fraction == null
            ? ''
            : ' · ${(fraction * 100).clamp(0, 100).round()} %';
        return Padding(
          key: const ValueKey('image_tool_progress'),
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${value.label}…$percent',
                style: TextStyle(fontSize: 12, color: muted),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: 180,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: 3,
                    color: Theme.of(context).colorScheme.primary,
                    backgroundColor: muted.withValues(alpha: 0.2),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
