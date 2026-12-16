import 'package:flutter/material.dart';

import '../core/model_manager.dart';
import 'home_screen.dart';
import 'models_screen.dart';

/// Honest placeholder for a tool that ships in a later milestone.
/// No fake transcripts, voices or conversions are shown here.
class ToolScreen extends StatelessWidget {
  const ToolScreen({super.key, required this.tool, required this.modelManager});

  final ToolInfo tool;
  final ModelManager modelManager;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('${tool.titleEn} · ${tool.titleMy}')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(tool.icon, size: 56),
                  const SizedBox(height: 16),
                  Text(tool.description, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  Chip(label: Text('Coming in ${tool.milestone}')),
                  const SizedBox(height: 12),
                  Text(
                    'This tool is not built yet. Mm Speech never shows '
                    'fake AI output — when it ships, it will run fully '
                    'offline on this device.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    icon: const Icon(Icons.download_for_offline),
                    label: const Text('View model packs'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            ModelsScreen(modelManager: modelManager),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
