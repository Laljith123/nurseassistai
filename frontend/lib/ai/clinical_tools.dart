import 'package:flutter_edge_ai/flutter_edge_ai.dart';

import '../clinical/news2.dart';
import '../clinical/pending_entry.dart';
import '../clinical/tag_suggester.dart';
import '../clinical/vital_types.dart';
import '../models/types.dart';
import '../services/api_service.dart';
import 'memory_search.dart';

/// The actions the on-device model may take. Writing tools never write: they
/// stage a [PendingEntry] for the nurse to confirm. Reading tools only read
/// the selected patient's own local records.
class ClinicalTools {
  static const recordVitals = Tool(
    name: 'record_vitals',
    description:
        'Chart one or more vital signs the nurse just measured: blood '
        'pressure, heart rate/pulse, temperature, SpO2, respiratory rate, '
        'oxygen (L/min, 0 = room air), weight, blood glucose, pain score. '
        'Put every vital from the message in one call, blood pressure '
        'included. "sats 94 on 2 litres" is spo2 94 AND oxygen 2.',
    parameters: {
      'type': 'object',
      'properties': {
        'vitals': {
          'type': 'array',
          'description': 'Each measured vital.',
          'items': {
            'type': 'object',
            'properties': {
              'type': {
                'type': 'string',
                'enum': [
                  'blood_pressure',
                  'heart_rate',
                  'temperature',
                  'spo2',
                  'respiratory_rate',
                  'weight',
                  'blood_glucose',
                  'pain_score',
                  'oxygen',
                ],
              },
              'value': {
                'type': 'number',
                'description':
                    'The reading. For blood_pressure use systolic/diastolic instead.',
              },
              'systolic': {'type': 'number'},
              'diastolic': {'type': 'number'},
              'unit': {
                'type': 'string',
                'description':
                    'Unit as the nurse said it, e.g. C, F, kg, lb, mg/dL, mmol/L.',
              },
            },
            'required': ['type'],
          },
        },
        'time': {
          'type': 'string',
          'description':
              'When they were measured, if the nurse said, as HH:MM (24h).',
        },
      },
      'required': ['vitals'],
    },
  );

  static const recordMedication = Tool(
    name: 'record_medication',
    description:
        'Chart a medication the nurse gave, held, or the patient refused. '
        'Never suggest doses; only record what the nurse says.',
    parameters: {
      'type': 'object',
      'properties': {
        'name': {
          'type': 'string',
          'description': 'Drug name, e.g. paracetamol.',
        },
        'dose': {
          'type': 'string',
          'description': 'Dose with unit, e.g. 1 g, 500 mg.',
        },
        'route': {
          'type': 'string',
          'description': 'e.g. PO, IV, IM, SC, topical.',
        },
        'status': {
          'type': 'string',
          'enum': ['given', 'held', 'refused'],
        },
      },
      'required': ['name'],
    },
  );

  static const addNote = Tool(
    name: 'add_note',
    description:
        'Chart a nursing observation or event in clean, professional '
        'language (symptoms, assessments, behaviour, care given, '
        'communication with family or doctors). Keep the nurse\'s facts, add '
        'nothing they did not say. Add 1-4 short lowercase tags that a nurse '
        'would search by, e.g. "pain", "fall risk", "wound", "mobility".',
    parameters: {
      'type': 'object',
      'properties': {
        'text': {'type': 'string', 'description': 'The note to chart.'},
        'category': {
          'type': 'string',
          'enum': [
            'assessment',
            'intervention',
            'symptom',
            'communication',
            'safety',
            'nursing_observation',
          ],
        },
        'tags': {
          'type': 'array',
          'items': {'type': 'string'},
        },
      },
      'required': ['text'],
    },
  );

  static const updatePatientDetails = Tool(
    name: 'update_patient_details',
    description:
        'When the nurse states patient details (name, age, sex, bed, '
        'diagnosis or reason for admission) that are missing from or differ '
        'from the chart, stage them so the nurse can update the record.',
    parameters: {
      'type': 'object',
      'properties': {
        'name': {'type': 'string'},
        'age': {'type': 'integer'},
        'gender': {
          'type': 'string',
          'enum': ['M', 'F'],
        },
        'bed': {'type': 'string', 'description': 'Bed or room, e.g. "4".'},
        'diagnosis': {'type': 'string'},
      },
    },
  );

  static const getLatestVitals = Tool(
    name: 'get_latest_vitals',
    description:
        'Read the most recent value of each vital sign for this patient, '
        'with the change since the previous reading.',
    parameters: {'type': 'object', 'properties': {}},
  );

