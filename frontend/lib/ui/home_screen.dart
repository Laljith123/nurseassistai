import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ai/ai_engine.dart';
import '../providers/patient_provider.dart';
import '../widgets/ai_model_picker.dart';
import 'chat/chat_history_sheet.dart';
import 'chat/chat_screen.dart';
import 'graph/graph_screen.dart';
import 'notes/notes_screen.dart';
import 'patients/patient_drawer.dart';
import 'settings/settings_screen.dart';
import 'vitals/vitals_screen.dart';

/// One screen, four tabs, all about the selected patient. The patient's name
/// is always at the top and tapping it switches patient, because charting
/// on the wrong patient is the mistake that matters most.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  int _tab = 0;

  static const _destinations = [
    NavigationDestination(
      icon: Icon(Icons.chat_bubble_outline_rounded),
      selectedIcon: Icon(Icons.chat_bubble_rounded),
      label: 'Chat',
    ),
    NavigationDestination(
      icon: Icon(Icons.sticky_note_2_outlined),
      selectedIcon: Icon(Icons.sticky_note_2_rounded),
      label: 'Notes',
    ),
    NavigationDestination(
      icon: Icon(Icons.monitor_heart_outlined),
      selectedIcon: Icon(Icons.monitor_heart_rounded),
      label: 'Vitals',
    ),
    NavigationDestination(
      icon: Icon(Icons.hub_outlined),
      selectedIcon: Icon(Icons.hub_rounded),
      label: 'Map',
    ),
  ];

  void _selectTab(int i) {
    // Tabs stay alive in an IndexedStack, so a focused chat box would keep
    // the keyboard up over the Notes or Vitals tab. Close it on every switch.
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _tab = i);
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PatientProvider>();
    final patient = provider.selectedPatient;
    final wide = MediaQuery.sizeOf(context).width >= 900;

    final body = patient == null
        ? _NoPatient(onAdmit: () => showPatientForm(context))
        : IndexedStack(
            index: _tab,
            children: const [
              ChatScreen(),
              NotesScreen(),
              VitalsScreen(),
              GraphScreen(),
            ],
          );

    return Scaffold(
      key: _scaffoldKey,
      drawer: wide ? null : const PatientDrawer(),
      appBar: AppBar(
        titleSpacing: wide ? 16 : 0,
        title: patient == null
            ? const Text('NurseAssist')
            : InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: wide
                    ? null
                    : () => _scaffoldKey.currentState?.openDrawer(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 4,
                    horizontal: 4,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              patient.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (!wide)
                            const Icon(Icons.expand_more_rounded, size: 20),
                        ],
                      ),
                      Text(
                        [
                          if (patient.room.isNotEmpty) 'Room ${patient.room}',
                          if (patient.age > 0) '${patient.age}y',
                          if (patient.allergies.isNotEmpty &&
                              patient.allergies != 'Not recorded' &&
                              patient.allergies.toLowerCase() != 'none')
                            '⚠ ${patient.allergies}',
                        ].join(' · '),
                        style: Theme.of(context).textTheme.labelSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
        actions: [
          const _AiChip(),
          if (_tab == 0 && patient != null) ...[
            IconButton(
              tooltip: 'Chats',
              icon: const Icon(Icons.history_rounded),
              onPressed: () => ChatHistorySheet.show(context),
            ),
            IconButton(
              tooltip: 'New chat',
              icon: const Icon(Icons.edit_square),
              onPressed: provider.startNewChat,
            ),
          ],
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
        ],
      ),
      body: wide
          ? Row(
              children: [
                const SizedBox(width: 300, child: PatientDrawer()),
                const VerticalDivider(width: 1),
                NavigationRail(
                  selectedIndex: _tab,
                  onDestinationSelected: _selectTab,
                  labelType: NavigationRailLabelType.all,
                  destinations: [
                    for (final d in _destinations)
                      NavigationRailDestination(
                        icon: d.icon,
                        selectedIcon: d.selectedIcon,
                        label: Text(d.label),
                      ),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 860),
                      child: body,
                    ),
                  ),
                ),
              ],
            )
          : body,
      bottomNavigationBar: wide || patient == null
          ? null
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: _selectTab,
              destinations: _destinations,
            ),
    );
  }
}

class _AiChip extends StatelessWidget {
  const _AiChip();

  @override
  Widget build(BuildContext context) {
    final engine = context.watch<AiEngine>();
    final (color, icon) = switch (engine.status) {
      AiEngineStatus.ready => (Colors.green, Icons.offline_bolt_rounded),
      AiEngineStatus.error => (Colors.red, Icons.error_outline_rounded),
      AiEngineStatus.notInstalled => (Colors.orange, Icons.download_rounded),
      _ => (Colors.grey, Icons.hourglass_top_rounded),
    };
    return IconButton(
      tooltip: engine.statusLabel,
      onPressed: () => AiModelPicker.show(context),
      icon: Icon(icon, color: color),
    );
  }
}

class _NoPatient extends StatelessWidget {
  const _NoPatient({required this.onAdmit});
  final VoidCallback onAdmit;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.groups_2_outlined,
              size: 56,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              'No patients yet',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Admit your first patient to start charting. Everything is kept '
              'on this phone.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onAdmit,
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Admit patient'),
            ),
          ],
        ),
      ),
    );
  }
}
