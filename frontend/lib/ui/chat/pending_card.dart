import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../clinical/news2.dart';
import '../../clinical/pending_entry.dart';
import '../../providers/patient_provider.dart';
import '../theme.dart';
import '../widgets/tag_chip.dart';

/// "Ready to save" card above the composer. One tap saves everything the
/// assistant understood; each line can be fixed or removed first.
class PendingEntriesCard extends StatelessWidget {
  const PendingEntriesCard({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PatientProvider>();
    final entries = provider.pendingEntries;
    if (entries.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final news2 = News2.score({
      for (final e in entries)
        if (e.kind == PendingEntryKind.vital) e.vitalType!.key: e.value!,
    });

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Card(
        color: scheme.secondaryContainer.withValues(alpha: 0.55),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.fact_check_outlined,
                    size: 18,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Ready to chart · ${provider.selectedPatient?.name ?? ''}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              if (news2 != null) _News2Banner(result: news2),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [for (final e in entries) _EntryRow(entry: e)],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  TextButton(
                    onPressed: provider.discardPending,
                    child: const Text('Discard'),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: () async {
                      final ok = await provider.savePending();
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Could not save. Try again.'),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.check_rounded),
                    label: Text(
                      entries.length == 1
                          ? 'Save'
                          : 'Save all ${entries.length}',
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

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry});
  final PendingEntry entry;

  @override
  Widget build(BuildContext context) {
    final provider = context.read<PatientProvider>();
    final theme = Theme.of(context);
    final (icon, color) = switch (entry.kind) {
      PendingEntryKind.vital => (
        Icons.monitor_heart_outlined,
        ClinicalColors.vital,
      ),
      PendingEntryKind.medication => (
        Icons.medication_outlined,
        ClinicalColors.medication,
      ),
      PendingEntryKind.note => (Icons.notes_rounded, ClinicalColors.note),
      PendingEntryKind.patient => (
        Icons.badge_outlined,
        theme.colorScheme.primary,
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 20, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: InkWell(
              onTap: () => _edit(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${entry.title}  ',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        TextSpan(
                          text: entry.summary,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    maxLines: entry.kind == PendingEntryKind.note
                        ? 4
                        : entry.kind == PendingEntryKind.patient
                        ? 2
                        : 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (entry.tags.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final t in entry.tags)
                            TagChip(
                              tag: t,
                              dense: true,
                              onDeleted: () => provider.updatePending(
                                entry.copyWith(
                                  tags: entry.tags
                                      .where((x) => x != t)
                                      .toList(),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (entry.warning != null)
                    Text(
                      entry.warning!,
                      style: const TextStyle(
                        color: ClinicalColors.watch,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Remove',
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: () => provider.removePending(entry),
          ),
        ],
      ),
    );
  }

  Future<void> _edit(BuildContext context) async {
    final provider = context.read<PatientProvider>();
    if (entry.kind == PendingEntryKind.medication ||
        entry.kind == PendingEntryKind.patient) {
      return;
    }
    final controller = TextEditingController(
      text: entry.kind == PendingEntryKind.note
          ? entry.noteText
          : entry.value!.toString().replaceAll(RegExp(r'\.0$'), ''),
    );
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit ${entry.title.toLowerCase()}'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: entry.kind == PendingEntryKind.note ? 5 : 1,
          keyboardType: entry.kind == PendingEntryKind.vital
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.multiline,
          decoration: InputDecoration(
            suffixText: entry.kind == PendingEntryKind.vital
                ? entry.vitalType!.unit
                : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Done'),
          ),
        ],
      ),
    );
    if (result == null) return;
    if (entry.kind == PendingEntryKind.note) {
      if (result.trim().isNotEmpty) {
        provider.updatePending(entry.copyWith(noteText: result.trim()));
      }
    } else {
      final v = double.tryParse(result.trim());
      if (v != null && entry.vitalType!.isPlausible(v)) {
        provider.updatePending(entry.copyWith(value: v));
      } else if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'That is not a possible ${entry.vitalType!.label.toLowerCase()} '
              '(${entry.vitalType!.min.toStringAsFixed(0)}-${entry.vitalType!.max.toStringAsFixed(0)} ${entry.vitalType!.unit}).',
            ),
          ),
        );
      }
    }
  }
}

/// NEWS2 for the obs on the card, so a deteriorating patient stands out
/// before the nurse even saves.
class _News2Banner extends StatelessWidget {
  const _News2Banner({required this.result});
  final News2Result result;

  @override
  Widget build(BuildContext context) {
    final color = switch (result.band) {
      'high' => ClinicalColors.critical,
      'medium' || 'low-medium' => ClinicalColors.watch,
      _ => ClinicalColors.normal,
    };
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            result.needsEscalation
                ? Icons.warning_amber_rounded
                : Icons.check_circle_outline,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              result.summary,
              style: const TextStyle(fontSize: 13, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}
