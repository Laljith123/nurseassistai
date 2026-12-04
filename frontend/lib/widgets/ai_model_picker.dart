import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ai/ai_engine.dart';
import '../ai/model_options.dart';

/// Lets a nurse pick, download, switch and delete the on-device AI model.
/// Written for someone who doesn't care what "E2B" means: each card says what
/// the model is good for, how big it is and what phone it needs.
class AiModelPicker extends StatelessWidget {
  const AiModelPicker({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => const FractionallySizedBox(
        heightFactor: 0.85,
        child: AiModelPicker(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final engine = context.watch<AiEngine>();
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Text('On-device AI', style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          'Download once on Wi-Fi. After that the assistant runs fully '
          'offline: nothing you type or say leaves this phone.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        for (final option in AiModelOption.all) ...[
          _ModelCard(option: option, engine: engine),
          const SizedBox(height: 12),
        ],
        if (engine.error != null) ...[
          _ErrorBanner(message: engine.error!, onRetry: engine.retry),
          const SizedBox(height: 12),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Faster mode (GPU)'),
          subtitle: const Text(
            'Quicker answers on newer phones. Off by default because some '
            'phone GPUs can misread numbers in long notes.',
          ),
          value: engine.useGpu,
          onChanged: engine.status == AiEngineStatus.downloading
              ? null
              : engine.setUseGpu,
        ),
        const Divider(height: 24),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.sd_storage_outlined),
          title: const Text('No Wi-Fi? Import a model file'),
          subtitle: const Text(
            'If IT or a colleague copied a .litertlm model onto this phone '
            '(USB, SD card, shared folder), pick it here. No internet needed.',
          ),
          onTap: engine.status == AiEngineStatus.downloading
              ? null
              : () => importModelFile(context, engine),
        ),
      ],
    );
  }

  static Future<void> importModelFile(BuildContext context, AiEngine engine) async {
    final messenger = ScaffoldMessenger.of(context);
    final PlatformFile? file;
    try {
      file = await FilePicker.pickFile(dialogTitle: 'Pick the .litertlm model file');
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not open files: $e')));
      return;
    }
    if (file == null) return;
    final path = file.path;
    final error = await engine.importModel(
      fileName: file.name,
      path: path,
      bytes: path == null ? file.readAsByteStream() : null,
      length: file.lengthSync(),
    );
    messenger.showSnackBar(
      SnackBar(content: Text(error ?? 'Model imported. The assistant is ready, fully offline.')),
    );
  }
}

class _ModelCard extends StatelessWidget {
  const _ModelCard({required this.option, required this.engine});

  final AiModelOption option;
  final AiEngine engine;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final installed = engine.isInstalled(option.tier);
    final active = engine.selectedTier == option.tier && installed;
    final downloadingThis = engine.downloadingTier == option.tier;
    final busy = engine.status == AiEngineStatus.downloading ||
        engine.status == AiEngineStatus.loading;

    return Card(
      elevation: 0,
      color: active ? scheme.primaryContainer : scheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: active ? scheme.primary : scheme.outlineVariant,
          width: active ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  option.name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (option.tier == AiModelTier.standard) ...[
                  const SizedBox(width: 8),
                  const _Pill(label: 'Recommended'),
                ],
                const Spacer(),
                if (active)
                  Icon(Icons.check_circle, color: scheme.primary, size: 22),
              ],
            ),
            const SizedBox(height: 4),
            Text(option.tagline, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 4),
            Text(
              '${option.description}\n${option.sizeLabel} · needs about '
              '${option.minRamGb} GB phone memory',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            if (downloadingThis) ...[
              LinearProgressIndicator(value: engine.downloadPercent / 100),
              if (!engine.isImporting) ...[
                const SizedBox(height: 6),
                Text(
                  'You can leave the app or lock your phone. '
                  "We'll send a notification when it's ready.",
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(engine.statusLabel),
                  const Spacer(),
                  if (!engine.isImporting)
                    TextButton(
                      onPressed: engine.cancelDownload,
                      child: const Text('Cancel'),
                    ),
                ],
              ),
            ] else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (!installed)
                    FilledButton.icon(
                      onPressed: busy ? null : () => engine.download(option.tier),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text('Download ${option.sizeLabel}'),
                    )
                  else if (!active)
                    FilledButton.tonal(
                      onPressed: busy ? null : () => engine.switchTo(option.tier),
                      child: const Text('Use this'),
                    )
                  else
                    Text(
                      engine.status == AiEngineStatus.loading
                          ? 'Loading…'
                          : 'In use',
                      style: TextStyle(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  if (installed)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => _confirmDelete(context, option),
                      child: const Text('Delete'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, AiModelOption option) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${option.name}?'),
        content: Text(
          'Frees ${option.sizeLabel}. Patient records are not affected. '
          'You can download it again later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await engine.deleteModel(option.tier);
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: scheme.onPrimary,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: scheme.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: scheme.onErrorContainer),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}
