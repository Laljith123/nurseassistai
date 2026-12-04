import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ai/ai_engine.dart';
import 'ai_model_picker.dart';

/// A slim banner above the chat that only appears when the assistant can't
/// answer yet, and tells the nurse the one thing to do about it.
class AiStatusBanner extends StatelessWidget {
  const AiStatusBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final engine = context.watch<AiEngine>();
    final scheme = Theme.of(context).colorScheme;

    final (IconData icon, String text, String? action) = switch (engine.status) {
      AiEngineStatus.ready || AiEngineStatus.checking => (Icons.check, '', null),
      AiEngineStatus.notInstalled => (
        Icons.download_rounded,
        'Download the assistant once (Wi-Fi) to chat offline. '
            'Until then I can still save simple entries like "BP 120/80".',
        'Set up',
      ),
      AiEngineStatus.downloading => (
        Icons.downloading_rounded,
        'Downloading assistant… ${engine.downloadPercent}%',
        'Details',
      ),
      AiEngineStatus.loading => (Icons.hourglass_top_rounded, 'Waking up the assistant…', null),
      AiEngineStatus.error => (
        Icons.error_outline,
        engine.error ?? 'The assistant needs attention.',
        'Fix',
      ),
    };
    if (text.isEmpty) return const SizedBox.shrink();

    return Material(
      color: engine.status == AiEngineStatus.error
          ? scheme.errorContainer
          : scheme.secondaryContainer,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: action == null ? null : () => AiModelPicker.show(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
              if (action != null) ...[
                const SizedBox(width: 8),
                Text(
                  action,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: scheme.primary,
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
