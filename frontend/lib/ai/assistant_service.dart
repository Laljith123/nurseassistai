import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';

import '../clinical/pending_entry.dart';
import '../clinical/tag_suggester.dart';
import '../clinical/vital_types.dart';
import '../models/types.dart';
import '../services/api_service.dart';
import '../services/clinical_command_parser.dart';
import 'ai_engine.dart';
import 'clinical_tools.dart';
import 'memory_search.dart';

/// The result of one nurse message.
class AssistantTurn {
  AssistantTurn({
    required this.reply,
    required this.staged,
    required this.toolsUsed,
    required this.usedModel,
  });

  final String reply;
  final List<PendingEntry> staged;
  final List<String> toolsUsed;

  /// False when the offline parser answered because no model was loaded.
  final bool usedModel;
}

/// Turns a nurse's message into a friendly reply plus charting actions,
/// using the on-device model's function calling. Several tasks in one
/// message ("BP 140/90, gave paracetamol 1 g, she's dizzy") become several
/// tool calls in one turn.
class AssistantService {
  AssistantService({required this.engine, required this.api, this.suggester})
    : memory = MemorySearch(api);

  final AiEngine engine;
  final ApiService api;
  final MemorySearch memory;
  final TagSuggester? suggester;

  static String systemPrompt({
    required Patient patient,
    required String context,
    required DateTime now,
  }) =>
      '''
You are NurseAssist, a warm, quick and careful assistant for a nurse on shift. You run fully offline on their phone.

The nurse is busy. Reply like a helpful colleague: short, plain, friendly. One to three sentences unless they ask for a summary. Use the nurse's words, not jargon.

Patient: ${patient.name}${patient.age > 0 ? ', ${patient.age}y' : ''}${patient.gender.isNotEmpty ? ' ${patient.gender}' : ''}${patient.room.isNotEmpty ? ', room ${patient.room}' : ''}.
${patient.primaryDiagnosis.isNotEmpty ? 'Diagnosis: ${patient.primaryDiagnosis}.\n' : ''}${patient.allergies.isNotEmpty && patient.allergies != 'Not recorded' ? 'Allergies: ${patient.allergies}.\n' : ''}Now: ${describeWhen(now, now: now)}.

What is already charted (most recent first):
$context

How to work:
- When the nurse reports measurements, meds given, or observations, chart them with the tools. Do every task in the message: one message can need record_vitals, record_medication and add_note together.
- Charting is staged: the nurse confirms with one tap. Say what you staged in a few words, e.g. "Got it: BP 140/90 and paracetamol 1 g PO ready to save."
- For questions about this patient, use get_latest_vitals, get_vital_history, get_medications or search_history. Answer only from what the tools return. If nothing is charted, say so.
- Never invent values, times or events. Never diagnose or recommend doses. If something looks unsafe (very abnormal vitals), say so gently and suggest escalating per local policy.
- If a number is unclear, ask once instead of guessing.
- For a handover or summary, give a short structured summary (Situation, Background, Assessment, Recommendation) from the charted data.
''';

