import 'package:flutter/material.dart';

import '../core/model_catalog.dart';
import '../core/model_manager.dart';
import '../core/rust_bridge.dart';

class ModelsScreen extends StatefulWidget {
  const ModelsScreen({super.key, required this.modelManager});

  final ModelManager modelManager;

  @override
  State<ModelsScreen> createState() => _ModelsScreenState();
}

class _ModelsScreenState extends State<ModelsScreen> {
  int _storageBytes = 0;
  bool _storageScanRunning = false;
  bool _storageScanQueued = false;

  @override
  void initState() {
    super.initState();
    widget.modelManager.addListener(_onChanged);
    widget.modelManager
        .refresh()
        .catchError((_) {})
        .then((_) => _refreshStorage());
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

  /// Storage accounting must never take the screen down (v0.3.0 phone
  /// crash: a vanishing `.part` file threw out of here into the error
  /// boundary). Coalesce the per-progress-chunk notifications into at
  /// most one running scan + one queued re-scan, and swallow scan
  /// errors keeping the last known total.
  Future<void> _refreshStorage() async {
    if (_storageScanRunning) {
      _storageScanQueued = true;
      return;
    }
    _storageScanRunning = true;
    try {
      do {
        _storageScanQueued = false;
        try {
          final bytes = await widget.modelManager.storageUsageBytes();
          if (mounted) setState(() => _storageBytes = bytes);
        } catch (_) {
          // Keep last known total; next change re-scans.
        }
      } while (_storageScanQueued && mounted);
    } finally {
      _storageScanRunning = false;
    }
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
            const SizedBox(height: 4),
            Text(
              rustCoreStatusLabel,
              style: Theme.of(context).textTheme.bodySmall,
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
