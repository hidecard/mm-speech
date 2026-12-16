import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'core/model_manager.dart';
import 'core/rust_bridge.dart';
import 'ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await tryInitRustCore();
  final supportDir = await getApplicationSupportDirectory();
  final modelManager = ModelManager(
    rootDir: Directory('${supportDir.path}/models'),
    catalog: effectiveCatalog,
  );
  await modelManager.refresh();
  runApp(MmSpeechApp(modelManager: modelManager));
}

class MmSpeechApp extends StatelessWidget {
  const MmSpeechApp({super.key, required this.modelManager});

  final ModelManager modelManager;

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
      home: HomeScreen(modelManager: modelManager),
    );
  }
}
