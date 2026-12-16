import 'package:flutter/material.dart';

import '../core/model_catalog.dart';
import '../core/model_manager.dart';

class ModelsScreen extends StatefulWidget {
  const ModelsScreen({super.key, required this.modelManager});

  final ModelManager modelManager;

  @override
  State<ModelsScreen> createState() => _ModelsScreenState();
}

class _ModelsScreenState extends State<ModelsScreen> {
  int _storageBytes = 0;

  @override
  void initState() {
    super.initState();
    widget.modelManager.addListener(_onChanged);
    widget.modelManager.refresh().then((_) => _refreshStorage());
  }

  @override
  void dispose() {
    widget.modelManager.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
    _refreshStorage();
  }

  Future<void> _refreshStorage() async {
    final bytes = await widget.modelManager.storageUsageBytes();
    if (mounted) setState(() => _storageBytes = bytes);
  }

  String _stateLabel(ModelPack pack) {
    final manager = widget.modelManager;
    switch (manager.stateOf(pack)) {
      case ModelState.installed:
        return 'Installed';
      case ModelState.downloading:
        return 'Downloading ${(manager.progressOf(pack) * 100).toStringAsFixed(0)}%';
      case ModelState.verifying:
        return 'Verifying checksum…';
      case ModelState.failed:
        return manager.errorOf(pack) ?? 'Failed';
      case ModelState.notInstalled:
        return pack.installable
            ? 'Not installed'
            : 'Not hosted yet — download opens when models-v1 is published';
    }
  }

  @override
  Widget build(BuildContext context) {
    final manager = widget.modelManager;
    return Scaffold(
      appBar: AppBar(title: const Text('Models · မော်ဒယ်များ')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Model packs download once, verify by SHA-256, then work '
              'fully offline. Storage used: '
              '${(_storageBytes / (1024 * 1024)).toStringAsFixed(1)} MB',
            ),
            const SizedBox(height: 12),
            for (final pack in manager.catalog)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pack.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(pack.purpose),
                      const SizedBox(height: 4),
                      Text(
                        '${pack.sizeLabel} · ${pack.license} · '
                        '${pack.attribution}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      if (manager.stateOf(pack) == ModelState.downloading ||
                          manager.stateOf(pack) == ModelState.verifying)
                        LinearProgressIndicator(
                          value: manager.stateOf(pack) == ModelState.verifying
                              ? null
                              : manager.progressOf(pack),
                        ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(child: Text(_stateLabel(pack))),
                          if (manager.stateOf(pack) == ModelState.downloading)
                            TextButton(
                              onPressed: () => manager.cancel(pack),
                              child: const Text('Cancel'),
                            ),
                          if (manager.stateOf(pack) == ModelState.installed)
                            TextButton(
                              onPressed: () => manager.delete(pack),
                              child: const Text('Delete'),
                            ),
                          if (manager.stateOf(pack) != ModelState.installed &&
                              manager.stateOf(pack) != ModelState.downloading)
                            FilledButton(
                              onPressed: pack.installable
                                  ? () => manager.install(pack)
                                  : null,
                              child: const Text('Download'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
