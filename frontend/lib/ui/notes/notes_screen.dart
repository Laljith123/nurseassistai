import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/clinical_tools.dart' show describeWhen, normalizeTag;
import '../../ai/memory_search.dart';
import '../../clinical/tag_suggester.dart';
import '../../providers/patient_provider.dart';
import '../../services/local_nlp_service.dart';
import '../widgets/tag_chip.dart';

/// Every note for this patient, newest first, filterable by tag and
/// searchable by meaning ("falls" also finds "found on floor").
class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key});

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NoteView {
  _NoteView({
    required this.id,
    required this.text,
    required this.at,
    required this.tags,
    required this.category,
  });
  final String id;
  final String text;
  final DateTime at;
  final List<String> tags;
  final String category;
}

class _NotesScreenState extends State<NotesScreen> {
  final _search = TextEditingController();
  String? _tag;
  List<_NoteView> _notes = [];
  Map<String, int> _tagCounts = {};
  Set<String>? _searchIds;
  String? _loadedFor;
  int _loadedVersion = -1;
  bool _loading = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load(PatientProvider provider) async {
    final patient = provider.selectedPatient;
    if (patient == null || _loading) return;
    _loading = true;
    _loadedFor = patient.id;
    _loadedVersion = provider.chartVersion;
    final api = provider.apiService;
    final rows = await api.getNursingNotes(patient.id, limit: 1000);
    final counts = await api.getTagCounts(patientId: patient.id);
    if (!mounted) return;
    setState(() {
      _notes = [
        for (final r in rows)
          _NoteView(
            id: r['id'].toString(),
            text: r['content']?.toString() ?? '',
            at: DateTime.fromMillisecondsSinceEpoch(
              (r['recorded_at'] as num).toInt(),
            ),
            tags: parseTags(r['tags']),
            category: r['category']?.toString() ?? '',
          ),
      ];
      _tagCounts = counts;
      if (_tag != null && !counts.containsKey(_tag)) _tag = null;
      _loading = false;
    });
    if (_search.text.trim().isNotEmpty) _runSearch(provider);
  }

  Future<void> _runSearch(PatientProvider provider) async {
    final q = _search.text.trim();
    if (q.isEmpty) {
      setState(() => _searchIds = null);
      return;
    }
    final hits = MemorySearch.rank(
      [
        for (final n in _notes)
          MemoryDoc(
            kind: 'note',
            id: n.id,
            text: n.text,
            at: n.at,
            tags: n.tags,
          ),
      ],
      q,
      limit: 200,
    );
    setState(() => _searchIds = {for (final h in hits) h.id!});
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PatientProvider>();
    if (provider.selectedPatient != null &&
        (provider.selectedPatient!.id != _loadedFor ||
            provider.chartVersion != _loadedVersion)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load(provider));
    }