  Future<AssistantTurn> respond({
    required Patient patient,
    required String message,
    required List<ChatMessage> recent,
    void Function(String partialReply)? onPartial,
  }) async {
    final tagCounts = await api.getTagCounts();
    final toolbox = ClinicalToolbox(
      api: api,
      patientId: patient.id,
      memory: memory,
      suggester: suggester,
      knownTags: (tagCounts.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value)))
          .map((e) => e.key)
          .take(60)
          .toList(),
    );
    final context = await buildContext(patient.id);

    final reply = await engine.withModel((model) async {
      final option = engine.selectedOption;
      final chat = await model.openChat(
        systemInstruction: systemPrompt(
          patient: patient,
          context: context,
          now: DateTime.now(),
        ),
        tools: ClinicalTools.all,
        supportsFunctionCalls: true,
        modelType: option.modelType,
        maxOutputTokens: 700,
        temperature: 0.3,
      );
      try {
        // Only the last few turns of this conversation: enough to resolve
        // "and his temp?" without filling the context window.
        final history = <Message>[
          for (final m in recent.where((m) => m.content.trim().isNotEmpty))
            Message(
              text: m.content.length > 600
                  ? '${m.content.substring(0, 600)}…'
                  : m.content,
              isUser: m.role == 'user',
            ),
        ];
        if (history.isNotEmpty) {
          await chat.clearHistory(replayHistory: history);
        }
        await chat.addQueryChunk(Message(text: message, isUser: true));
        final answer = StringBuffer();
        await for (final r in chat.generateChatResponseWithTools(
          onToolCall: (call) {
            answer.clear(); // text before a call is not the answer
            return toolbox.run(call.name, Map<String, Object?>.from(call.args));
          },
          maxToolTurns: 6,
        )) {
          if (r is TextResponse) {
            answer.write(r.token);
            onPartial?.call(cleanReply(answer.toString()));
          }
        }
        return cleanReply(answer.toString());
      } finally {
        await chat.close();
      }
    });

    if (reply == null) {
      return _offline(message, toolbox);
    }
    return AssistantTurn(
      reply: reply.isNotEmpty ? reply : _defaultReply(toolbox.staged),
      staged: toolbox.staged,
      toolsUsed: toolbox.used,
      usedModel: true,
    );
  }

  /// A compact view of the chart the model sees on every turn.
  Future<String> buildContext(String patientId) async {
    final memory = await api.getPatientMemory(patientId);
    final lines = <String>[];
    final vitals = memory['vitals'] ?? const [];
    if (vitals.isNotEmpty) {
      lines.add(
        'Vitals: ${vitals.take(8).map((v) {
          final type = VitalType.byKey(v['vital_type']?.toString() ?? '');
          final value = (v['value'] as num?)?.toDouble();
          if (type == null || value == null) return '${v['vital_type']} ${v['value']}';
          return '${type.shortLabel} ${type.format(value)} (${_when(v['recorded_at'])})';
        }).join('; ')}',
      );
    }
    final meds = memory['medications'] ?? const [];
    if (meds.isNotEmpty) {
      lines.add(
        'Meds: ${meds.take(5).map((m) => '${m['name']} ${m['dose'] ?? ''} ${m['status']} (${_when(m['recorded_at'])})'.replaceAll(RegExp(r'\s+'), ' ')).join('; ')}',
      );
    }
    final notes = memory['notes'] ?? const [];
    if (notes.isNotEmpty) {
      lines.add(
        'Notes: ${notes.take(4).map((n) {
          final text = n['content'].toString();
          return '${text.length > 160 ? '${text.substring(0, 160)}…' : text} (${_when(n['recorded_at'])})';
        }).join(' | ')}',
      );
    }
    return lines.isEmpty ? 'Nothing charted yet.' : lines.join('\n');
  }

  /// No model: the deterministic parser still charts the obvious things.
  Future<AssistantTurn> _offline(String message, ClinicalToolbox toolbox) async {
    final command = ClinicalCommandParser.parse(message);
    final staged = <PendingEntry>[];
    for (final v in command.vitals) {
      final type = VitalType.byKey(v.type);
      if (type != null && type.isPlausible(v.value)) {
        staged.add(PendingEntry.vital(type, v.value));
      }
    }
    for (final m in command.medications) {
      staged.add(
        PendingEntry.medication(
          name: m.name,
          dose: m.dose,
          route: m.route,
          status: m.status == 'administered' ? 'given' : m.status,
        ),
      );
    }
    if (command.action == ClinicalAction.recordNote && staged.isEmpty) {
      final text = command.noteText ?? message;
      final suggestions = suggester?.suggest(text, knownTags: toolbox.knownTags) ?? const [];
      staged.add(
        PendingEntry.note(
          text: text,
          tags: [for (final s in suggestions) s.tag],
          nlpLabels: [for (final s in suggestions) ?s.nlpLabel],
        ),
      );
    }
    final reply = staged.isNotEmpty
        ? _defaultReply(staged)
        : "The assistant isn't downloaded yet, so I can only chart simple "
              'entries like "BP 120/80, HR 76" right now. Open Settings → '
              'Assistant model to set it up.';
    return AssistantTurn(
      reply: reply,
      staged: staged,
      toolsUsed: const [],
      usedModel: false,
    );
  }

  static String _defaultReply(List<PendingEntry> staged) {
    if (staged.isEmpty) return 'Done.';
    final parts = staged.map((e) => e.kind == PendingEntryKind.note
        ? 'a note'
        : e.summaryForModel);
    return 'Ready to save: ${parts.join(', ')}.';
  }

  /// Strips control tokens and stray tool markup the model sometimes leaks.
  @visibleForTesting
  static String cleanReply(String raw) => raw
      .replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '')
      .replaceAll(RegExp(r'<\|?[a-z_]+\|?>'), '')
      .replaceAll(RegExp(r'<(pad|unk|bos|eos|s|/s)>'), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  static String _when(Object? v) {
    final ms = v is num ? v.toInt() : null;
    return ms == null ? '?' : describeWhen(DateTime.fromMillisecondsSinceEpoch(ms));
  }
}
