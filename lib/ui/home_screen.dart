import 'package:flutter/material.dart';

import '../core/asr_service.dart';
import '../core/history_store.dart';
import '../core/model_manager.dart';
import '../core/translate_service.dart';
import '../core/tts_service.dart';
import '../core/rust_bridge.dart';
import 'convert_screen.dart';
import 'dictate_screen.dart';
import 'history_screen.dart';
import 'models_screen.dart';
import 'speak_screen.dart';
import 'tool_screen.dart';
import 'transcribe_screen.dart';

class ToolInfo {
  const ToolInfo({
    required this.titleEn,
    required this.titleMy,
    required this.description,
    required this.icon,
    required this.milestone,
  });

  final String titleEn;
  final String titleMy;
  final String description;
  final IconData icon;

  /// Milestone that ships the real tool; null once shipped.
  final String? milestone;
}

const List<ToolInfo> tools = [
  ToolInfo(
    titleEn: 'Dictate',
    titleMy: 'အသံပြော စာထွက်',
    description: 'Speak Burmese, get text. Offline, on-device.',
    icon: Icons.mic,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Transcribe',
    titleMy: 'စာနှင့် subtitle ထုတ်',
    description: 'Audio/video → text + subtitles; other languages → Myanmar.',
    icon: Icons.subtitles,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Speak',
    titleMy: 'စာမှ အသံထုတ်',
    description: 'Burmese text → natural AI voice, WAV export.',
    icon: Icons.record_voice_over,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Convert',
    titleMy: 'Zawgyi ⇄ Unicode',
    description: 'Convert Burmese text encoding and clean it up.',
    icon: Icons.swap_horiz,
    milestone: null,
  ),
];

class HomeScreen extends StatelessWidget {
  const HomeScreen({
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

  Widget _toolScreen(ToolInfo tool) {
    switch (tool.titleEn) {
      case 'Dictate':
        return DictateScreen(
          asrService: asrService,
          modelManager: modelManager,
          historyStore: historyStore,
        );
      case 'Transcribe':
        return TranscribeScreen(
          asrService: asrService,
          translateService: translateService,
          modelManager: modelManager,
          historyStore: historyStore,
        );
      case 'Speak':
        return SpeakScreen(
          ttsService: ttsService,
          modelManager: modelManager,
          historyStore: historyStore,
        );
      case 'Convert':
        return ConvertScreen(historyStore: historyStore);
      default:
        return ToolScreen(tool: tool, modelManager: modelManager);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mm Speech'),
        actions: [
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'History',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => HistoryScreen(
                  historyStore: historyStore,
                  asrService: asrService,
                ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.download_for_offline),
            tooltip: 'Models',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ModelsScreen(modelManager: modelManager),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 720;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'မြန်မာအသံနဲ့ စာ — internet မလိုဘဲ',
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Text(
                  'Offline Burmese language toolkit for Android, Windows, '
                  'macOS and Linux.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Chip(
                    avatar: Icon(
                      rustCoreReady ? Icons.check_circle : Icons.info_outline,
                      size: 18,
                    ),
                    label: Text(rustCoreStatusLabel),
                  ),
                ),
                const SizedBox(height: 16),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: wide ? 4 : 2,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: wide ? 0.78 : 0.66,
                  ),
                  itemCount: tools.length,
                  itemBuilder: (context, index) {
                    final tool = tools[index];
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => _toolScreen(tool),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(tool.icon, size: 34),
                              const SizedBox(height: 10),
                              Text(
                                tool.titleEn,
                                style: theme.textTheme.titleMedium,
                              ),
                              Text(
                                tool.titleMy,
                                style: theme.textTheme.bodySmall,
                              ),
                              const SizedBox(height: 6),
                              Expanded(
                                child: Text(
                                  tool.description,
                                  style: theme.textTheme.bodySmall,
                                  overflow: TextOverflow.fade,
                                ),
                              ),
                              Chip(
                                label: Text(
                                  tool.milestone == null
                                      ? 'Ready · အသင့်ဖြစ်'
                                      : 'Coming in ${tool.milestone}',
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.download_for_offline),
                    title: const Text('Models'),
                    subtitle: const Text(
                      'Downloadable on-device model packs (SHA-256 verified)',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            ModelsScreen(modelManager: modelManager),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
