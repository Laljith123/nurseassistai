import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/ai_engine.dart';
import '../../providers/patient_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_service.dart';
import '../../services/model_manager.dart';
import '../../widgets/ai_model_picker.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final engine = context.watch<AiEngine>();
    final patients = context.watch<PatientProvider>();
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          const _Header('Assistant'),
          ListTile(
            leading: const Icon(Icons.memory_rounded),
            title: Text('Model: ${engine.selectedOption.name}'),
            subtitle: Text(engine.statusLabel),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => AiModelPicker.show(context),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.bolt_rounded),
            title: const Text('Save without asking'),
            subtitle: const Text(
              'Off: you confirm every vital, med and note before it is charted '
              '(recommended). On: the assistant charts straight away.',
            ),
            value: patients.autoSave,
            onChanged: (v) => patients.autoSave = v,
          ),
          const _Header('Appearance'),
          SwitchListTile(
            secondary: const Icon(Icons.dark_mode_outlined),
            title: const Text('Dark mode'),
            subtitle: const Text('Easier on the eyes on night shift'),
            value: settings.isDarkMode,
            onChanged: (_) => settings.toggleTheme(),
          ),
          const _Header('Nursing-language model'),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: ModelManagementWidget(),
          ),
          const _Header('Help improve suggestions'),
          SwitchListTile(
            secondary: const Icon(Icons.volunteer_activism_outlined),
            title: const Text('Share de-identified tag feedback'),
            subtitle: Text(
              'Only which suggested tags you kept, with names, rooms and MRNs '
              'removed. Queued: ${settings.queuedTelemetryCount}.',
            ),
            value: settings.telemetrySharingEnabled,
            onChanged: settings.setTelemetrySharingEnabled,
          ),
          const _Header('Data on this phone'),
          ListTile(
            leading: const Icon(Icons.backup_outlined),
            title: const Text('Back up records'),
            subtitle: const Text('Copies the database to app storage'),
            onTap: () async {
              final ok = await context.read<ApiService>().backupDatabase();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(ok ? 'Backed up.' : 'Backup failed.')),
                );
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.restore_rounded),
            title: const Text('Restore last backup'),
            onTap: () async {
              final ok = await context.read<ApiService>().restoreDatabase();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? 'Restored. Restart the app to see it.'
                          : 'Restore failed.',
                    ),
                  ),
                );
              }
            },
          ),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'NurseAssist is a documentation aid. It does not diagnose or '
              'replace clinical judgement or local policy.',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(
      text.toUpperCase(),
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        letterSpacing: 0.8,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class ModelManagementWidget extends StatelessWidget {
  const ModelManagementWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<ModelManager>(
      builder: (context, manager, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Current Version:'),
                Text(
                  manager.currentVersion,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Status:'),
                Expanded(
                  child: Text(
                    manager.status.name,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: manager.status == ModelStatus.error
                          ? Colors.red
                          : Colors.green,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                OutlinedButton(
                  onPressed: () => manager.checkForUpdates(),
                  child: const Text('Check GitHub for Update'),
                ),
                if (manager.status == ModelStatus.updateAvailable)
                  ElevatedButton(
                    onPressed: () => manager.downloadUpdate(),
                    child: const Text('Download Update Now'),
                  ),
              ],
            ),
            if (manager.status == ModelStatus.downloading)
              LinearProgressIndicator(
                value:
                    double.tryParse(
                          manager.downloadProgress.replaceAll('%', ''),
                        ) !=
                        null
                    ? double.parse(
                            manager.downloadProgress.replaceAll('%', ''),
                          ) /
                          100
                    : null,
              ),
          ],
        );
      },
    );
  }
}
