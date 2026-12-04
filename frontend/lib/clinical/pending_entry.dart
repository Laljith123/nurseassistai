import 'vital_types.dart';

enum PendingEntryKind { vital, medication, note }

/// Something the assistant understood and wants to chart, waiting for the
/// nurse's tap. Nothing reaches the patient record until it is confirmed
/// (unless the nurse turned on auto-save).
class PendingEntry {
  PendingEntry._({
    required this.id,
    required this.kind,
    this.vitalType,
    this.value,
    this.medName,
    this.dose,
    this.route,
    this.medStatus,
    this.noteText,
    this.noteCategory,
    this.tags = const [],
    this.nlpLabels = const [],
    this.recordedAt,
    this.warning,
  });

  final String id;
  final PendingEntryKind kind;

  // Vital
  final VitalType? vitalType;
  final double? value;

  // Medication
  final String? medName;
  final String? dose;
  final String? route;
  final String? medStatus;

  // Note
  final String? noteText;
  final String? noteCategory;

  final List<String> tags;

  /// Labels the nursing-NLP model suggested for this note. Whether the nurse
  /// keeps the matching tag is fed back (with consent) to retraining.
  final List<String> nlpLabels;
  final DateTime? recordedAt;

  /// Set when something looks off (e.g. outside the normal range). Shown on
  /// the card so the nurse double-checks before saving.
  final String? warning;

  static int _seq = 0;
  static String _nextId() =>
      'pe_${DateTime.now().microsecondsSinceEpoch}_${_seq++}';

  factory PendingEntry.vital(
    VitalType type,
    double value, {
    DateTime? recordedAt,
  }) {
    String? warning;
    if (type.isOutsideNormal(value)) {
      warning = 'Outside usual range: please double-check.';
    }
    return PendingEntry._(
      id: _nextId(),
      kind: PendingEntryKind.vital,
      vitalType: type,
      value: value,
      recordedAt: recordedAt,
      warning: warning,
    );
  }

  factory PendingEntry.medication({
    required String name,
    String? dose,
    String? route,
    String status = 'given',
    DateTime? recordedAt,
  }) => PendingEntry._(
    id: _nextId(),
    kind: PendingEntryKind.medication,
    medName: name,
    dose: dose,
    route: route,
    medStatus: status,
    recordedAt: recordedAt,
  );

  factory PendingEntry.note({
    required String text,
    String category = 'nursing_observation',
    List<String> tags = const [],
    List<String> nlpLabels = const [],
    DateTime? recordedAt,
  }) => PendingEntry._(
    id: _nextId(),
    kind: PendingEntryKind.note,
    noteText: text,
    noteCategory: category,
    tags: tags,
    nlpLabels: nlpLabels,
    recordedAt: recordedAt,
  );

  PendingEntry copyWith({String? noteText, List<String>? tags, double? value}) =>
      PendingEntry._(
        id: id,
        kind: kind,
        vitalType: vitalType,
        value: value ?? this.value,
        medName: medName,
        dose: dose,
        route: route,
        medStatus: medStatus,
        noteText: noteText ?? this.noteText,
        noteCategory: noteCategory,
        tags: tags ?? this.tags,
        nlpLabels: nlpLabels,
        recordedAt: recordedAt,
        warning: value != null && vitalType != null
            ? (vitalType!.isOutsideNormal(value)
                  ? 'Outside usual range: please double-check.'
                  : null)
            : warning,
      );

  String get title => switch (kind) {
    PendingEntryKind.vital => vitalType!.label,
    PendingEntryKind.medication => 'Medication',
    PendingEntryKind.note => 'Note',
  };

  String get summary => switch (kind) {
    PendingEntryKind.vital => vitalType!.format(value!),
    PendingEntryKind.medication => [
      medName,
      if (dose?.isNotEmpty == true) dose,
      if (route?.isNotEmpty == true) route,
      '· ${medStatus ?? 'given'}',
    ].join(' '),
    PendingEntryKind.note => noteText ?? '',
  };

  /// What the model reads back after staging, so it can confirm in words.
  Map<String, Object?> toToolResult() => {
    'staged': summaryForModel,
    if (warning != null) 'warning': warning,
  };

  String get summaryForModel => '$title: $summary';
}

/// Normalises what the model (or the offline parser) extracted into a stored
/// unit, and refuses impossible numbers. Returns an error string the model
/// can read and correct, never throws.
class VitalNormalizer {
  static const _aliases = {
    'bp': 'blood_pressure',
    'blood_pressure': 'blood_pressure',
    'systolic': 'systolic',
    'diastolic': 'diastolic',
    'hr': 'heart_rate',
    'pulse': 'heart_rate',
    'heart_rate': 'heart_rate',
    'temp': 'temperature',
    'temperature': 'temperature',
    'spo2': 'spo2',
    'sats': 'spo2',
    'oxygen_saturation': 'spo2',
    'o2_sat': 'spo2',
    'rr': 'respiratory_rate',
    'resp_rate': 'respiratory_rate',
    'respiratory_rate': 'respiratory_rate',
    'weight': 'weight',
    'glucose': 'blood_glucose',
    'blood_glucose': 'blood_glucose',
    'bgl': 'blood_glucose',
    'blood_sugar': 'blood_glucose',
    'pain': 'pain_score',
    'pain_score': 'pain_score',
  };

  static String? canonical(String raw) =>
      _aliases[raw.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_')];

  /// Converts to the stored unit. Returns (value, error).
  static (double?, String?) toStoredUnit(
    VitalType type,
    double value,
    String? unit,
  ) {
    final u = (unit ?? '').toLowerCase().replaceAll(' ', '');
    var v = value;
    switch (type.key) {
      case 'temperature':
        if (u.contains('f') || (u.isEmpty && v > 50)) v = (v - 32) * 5 / 9;
      case 'weight':
        if (u.startsWith('lb')) v *= 0.45359237;
        if (u == 'g') v /= 1000;
      case 'blood_glucose':
        if (u.contains('mg') || (u.isEmpty && v > 35)) v /= 18.0;
      default:
        break;
    }
    v = double.parse(v.toStringAsFixed(1));
    if (!type.isPlausible(v)) {
      return (
        null,
        '${type.label} ${value.toString()} ${unit ?? ''} is not a possible '
            'reading (allowed ${type.min}-${type.max} ${type.unit}). Ask the '
            'nurse to repeat it; do not save it.',
      );
    }
    return (v, null);
  }
}
