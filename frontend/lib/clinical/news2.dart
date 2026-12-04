/// NEWS2 (Royal College of Physicians, 2017), SpO2 scale 1. Advisory only:
/// it prompts the nurse to think about escalation; local policy decides.
class News2Result {
  News2Result({
    required this.score,
    required this.parts,
    required this.missing,
    required this.anySingleThree,
  });

  final int score;

  /// Score per parameter, e.g. {'RR': 2, 'SpO₂': 1}.
  final Map<String, int> parts;

  /// Parameters not measured (counted as 0, so the true score may be higher).
  final List<String> missing;
  final bool anySingleThree;

  String get band => score >= 7
      ? 'high'
      : score >= 5
      ? 'medium'
      : anySingleThree
      ? 'low-medium'
      : 'low';

  bool get needsEscalation => score >= 5 || anySingleThree;

  /// One short line for the chat and the confirm card.
  String get summary {
    final advice = switch (band) {
      'high' =>
        'Emergency response: inform the doctor / outreach team now, per local policy.',
      'medium' =>
        'Urgent review: inform the nurse in charge and doctor, per local policy.',
      'low-medium' =>
        'One parameter scores 3: ask for an urgent ward review, per local policy.',
      _ => 'Continue routine monitoring.',
    };
    final gaps = missing.isEmpty ? '' : ' (no ${missing.join(', ')} recorded)';
    return 'NEWS2 $score, $band$gaps. $advice';
  }
}

class News2 {
  /// [vitals] uses VitalType keys. Needs at least three of the six measured
  /// parameters to say anything useful; otherwise returns null.
  /// [onOxygen] null means not stated; oxygen_flow in [vitals] wins.
  static News2Result? score(
    Map<String, double> vitals, {
    bool? onOxygen,
    bool newConfusion = false,
  }) {
    final parts = <String, int>{};
    final missing = <String>[];

    void add(String name, String key, int Function(double) f) {
      final v = vitals[key];
      if (v == null) {
        missing.add(name);
      } else {
        parts[name] = f(v);
      }
    }

    add('RR', 'respiratory_rate', (v) {
      if (v <= 8) return 3;
      if (v <= 11) return 1;
      if (v <= 20) return 0;
      if (v <= 24) return 2;
      return 3;
    });
    add('SpO₂', 'spo2', (v) {
      if (v <= 91) return 3;
      if (v <= 93) return 2;
      if (v <= 95) return 1;
      return 0;
    });
    add('BP', 'systolic', (v) {
      if (v <= 90) return 3;
      if (v <= 100) return 2;
      if (v <= 110) return 1;
      if (v <= 219) return 0;
      return 3;
    });
    add('HR', 'heart_rate', (v) {
      if (v <= 40) return 3;
      if (v <= 50) return 1;
      if (v <= 90) return 0;
      if (v <= 110) return 1;
      if (v <= 130) return 2;
      return 3;
    });
    add('Temp', 'temperature', (v) {
      if (v <= 35.0) return 3;
      if (v <= 36.0) return 1;
      if (v <= 38.0) return 0;
      if (v <= 39.0) return 1;
      return 2;
    });
    if (parts.length < 3) return null;

    final flow = vitals['oxygen_flow'];
    final oxygen = flow != null ? flow > 0 : onOxygen;
    if (oxygen != null) parts['O₂'] = oxygen ? 2 : 0;
    if (newConfusion) parts['Consciousness'] = 3;

    return News2Result(
      score: parts.values.fold(0, (a, b) => a + b),
      parts: parts,
      missing: missing,
      anySingleThree: parts.values.any((p) => p == 3),
    );
  }
}

/// "first obs at 8", "at 14:30", "at 7pm": the most recent past time that
/// fits, so on a night shift "at 8" at 20:33 means 20:00 today, and at
/// 07:00 means 20:00 yesterday. Returns null when no time is mentioned.
DateTime? parseObservationTime(String message, {DateTime? now}) {
  now ??= DateTime.now();
  final m = RegExp(
    r'\b(?:at|@)\s*(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|hrs|h)?\b',
    caseSensitive: false,
  ).firstMatch(message);
  if (m == null) return null;
  var hour = int.parse(m.group(1)!);
  final minute = int.tryParse(m.group(2) ?? '') ?? 0;
  final suffix = m.group(3)?.toLowerCase();
  if (hour > 23 || minute > 59) return null;
  // "at 8 mg" or similar would not reach here, but "at 1000" can't either.
  final candidates = <DateTime>[];
  for (final dayOffset in [0, -1]) {
    final day = DateTime(now.year, now.month, now.day + dayOffset);
    final hours = <int>{
      if (suffix == 'am') hour % 12,
      if (suffix == 'pm') hour % 12 + 12,
      if (suffix != 'am' && suffix != 'pm') ...[hour, if (hour < 12) hour + 12],
    };
    for (final h in hours) {
      candidates.add(DateTime(day.year, day.month, day.day, h, minute));
    }
  }
  final past = candidates.where(
    (t) => !t.isAfter(now!.add(const Duration(minutes: 5))),
  );
  if (past.isEmpty) return null;
  final best = past.reduce((a, b) => a.isAfter(b) ? a : b);
  // Older than a shift is more likely a misunderstanding than a late entry.
  if (now.difference(best) > const Duration(hours: 14)) return null;
  return best;
}

/// "sats 94 on 2 litres", "on 2L", "2 l/min", "4 lpm", "2 litres of oxygen",
/// "room air". Fluids ("drank 1 l of water") are not oxygen, so a bare
/// "N litres" only counts after "on" or with O2/oxygen/lpm/per minute.
double? parseOxygenFlow(String message) {
  final lower = message.toLowerCase();
  if (RegExp(r'\b(?:room\s+air|on\s+air|on\s+ra)\b').hasMatch(lower)) {
    return 0;
  }
  const unit = r'(?:l|lpm|litres?|liters?|l/min)';
  final patterns = [
    RegExp('\\bon\\s+(\\d{1,2}(?:\\.\\d)?)\\s*$unit\\b'),
    RegExp('\\b(\\d{1,2}(?:\\.\\d)?)\\s*(?:lpm|l/min|l\\s*per\\s*min(?:ute)?)'),
    RegExp('\\b(\\d{1,2}(?:\\.\\d)?)\\s*$unit\\s+(?:of\\s+)?(?:o2|oxygen)\\b'),
  ];
  for (final p in patterns) {
    final m = p.firstMatch(lower);
    if (m == null) continue;
    final v = double.tryParse(m.group(1)!);
    if (v != null && v <= 60) return v;
  }
  return null;
}
