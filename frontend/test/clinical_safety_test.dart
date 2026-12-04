import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/ai/assistant_service.dart';
import 'package:frontend/ai/clinical_tools.dart';
import 'package:frontend/ai/memory_search.dart';
import 'package:frontend/clinical/news2.dart';
import 'package:frontend/clinical/pending_entry.dart';
import 'package:frontend/models/types.dart';
import 'package:frontend/services/api_service.dart';

void main() {
  final patient = Patient.fromJson({
    'id': 'p1',
    'name': 'Ram T',
    'first_name': 'Ram',
    'last_name': 'T',
    'age': 20,
    'gender': 'Unknown',
    'room': '101',
    'primary_diagnosis': 'Pending',
  });

  ClinicalToolbox box() {
    final api = ApiService();
    return ClinicalToolbox(
      api: api,
      patientId: 'p1',
      memory: MemorySearch(api),
      patient: patient,
    );
  }

  Map<String, double> vitals(ClinicalToolbox b) => {
    for (final e in b.staged)
      if (e.kind == PendingEntryKind.vital) e.vitalType!.key: e.value!,
  };

  group('NEWS2', () {
    test('fever, fast breathing, low sats on oxygen scores high', () {
      final r = News2.score({
        'systolic': 138,
        'heart_rate': 92,
        'temperature': 38.1,
        'spo2': 94,
        'respiratory_rate': 22,
        'oxygen_flow': 2,
      })!;
      // RR 2 + SpO2 1 + O2 2 + BP 0 + HR 1 + Temp 1
      expect(r.score, 7);
      expect(r.band, 'high');
      expect(r.needsEscalation, isTrue);
    });

    test('normal obs on air score 0', () {
      final r = News2.score({
        'systolic': 120,
        'heart_rate': 70,
        'temperature': 36.8,
        'spo2': 98,
        'respiratory_rate': 16,
        'oxygen_flow': 0,
      })!;
      expect(r.score, 0);
      expect(r.needsEscalation, isFalse);
    });

    test('too few obs gives no score', () {
      expect(News2.score({'heart_rate': 120}), isNull);
    });
  });

  group('reading the message', () {
    test('"at 8" on a night shift is 20:00', () {
      final t = parseObservationTime(
        'first obs at 8, bp 138 over 86',
        now: DateTime(2026, 12, 4, 20, 33),
      );
      expect(t, DateTime(2026, 12, 4, 20, 0));
    });

    test('"at 8" just after midnight is yesterday 20:00', () {
      final t = parseObservationTime(
        'obs at 8',
        now: DateTime(2026, 12, 5, 0, 30),
      );
      expect(t, DateTime(2026, 12, 4, 20, 0));
    });

    test('oxygen flow and room air', () {
      expect(parseOxygenFlow('sats 94 on 2 litres, rr 22'), 2);
      expect(parseOxygenFlow('spo2 97% on room air'), 0);
      expect(parseOxygenFlow('4 lpm via nasal cannula'), 4);
      expect(parseOxygenFlow('drank 1 l of water'), isNull);
    });
  });

  group('safety net after the model', () {
    test('BP the model left out is added back, with oxygen and time', () async {
      final b = box();
      // What the model actually sent in lal's test: everything except BP.
      await b.run('record_vitals', {
        'vitals': [
          {'type': 'heart_rate', 'value': 92},
          {'type': 'temperature', 'value': 38.1},
          {'type': 'spo2', 'value': 94},
          {'type': 'respiratory_rate', 'value': 22},
        ],
      });
      AssistantService.crossCheck(
        'ok first obs at 8, bp 138 over 86, hr 92, temp 38.1, sats 94 on 2 litres, rr 22',
        b,
      );
      final v = vitals(b);
      expect(v['systolic'], 138);
      expect(v['diastolic'], 86);
      expect(v['oxygen_flow'], 2);
      expect(
        b.staged
            .where((e) => e.kind == PendingEntryKind.vital)
            .every((e) => e.recordedAt != null),
        isTrue,
      );
    });

    test('nothing is added to a message without vitals', () {
      final b = box();
      AssistantService.crossCheck('he is anxious about tomorrow', b);
      expect(b.staged, isEmpty);
    });
  });

  group('tool robustness', () {
    test('BP as value + diastolic, or "138 over 86"', () async {
      final a = box();
      await a.run('record_vitals', {
        'vitals': [
          {'type': 'blood_pressure', 'value': 138, 'diastolic': 86},
        ],
      });
      expect(vitals(a)['systolic'], 138);
      final b = box();
      await b.run('record_vitals', {
        'vitals': [
          {'type': 'blood_pressure', 'value': '138 over 86'},
        ],
      });
      expect(vitals(b)['diastolic'], 86);
    });

    test('record_vitals returns NEWS2 to the model', () async {
      final result = await box().run('record_vitals', {
        'vitals': [
          {'type': 'heart_rate', 'value': 92},
          {'type': 'temperature', 'value': 38.1},
          {'type': 'spo2', 'value': 94},
          {'type': 'respiratory_rate', 'value': 22},
          {'type': 'oxygen', 'value': 2},
        ],
      });
      expect((result['news2'] as Map)['score'], 7);
    });

    test(
      'patient details: only what differs from the chart is staged',
      () async {
        final b = box();
        await b.run('update_patient_details', {
          'name': 'Mr Ram',
          'age': 68,
          'gender': 'M',
          'bed': 'bed 4',
          'diagnosis': 'chest infection',
        });
        final fields = b.staged.single.patientFields;
        expect(fields.containsKey('name'), isFalse); // "Mr Ram" is Ram T
        expect(fields['age'], 68);
        expect(fields['gender'], 'M');
        expect(fields['bed'], '4');
        expect(fields['diagnosis'], 'chest infection');
      },
    );
  });
}
