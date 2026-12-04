import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'ai/ai_engine.dart';
import 'ai/assistant_service.dart';
import 'clinical/tag_suggester.dart';
import 'providers/patient_provider.dart';
import 'providers/settings_provider.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';
import 'services/model_manager.dart';
import 'services/local_nlp_service.dart';
import 'services/local_db_service.dart';
import 'services/telemetry_service.dart';
import 'services/api_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final localNlpService = LocalNlpService();
  final aiEngine = AiEngine();
  final api = ApiService();
  final assistant = AssistantService(
    engine: aiEngine,
    api: api,
    suggester: TagSuggester(localNlpService),
  );
  final modelManager = ModelManager(onModelUpdated: localNlpService.loadModels);
  await localNlpService.loadModels();

  // Load the on-device model in the background. The app is usable before it
  // finishes (and with no model at all) through the offline parser.
  aiEngine.initialize();

  final settingsProvider = SettingsProvider();
  await settingsProvider.loadFromPrefs();

  final telemetryService = TelemetryService(
    db: LocalDbService(),
    settings: settingsProvider,
  );

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: modelManager),
        ChangeNotifierProvider.value(value: aiEngine),
        Provider.value(value: api),
        Provider.value(value: localNlpService),
        Provider.value(value: telemetryService),
        ChangeNotifierProvider.value(value: settingsProvider),
        ChangeNotifierProvider(
          create: (_) => PatientProvider(
            api: api,
            assistant: assistant,
            telemetry: telemetryService,
          ),
        ),
      ],
      child: const NurseAssistApp(),
    ),
  );
}

class NurseAssistApp extends StatefulWidget {
  const NurseAssistApp({super.key});

  @override
  State<NurseAssistApp> createState() => _NurseAssistAppState();
}

class _NurseAssistAppState extends State<NurseAssistApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Trigger initial sync on startup
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<TelemetryService>().syncTelemetry();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<TelemetryService>().syncTelemetry();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<SettingsProvider>(
      builder: (context, settings, child) {
        return MaterialApp(
          title: 'NurseAssist AI',
          debugShowCheckedModeBanner: false,
          themeMode: settings.isDarkMode ? ThemeMode.dark : ThemeMode.light,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          // The LLM is an optional enhancement. Core recording, lookup, and
          // local NLP must be available immediately rather than hidden behind
          // a multi-gigabyte first-launch download.
          home: const HomeScreen(),
          // Tapping anywhere outside a text field closes the keyboard. iOS
          // does not do this on its own, and its keyboard has no close key
          // for multi-line fields.
          builder: (context, child) => GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
            child: child,
          ),
        );
      },
    );
  }
}
