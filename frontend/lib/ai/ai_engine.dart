import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart' as bd;
import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'model_options.dart';

enum AiEngineStatus {
  /// Still reading what is installed.
  checking,

  /// No model on the phone yet. The app still works (manual charting and the
  /// offline parser), the assistant just can't talk.
  notInstalled,
  downloading,
  loading,
  ready,
  error,
}

/// Owns the on-device language model: which one is picked, downloading it
/// once, loading it into memory, and handing out chats. Nothing here ever
/// talks to a server after the one-time download.
class AiEngine extends ChangeNotifier {
  AiEngine();

  static const _prefTier = 'ai_model_tier';
  static const _prefGpu = 'ai_use_gpu';

  /// The Gemma 2 2B file the previous versions downloaded. It is 2.6 GB of
  /// storage the new engine can't use, so it is removed on first launch.
  static const _legacyModelFiles = [
    'Gemma2-2B-IT_multi-prefill-seq_q8_ekv1280.task',
    'gemma3-1b-it-int4.task',
  ];

  AiModelTier _selectedTier = AiModelTier.standard;
  bool _useGpu = false;
  final Set<AiModelTier> _installed = {};
  AiEngineStatus _status = AiEngineStatus.checking;
  int _downloadPercent = 0;
  AiModelTier? _downloadingTier;
  String? _error;
  bool _importing = false;
  InferenceModel? _model;
  CancelToken? _cancelToken;
  Future<void>? _loading;
  bool _initialized = false;

  /// Serialises generations: one phone, one model, one answer at a time.
  Future<void> _queue = Future.value();

  AiModelTier get selectedTier => _selectedTier;
  AiModelOption get selectedOption => AiModelOption.byTier(_selectedTier);
  bool get useGpu => _useGpu;
  Set<AiModelTier> get installedTiers => Set.unmodifiable(_installed);
  bool isInstalled(AiModelTier tier) => _installed.contains(tier);
  AiEngineStatus get status => _status;
  int get downloadPercent => _downloadPercent;
  AiModelTier? get downloadingTier => _downloadingTier;
  String? get error => _error;
  bool get isImporting => _importing;
  bool get isReady => _status == AiEngineStatus.ready && _model != null;

  /// One short line for status chips.
  String get statusLabel => switch (_status) {
    AiEngineStatus.checking => 'Checking AI…',
    AiEngineStatus.notInstalled => 'AI not downloaded',
    AiEngineStatus.downloading =>
      _importing ? 'Importing $_downloadPercent%' : 'Downloading $_downloadPercent%',
    AiEngineStatus.loading => 'Waking up AI…',
    AiEngineStatus.ready => '${selectedOption.name} AI · offline',
    AiEngineStatus.error => 'AI needs attention',
  };

  Future<void> initialize() async {
    if (_initialized || kIsWeb) return;
    _initialized = true;
    try {
      await FlutterEdgeAi.initialize(inferenceEngines: [LiteRtLmEngine()]);
      final prefs = await SharedPreferences.getInstance();
      final savedTier = prefs.getString(_prefTier);
      _selectedTier = AiModelTier.values.firstWhere(
        (t) => t.name == savedTier,
        orElse: () => AiModelTier.standard,
      );
      _useGpu = prefs.getBool(_prefGpu) ?? false;
      await _refreshInstalled();
      unawaited(_removeLegacyModels());
      if (_installed.contains(_selectedTier)) {
        await _activateAndLoad(_selectedTier);
      } else {
        _setStatus(AiEngineStatus.notInstalled);
      }
    } catch (e, st) {
      debugPrint('AiEngine init failed: $e\n$st');
      _fail('Could not start the on-device AI: $e');
    }
  }

  Future<void> _refreshInstalled() async {
    _installed.clear();
    for (final option in AiModelOption.all) {
      if (await _importedFile(option.tier) != null ||
          await FlutterEdgeAi.isModelInstalled(option.fileName)) {
        _installed.add(option.tier);
      }
    }
  }

