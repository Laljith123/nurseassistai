import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'ai/ai_engine.dart';
import 'providers/patient_provider.dart';
import 'providers/settings_provider.dart';
import 'screens/dashboard_screen.dart';
import 'services/model_manager.dart';
import 'services/local_nlp_service.dart';
import 'services/local_db_service.dart';
import 'services/telemetry_service.dart';
import 'services/llm_service.dart';
import 'services/api_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final localNlpService = LocalNlpService();
  final aiEngine = AiEngine();
  final llmService = LlmService(aiEngine);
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
        ChangeNotifierProvider.value(value: llmService),
        Provider(create: (_) => ApiService()),
        Provider.value(value: localNlpService),
        Provider.value(value: telemetryService),
        ChangeNotifierProvider.value(value: settingsProvider),
        ChangeNotifierProxyProvider2<
          SettingsProvider,
          ModelManager,
          PatientProvider
        >(
          create: (context) => PatientProvider(localNlpService),
          update: (context, settings, modelManager, patientProvider) {
            return patientProvider!;
          },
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
          theme: ThemeData(
            colorScheme: const ColorScheme.light(
              primary: Color(0xFF1E3A8A), // Deep Sapphire
              secondary: Color(0xFF3B82F6), // Vibrant Blue
              surface: Color(0xFFF8FAFC), // Soft Frost (formerly background)
              onPrimary: Colors.white,
              onSurface: Color(0xFF0F172A),
            ),
            useMaterial3: true,
            textTheme: ThemeData.light().textTheme
                .copyWith(
                  displayLarge: TextStyle(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.0,
                    color: const Color(0xFF0F172A),
                  ),
                  displayMedium: TextStyle(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: const Color(0xFF0F172A),
                  ),
                  titleLarge: TextStyle(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: const Color(0xFF0F172A),
                  ),
                  bodyLarge: TextStyle(
                    letterSpacing: 0.2,
                    color: const Color(0xFF334155),
                  ),
                  bodyMedium: TextStyle(
                    letterSpacing: 0.1,
                    color: const Color(0xFF334155),
                  ),
                ),
            scaffoldBackgroundColor: const Color(0xFFF8FAFC),
            cardTheme: CardThemeData(
              elevation: 4,
              shadowColor: Colors.black.withValues(alpha: 0.05),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: Colors.black.withValues(alpha: 0.03),
                  width: 1,
                ),
              ),
              color: Colors.white.withValues(alpha: 0.8),
            ),
            dialogTheme: DialogThemeData(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(
                  color: Colors.black.withValues(alpha: 0.05),
                  width: 1,
                ),
              ),
              elevation: 8,
              backgroundColor: Colors.white.withValues(alpha: 0.95),
            ),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 0,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
              ),
            ),
            splashFactory: InkRipple.splashFactory, // Subtle ripple
          ),
          darkTheme: ThemeData(
            colorScheme: const ColorScheme.dark(
              primary: Color(0xFF06B6D4), // Vibrant Cyan
              secondary: Color(0xFF3B82F6), // Deep Blue
              surface: Color(0xFF0B0F19), // Deep Space (formerly background)
              onPrimary: Colors.black,
              onSurface: Color(0xFFF1F5F9),
            ),
            useMaterial3: true,
            textTheme: ThemeData.dark().textTheme
                .copyWith(
                  displayLarge: TextStyle(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.0,
                    color: const Color(0xFFF8FAFC),
                  ),
                  displayMedium: TextStyle(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: const Color(0xFFF8FAFC),
                  ),
                  titleLarge: TextStyle(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: const Color(0xFFF8FAFC),
                  ),
                  bodyLarge: TextStyle(
                    letterSpacing: 0.2,
                    color: const Color(0xFFCBD5E1),
                  ),
                  bodyMedium: TextStyle(
                    letterSpacing: 0.1,
                    color: const Color(0xFFCBD5E1),
                  ),
                ),
            scaffoldBackgroundColor: const Color(0xFF0B0F19),
            cardTheme: CardThemeData(
              elevation: 8,
              shadowColor: Colors.black.withValues(alpha: 0.3),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: Colors.white.withValues(alpha: 0.08),
                  width: 1,
                ),
              ),
              color: const Color(
                0xFF1E293B,
              ).withValues(alpha: 0.6), // Translucent dark glass
            ),
            dialogTheme: DialogThemeData(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(
                  color: Colors.white.withValues(alpha: 0.1),
                  width: 1,
                ),
              ),
              elevation: 12,
              backgroundColor: const Color(0xFF0F172A).withValues(alpha: 0.95),
            ),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 0,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
              ),
            ),
            splashFactory: InkRipple.splashFactory,
          ),
          // The LLM is an optional enhancement. Core recording, lookup, and
          // local NLP must be available immediately rather than hidden behind
          // a multi-gigabyte first-launch download.
          home: const DashboardScreen(),
        );
      },
    );
  }
}
