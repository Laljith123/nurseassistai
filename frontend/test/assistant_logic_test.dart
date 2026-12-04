import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/ai/assistant_service.dart';
import 'package:frontend/ai/clinical_tools.dart';
import 'package:frontend/ai/memory_search.dart';
import 'package:frontend/clinical/pending_entry.dart';
import 'package:frontend/clinical/tag_suggester.dart';
import 'package:frontend/clinical/vital_types.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/ui/graph/graph_model.dart';

void main() {
  ClinicalToolbox toolbox({List<String> knownTags = const []}) {
    final api = ApiService();
    return ClinicalToolbox(
      api: api,
      patientId: 'p1',
      memory: MemorySearch(api),
      suggester: TagSuggester(null),
      knownTags: knownTags,
    );
  }

  group('record_vitals tool', () {
    test('one call can stage several vitals, BP split into two', () async {
      final box = toolbox();
      await box.run('record_vitals', {
        'vitals': [
          {'type': 'blood_pressure', 'systolic': 142, 'diastolic': 88},
          {'type': 'heart_rate', 'value': 96},
          {'type': 'temperature', 'value': 101.3, 'unit': 'F'},
          {'type': 'spo2', 'value': 94},
        ],
      });
      final byKey = {for (final e in box.staged) e.vitalType!.key: e.value};
      expect(byKey['systolic'], 142);
      expect(byKey['diastolic'], 88);
      expect(byKey['heart_rate'], 96);
      expect(byKey['temperature'], closeTo(38.5, 0.05)); // converted from °F
      expect(byKey['spo2'], 94);
    });

    test('accepts "140/90" as a single BP value', () async {
      final box = toolbox();
      await box.run('record_vitals', {
        'vitals': [
          {'type': 'bp', 'value': '140/90'},
        ],
      });
      expect(box.staged.map((e) => e.value), [140, 90]);
    });

    test('impossible numbers are refused, not staged', () async {
      final box = toolbox();
      final result = await box.run('record_vitals', {
        'vitals': [
          {'type': 'spo2', 'value': 120},
        ],
      });
      expect(box.staged, isEmpty);
      expect(result.toString(), contains('not a possible reading'));
    });

    test('mg/dL glucose is stored as mmol/L', () {
      final (v, err) = VitalNormalizer.toStoredUnit(VitalType.bloodGlucose, 180, 'mg/dL');
      expect(err, isNull);
      expect(v, 10.0);
    });
  });

  group('medication and note tools', () {
    test('medication defaults to given and normalises route', () async {
      final box = toolbox();
      await box.run('record_medication', {'name': 'Paracetamol', 'dose': '1 g', 'route': 'po'});
      final m = box.staged.single;
      expect(m.kind, PendingEntryKind.medication);
      expect(m.medStatus, 'given');
      expect(m.route, 'PO');
    });

    test('note without model tags gets offline tag suggestions', () async {
      final box = toolbox();
      await box.run('add_note', {'text': 'Found on the floor next to bed, c/o hip pain'});
      final n = box.staged.single;
      expect(n.tags, containsAll(['fall risk', 'pain']));
    });

    test('model tags are reused from existing ward tags', () async {
      final box = toolbox(knownTags: ['fall risk']);
      await box.run('add_note', {
        'text': 'Unsteady when walking',
        'tags': ['Fall'],
      });
      expect(box.staged.single.tags, ['fall risk']);
    });

    test('unknown tools return an error the model can read', () async {
      final result = await toolbox().run('delete_everything', {});
      expect(result['error'], isNotNull);
    });
  });

  group('memory search', () {
    final now = DateTime(2026, 12, 4, 12);
    final docs = [
      MemoryDoc(kind: 'note', id: 'a', text: 'Patient found on floor beside bed, no injury', at: now.subtract(const Duration(days: 1))),
      MemoryDoc(kind: 'note', id: 'b', text: 'Ate full breakfast, mobilised to chair', at: now.subtract(const Duration(hours: 3))),
      MemoryDoc(kind: 'note', id: 'c', text: 'Complains of headache, paracetamol given', at: now.subtract(const Duration(days: 2)), tags: ['pain']),
      MemoryDoc(kind: 'medication', id: 'd', text: 'Panadol 1 g PO given', at: now.subtract(const Duration(days: 5))),
    ];

    test('synonyms: "falls" finds "found on floor"', () {
      final hits = MemorySearch.rank(docs, 'any falls?', now: now);
      expect(hits.first.id, 'a');
    });

    test('brand and generic drug names match each other', () {
      final ids = MemorySearch.rank(docs, 'tylenol', now: now).map((h) => h.id);
      expect(ids, containsAll(['c', 'd']));
    });

    test('tag search works', () {
      final hits = MemorySearch.rank(docs, '#pain', now: now);
      expect(hits.first.id, 'c');
    });

    test('no match returns nothing', () {
      expect(MemorySearch.rank(docs, 'catheter', now: now), isEmpty);
    });
  });

  test('describeWhen is short and unambiguous', () {
    final now = DateTime(2026, 12, 4, 15, 0);
    expect(describeWhen(DateTime(2026, 12, 4, 8, 5), now: now), 'today 08:05');
    expect(describeWhen(DateTime(2026, 12, 3, 22, 10), now: now), 'yesterday 22:10');
    expect(describeWhen(DateTime(2026, 11, 30, 7, 0), now: now), '30 Nov 07:00');
  });

  test('reply cleaner strips control tokens and thinking', () {
    expect(
      AssistantService.cleanReply('<think>hmm</think>Got it: BP saved.<end_of_turn>'),
      'Got it: BP saved.',
    );
  });

  test('tag labels from the NLP model become short tags', () {
    expect(TagSuggester.labelToTag('Fall risk assessment'), 'fall risk');
    expect(TagSuggester.labelToTag('Oxygen saturation'), 'oxygen saturation');
  });

  test('graph layout spreads nodes apart', () {
    final g = ClinicalGraph();
    g.node('p', GraphNodeKind.patient, 'Pat');
    for (var i = 0; i < 10; i++) {
      g.node('t$i', GraphNodeKind.tag, 'tag $i');
      g.link('p', 't$i');
    }
    g.layout(size: const Size(600, 600));
    final positions = g.nodes.values.map((n) => n.position).toList();
    for (var i = 0; i < positions.length; i++) {
      for (var j = i + 1; j < positions.length; j++) {
        expect((positions[i] - positions[j]).distance, greaterThan(10));
      }
    }
  });
}