  static const getVitalHistory = Tool(
    name: 'get_vital_history',
    description: 'Read the recent readings of one vital sign, newest first.',
    parameters: {
      'type': 'object',
      'properties': {
        'type': {
          'type': 'string',
          'enum': [
            'systolic',
            'diastolic',
            'heart_rate',
            'temperature',
            'spo2',
            'respiratory_rate',
            'weight',
            'blood_glucose',
            'pain_score',
          ],
        },
        'limit': {'type': 'integer', 'description': 'How many, default 10.'},
      },
      'required': ['type'],
    },
  );

  static const getMedications = Tool(
    name: 'get_medications',
    description: 'Read the medications charted for this patient, newest first.',
    parameters: {'type': 'object', 'properties': {}},
  );

  static const searchHistory = Tool(
    name: 'search_history',
    description:
        'Search this patient\'s past notes, medications and conversations. '
        'Use for questions like "when did he last have pain", "any falls?", '
        '"what happened overnight", or a tag like "wound".',
    parameters: {
      'type': 'object',
      'properties': {
        'query': {'type': 'string', 'description': 'What to look for.'},
      },
      'required': ['query'],
    },
  );

  static const all = [
    recordVitals,
    recordMedication,
    addNote,
    updatePatientDetails,
    getLatestVitals,
    getVitalHistory,
    getMedications,
    searchHistory,
  ];
}

/// Runs tool calls for one turn, for one patient.
class ClinicalToolbox {
  ClinicalToolbox({
    required this.api,
    required this.patientId,
    required this.memory,
    this.suggester,
    this.knownTags = const [],
    this.patient,
    this.observedAt,
  });

  /// The chart's current details, to tell what the nurse's message changes.
  final Patient? patient;

  /// Time the nurse said the obs were taken ("at 8"), if any.
  DateTime? observedAt;

  final ApiService api;
  final String patientId;
  final MemorySearch memory;
  final TagSuggester? suggester;

  /// Tags already used on this ward, so new notes reuse them.
  final List<String> knownTags;

  /// Everything the model asked to chart during this turn.
  final List<PendingEntry> staged = [];

  /// Names of the tools used, for the "what I did" line under the reply.
  final List<String> used = [];

  Future<Map<String, Object?>> run(
    String name,
    Map<String, Object?> args,
  ) async {
    used.add(name);
    try {
      switch (name) {
        case 'record_vitals':
          return _recordVitals(args);
        case 'record_medication':
          return _recordMedication(args);
        case 'add_note':
          return _addNote(args);
        case 'update_patient_details':
          return _updatePatient(args);
        case 'get_latest_vitals':
          return await _latestVitals();
        case 'get_vital_history':
          return await _vitalHistory(args);
        case 'get_medications':
          return await _medications();
        case 'search_history':
          return await _search(args);
        default:
          return {'error': 'Unknown tool $name'};
      }
    } catch (e) {
      // Errors go back to the model as data so it can recover in words.
      return {'error': e.toString()};
    }
  }

  Map<String, Object?> _recordVitals(Map<String, Object?> args) {
    final raw = args['vitals'];
    final items = raw is List ? raw : [args];
    final time = _parseClock(args['time']?.toString());
    if (time != null) observedAt ??= time;
    final results = <Object?>[];
    for (final item in items) {
      if (item is! Map) continue;
      final typeName = VitalNormalizer.canonical(
        item['type']?.toString() ?? '',
      );
      final unit = item['unit']?.toString();
      if (typeName == 'blood_pressure') {
        final sys =
            _num(item['systolic']) ??
            _bpPart(item['value'], 0) ??
            (item['diastolic'] != null ? _num(item['value']) : null);
        final dia = _num(item['diastolic']) ?? _bpPart(item['value'], 1);
        if (sys == null || dia == null) {
          results.add({
            'error': 'Blood pressure needs both numbers, e.g. 120/80.',
          });
          continue;
        }
        results.add(_stageVital(VitalType.systolic, sys, unit));
        results.add(_stageVital(VitalType.diastolic, dia, unit));
        continue;
      }
      final type = typeName == null ? null : VitalType.byKey(typeName);
      final value = _num(item['value']);
      if (type == null || value == null) {
        results.add({'error': 'Could not understand vital ${item['type']}.'});
        continue;
      }
      results.add(_stageVital(type, value, unit));
    }
    final news2 = stagedNews2();
    return {
      'results': results,
      if (observedAt != null) 'measured_at': describeWhen(observedAt!),
      if (news2 != null)
        'news2': {
          'score': news2.score,
          'risk': news2.band,
          'per_parameter': news2.parts,
          if (news2.missing.isNotEmpty) 'not_measured': news2.missing,
          'guidance': news2.summary,
        },
      'note':
          'Staged for the nurse to confirm with one tap. Tell them briefly'
          '${news2 != null && news2.needsEscalation ? ', and mention the NEWS2 score and escalation guidance in one sentence' : ''}.',
    };
  }

