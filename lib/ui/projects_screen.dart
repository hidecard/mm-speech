import 'dart:io';

import 'package:flutter/material.dart';

import 'app_ui.dart';
import 'package:flutter/services.dart';

import '../core/history_store.dart';
import '../core/model_manager.dart';
import '../core/platform_tools.dart';
import '../core/rust_bridge.dart';

/// Project Workspace + Diagnostics + Export presets + Benchmark info.
class ProjectsScreen extends StatefulWidget {
  const ProjectsScreen({
    super.key,
    required this.appDir,
    required this.historyStore,
    required this.modelManager,
  });
  final Directory appDir;
  final HistoryStore historyStore;
  final ModelManager modelManager;

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen> {
  late final ProjectStore _store = ProjectStore(
    File('${widget.appDir.path}/projects.json'),
  );
  final _name = TextEditingController();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _store.load().then((_) {
      if (mounted) setState(() => _loaded = true);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String get _diagnostics => diagnosticsReport(
    rustCore: rustCoreStatusLabel,
    modelsInstalled: widget.modelManager.catalog
        .where((p) => widget.modelManager.stateOf(p) == ModelState.installed)
        .length,
    modelsTotal: widget.modelManager.catalog.length,
    historyCount: widget.historyStore.entries.length,
    projectCount: _store.projects.length,
    ffmpegAvailable: File('${widget.appDir.path}/ffmpeg').existsSync(),
    platform: Platform.operatingSystem,
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Projects · စီမံကိန်း')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Project Workspace',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text(
                  'Audio, transcript, translation, subtitles, voice '
                  'output and exports grouped per project. Local only.',
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _name,
                        decoration: const InputDecoration(
                          labelText: 'New project name',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        await _store.create(_name.text);
                        _name.clear();
                        if (mounted) setState(() {});
                      },
                      child: const Text('Create'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (!_loaded)
                  FriendlyLoading(
                    label: 'Loading projects… · စီမံကိန်းများ ဖွင့်နေသည်',
                  )
                else if (_store.projects.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No projects yet · စီမံကိန်း မရှိသေးပါ'),
                    ),
                  )
                else
                  for (final p in _store.projects)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.folder_open),
                        title: Text(p.name),
                        subtitle: Text(
                          'Transcript ${p.transcript.length} chars · '
                          'Translation ${p.translation.length} chars · '
                          '${p.exports.length} exports',
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          tooltip: 'Delete project',
                          onPressed: () async {
                            await _store.delete(p.id);
                            if (mounted) setState(() {});
                          },
                        ),
                      ),
                    ),
                const SizedBox(height: 24),
                Text(
                  'Export presets',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                for (final preset in ExportPreset.values)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.ios_share),
                    title: Text(preset.label),
                    trailing: Chip(label: Text(preset.format.toUpperCase())),
                  ),
                const SizedBox(height: 16),
                Text(
                  'Diagnostics · စစ်ဆေးရန်',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: SelectableText(_diagnostics),
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.copy),
                    label: const Text('Copy diagnostics'),
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: _diagnostics)),
                  ),
                ),
                const SizedBox(height: 8),
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Model benchmark: RTF is measured from real runs '
                      '(elapsed ÷ audio length) in Batch/Transcribe '
                      'status — no invented speed, RAM or GPU numbers. '
                      'Recovery: project/draft JSON is saved atomically '
                      '(.tmp + rename), so a crash cannot corrupt it.',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
