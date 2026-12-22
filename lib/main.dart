import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'core/asr_service.dart';
import 'core/history_store.dart';
import 'core/model_manager.dart';
import 'core/translate_service.dart';
import 'core/tts_service.dart';
import 'core/update_service.dart';
import 'core/rust_bridge.dart';
import 'ui/home_screen.dart';

/// Visible startup/build error screen with a copyable message, so a
/// first-launch failure on a phone is reportable instead of a silent
/// exit (mirrors Mm AI Train Engine's error boundary).
class StartupErrorScreen extends StatelessWidget {
  const StartupErrorScreen({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Material(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Mm Speech hit an error',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Please screenshot this screen or copy the message '
                  'and send it back.',
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: SingleChildScrollView(child: SelectableText(message)),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: message)),
                  child: const Text('Copy error'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void main() {
  // Never exit silently on a startup/build error: show it on screen.
  FlutterError.onError = FlutterError.presentError;
  ErrorWidget.builder = (details) =>
      StartupErrorScreen(message: details.exceptionAsString());
  var appStarted = false;
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      await tryInitRustCore();
      final supportDir = await getApplicationSupportDirectory();
      final modelManager = ModelManager(
        rootDir: Directory('${supportDir.path}/models'),
        catalog: effectiveCatalog,
      );
      await modelManager.refresh();
      final historyStore = HistoryStore(
        file: File('${supportDir.path}/history.json'),
      );
      await historyStore.load();
      final asrService = AsrService(
        modelManager: modelManager,
        appDir: supportDir,
      );
      final translateService = TranslateService(modelManager: modelManager);
      final ttsService = TtsService(
        modelManager: modelManager,
        workDir: supportDir,
      );
      unawaited(ttsService.pruneOldOutputs());
      appStarted = true;
      runApp(
        MmSpeechApp(
          modelManager: modelManager,
          asrService: asrService,
          ttsService: ttsService,
          translateService: translateService,
          historyStore: historyStore,
          updateService: UpdateService(
            settingsFile: File('${supportDir.path}/update_settings.json'),
            supportDir: supportDir,
          ),
        ),
      );
    },
    (error, stack) {
      debugPrint('Uncaught error: $error\n$stack');
      // Only pre-startup errors replace the app; afterwards keep the
      // running app and its state (v1.0 stability audit).
      if (!appStarted) {
        runApp(StartupErrorScreen(message: '$error'));
      }
    },
  );
}

ThemeData _theme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF0E7C66),
    brightness: brightness,
  );
  final radius = BorderRadius.circular(14);
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    visualDensity: VisualDensity.adaptivePlatformDensity,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 20,
        fontWeight: FontWeight.bold,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      margin: EdgeInsets.zero,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontWeight: FontWeight.bold),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 44),
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
      circularTrackColor: scheme.surfaceContainerHighest,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant),
    listTileTheme: const ListTileThemeData(minTileHeight: 56),
  );
}

class MmSpeechApp extends StatelessWidget {
  const MmSpeechApp({
    super.key,
    required this.modelManager,
    required this.asrService,
    required this.ttsService,
    required this.translateService,
    required this.historyStore,
    this.updateService,
  });

  final ModelManager modelManager;
  final AsrService asrService;
  final TtsService ttsService;
  final TranslateService translateService;
  final HistoryStore historyStore;

  /// Optional so tests/previews can build the app without update
  /// checks; main() always provides one.
  final UpdateService? updateService;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mm Speech',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: _UpdateCheckGate(
        updateService: updateService,
        child: HomeScreen(
          modelManager: modelManager,
          asrService: asrService,
          ttsService: ttsService,
          translateService: translateService,
          historyStore: historyStore,
        ),
      ),
    );
  }
}

/// Runs the launch update check once, after the first frame, and
/// shows the update dialog if a newer release exists. Silent on any
/// failure and when the user opted out (see update_service.dart);
/// never blocks startup.
class _UpdateCheckGate extends StatefulWidget {
  const _UpdateCheckGate({required this.updateService, required this.child});

  final UpdateService? updateService;
  final Widget child;

  @override
  State<_UpdateCheckGate> createState() => _UpdateCheckGateState();
}

class _UpdateCheckGateState extends State<_UpdateCheckGate> {
  @override
  void initState() {
    super.initState();
    final service = widget.updateService;
    if (service == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Let the home screen settle before any dialog appears.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final release = await service.checkForUpdate();
      if (!mounted || release == null) return;
      await showUpdateDialog(context, service: service, release: release);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
