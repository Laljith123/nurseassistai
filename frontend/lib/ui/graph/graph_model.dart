import 'dart:math' as math;
import 'dart:ui';

enum GraphNodeKind { patient, tag, note, medication }

class GraphNode {
  GraphNode({
    required this.id,
    required this.kind,
    required this.label,
    this.weight = 1,
    this.detail,
    this.at,
  });

  final String id;
  final GraphNodeKind kind;
  final String label;

  /// How many entries this node stands for; drives its size.
  int weight;
  final String? detail;
  final DateTime? at;
  Offset position = Offset.zero;
  Offset _velocity = Offset.zero;
}

class GraphEdge {
  GraphEdge(this.from, this.to, {this.weight = 1});
  final String from;
  final String to;
  int weight;
}

/// A small knowledge graph: patients, the tags on their notes, the notes and
/// medications. Built from local data, laid out with a force simulation.
class ClinicalGraph {
  final Map<String, GraphNode> nodes = {};
  final Map<String, GraphEdge> _edges = {};

  Iterable<GraphEdge> get edges => _edges.values;

  GraphNode node(
    String id,
    GraphNodeKind kind,
    String label, {
    String? detail,
    DateTime? at,
  }) {
    final existing = nodes[id];
    if (existing != null) {
      existing.weight++;
      return existing;
    }
    return nodes[id] = GraphNode(
      id: id,
      kind: kind,
      label: label,
      detail: detail,
      at: at,
    );
  }

  void link(String a, String b) {
    if (a == b) return;
    final key = a.compareTo(b) < 0 ? '$a|$b' : '$b|$a';
    final e = _edges[key];
    if (e != null) {
      e.weight++;
    } else {
      _edges[key] = GraphEdge(a, b);
    }
  }

  Iterable<GraphNode> neighbours(String id) sync* {
    for (final e in _edges.values) {
      if (e.from == id) yield nodes[e.to]!;
      if (e.to == id) yield nodes[e.from]!;
    }
  }

  /// Fruchterman-Reingold style layout. A ward has at most a few hundred
  /// nodes, so a few hundred iterations take well under 100 ms on a phone.
  void layout({
    Size size = const Size(900, 900),
    int iterations = 260,
    int seed = 7,
  }) {
    if (nodes.isEmpty) return;
    final rnd = math.Random(seed);
    final list = nodes.values.toList();
    final centre = Offset(size.width / 2, size.height / 2);
    for (final n in list) {
      n.position =
          n.kind == GraphNodeKind.patient &&
              list.where((x) => x.kind == GraphNodeKind.patient).length == 1
          ? centre
          : centre +
                Offset(
                  (rnd.nextDouble() - 0.5) * size.width * 0.8,
                  (rnd.nextDouble() - 0.5) * size.height * 0.8,
                );
    }
    final k = math.sqrt(size.width * size.height / list.length) * 0.75;
    var temperature = size.width / 8;
    final edgeList = _edges.values.toList();
    for (var it = 0; it < iterations; it++) {
      for (final n in list) {
        n._velocity = Offset.zero;
      }
      for (var i = 0; i < list.length; i++) {
        for (var j = i + 1; j < list.length; j++) {
          final a = list[i], b = list[j];
          var d = a.position - b.position;
          var dist = d.distance;
          if (dist < 0.01) {
            d = Offset(rnd.nextDouble() - 0.5, rnd.nextDouble() - 0.5);
            dist = d.distance;
          }
          final force = k * k / dist;
          final push = d / dist * force;
          a._velocity += push;
          b._velocity -= push;
        }
      }
      for (final e in edgeList) {
        final a = nodes[e.from]!, b = nodes[e.to]!;
        final d = a.position - b.position;
        final dist = math.max(d.distance, 0.01);
        final force =
            dist * dist / k * (1 + math.log(e.weight.toDouble()) * 0.3);
        final pull = d / dist * force;
        a._velocity -= pull;
        b._velocity += pull;
      }
      for (final n in list) {
        // Gentle gravity keeps disconnected pieces on screen.
        n._velocity += (centre - n.position) * 0.02;
        final v = n._velocity;
        final len = v.distance;
        if (len > 0) n.position += v / len * math.min(len, temperature);
      }
      temperature *= 0.985;
    }
  }

  Rect get bounds {
    if (nodes.isEmpty) return Rect.zero;
    var r = Rect.fromCenter(
      center: nodes.values.first.position,
      width: 1,
      height: 1,
    );
    for (final n in nodes.values) {
      r = r.expandToInclude(
        Rect.fromCenter(center: n.position, width: 1, height: 1),
      );
    }
    return r.inflate(80);
  }
}
