import 'dart:math' as math;

import '../services/api_service.dart';
import 'clinical_tools.dart' show describeWhen;

/// One thing found in a patient's history.
class MemoryHit {
  MemoryHit({
    required this.kind,
    required this.text,
    required this.at,
    required this.score,
    this.tags = const [],
    this.id,
  });

  /// note, medication, vital or chat.
  final String kind;
  final String text;
  final DateTime at;
  final double score;
  final List<String> tags;
  final String? id;

  Map<String, Object?> toToolResult() => {
    'type': kind,
    'when': describeWhen(at),
    'text': text.length > 300 ? '${text.substring(0, 300)}…' : text,
    if (tags.isNotEmpty) 'tags': tags,
  };
}

/// Fully offline search over one patient's notes, medications and past
/// conversation. Ranked with BM25 (the classic search-engine formula), plus
/// nursing synonyms, tag matches and a gentle preference for recent entries.
///
/// A ward patient has hundreds of entries, not millions, so ranking them in
/// Dart takes a few milliseconds and needs no extra model or index file.
class MemorySearch {
  MemorySearch(this.api);

  final ApiService api;

  /// Words nurses use interchangeably. Searching any one finds the others.
  static const List<List<String>> synonymGroups = [
    ['pain', 'ache', 'sore', 'discomfort', 'hurts', 'painful'],
    ['fall', 'fell', 'falls', 'slipped', 'found on floor'],
    ['nausea', 'nauseous', 'vomit', 'vomiting', 'emesis', 'sick'],
    ['bp', 'blood pressure', 'hypertension', 'hypotension'],
    ['hr', 'pulse', 'heart rate', 'tachycardia', 'bradycardia'],
    ['temp', 'temperature', 'fever', 'febrile', 'pyrexia'],
    ['spo2', 'sats', 'oxygen', 'saturation', 'desat', 'hypoxia'],
    ['breath', 'breathing', 'sob', 'dyspnoea', 'dyspnea', 'respiratory'],
    ['wound', 'dressing', 'incision', 'ulcer', 'pressure injury', 'sore'],
    ['confused', 'confusion', 'delirium', 'disoriented', 'agitated'],
    ['sleep', 'slept', 'insomnia', 'overnight', 'night'],
    ['eat', 'ate', 'appetite', 'diet', 'meal', 'oral intake'],
    ['urine', 'void', 'voided', 'catheter', 'output', 'bladder'],
    ['bowel', 'stool', 'bm', 'constipation', 'diarrhoea', 'diarrhea'],
    ['mobility', 'mobilise', 'mobilize', 'walk', 'walked', 'ambulate'],
    ['family', 'wife', 'husband', 'son', 'daughter', 'relative'],
    ['doctor', 'dr', 'md', 'physician', 'registrar', 'consultant'],
    ['glucose', 'bgl', 'sugar', 'hypo', 'hyper', 'insulin'],
    ['paracetamol', 'acetaminophen', 'tylenol', 'panadol'],
  ];

  static final Map<String, Set<String>> _synonyms = () {
    final map = <String, Set<String>>{};
    for (final group in synonymGroups) {
      for (final word in group) {
        (map[word] ??= {}).addAll(group);
      }
    }
    return map;
  }();

  static const _stopWords = {
    'the', 'a', 'an', 'and', 'or', 'of', 'to', 'in', 'on', 'for', 'is',
    'was', 'were', 'be', 'been', 'has', 'have', 'had', 'did', 'does', 'do',
    'any', 'with', 'at', 'by', 'it', 'this', 'that', 'he', 'she', 'they',
    'his', 'her', 'their', 'him', 'patient', 'pt', 'when', 'what', 'how',
    'last', 'there', 'about', 'me', 'show', 'find', 'tell',
  };

  static List<String> tokenize(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9/.\s]'), ' ')
      .split(RegExp(r'\s+'))
      .where((t) => t.length > 1 && !_stopWords.contains(t))
      .toList();

  /// Query terms plus their synonyms (single words only; phrases are matched
  /// as substrings).
  static Set<String> expand(String query) {
    final terms = <String>{};
    final lower = query.toLowerCase();
    for (final token in tokenize(query)) {
      terms.add(token);
      terms.addAll(_synonyms[token] ?? const {});
    }
    for (final group in synonymGroups) {
      for (final phrase in group.where((w) => w.contains(' '))) {
        if (lower.contains(phrase)) terms.addAll(group);
      }
    }
    return terms;
  }

  Future<List<MemoryHit>> search(
    String patientId,
    String query, {
    int limit = 8,
    DateTime? now,
  }) async {
    final docs = await _loadDocuments(patientId);
    return rank(docs, query, limit: limit, now: now);
  }

