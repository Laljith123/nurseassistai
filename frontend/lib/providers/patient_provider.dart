import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/assistant_service.dart';
import '../clinical/pending_entry.dart';
import '../clinical/tag_suggester.dart';
import '../models/types.dart';
import '../services/api_service.dart';
import '../services/telemetry_service.dart';

/// App state for the selected patient: their chats, chart data, and the
/// entries the assistant has staged for the nurse to confirm.
class PatientProvider with ChangeNotifier {
  PatientProvider({
    required ApiService api,
    required AssistantService assistant,
    TelemetryService? telemetry,
  }) : _apiService = api,
       _assistant = assistant,
       _telemetry = telemetry {
    SharedPreferences.getInstance().then((p) {
      _autoSave = p.getBool('auto_save_entries') ?? false;
    });
    loadPatients();
  }

  final ApiService _apiService;
  final AssistantService _assistant;
  final TelemetryService? _telemetry;

  final List<Patient> _patients = [];
  Patient? _selectedPatient;
  DeltaMetrics? _currentMetrics;
  final List<ChatMessage> _messages = [];
  final List<ChatSession> _chatSessions = [];
  ChatSession? _activeChatSession;
  List<Map<String, dynamic>> _vitalHistory = [];
  final List<PendingEntry> _pending = [];
  bool _isLoading = false;
  bool _isResponding = false;
  String _streamingReply = '';
  bool _autoSave = false;
  int _chartVersion = 0;

  List<Patient> get patients => List.unmodifiable(_patients);
  Patient? get selectedPatient => _selectedPatient;
  DeltaMetrics? get currentMetrics => _currentMetrics;
  List<ChatMessage> get messages => List.unmodifiable(_messages);
  List<ChatSession> get chatSessions => List.unmodifiable(_chatSessions);
  ChatSession? get activeChatSession => _activeChatSession;
  bool get isLoading => _isLoading;
  bool get isResponding => _isResponding;
  List<Map<String, dynamic>> get vitalHistory =>
      List.unmodifiable(_vitalHistory);
  ApiService get apiService => _apiService;
  AssistantService get assistant => _assistant;

  /// Entries waiting for the nurse's "Save".
  List<PendingEntry> get pendingEntries => List.unmodifiable(_pending);

  /// The reply as it streams in, before it is final.
  String get streamingReply => _streamingReply;

  /// Bumped whenever charted data changes, so notes/graph screens reload.
  int get chartVersion => _chartVersion;

  /// When on, staged entries save immediately (the old behaviour). Off by
  /// default: a nurse confirms what goes into the record.
  bool get autoSave => _autoSave;
  set autoSave(bool value) {
    _autoSave = value;
    SharedPreferences.getInstance().then(
      (p) => p.setBool('auto_save_entries', value),
    );
    notifyListeners();
  }