  /// NEWS2 from the vitals staged this turn, when there are enough of them.
  News2Result? stagedNews2() => News2.score({
    for (final e in staged)
      if (e.kind == PendingEntryKind.vital) e.vitalType!.key: e.value!,
  });

  Map<String, Object?> _stageVital(VitalType type, double value, String? unit) {
    final (stored, error) = VitalNormalizer.toStoredUnit(type, value, unit);
    if (stored == null) return {'error': error};
    // The same vital twice in one turn: keep the latest value only.
    staged.removeWhere((e) => e.vitalType?.key == type.key);
    final entry = PendingEntry.vital(type, stored);
    staged.add(entry);
    return entry.toToolResult();
  }

  Map<String, Object?> _updatePatient(Map<String, Object?> args) {
    final p = patient;
    final changes = <String, Object?>{};
    String? str(Object? v) {
      final t = v?.toString().trim();
      return t == null || t.isEmpty || t == 'null' ? null : t;
    }

    final name = str(args['name']);
    if (name != null && (p == null || !_sameName(p.name, name)))
      changes['name'] = name;
    final age = _num(args['age'])?.round();
    if (age != null && age > 0 && age < 125 && age != p?.age)
      changes['age'] = age;
    final g = str(args['gender'])?.toUpperCase();
    final gender = g == null
        ? null
        : (g.startsWith('M')
              ? 'M'
              : g.startsWith('F')
              ? 'F'
              : null);
    if (gender != null &&
        !(p?.gender.toUpperCase().startsWith(gender) ?? false)) {
      changes['gender'] = gender;
    }
    final bed = str(
      args['bed'],
    )?.replaceFirst(RegExp(r'^(bed|room)\s*', caseSensitive: false), '');
    if (bed != null && bed != p?.bed && bed != p?.room) changes['bed'] = bed;
    final dx = str(args['diagnosis']);
    if (dx != null && dx.toLowerCase() != p?.primaryDiagnosis.toLowerCase()) {
      changes['diagnosis'] = dx;
    }
    if (changes.isEmpty)
      return {'result': 'The chart already has these details.'};
    staged.removeWhere((e) => e.kind == PendingEntryKind.patient);
    final entry = PendingEntry.patient(changes);
    staged.add(entry);
    return {
      ...entry.toToolResult(),
      'note':
          'The nurse confirms before the record changes. If this is a '
          'different patient from the one open, they should add them from the '
          'patient list instead.',
    };
  }

