import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/clinical_tools.dart' show describeWhen;
import '../../ai/memory_search.dart' show parseTags;
import '../../providers/patient_provider.dart';
import '../theme.dart';
import '../widgets/tag_chip.dart';
import 'graph_model.dart';

/// A map of how things connect. "This patient": their tags, the notes behind
/// each tag, and their medications. "Ward": every patient linked through the
/// tags they share, so you can see at a glance who is a fall risk or has a
/// wound. Pinch to zoom, tap a dot to see what is behind it.
class GraphScreen extends StatefulWidget {
  const GraphScreen({super.key});

  @override
  State<GraphScreen> createState() => _GraphScreenState();
}

class _GraphScreenState extends State<GraphScreen> {
  bool _ward = false;
  ClinicalGraph? _graph;
  String? _builtKey;
  bool _building = false;
  String? _selected;
  final _transform = TransformationController();

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  Future<void> _build(PatientProvider provider, String key) async {
    if (_building) return;
    _building = true;
    final api = provider.apiService;
    final g = ClinicalGraph();
    final patients = _ward ? provider.patients : [?provider.selectedPatient];
    for (final p in patients) {
      final pid = 'p:${p.id}';
      g.node(pid, GraphNodeKind.patient, p.name, detail: p.primaryDiagnosis);
      final notes = await api.getNursingNotes(p.id, limit: _ward ? 200 : 120);
      for (final n in notes) {
        final tags = parseTags(n['tags']);
        if (tags.isEmpty) continue;
        final at = DateTime.fromMillisecondsSinceEpoch(
          (n['recorded_at'] as num).toInt(),
        );
        String? noteId;
        if (!_ward) {
          noteId = 'n:${n['id']}';
          final text = n['content'].toString();
          g.node(
            noteId,
            GraphNodeKind.note,
            text.length > 40 ? '${text.substring(0, 40)}…' : text,
            detail: text,
            at: at,
          );
        }
        for (final t in tags) {
          final tid = 't:$t';
          g.node(tid, GraphNodeKind.tag, t);
          g.link(pid, tid);
          if (noteId != null) g.link(tid, noteId);
        }
        // Tags that appear together are related ("fall risk" + "mobility").
        for (var i = 0; i < tags.length; i++) {
          for (var j = i + 1; j < tags.length; j++) {
            g.link('t:${tags[i]}', 't:${tags[j]}');
          }
        }
      }
      if (!_ward) {
        final meds = await api.getMedications(p.id, limit: 100);
        for (final m in meds) {
          final name = m['name']?.toString().trim().toLowerCase() ?? '';
          if (name.isEmpty) continue;
          final mid = 'm:$name';
          g.node(
            mid,
            GraphNodeKind.medication,
            name,
            detail: '${m['dose'] ?? ''} ${m['route'] ?? ''}'.trim(),
          );
          g.link(pid, mid);
        }
      }
    }
    final count = g.nodes.length;
    final side = math.max(600.0, math.sqrt(count) * 140);
    g.layout(size: Size(side, side));
    if (!mounted) return;
    setState(() {
      _graph = g;
      _builtKey = key;
      _building = false;
      _selected = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
  }

  void _fit() {
    final g = _graph;
    final box = context.findRenderObject() as RenderBox?;
    if (g == null || box == null || g.nodes.isEmpty) return;
    final b = g.bounds;
    final scale = math
        .min(box.size.width / b.width, (box.size.height - 60) / b.height)
        .clamp(0.2, 2.0);
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        -b.left * scale + (box.size.width - b.width * scale) / 2,
        -b.top * scale + 50,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PatientProvider>();
    final key =
        '${_ward ? 'ward' : provider.selectedPatient?.id}:${provider.chartVersion}:${provider.patients.length}';
    if (key != _builtKey && !_building) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _build(provider, key),
      );
    }
    final g = _graph;

    return Stack(
      children: [
        if (g == null)
          const Center(child: CircularProgressIndicator())
        else if (g.nodes.length <= 1)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'The map fills in as notes get tags.\nTry: "Patient unsteady walking to bathroom, needed assist".',
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          GestureDetector(
            onTapUp: (d) {
              final scene = _transform.toScene(d.localPosition);
              GraphNode? hit;
              var best = double.infinity;
              for (final n in g.nodes.values) {
                final dist = (n.position - scene).distance;
                if (dist < _radius(n) + 14 && dist < best) {
                  best = dist;
                  hit = n;
                }
              }
              setState(() => _selected = hit?.id);
              if (hit != null) _showDetails(context, g, hit);
            },
            child: InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              minScale: 0.1,
              maxScale: 4,
              boundaryMargin: const EdgeInsets.all(2000),
              child: CustomPaint(
                size: Size(g.bounds.right + 200, g.bounds.bottom + 200),
                painter: _GraphPainter(g, _selected, Theme.of(context)),
              ),
            ),
          ),
        Positioned(
          top: 8,
          left: 12,
          right: 12,
          child: Row(
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    label: Text('This patient'),
                    icon: Icon(Icons.person_outline),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text('Ward'),
                    icon: Icon(Icons.groups_outlined),
                  ),
                ],
                selected: {_ward},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() {
                  _ward = s.first;
                  _graph = null;
                  _builtKey = null;
                }),
              ),
              const Spacer(),
              IconButton.filledTonal(
                tooltip: 'Fit to screen',
                onPressed: _fit,
                icon: const Icon(Icons.fit_screen_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static double _radius(GraphNode n) => switch (n.kind) {
    GraphNodeKind.patient => 22,
    GraphNodeKind.tag => 9 + math.min(16.0, math.sqrt(n.weight.toDouble()) * 3),
    GraphNodeKind.medication => 10,
    GraphNodeKind.note => 6,
  };

  void _showDetails(BuildContext context, ClinicalGraph g, GraphNode n) {
    final related = g.neighbours(n.id).toList()
      ..sort(
        (a, b) => (b.at ?? DateTime(2000)).compareTo(a.at ?? DateTime(2000)),
      );
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.45,
        maxChildSize: 0.9,
        builder: (ctx, controller) => ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Row(
              children: [
                if (n.kind == GraphNodeKind.tag)
                  TagChip(tag: n.label, selected: true)
                else
                  Expanded(
                    child: Text(
                      n.label,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
              ],
            ),
            if (n.detail != null && n.detail!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(n.detail!),
            ],
            if (n.at != null)
              Text(
                describeWhen(n.at!),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            const SizedBox(height: 12),
            Text(
              'Connected (${related.length})',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            for (final r in related)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  _icon(r.kind),
                  color: _color(r.kind, r.label, Theme.of(context)),
                ),
                title: Text(
                  r.detail?.isNotEmpty == true && r.kind == GraphNodeKind.note
                      ? r.detail!
                      : r.label,
                ),
                subtitle: r.at != null ? Text(describeWhen(r.at!)) : null,
                onTap: r.kind == GraphNodeKind.patient
                    ? () {
                        final p = context
                            .read<PatientProvider>()
                            .patients
                            .where((x) => 'p:${x.id}' == r.id);
                        if (p.isNotEmpty)
                          context.read<PatientProvider>().selectPatient(
                            p.first,
                          );
                        Navigator.pop(ctx);
                      }
                    : null,
              ),
          ],
        ),
      ),
    );
  }