  /// Where a model copied in from phone storage lives (no download needed).
  static Future<File> _importTarget(AiModelTier tier) async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/imported_models/${AiModelOption.byTier(tier).fileName}');
  }

  static Future<File?> _importedFile(AiModelTier tier) async {
    if (kIsWeb) return null;
    final f = await _importTarget(tier);
    return await f.exists() ? f : null;
  }

  /// Fully offline setup: IT or a colleague copies the .litertlm file to the
  /// phone (USB, SD card, shared drive) and the nurse picks it here. The file
  /// name tells us which model it is. Returns an error message, or null.
  Future<String?> importModel({
    required String fileName,
    String? path,
    Stream<List<int>>? bytes,
    int? length,
  }) async {
    if (_status == AiEngineStatus.downloading) return 'Wait for the current download to finish.';
    final option = AiModelOption.byFileName(fileName) ??
        AiModelOption.all.where((o) => o.fileName.toLowerCase() == fileName.toLowerCase()).firstOrNull;
    if (option == null) {
      return 'That file is not one of the supported models. Expected one of: '
          '${AiModelOption.all.map((o) => o.fileName).join(', ')}.';
    }
    final target = await _importTarget(option.tier);
    final partial = File('${target.path}.part');
    _importing = true;
    _downloadingTier = option.tier;
    _downloadPercent = 0;
    _error = null;
    _setStatus(AiEngineStatus.downloading);
    try {
      await target.parent.create(recursive: true);
      final total = length ?? (path != null ? await File(path).length() : null);
      if (total != null && total < option.sizeBytes * 0.9) {
        throw const FormatException('The file is smaller than expected, so it is probably incomplete.');
      }
      if (bytes == null && path != null) {
        // A picked file usually sits in the app's cache: moving it is instant
        // and avoids holding two multi-GB copies.
        try {
          await File(path).rename(partial.path);
        } on FileSystemException {
          bytes = File(path).openRead();
        }
      }
      if (bytes != null) {
        final sink = partial.openWrite();
        var written = 0;
        try {
          await for (final chunk in bytes) {
            sink.add(chunk);
            written += chunk.length;
            if (total != null && total > 0) {
              final percent = (written * 100 ~/ total).clamp(0, 100);
              if (percent != _downloadPercent) {
                _downloadPercent = percent;
                notifyListeners();
              }
            }
          }
        } finally {
          await sink.close();
        }
      }
      if (await target.exists()) await target.delete();
      await partial.rename(target.path);
      _installed.add(option.tier);
      _importing = false;
      _downloadingTier = null;
      await _closeModel();
      await _select(option.tier);
      await _activateAndLoad(option.tier);
      return _status == AiEngineStatus.ready ? null : _error;
    } catch (e, st) {
      debugPrint('Model import failed: $e\n$st');
      if (await partial.exists()) await partial.delete();
      _importing = false;
      _downloadingTier = null;
      final message = e is FormatException
          ? e.message
          : 'Could not copy the model file. Check there is ${option.sizeLabel} free, then try again.';
      _fail(message);
      return message;
    }
  }

  Future<void> _removeLegacyModels() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      for (final name in _legacyModelFiles) {
        final file = File('${dir.path}/$name');
        if (await file.exists()) {
          await file.delete();
          debugPrint('Removed legacy model file $name to free storage.');
        }
      }
    } catch (e) {
      debugPrint('Legacy model cleanup skipped: $e');
    }
  }

  /// Downloads a model once (resumable by the plugin), then makes it active.
  Future<void> download(AiModelTier tier) async {
    if (_status == AiEngineStatus.downloading) return;
    final option = AiModelOption.byTier(tier);
    final token = CancelToken();
    _cancelToken = token;
    _downloadingTier = tier;
    _downloadPercent = 0;
    _error = null;
    _setStatus(AiEngineStatus.downloading);
    try {
      await _prepareBackgroundDownload(option);
      await FlutterEdgeAi.installModelFromCatalog(option.variant)
          .withProgress((percent) {
            if (percent != _downloadPercent) {
              _downloadPercent = percent;
              notifyListeners();
            }
          })
          .withCancelToken(token)
          .install();
      _installed.add(tier);
      _downloadingTier = null;
      await _select(tier);
      await _activateAndLoad(tier);
    } on DownloadCancelledException {
      _downloadingTier = null;
      _setStatus(
        _installed.contains(_selectedTier)
            ? AiEngineStatus.ready
            : AiEngineStatus.notInstalled,
      );
      if (_installed.contains(_selectedTier) && _model == null) {
        await _activateAndLoad(_selectedTier);
      }
    } catch (e, st) {
      debugPrint('Model download failed: $e\n$st');
      _downloadingTier = null;
      _fail(
        'Download did not finish. Check Wi-Fi and storage '
        '(${option.sizeLabel} needed), then try again.',
      );
    } finally {
      _cancelToken = null;
    }
  }

  /// The download runs in the operating system's own downloader (iOS
  /// background URLSession, Android WorkManager), so it keeps going when the
  /// nurse leaves the app or locks the phone. A notification says when it is
  /// done or if it failed. On Android it runs as a foreground service with a
  /// progress notification, which lifts the 9-minute background limit.
  static Future<void> _prepareBackgroundDownload(AiModelOption option) async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      final downloader = bd.FileDownloader();
      final permission = await downloader.permissions
          .request(bd.PermissionType.notifications)
          .timeout(
            const Duration(seconds: 15),
            onTimeout: () => bd.PermissionStatus.requestError,
          );
      if (permission != bd.PermissionStatus.granted) {
        debugPrint('Notifications not allowed; download still continues.');
      }
      if (Platform.isAndroid) {
        await downloader.configure(
          androidConfig: [(bd.Config.runInForeground, bd.Config.always)],
        );
      }
      // flutter_edge_ai puts model downloads in this group. With
      // foreground left unset it configures no notification of its own, so
      // these are the ones the nurse sees.
      downloader.configureNotificationForGroup(
        _downloadGroup,
        running: bd.TaskNotification(
          'Downloading ${option.name} AI',
          'You can leave the app. {progress}',
        ),
        complete: const bd.TaskNotification(
          'NurseAssist AI is ready',
          'The download finished. Open the app to start using the assistant offline.',
        ),
        error: const bd.TaskNotification(
          'AI download did not finish',
          'Open NurseAssist to try again (Wi-Fi recommended).',
        ),
        progressBar: true,
      );
    } catch (e) {
      debugPrint('Background download setup skipped: $e');
    }
  }

  /// SmartDownloader.downloadGroup in flutter_edge_ai.
  static const _downloadGroup = 'smart_downloads';

  void cancelDownload() => _cancelToken?.cancel('Cancelled by nurse');

  /// Switch to another already-downloaded model.
  Future<void> switchTo(AiModelTier tier) async {
    if (!_installed.contains(tier)) return download(tier);
    if (tier == _selectedTier && isReady) return;
    await _select(tier);
    await _activateAndLoad(tier);
  }

  Future<void> deleteModel(AiModelTier tier) async {
    final option = AiModelOption.byTier(tier);
    if (tier == _selectedTier) await _closeModel();
    try {
      await FlutterEdgeAi.uninstallModel(option.fileName);
    } catch (e) {
      debugPrint('Uninstall: $e');
    }
    final imported = await _importedFile(tier);
    if (imported != null) await imported.delete();
    _installed.remove(tier);
    if (tier == _selectedTier) {
      _setStatus(AiEngineStatus.notInstalled);
    } else {
      notifyListeners();
    }
  }

  Future<void> setUseGpu(bool value) async {
    if (value == _useGpu) return;
    _useGpu = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefGpu, value);
    if (_installed.contains(_selectedTier)) {
      await _closeModel();
      await _activateAndLoad(_selectedTier);
    } else {
      notifyListeners();
    }
  }

  /// Retry after an error.
  Future<void> retry() async {
    if (_installed.contains(_selectedTier)) {
      await _activateAndLoad(_selectedTier);
    } else {
      _setStatus(AiEngineStatus.notInstalled);
    }
  }

  Future<void> _select(AiModelTier tier) async {
    _selectedTier = tier;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefTier, tier.name);
  }

  Future<void> _activateAndLoad(AiModelTier tier) {
    final pending = _loading;
    if (pending != null) return pending;
    final future = _doActivateAndLoad(tier);
    _loading = future;
    return future.whenComplete(() => _loading = null);
  }

  Future<void> _doActivateAndLoad(AiModelTier tier) async {
    final option = AiModelOption.byTier(tier);
    _error = null;
    _setStatus(AiEngineStatus.loading);
    try {
      final imported = await _importedFile(tier);
      if (imported != null) {
        await FlutterEdgeAi.installModel(
          modelType: option.modelType,
          fileType: ModelFileType.litertlm,
        ).fromFile(imported.path).install();
      } else {
        // Installing an already-downloaded file just marks it active.
        await FlutterEdgeAi.installModelFromCatalog(option.variant).install();
      }
      _model = await FlutterEdgeAi.getActiveModel(
        maxTokens: option.contextTokens,
        // CPU by default: on phone GPUs Gemma 4 runs at half precision and can
        // copy numbers wrongly from a long prompt (LiteRT-LM#3012), and a
        // charting assistant must never turn BP 142/88 into 124/88. GPU is an
        // opt-in "faster" switch in settings.
        preferredBackend: _useGpu ? PreferredBackend.gpu : PreferredBackend.cpu,
        // Each idle session costs memory; we only ever need the chat plus one
        // short helper session (e.g. tag suggestions).
        maxConcurrentSessions: 2,
      );
      _setStatus(AiEngineStatus.ready);
    } catch (e, st) {
      debugPrint('Model load failed: $e\n$st');
      _model = null;
      _fail(
        'The ${option.name} model could not load. The phone may not have '
        'enough free memory: close other apps, or switch to Lite.',
      );
    }
  }

  Future<void> _closeModel() async {
    final model = _model;
    _model = null;
    if (model != null && !model.isClosed) {
      try {
        await model.close();
      } catch (_) {}
    }
  }

  /// Runs [task] with the loaded model, one task at a time. Returns null when
  /// the model isn't available so callers can fall back to offline parsing.
  Future<T?> withModel<T>(Future<T> Function(InferenceModel model) task) {
    final completer = Completer<T?>();
    _queue = _queue.then((_) async {
      if (_loading != null) await _loading;
      final model = _model;
      if (model == null || model.isClosed) {
        completer.complete(null);
        return;
      }
      try {
        completer.complete(await task(model));
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  void _setStatus(AiEngineStatus status) {
    _status = status;
    notifyListeners();
  }

  void _fail(String message) {
    _error = message;
    _setStatus(AiEngineStatus.error);
  }

  @override
  void dispose() {
    _closeModel();
    super.dispose();
  }
}
