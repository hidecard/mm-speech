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
      runApp(
        MmSpeechApp(
          modelManager: modelManager,
          asrService: asrService,
          ttsService: ttsService,
          translateService: translateService,
          historyStore: historyStore,
        ),
      );
    },
    (error, stack) {
      debugPrint('Uncaught startup error: $error\n$stack');
      runApp(StartupErrorScreen(message: '$error\n\n$stack'));
    },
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
  });

  final ModelManager modelManager;
  final AsrService asrService;
  final TtsService ttsService;
  final TranslateService translateService;
  final HistoryStore historyStore;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF0E7C66);
    return MaterialApp(
      title: 'Mm Speech',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: seed),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      themeMode: ThemeMode.system,
      home: HomeScreen(
        modelManager: modelManager,
        asrService: asrService,
        ttsService: ttsService,
        translateService: translateService,
        historyStore: historyStore,
      ),
    );
  }
}