  static bool _sameName(String chart, String said) {
    String norm(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'\b(mr|mrs|ms|miss|dr)\.?\s+'), '')
        .trim();
    final a = norm(chart), b = norm(said);
    return a == b || a.startsWith('$b ') || b.startsWith('$a ');
  }

  static DateTime? _parseClock(String? raw) {
    if (raw == null) return null;
    final m = RegExp(r'(\d{1,2})[:.](\d{2})').firstMatch(raw);
    if (m == null) return null;
    final h = int.parse(m.group(1)!), min = int.parse(m.group(2)!);
    if (h > 23 || min > 59) return null;
    final now = DateTime.now();
    var t = DateTime(now.year, now.month, now.day, h, min);
    if (t.isAfter(now.add(const Duration(minutes: 5)))) {
      t = t.subtract(const Duration(days: 1));
    }
    return now.difference(t) > const Duration(hours: 14) ? null : t;
  }

  Map<String, Object?> _recordMedication(Map<String, Object?> args) {
    final name = args['name']?.toString().trim() ?? '';
    if (name.isEmpty) return {'error': 'Which medication?'};
    final status = switch (args['status']?.toString().toLowerCase()) {
      'held' => 'held',
      'refused' => 'refused',
      _ => 'given',
    };
    final entry = PendingEntry.medication(
      name: name,
      dose: _clean(args['dose']),
      route: _clean(args['route'])?.toUpperCase(),
      status: status,
    );
    staged.add(entry);
    return entry.toToolResult();
  }

  Map<String, Object?> _addNote(Map<String, Object?> args) {
    final text = args['text']?.toString().trim() ?? '';
    if (text.isEmpty) return {'error': 'The note is empty.'};
    final rawTags = args['tags'];
    final suggestions =
        suggester?.suggest(text, knownTags: knownTags) ?? const [];
    final tags = <String>{
      if (rawTags is List)
        for (final t in rawTags)
          if (t.toString().trim().isNotEmpty)
            _reuse(normalizeTag(t.toString())),
      // Small models (Lite) often skip tags: fill in from the offline suggester.
      if (rawTags is! List || rawTags.isEmpty)
        for (final s in suggestions) s.tag,
    }.take(5).toList();
    final entry = PendingEntry.note(
      text: text,
      category: args['category']?.toString() ?? 'nursing_observation',
      tags: tags,
      nlpLabels: [
        for (final s in suggestions)
          if (s.nlpLabel != null) s.nlpLabel!,
      ],
    );
    staged.add(entry);
    return entry.toToolResult();
  }

  Future<Map<String, Object?>> _latestVitals() async {
    final delta = await api.getVitalsDelta(patientId);
    if (delta['has_data'] != true) return {'result': 'No vitals recorded yet.'};
    final current = Map<String, dynamic>.from(delta['current'] as Map);
    final deltas = Map<String, dynamic>.from(delta['deltas'] as Map);
    final out = <String, Object?>{};
    for (final type in VitalType.all) {
      final v = current[type.key];
      if (v is! num) continue;
      final d =
          deltas[type.key == 'systolic'
              ? 'bp_systolic'
              : type.key == 'diastolic'
              ? 'bp_diastolic'
              : type.key];
      out[type.label] = {
        'value': type.format(v.toDouble()),
        if (d is Map) 'trend': d['trend'],
      };
    }
    return {'latest': out, 'alerts': delta['alerts']};
  }

  Future<Map<String, Object?>> _vitalHistory(Map<String, Object?> args) async {
    final type = VitalType.byKey(args['type']?.toString() ?? '');
    if (type == null) return {'error': 'Unknown vital.'};
    final limit = (_num(args['limit'])?.toInt() ?? 10).clamp(1, 30);
    final rows = await api.getVitals(patientId, limit: 300);
    final readings = rows
        .where((r) => r['vital_type'] == type.key)
        .take(limit)
        .map(
          (r) => {
            'value': type.format((r['value'] as num).toDouble()),
            'when': _when(r['recorded_at']),
          },
        )
        .toList();
    return {'vital': type.label, 'readings': readings};
  }

  Future<Map<String, Object?>> _medications() async {
    final rows = await api.getMedications(patientId, limit: 15);
    return {
      'medications': [
        for (final r in rows)
          {
            'name': r['name'],
            'dose': r['dose'],
            'route': r['route'],
            'status': r['status'],
            'when': _when(r['recorded_at']),
          },
      ],
    };
  }

  Future<Map<String, Object?>> _search(Map<String, Object?> args) async {
    final query = args['query']?.toString() ?? '';
    final hits = await memory.search(patientId, query, limit: 6);
    if (hits.isEmpty) return {'result': 'Nothing found for "$query".'};
    return {
      'matches': [for (final h in hits) h.toToolResult()],
    };
  }

  /// Prefer an existing ward tag that means the same ("falls" -> "fall risk"
  /// if that is what the ward uses).
  String _reuse(String tag) {
    for (final known in knownTags) {
      if (known == tag) return known;
    }
    for (final known in knownTags) {
      if (known.startsWith(tag) || tag.startsWith(known)) return known;
    }
    return tag;
  }

  static double? _num(Object? v) =>
      v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '');

  static double? _bpPart(Object? v, int index) {
    final parts = v?.toString().split(RegExp(r'\s*(?:/|over|on)\s*'));
    if (parts == null || parts.length != 2) return null;
    return double.tryParse(parts[index].trim());
  }

  static String? _clean(Object? v) {
    final s = v?.toString().trim();
    return s == null || s.isEmpty || s == 'null' ? null : s;
  }

  static String _when(Object? recordedAt) {
    final ms = recordedAt is num
        ? recordedAt.toInt()
        : DateTime.tryParse(
            recordedAt?.toString() ?? '',
          )?.millisecondsSinceEpoch;
    if (ms == null) return 'unknown time';
    return describeWhen(DateTime.fromMillisecondsSinceEpoch(ms));
  }
}

/// "today 14:05", "yesterday 08:30", "3 Dec 22:10". Short and unambiguous.
String describeWhen(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final hm =
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'today $hm';
  if (diff == 1) return 'yesterday $hm';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${t.day} ${months[t.month - 1]} $hm';
}

String normalizeTag(String raw) => raw
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'^#'), '')
    .replaceAll(RegExp(r'[_]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ');