  Future<void> loadPatients() async {
    _isLoading = true;
    notifyListeners();
    try {
      final data = await _apiService.getPatients();
      _patients
        ..clear()
        ..addAll(
          data.whereType<Map>().map(
            (json) => Patient.fromJson(Map<String, dynamic>.from(json)),
          ),
        );
      if (_selectedPatient == null && _patients.isNotEmpty) {
        await selectPatient(_patients.first);
      }
    } catch (error, stackTrace) {
      debugPrint('Error loading patient details: $error\n$stackTrace');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> addPatient(Map<String, dynamic> patientData) async {
    try {
      final newPatient = Patient.fromJson(
        await _apiService.createPatient(patientData),
      );
      _patients.insert(0, newPatient);
      notifyListeners();
      await selectPatient(newPatient);
      return true;
    } catch (error, stackTrace) {
      debugPrint('Error refreshing metrics: $error\n$stackTrace');
      return false;
    }
  }

  Future<void> selectPatient(Patient patient) async {
    if (_selectedPatient?.id == patient.id) return;
    final patientId = patient.id;
    _selectedPatient = patient;
    _currentMetrics = null;
    _pending.clear();
    _messages.clear();
    _chatSessions.clear();
    _activeChatSession = null;
    notifyListeners();

    try {
      final results = await Future.wait([
        _apiService.getVitalsDelta(patientId),
        _apiService.getChatSessions(patientId),
        _apiService.getVitals(patientId),
      ]);
      // A user can select another patient while reads are in flight.
      if (_selectedPatient?.id != patientId) return;

      _currentMetrics = DeltaMetrics.fromJson(
        Map<String, dynamic>.from(results[0] as Map),
      );

      final history = (results[2] as List).cast<Map<String, dynamic>>();
      history.sort((a, b) {
        final timeA = a['recorded_at'] is int
            ? a['recorded_at'] as int
            : DateTime.parse(
                a['recorded_at'].toString(),
              ).millisecondsSinceEpoch;
        final timeB = b['recorded_at'] is int
            ? b['recorded_at'] as int
            : DateTime.parse(
                b['recorded_at'].toString(),
              ).millisecondsSinceEpoch;
        return timeA.compareTo(timeB);
      });
      _vitalHistory = history;

      final sessions = (results[1] as List)
          .cast<Map<String, dynamic>>()
          .map(ChatSession.fromJson)
          .toList();
      if (sessions.isEmpty) {
        final created = await _apiService.createChatSession(
          patientId,
          title: 'New chat',
        );
        if (_selectedPatient?.id != patientId) return;
        sessions.add(ChatSession.fromJson(created));
      }
      _chatSessions.addAll(sessions);
      _activeChatSession = _chatSessions.first;
      final chatRows = await _apiService.getChatHistory(
        patientId,
        sessionId: _activeChatSession!.id,
      );
      if (_selectedPatient?.id != patientId) return;
      _messages.addAll(chatRows.map(_messageFromRow));
    } catch (error, stackTrace) {
      debugPrint('Error loading local patient history: $error\n$stackTrace');
    }
    notifyListeners();
  }

  Future<void> startNewChat() async {
    final patient = _selectedPatient;
    if (patient == null || _isResponding) return;

    // Prevent creating multiple empty new chats
    if (_messages.isEmpty && _activeChatSession != null) {
      return;
    }

    final session = ChatSession.fromJson(
      await _apiService.createChatSession(patient.id, title: 'New chat'),
    );
    if (_selectedPatient?.id != patient.id) return;
    _chatSessions.insert(0, session);
    _activeChatSession = session;
    _messages.clear();
    notifyListeners();
  }

  Future<void> selectChatSession(ChatSession session) async {
    final patient = _selectedPatient;
    if (patient == null || session.patientId != patient.id || _isResponding) {
      return;
    }
    _activeChatSession = session;
    _messages.clear();
    notifyListeners();
    try {
      final rows = await _apiService.getChatHistory(
        patient.id,
        sessionId: session.id,
      );
      if (_selectedPatient?.id == patient.id &&
          _activeChatSession?.id == session.id) {
        _messages.addAll(rows.map(_messageFromRow));
      }
    } catch (error, stackTrace) {
      debugPrint('Error fetching specific chat session: $error\n$stackTrace');
    }
    notifyListeners();
  }

  Future<void> deleteChatSession(ChatSession session) async {
    final patient = _selectedPatient;
    if (patient == null || _isResponding) return;

    await _apiService.deleteChatSession(session.id);
    _chatSessions.removeWhere((s) => s.id == session.id);

    if (_activeChatSession?.id == session.id) {
      if (_chatSessions.isNotEmpty) {
        await selectChatSession(_chatSessions.first);
      } else {
        _activeChatSession = null;
        _messages.clear();
        await startNewChat();
      }
    } else {
      notifyListeners();
    }
  }

  Future<void> deleteMessage(ChatMessage msg) async {
    await _apiService.deleteChatMessage(msg.id);
    _messages.removeWhere((m) => m.id == msg.id);
    notifyListeners();
  }

  Future<void> updateMessageText(ChatMessage msg, String newText) async {
    await _apiService.updateChatMessageText(msg.id, newText);
    final index = _messages.indexWhere((m) => m.id == msg.id);
    if (index != -1) {
      _messages[index] = _messages[index].copyWith(content: newText);
      notifyListeners();
    }
  }

  Future<void> renameChatSession(ChatSession session, String newTitle) async {
    await _apiService.updateChatSessionTitle(session.id, newTitle);
    final index = _chatSessions.indexWhere((s) => s.id == session.id);
    if (index != -1) {
      _chatSessions[index] = _chatSessions[index].copyWith(title: newTitle);
      if (_activeChatSession?.id == session.id) {
        _activeChatSession = _chatSessions[index];
      }
      notifyListeners();
    }
  }

  Future<void> updatePatient(String name, String details) async {
    final patient = _selectedPatient;
    if (patient == null) return;
    await _apiService.updatePatient(patient.id, name, details);
    final index = _patients.indexWhere((p) => p.id == patient.id);
    if (index != -1) {
      _patients[index] = _patients[index].copyWith(
        name: name,
        details: details,
      );
      _selectedPatient = _patients[index];
      notifyListeners();
    }
  }

  Future<void> _applyPatientDetails(
    String patientId,
    Map<String, Object?> fields,
  ) async {
    final name = fields['name']?.toString();
    final parts = name?.split(RegExp(r'\s+')) ?? const <String>[];
    final updated = await _apiService.updatePatientFields(patientId, {
      if (name != null) ...{
        'name': name,
        'first_name': parts.first,
        'last_name': parts.length > 1 ? parts.sublist(1).join(' ') : '',
      },
      if (fields['age'] != null) 'age': fields['age'],
      if (fields['gender'] != null) 'gender': fields['gender'],
      if (fields['bed'] != null) ...{
        'bed': fields['bed'],
        'room': fields['bed'],
      },
      if (fields['diagnosis'] != null) 'primary_diagnosis': fields['diagnosis'],
    });
    if (updated == null) return;
    final patient = Patient.fromJson(updated);
    final index = _patients.indexWhere((p) => p.id == patientId);
    if (index != -1) _patients[index] = patient;
    if (_selectedPatient?.id == patientId) _selectedPatient = patient;
    notifyListeners();
  }

  Future<void> deletePatient() async {
    final patient = _selectedPatient;
    if (patient == null) return;
    await _apiService.deletePatient(patient.id);
    _patients.removeWhere((p) => p.id == patient.id);
    if (_patients.isNotEmpty) {
      await selectPatient(_patients.first);
    } else {
      _selectedPatient = null;
      _chatSessions.clear();
      _activeChatSession = null;
      _messages.clear();
      notifyListeners();
    }
  }

  Future<void> deleteVital(String id) async {
    await _apiService.deleteVital(id);
    await _refreshMetrics(_selectedPatient!.id);
  }

  Future<void> deleteMedication(String id) async {
    await _apiService.deleteMedication(id);
    await _refreshMetrics(_selectedPatient!.id);
  }

  Future<void> deleteNursingNote(String id) async {
    await _apiService.deleteNursingNote(id);
    await _refreshMetrics(_selectedPatient!.id);
  }

  Future<Map<String, List<Map<String, dynamic>>>> getPatientMemoryRaw() async {
    final patient = _selectedPatient;
    if (patient == null) return {};
    return await _apiService.getPatientMemory(patient.id);
  }

  ChatMessage _messageFromRow(Map<String, dynamic> row) {
    final createdAt = row['created_at'];
    final timestamp = createdAt is num
        ? DateTime.fromMillisecondsSinceEpoch(createdAt.toInt())
        : DateTime.now();
    final rawData = row['data'];
    return ChatMessage(
      id: row['id']?.toString() ?? timestamp.microsecondsSinceEpoch.toString(),
      sessionId: row['session_id']?.toString(),
      role: row['role']?.toString() ?? 'assistant',
      content: row['content']?.toString() ?? '',
      timestamp: timestamp,
      data: rawData is Map ? Map<String, dynamic>.from(rawData) : null,
    );
  }

  bool _cancelRequested = false;

  void cancelResponding() {
    _cancelRequested = true;
    _isResponding = false;
    _streamingReply = '';
    notifyListeners();
  }

  Future<void> sendMessage(String message) async {
    final patient = _selectedPatient;
    final chatSession = _activeChatSession;
    final text = message.trim();
    if (patient == null ||
        chatSession == null ||
        _isResponding ||
        text.isEmpty) {
      return;
    }

    _isResponding = true;
    _cancelRequested = false;
    _streamingReply = '';
    final recent = _messages.length > 6
        ? _messages.sublist(_messages.length - 6)
        : List<ChatMessage>.of(_messages);
    final userMessage = ChatMessage(
      id: 'user_${DateTime.now().microsecondsSinceEpoch}',
      sessionId: chatSession.id,
      role: 'user',
      content: text,
      timestamp: DateTime.now(),
    );
    _messages.add(userMessage);
    notifyListeners();

    try {
      await _apiService.saveChatMessage(
        id: userMessage.id,
        patientId: patient.id,
        sessionId: chatSession.id,
        role: userMessage.role,
        content: userMessage.content,
        createdAt: userMessage.timestamp,
      );
      if (_messages.length == 1) await _autoTitle(chatSession, text);

      final turn = await _assistant.respond(
        patient: patient,
        message: text,
        recent: recent,
        onPartial: (partial) {
          if (_cancelRequested) return;
          _streamingReply = partial;
          notifyListeners();
        },
      );
      if (_cancelRequested) return;

      final stillHere =
          _selectedPatient?.id == patient.id &&
          _activeChatSession?.id == chatSession.id;
      final assistantMessage = ChatMessage(
        id: 'assistant_${DateTime.now().microsecondsSinceEpoch}',
        sessionId: chatSession.id,
        role: 'assistant',
        content: turn.reply,
        timestamp: DateTime.now(),
        data: {
          if (!turn.usedModel) 'offline': true,
          if (turn.toolsUsed.isNotEmpty) 'tools': turn.toolsUsed,
        },
      );
      if (stillHere) _messages.add(assistantMessage);
      await _apiService.saveChatMessage(
        id: assistantMessage.id,
        patientId: patient.id,
        sessionId: chatSession.id,
        role: assistantMessage.role,
        content: assistantMessage.content,
        data: assistantMessage.data,
        createdAt: assistantMessage.timestamp,
      );

      if (turn.staged.isNotEmpty) {
        if (_autoSave) {
          await _commit(patient.id, turn.staged, sourceText: text);
        } else if (stillHere) {
          _pending
            ..clear()
            ..addAll(turn.staged);
          _pendingSource = text;
        }
      }
    } catch (error, stackTrace) {
      if (_cancelRequested) return;
      debugPrint('Error processing message: $error\n$stackTrace');
      if (_selectedPatient?.id == patient.id &&
          _activeChatSession?.id == chatSession.id) {
        _messages.add(
          ChatMessage(
            id: 'assistant_${DateTime.now().microsecondsSinceEpoch}',
            sessionId: chatSession.id,
            role: 'assistant',
            content:
                "Sorry, something went wrong on my side. Nothing was "
                'saved. Please try again.',
            timestamp: DateTime.now(),
          ),
        );
      }
    } finally {
      _isResponding = false;
      _cancelRequested = false;
      _streamingReply = '';
      notifyListeners();
    }
  }

  String _pendingSource = '';

  Future<void> _autoTitle(ChatSession session, String text) async {
    var title = text.replaceAll(RegExp(r'\s+'), ' ');
    if (title.length > 32) title = '${title.substring(0, 32)}…';
    await _apiService.updateChatSessionTitle(session.id, title);
    final updated = session.copyWith(title: title);
    if (_activeChatSession?.id == session.id) _activeChatSession = updated;
    final index = _chatSessions.indexWhere((s) => s.id == session.id);
    if (index != -1) _chatSessions[index] = updated;
  }

  void removePending(PendingEntry entry) {
    _pending.removeWhere((e) => e.id == entry.id);
    notifyListeners();
  }

  void updatePending(PendingEntry entry) {
    final i = _pending.indexWhere((e) => e.id == entry.id);
    if (i != -1) {
      _pending[i] = entry;
      notifyListeners();
    }
  }

  Future<void> discardPending() async {
    if (_pending.isEmpty) return;
    try {
      await _apiService.submitIntentFeedback(_pendingSource, 'rejected');
    } catch (_) {}
    _pending.clear();
    notifyListeners();
  }

  /// Saves every staged entry to the local record.
  Future<bool> savePending() async {
    final patient = _selectedPatient;
    if (patient == null || _pending.isEmpty) return false;
    final entries = List<PendingEntry>.of(_pending);
    try {
      await _commit(patient.id, entries, sourceText: _pendingSource);
      _pending.clear();
      final session = _activeChatSession;
      if (session != null) {
        await _appendAssistantMessage(
          patient.id,
          'Saved ✓ ${entries.map((e) => switch (e.kind) {
            PendingEntryKind.note => 'note',
            PendingEntryKind.patient => 'patient details',
            _ => e.summaryForModel,
          }).join(' · ')}',
          sessionId: session.id,
          data: {'saved': true},
        );
      }
      notifyListeners();
      return true;
    } catch (error, stackTrace) {
      debugPrint('Saving entries failed: $error\n$stackTrace');
      return false;
    }
  }

  Future<void> _commit(
    String patientId,
    List<PendingEntry> entries, {
    required String sourceText,
  }) async {
    for (final p in entries.where((e) => e.kind == PendingEntryKind.patient)) {
      await _applyPatientDetails(patientId, p.patientFields);
    }
    // Vitals keep the time the nurse said they were taken ("obs at 8").
    final vitalsByTime = <DateTime?, List<PendingEntry>>{};
    for (final v in entries.where((e) => e.kind == PendingEntryKind.vital)) {
      vitalsByTime.putIfAbsent(v.recordedAt, () => []).add(v);
    }
    for (final group in vitalsByTime.entries) {
      await _apiService.recordVitals(
        patientId,
        [
          for (final v in group.value)
            {
              'type': v.vitalType!.key,
              'value': v.value,
              'unit': v.vitalType!.unit,
            },
        ],
        sourceText: sourceText,
        recordedAt: group.key,
      );
    }
    for (final m in entries.where(
      (e) => e.kind == PendingEntryKind.medication,
    )) {
      await _apiService.recordMedication(
        patientId,
        name: m.medName!,
        dose: m.dose,
        route: m.route,
        status: m.medStatus ?? 'given',
        sourceText: sourceText,
        recordedAt: m.recordedAt,
      );
    }
    for (final n in entries.where((e) => e.kind == PendingEntryKind.note)) {
      await _apiService.recordNursingNote(
        patientId,
        content: n.noteText!,
        sourceText: sourceText,
        category: n.noteCategory ?? 'nursing_observation',
        tags: n.tags,
      );
      if (n.nlpLabels.isNotEmpty) {
        // Which model-suggested tags the nurse kept: implicit feedback for
        // the weekly nursing-NLP retrain (only if sharing is switched on).
        await _telemetry?.recordLabelVerdict(
          transcript: n.noteText!,
          suggestedLabels: n.nlpLabels,
          verdicts: {
            for (final label in n.nlpLabels)
              label: n.tags.contains(TagSuggester.labelToTag(label)),
          },
          patientName: _selectedPatient?.name,
        );
      }
    }
    try {
      await _apiService.submitIntentFeedback(sourceText, 'accepted');
    } catch (_) {}
    await _refreshMetrics(patientId);
  }

  /// Save a note written by hand (notes screen), with tags.
  Future<void> addManualNote(
    String text, {
    List<String> tags = const [],
  }) async {
    final patient = _selectedPatient;
    if (patient == null || text.trim().isEmpty) return;
    await _apiService.recordNursingNote(
      patient.id,
      content: text.trim(),
      sourceText: text.trim(),
      tags: tags,
    );
    _chartVersion++;
    notifyListeners();
  }

  Future<void> updateNote(
    String id, {
    String? content,
    List<String>? tags,
  }) async {
    await _apiService.updateNursingNote(id, content: content, tags: tags);
    _chartVersion++;
    notifyListeners();
  }

  Future<void> _refreshMetrics(String patientId) async {
    final results = await Future.wait([
      _apiService.getVitalsDelta(patientId),
      _apiService.getVitals(patientId),
    ]);
    if (_selectedPatient?.id == patientId) {
      _currentMetrics = DeltaMetrics.fromJson(
        Map<String, dynamic>.from(results[0] as Map),
      );
      final history = (results[1] as List).cast<Map<String, dynamic>>();
      history.sort((a, b) {
        final timeA = a['recorded_at'] is int
            ? a['recorded_at'] as int
            : DateTime.parse(
                a['recorded_at'].toString(),
              ).millisecondsSinceEpoch;
        final timeB = b['recorded_at'] is int
            ? b['recorded_at'] as int
            : DateTime.parse(
                b['recorded_at'].toString(),
              ).millisecondsSinceEpoch;
        return timeA.compareTo(timeB);
      });
      _vitalHistory = history;
      _chartVersion++;
      notifyListeners();
    }
  }

  Future<void> _appendAssistantMessage(
    String patientId,
    String content, {
    required String sessionId,
    Map<String, dynamic>? data,
  }) async {
    final message = ChatMessage(
      id: 'assistant_${DateTime.now().microsecondsSinceEpoch}',
      sessionId: sessionId,
      role: 'assistant',
      content: content,
      timestamp: DateTime.now(),
      data: data,
    );
    if (_selectedPatient?.id == patientId &&
        _activeChatSession?.id == sessionId) {
      _messages.add(message);
    }
    await _apiService.saveChatMessage(
      id: message.id,
      patientId: patientId,
      sessionId: sessionId,
      role: message.role,
      content: message.content,
      data: data,
      createdAt: message.timestamp,
    );
  }
}