  static IconData _icon(GraphNodeKind k) => switch (k) {
    GraphNodeKind.patient => Icons.person_rounded,
    GraphNodeKind.tag => Icons.tag_rounded,
    GraphNodeKind.note => Icons.notes_rounded,
    GraphNodeKind.medication => Icons.medication_rounded,
  };

  static Color _color(GraphNodeKind k, String label, ThemeData theme) =>
      switch (k) {
        GraphNodeKind.patient => theme.colorScheme.primary,
        GraphNodeKind.tag => TagChip.colorFor(label, theme.brightness),
        GraphNodeKind.note => ClinicalColors.note.withValues(alpha: 0.7),
        GraphNodeKind.medication => ClinicalColors.medication,
      };
}

class _GraphPainter extends CustomPainter {
  _GraphPainter(this.g, this.selected, this.theme);
  final ClinicalGraph g;
  final String? selected;
  final ThemeData theme;

  @override
  void paint(Canvas canvas, Size size) {
    final highlighted = <String>{
      ?selected,
      if (selected != null) ...g.neighbours(selected!).map((n) => n.id),
    };
    final edgePaint = Paint()..strokeCap = StrokeCap.round;
    for (final e in g.edges) {
      final a = g.nodes[e.from]!, b = g.nodes[e.to]!;
      final on =
          selected == null ||
          (highlighted.contains(a.id) && highlighted.contains(b.id));
      edgePaint
        ..color = theme.colorScheme.outline.withValues(alpha: on ? 0.35 : 0.08)
        ..strokeWidth = math.min(4, 0.8 + e.weight * 0.4);
      canvas.drawLine(a.position, b.position, edgePaint);
    }
    for (final n in g.nodes.values) {
      final on = selected == null || highlighted.contains(n.id);
      final r = _GraphScreenState._radius(n);
      final color = _GraphScreenState._color(
        n.kind,
        n.label,
        theme,
      ).withValues(alpha: on ? 1 : 0.25);
      canvas.drawCircle(n.position, r, Paint()..color = color);
      if (n.id == selected) {
        canvas.drawCircle(
          n.position,
          r + 4,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = theme.colorScheme.primary,
        );
      }
      if (n.kind != GraphNodeKind.note || n.id == selected) {
        final tp = TextPainter(
          text: TextSpan(
            text: n.kind == GraphNodeKind.tag ? '#${n.label}' : n.label,
            style: TextStyle(
              color: theme.colorScheme.onSurface.withValues(
                alpha: on ? 0.9 : 0.3,
              ),
              fontSize: n.kind == GraphNodeKind.patient ? 14 : 12,
              fontWeight: n.kind == GraphNodeKind.patient
                  ? FontWeight.w700
                  : FontWeight.w500,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 160);
        tp.paint(canvas, n.position + Offset(-tp.width / 2, r + 3));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GraphPainter old) =>
      old.g != g || old.selected != selected || old.theme != theme;
}
