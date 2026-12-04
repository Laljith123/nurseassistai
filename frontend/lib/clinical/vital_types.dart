/// One place that knows every vital sign the app records: its storage key,
/// what nurses call it, its unit, and the range a real reading can fall in.
/// The AI, the offline parser, charts and validation all read from here.
class VitalType {
  const VitalType({
    required this.key,
    required this.label,
    required this.shortLabel,
    required this.unit,
    required this.min,
    required this.max,
    this.normalLow,
    this.normalHigh,
  });

  /// Value stored in `vital_readings.vital_type`.
  final String key;
  final String label;
  final String shortLabel;
  final String unit;

  /// Physiologically possible range. Anything outside is a typo or a
  /// mis-heard number, and is never saved without the nurse fixing it.
  final double min;
  final double max;

  /// Usual adult range, for colouring charts. Advisory only.
  final double? normalLow;
  final double? normalHigh;

  bool isPlausible(double value) => value >= min && value <= max;

  bool isOutsideNormal(double value) =>
      (normalLow != null && value < normalLow!) ||
      (normalHigh != null && value > normalHigh!);

  String format(double value) {
    if (key == 'oxygen_flow' && value == 0) return 'Room air';
    final text = value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(1);
    return unit.isEmpty ? text : '$text $unit';
  }

  static const systolic = VitalType(
    key: 'systolic',
    label: 'Systolic BP',
    shortLabel: 'SBP',
    unit: 'mmHg',
    min: 40,
    max: 300,
    normalLow: 90,
    normalHigh: 139,
  );
  static const diastolic = VitalType(
    key: 'diastolic',
    label: 'Diastolic BP',
    shortLabel: 'DBP',
    unit: 'mmHg',
    min: 20,
    max: 200,
    normalLow: 60,
    normalHigh: 89,
  );
  static const heartRate = VitalType(
    key: 'heart_rate',
    label: 'Heart rate',
    shortLabel: 'HR',
    unit: 'bpm',
    min: 20,
    max: 260,
    normalLow: 60,
    normalHigh: 100,
  );
  static const temperature = VitalType(
    key: 'temperature',
    label: 'Temperature',
    shortLabel: 'Temp',
    unit: '°C',
    min: 25,
    max: 45,
    normalLow: 36,
    normalHigh: 37.9,
  );
  static const spo2 = VitalType(
    key: 'spo2',
    label: 'SpO₂',
    shortLabel: 'SpO₂',
    unit: '%',
    min: 40,
    max: 100,
    normalLow: 95,
  );
  static const respiratoryRate = VitalType(
    key: 'respiratory_rate',
    label: 'Respiratory rate',
    shortLabel: 'RR',
    unit: '/min',
    min: 4,
    max: 80,
    normalLow: 12,
    normalHigh: 20,
  );
  static const weight = VitalType(
    key: 'weight',
    label: 'Weight',
    shortLabel: 'Wt',
    unit: 'kg',
    min: 0.3,
    max: 400,
  );
  static const bloodGlucose = VitalType(
    key: 'blood_glucose',
    label: 'Blood glucose',
    shortLabel: 'BGL',
    unit: 'mmol/L',
    min: 0.5,
    max: 50,
    normalLow: 4,
    normalHigh: 10,
  );
  static const painScore = VitalType(
    key: 'pain_score',
    label: 'Pain score',
    shortLabel: 'Pain',
    unit: '/10',
    min: 0,
    max: 10,
    normalHigh: 3,
  );

  /// Supplemental oxygen in L/min; 0 means room air. NEWS2 needs it, and
  /// "sats 94 on 2 litres" means something different from 94 on air.
  static const oxygenFlow = VitalType(
    key: 'oxygen_flow',
    label: 'Oxygen',
    shortLabel: 'O₂',
    unit: 'L/min',
    min: 0,
    max: 60,
    normalHigh: 0,
  );

  static const all = [
    systolic,
    diastolic,
    heartRate,
    temperature,
    spo2,
    respiratoryRate,
    weight,
    bloodGlucose,
    painScore,
    oxygenFlow,
  ];

  static VitalType? byKey(String key) {
    for (final type in all) {
      if (type.key == key) return type;
    }
    return null;
  }
}