    var visible = _notes.where((n) => _tag == null || n.tags.contains(_tag));
    if (_searchIds != null) {
      final order = _searchIds!.toList();
      visible = visible.where((n) => _searchIds!.contains(n.id)).toList()
        ..sort((a, b) => order.indexOf(a.id).compareTo(order.indexOf(b.id)));
    }
    final list = visible.toList();
    final tags = _tagCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showNoteEditor(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Note'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                hintText: 'Search notes (e.g. pain, falls, family)',
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _search.clear();
                          _runSearch(provider);
                        },
                      ),
              ),
              onChanged: (_) => _runSearch(provider),
            ),
          ),
          if (tags.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final e in tags)
                    Padding(
                      padding: const EdgeInsets.only(
                        right: 6,
                        top: 4,
                        bottom: 4,
                      ),
                      child: TagChip(
                        tag: e.key,
                        count: e.value,
                        selected: _tag == e.key,
                        onTap: () =>
                            setState(() => _tag = _tag == e.key ? null : e.key),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        _notes.isEmpty
                            ? 'No notes yet.\nTell the assistant what you observed, or tap + Note.'
                            : 'No notes match.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final n = list[i];
                      final showDay =
                          _searchIds == null &&
                          (i == 0 || !_sameDay(list[i - 1].at, n.at));
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (showDay)
                            Padding(
                              padding: const EdgeInsets.only(
                                top: 12,
                                bottom: 6,
                              ),
                              child: Text(
                                _dayLabel(n.at),
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                            ),
                          _NoteCard(
                            note: n,
                            onTagTap: (t) => setState(() => _tag = t),
                            onTap: () => showNoteEditor(
                              context,
                              noteId: n.id,
                              initialText: n.text,
                              initialTags: n.tags,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String _dayLabel(DateTime t) {
    final w = describeWhen(t);
    return w.startsWith('today') || w.startsWith('yesterday')
        ? w
              .split(' ')
              .first
              .replaceFirstMapped(RegExp('^.'), (m) => m[0]!.toUpperCase())
        : w.substring(0, w.lastIndexOf(' '));
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({
    required this.note,
    required this.onTap,
    required this.onTagTap,
  });
  final _NoteView note;
  final VoidCallback onTap;
  final ValueChanged<String> onTagTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final time =
        '${note.at.hour.toString().padLeft(2, '0')}:${note.at.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(time, style: theme.textTheme.labelMedium),
                    if (note.category.isNotEmpty &&
                        note.category != 'nursing_observation') ...[
                      const SizedBox(width: 8),
                      Text(
                        note.category.replaceAll('_', ' '),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  note.text,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.35),
                ),
                if (note.tags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final t in note.tags)
                        TagChip(tag: t, dense: true, onTap: () => onTagTap(t)),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Write or edit a note with tags. Tag suggestions update as you type.
Future<void> showNoteEditor(
  BuildContext context, {
  String? noteId,
  String initialText = '',
  List<String> initialTags = const [],
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // The sheet's own context: the screen behind it is inside a Scaffold
    // that hides the keyboard height, so reading it there gave 0 and the
    // keyboard covered the editor on iPhone.
    builder: (sheetContext) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
      ),
      child: _NoteEditor(
        noteId: noteId,
        initialText: initialText,
        initialTags: initialTags,
      ),
    ),
  );
}

class _NoteEditor extends StatefulWidget {
  const _NoteEditor({
    this.noteId,
    required this.initialText,
    required this.initialTags,
  });
  final String? noteId;
  final String initialText;
  final List<String> initialTags;

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final _text = TextEditingController(text: widget.initialText);
  final _tagInput = TextEditingController();
  late final List<String> _tags = List.of(widget.initialTags);
  List<String> _known = [];
  List<TagSuggestion> _suggestions = [];
  TagSuggester? _suggester;

  @override
  void initState() {
    super.initState();
    _suggester = TagSuggester(context.read<LocalNlpService>());
    context.read<PatientProvider>().apiService.getTagCounts().then((c) {
      if (!mounted) return;
      _known = (c.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
          .map((e) => e.key)
          .toList();
      _refresh();
    });
    _text.addListener(_refresh);
  }

  void _refresh() {
    setState(() {
      _suggestions = _suggester!
          .suggest(_text.text, knownTags: _known, max: 6)
          .where((s) => !_tags.contains(s.tag))
          .toList();
    });
  }

  void _addTag(String raw) {
    final t = normalizeTag(raw);
    if (t.isEmpty || _tags.contains(t)) return;
    setState(() => _tags.add(t));
    _refresh();
  }

  @override
  void dispose() {
    _text.dispose();
    _tagInput.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.read<PatientProvider>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.noteId == null ? 'New note' : 'Edit note',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            autofocus: widget.noteId == null,
            minLines: 3,
            maxLines: 8,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'What did you observe or do?',
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final t in _tags)
                TagChip(
                  tag: t,
                  selected: true,
                  onDeleted: () {
                    setState(() => _tags.remove(t));
                    _refresh();
                  },
                ),
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _tagInput,
                  decoration: const InputDecoration(
                    hintText: '+ tag',
                    isDense: true,
                  ),
                  onSubmitted: (v) {
                    _addTag(v);
                    _tagInput.clear();
                  },
                ),
              ),
            ],
          ),
          if (_suggestions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('Suggested', style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in _suggestions)
                  TagChip(tag: s.tag, onTap: () => _addTag(s.tag)),
              ],
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () async {
              final text = _text.text.trim();
              if (text.isEmpty) return;
              if (widget.noteId == null) {
                await provider.addManualNote(text, tags: _tags);
              } else {
                await provider.updateNote(
                  widget.noteId!,
                  content: text,
                  tags: _tags,
                );
              }
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Save note'),
          ),
          if (widget.noteId != null)
            TextButton(
              onPressed: () async {
                await provider.deleteNursingNote(widget.noteId!);
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text(
                'Delete note',
                style: TextStyle(color: Colors.red),
              ),
            ),
        ],
      ),
    );
  }
}
