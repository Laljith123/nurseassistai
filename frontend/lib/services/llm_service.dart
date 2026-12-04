import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';

import '../ai/ai_engine.dart';

import 'local_nlp_service.dart';

/// Clinical prompting on top of [AiEngine]. The engine owns the model; this
/// class only knows how to ask it nursing questions.
class LlmService extends ChangeNotifier {
  LlmService(this._engine) {
    _engine.addListener(notifyListeners);
  }

  final AiEngine _engine;

  bool get isReady => _engine.isReady;
  bool get isInitializing =>
      _engine.status == AiEngineStatus.loading ||
      _engine.status == AiEngineStatus.checking;
  String get statusMessage => _engine.statusLabel;
  String? get errorMessage => _engine.error;

  @override
  void dispose() {
    _engine.removeListener(notifyListeners);
    super.dispose();
  }

  /// Regex to strip special/control tokens the model may emit
  static final RegExp _specialTokenPattern = RegExp(
    r'<pad>|<unk>|<s>|</s>|<bos>|<eos>|'
    r'<unused\d+>|'
    r'\[multimodal\]|\[unused\d+\]|'
    r'<\|.*?\|>',
    caseSensitive: false,
  );

  /// Strip special tokens and check if the response is usable
  String _sanitizeResponse(String raw) {
    // Remove special tokens
    var cleaned = raw.replaceAll(_specialTokenPattern, '');
    // Collapse excessive whitespace left behind
    cleaned = cleaned.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    // If what remains is too short or empty, treat as garbage
    if (cleaned.length < 3) return '';
    // A malformed task bundle can occasionally echo the exact prompt. That is
    // not a useful answer and was a major source of apparent repetition.
    if (cleaned.startsWith('You are NurseAssist AI,')) return '';
    return cleaned;
  }

  /// Generates a structured JSON response identifying the intent, extracting data,
  /// and providing a conversational reply based on the user's input.
  Future<String?> generateClinicalCommand(
    String message, {
    List<ClinicalObservation> observationHints = const [],
    String patientMemory = '',
  }) async {
    try {
      final hints = observationHints.isEmpty
          ? 'none'
          : observationHints.map((hint) => hint.name).join(', ');
          
      final schema =
          '''You are NurseAssist AI, a clinical charting assistant.
Classify the user's intent, extract clinical data, and generate a conversational reply.
OUTPUT STRICTLY IN JSON FORMAT ONLY. No markdown, no explanations outside the JSON object.

Valid actions: record_vitals, query_vitals, query_trends, record_medication, record_note, batch_record, query_medications, summarize, greeting, help, cancel, conversation, unknown.

Format:
{
  "action": "...",
  "reply": "Short, friendly confirmation message. If action is 'summarize', write the comprehensive chronological summary note here.",
  "vitals": [
    {"type": "blood_pressure", "systolic": 120, "diastolic": 80, "unit": "mmHg"},
    {"type": "heart_rate", "value": 75, "unit": "bpm"}
  ],
  "medications": [
    {"name": "Tylenol", "dose": "500 mg", "route": "PO", "status": "administered"}
  ],
  "note": "Text of the nursing observation if action is record_note",
  "category": "nursing_observation"
}

Patient context (do not repeat as new facts):
$patientMemory
Observation hints: $hints

User Input: "$message"

Write your JSON response below:''';

      final rawText = await _engine.withModel((model) async {
        // A fresh, single-turn session per message: old patients' turns never
        // leak into a new answer.
        final session = await model.openSession(maxOutputTokens: 768);
        try {
          await session.addQueryChunk(Message(text: schema, isUser: true));
          return await session.getResponse();
        } finally {
          await session.close();
        }
      });
      if (rawText == null) return null;
      return _sanitizeResponse(rawText);
    } catch (error, stackTrace) {
      debugPrint('AI generation error: $error\nStackTrace: $stackTrace');
      return null;
    }
  }
}