  /// Pure ranking, separated for tests.
  static List<MemoryHit> rank(
    List<MemoryDoc> docs,
    String query, {
    int limit = 8,
    DateTime? now,
  }) {
    final terms = expand(query);
    final tagQuery = query.trim().toLowerCase().replaceAll('#', '');
    if (terms.isEmpty && tagQuery.isEmpty) return [];
    final current = now ?? DateTime.now();

    final tokenized = [for (final d in docs) tokenize('${d.text} ${d.tags.join(' ')}')];
    final avgLen = tokenized.isEmpty
        ? 1.0
        : tokenized.fold<int>(0, (s, t) => s + t.length) / tokenized.length;
    final docFreq = <String, int>{};
    for (final tokens in tokenized) {
      for (final term in tokens.toSet()) {
        if (terms.contains(term)) docFreq[term] = (docFreq[term] ?? 0) + 1;
      }
    }

    const k1 = 1.2, b = 0.75;
    final n = docs.length;
    final hits = <MemoryHit>[];
    for (var i = 0; i < docs.length; i++) {
      final doc = docs[i];
      final tokens = tokenized[i];
      var score = 0.0;
      final counts = <String, int>{};
      for (final t in tokens) {
        if (terms.contains(t)) counts[t] = (counts[t] ?? 0) + 1;
      }
      counts.forEach((term, tf) {
        final df = docFreq[term] ?? 0;
        final idf = math.log(1 + (n - df + 0.5) / (df + 0.5));
        score += idf * (tf * (k1 + 1)) /
            (tf + k1 * (1 - b + b * tokens.length / avgLen));
      });
      // Multi-word synonyms ("found on floor") and exact phrase.
      final lowerText = doc.text.toLowerCase();
      for (final term in terms.where((t) => t.contains(' '))) {
        if (lowerText.contains(term)) score += 1.5;
      }
      if (tagQuery.isNotEmpty && doc.tags.contains(tagQuery)) score += 4;
      if (score <= 0) continue;
      // Recent entries matter more on a ward: halve the boost every 3 days.
      final ageDays = current.difference(doc.at).inHours / 24.0;
      score *= 1 + 0.5 * math.pow(0.5, math.max(0, ageDays) / 3);
      hits.add(
        MemoryHit(
          kind: doc.kind,
          text: doc.text,
          at: doc.at,
          score: score,
          tags: doc.tags,
          id: doc.id,
        ),
      );
    }
    hits.sort((a, b) => b.score.compareTo(a.score));
    return hits.take(limit).toList();
  }

  Future<List<MemoryDoc>> _loadDocuments(String patientId) async {
    final results = await Future.wait([
      api.getNursingNotes(patientId, limit: 500),
      api.getMedications(patientId, limit: 300),
      api.getNurseMessages(patientId, limit: 300),
    ]);
    final docs = <MemoryDoc>[];
    for (final r in results[0]) {
      docs.add(
        MemoryDoc(
          kind: 'note',
          id: r['id']?.toString(),
          text: r['content']?.toString() ?? '',
          at: _time(r['recorded_at']),
          tags: parseTags(r['tags']),
        ),
      );
    }
    for (final r in results[1]) {
      docs.add(
        MemoryDoc(
          kind: 'medication',
          id: r['id']?.toString(),
          text: [r['name'], r['dose'], r['route'], r['status']]
              .where((p) => p != null && p.toString().isNotEmpty)
              .join(' '),
          at: _time(r['recorded_at']),
        ),
      );
    }
    for (final r in results[2]) {
      docs.add(
        MemoryDoc(
          kind: 'chat',
          id: r['id']?.toString(),
          text: r['content']?.toString() ?? '',
          at: _time(r['created_at']),
        ),
      );
    }
    return docs;
  }

  static DateTime _time(Object? v) {
    if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
    return DateTime.tryParse(v?.toString() ?? '') ?? DateTime(2000);
  }
}

class MemoryDoc {
  MemoryDoc({
    required this.kind,
    required this.text,
    required this.at,
    this.tags = const [],
    this.id,
  });

  final String kind;
  final String text;
  final DateTime at;
  final List<String> tags;
  final String? id;
}

/// Tags are stored as a comma-separated string.
List<String> parseTags(Object? raw) {
  if (raw == null) return const [];
  if (raw is List) return raw.map((e) => e.toString()).toList();
  return raw
      .toString()
      .split(',')
      .map((t) => t.trim())
      .where((t) => t.isNotEmpty)
      .toList();
}
