import '../ai/clinical_tools.dart' show normalizeTag;
import '../services/local_nlp_service.dart';

/// A suggested tag, and the nursing-NLP label it came from (if any), so the
/// nurse keeping or removing it can be fed back to the weekly training run.
class TagSuggestion {
  const TagSuggestion(this.tag, {this.nlpLabel});
  final String tag;
  final String? nlpLabel;
}

/// Suggests tags for a note, fully offline, from three sources:
/// 1. tags this ward already uses that appear in the text (so tags stay
///    consistent instead of "bp" / "blood pressure" / "hypertension"),
/// 2. the trained nursing-observation model shipped by the NLP pipeline,
/// 3. a small list of nursing keywords.
class TagSuggester {
  TagSuggester(this._nlp);

  final LocalNlpService? _nlp;

  static final Map<String, RegExp> _rules = {
    'pain': RegExp(r'\b(pain|ache|sore|hurts?|analgesi|tender)\w*', caseSensitive: false),
    'fall risk': RegExp(r'\b(fall|fell|unsteady|dizz|found on (the )?floor)\w*', caseSensitive: false),
    'wound': RegExp(r'\b(wound|dressing|incision|ulcer|pressure (injury|area)|skin tear)\w*', caseSensitive: false),
    'mobility': RegExp(r'\b(mobilis|mobiliz|ambulat|walk|chair|bed ?bound|transfer|physio)\w*', caseSensitive: false),
    'nausea': RegExp(r'\b(nause|vomit|emesis|retch)\w*', caseSensitive: false),
    'breathing': RegExp(r'\b(sob|short of breath|dyspn|wheez|cough|sputum|o2|oxygen)\w*', caseSensitive: false),
    'cognition': RegExp(r'\b(confus|deliri|disorient|agitat|drowsy|gcs)\w*', caseSensitive: false),
    'sleep': RegExp(r'\b(sleep|slept|insomni|restless night)\w*', caseSensitive: false),
    'nutrition': RegExp(r'\b(ate|eat|appetite|diet|meal|nbm|npo|fluid intake|drink)\w*', caseSensitive: false),
    'elimination': RegExp(r'\b(urin|void|catheter|bowel|stool|constipat|diarrh|incontin)\w*', caseSensitive: false),
    'iv line': RegExp(r'\b(iv|cannula|picc|drip|infusion)\b', caseSensitive: false),
    'family': RegExp(r'\b(family|wife|husband|son|daughter|relative|nok)\b', caseSensitive: false),
    'escalation': RegExp(r'\b(doctor|dr|md|registrar|escalat|rapid response|met call|informed)\b', caseSensitive: false),
    'fever': RegExp(r'\b(fever|febrile|pyrex|rigor|chills)\w*', caseSensitive: false),
    'glucose': RegExp(r'\b(bgl|glucose|sugar|hypo|insulin)\w*', caseSensitive: false),
    'mood': RegExp(r'\b(anxious|anxiety|low mood|tearful|upset|distress)\w*', caseSensitive: false),
    'medication': RegExp(r'\b(gave|given|administered|prn|held|refused)\b', caseSensitive: false),
  };

  List<TagSuggestion> suggest(
    String text, {
    Iterable<String> knownTags = const [],
    int max = 4,
  }) {
    final out = <String, TagSuggestion>{};
    final lower = text.toLowerCase();

    for (final tag in knownTags) {
      if (tag.length > 2 && lower.contains(tag.toLowerCase())) {
        out[tag] = TagSuggestion(tag);
      }
    }

    for (final obs in _nlp?.predictClinicalObservations(text, maxResults: 3) ??
        const <ClinicalObservation>[]) {
      if (obs.confidence < 0.45) continue;
      final tag = labelToTag(obs.name);
      out.putIfAbsent(tag, () => TagSuggestion(tag, nlpLabel: obs.name));
    }

    _rules.forEach((tag, pattern) {
      if (pattern.hasMatch(text)) out.putIfAbsent(tag, () => TagSuggestion(tag));
    });

    return out.values.take(max).toList();
  }

  /// "Fall risk assessment" -> "fall risk", "Oxygen saturation" -> "oxygen
  /// saturation". Short and lowercase, like the rest of the tags.
  static String labelToTag(String label) {
    var t = normalizeTag(label.split(' - ').first);
    for (final suffix in [' assessment', ' identification', ' checklist', ' status']) {
      if (t.endsWith(suffix)) t = t.substring(0, t.length - suffix.length);
    }
    return t;
  }
}
