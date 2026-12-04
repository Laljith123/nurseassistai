import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/types.dart';
import '../../providers/patient_provider.dart';

/// "My patients" for this shift. Search, switch, admit, edit.
class PatientDrawer extends StatefulWidget {
  const PatientDrawer({super.key});

  @override
  State<PatientDrawer> createState() => _PatientDrawerState();
}

class _PatientDrawerState extends State<PatientDrawer> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PatientProvider>();
    final scheme = Theme.of(context).colorScheme;
    final q = _query.toLowerCase();
    final patients = provider.patients
        .where(
          (p) =>
              q.isEmpty ||
              p.name.toLowerCase().contains(q) ||
              p.room.toLowerCase().contains(q) ||
              p.mrn.toLowerCase().contains(q),
        )
        .toList();

    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  Text(
                    'My patients',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  IconButton.filledTonal(
                    tooltip: 'Admit patient',
                    onPressed: () => showPatientForm(context),
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                decoration: const InputDecoration(
                  hintText: 'Search name, room or MRN',
                  prefixIcon: Icon(Icons.search_rounded),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: provider.isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : patients.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          provider.patients.isEmpty
                              ? 'No patients yet. Tap + to admit one.'
                              : 'No match.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.builder(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: patients.length,
                      itemBuilder: (context, i) {
                        final p = patients[i];
                        final selected = provider.selectedPatient?.id == p.id;
                        return ListTile(
                          selected: selected,
                          selectedTileColor: scheme.primaryContainer.withValues(
                            alpha: 0.5,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 20,
                          ),
                          leading: CircleAvatar(
                            backgroundColor: selected
                                ? scheme.primary
                                : scheme.surfaceContainerHighest,
                            foregroundColor: selected
                                ? scheme.onPrimary
                                : scheme.onSurface,
                            child: Text(_initials(p.name)),
                          ),
                          title: Text(
                            p.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            [
                              if (p.room.isNotEmpty) 'Room ${p.room}',
                              if (p.primaryDiagnosis.isNotEmpty &&
                                  p.primaryDiagnosis != 'Pending')
                                p.primaryDiagnosis,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.more_vert_rounded),
                            onPressed: () => _options(context, p),
                          ),
                          onTap: () {
                            provider.selectPatient(p);
                            Navigator.pop(context);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  static String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    return parts.take(2).map((p) => p[0].toUpperCase()).join();
  }

  Future<void> _options(BuildContext context, Patient p) async {
    final provider = context.read<PatientProvider>();
    await provider.selectPatient(p);
    if (!context.mounted) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit details'),
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: Colors.red),
              title: const Text(
                'Discharge and delete',
                style: TextStyle(color: Colors.red),
              ),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == 'edit') {
      await showPatientForm(context, existing: p);
    } else if (action == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Delete ${p.name}?'),
          content: const Text(
            'Removes this patient and all their chats, vitals and notes from '
            'this phone. This cannot be undone. Make a backup first if needed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (ok == true) await provider.deletePatient();
    }
  }
}

/// Admit (or edit) a patient. Unknown fields stay "Not recorded" rather
/// than a made-up default: the assistant reads these and must not be told
/// "Allergies: None" when nobody checked.
Future<void> showPatientForm(BuildContext context, {Patient? existing}) async {
  final provider = context.read<PatientProvider>();
  final first = TextEditingController(text: existing?.firstName ?? '');
  final last = TextEditingController(text: existing?.lastName ?? '');
  final age = TextEditingController(
    text: existing != null && existing.age > 0 ? '${existing.age}' : '',
  );
  final room = TextEditingController(text: existing?.room ?? '');
  final diagnosis = TextEditingController(
    text: existing?.primaryDiagnosis == 'Pending'
        ? ''
        : existing?.primaryDiagnosis ?? '',
  );
  final allergies = TextEditingController(
    text: existing?.allergies == 'Not recorded'
        ? ''
        : existing?.allergies ?? '',
  );

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(existing == null ? 'Admit patient' : 'Edit patient'),
      content: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (existing == null) ...[
              TextField(
                controller: first,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'First name'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: last,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Last name'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: age,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Age'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: room,
                      decoration: const InputDecoration(
                        labelText: 'Room / bed',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: diagnosis,
              decoration: const InputDecoration(
                labelText: 'Diagnosis / reason for admission',
              ),
            ),
            if (existing == null) ...[
              const SizedBox(height: 8),
              TextField(
                controller: allergies,
                decoration: const InputDecoration(
                  labelText: 'Allergies',
                  hintText: 'Leave empty if not checked',
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            if (existing != null) {
              await provider.updatePatient(
                existing.name,
                diagnosis.text.trim(),
              );
              if (ctx.mounted) Navigator.pop(ctx);
              return;
            }
            if (first.text.trim().isEmpty && last.text.trim().isEmpty) return;
            final ok = await provider.addPatient({
              'first_name': first.text.trim(),
              'last_name': last.text.trim(),
              'age': int.tryParse(age.text.trim()) ?? 0,
              'gender': '',
              'room': room.text.trim(),
              'mrn': 'LOCAL-${DateTime.now().millisecondsSinceEpoch}',
              'primary_diagnosis': diagnosis.text.trim(),
              'allergies': allergies.text.trim().isEmpty
                  ? 'Not recorded'
                  : allergies.text.trim(),
            });
            if (ok && ctx.mounted) {
              Navigator.pop(ctx);
              if (Navigator.of(context).canPop()) Navigator.of(context).pop();
            }
          },
          child: Text(existing == null ? 'Admit' : 'Save'),
        ),
      ],
    ),
  );
}
