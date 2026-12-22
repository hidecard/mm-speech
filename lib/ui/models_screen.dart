import 'dart:async';
import 'package:flutter/material.dart';

import 'app_ui.dart';
import 'package:flutter/services.dart';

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
  bool _loading = true;
  Timer? _loadingTimer;
  bool _storageScanRunning = false;
  bool _storageScanQueued = false;

  @override
  void initState() {
    super.initState();
    widget.modelManager.addListener(_onChanged);
    _loadingTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted && _loading) setState(() => _loading = false);
    });
    widget.modelManager
        .refresh()
        .catchError((_) {})
        .then((_) {
          if (mounted) setState(() => _loading = false);
          return _refreshStorage();
        })
        // Automatic catalog check (opt-out in the header card). The
        // cached/bundled catalog is already showing; this never
        // blocks the screen and never downloads a pack.
        .then((_) => widget.modelManager.autoCheckModelUpdates())
        .catchError((_) {});
  }

  @override
  void dispose() {
    widget.modelManager.removeListener(_onChanged);
    _loadingTimer?.cancel();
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

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  String _stateLabel(ModelPack pack) {
    final manager = widget.modelManager;
    switch (manager.stateOf(pack)) {
      case ModelState.installed:
        if (manager.updateAvailable(pack)) {
          return 'Installed — update available · အသစ်ရှိသည်';
        }
        if (manager.repairAvailable(pack)) {
          return 'Installed — repair available (catalog checksum '
              'changed) · ပြင်ရန်လိုသည်';
        }
        return 'Installed · တပ်ဆင်ပြီး';
      case ModelState.downloading:
        return 'Downloading ${(manager.progressOf(pack) * 100).toStringAsFixed(0)}% · '
            'ဒေါင်းလုဒ်လုပ်နေသည်';
      case ModelState.verifying:
        return 'Verifying checksum… · စစ်ဆေးနေသည်';
      case ModelState.failed:
        return 'Failed · မအောင်မြင်ပါ';
      case ModelState.notInstalled:
        if (manager.isResumable(pack)) {
          return 'Partial download kept · တစ်စိတ်တစ်ပိုင်း ဒေါင်းလုဒ်ပြီး';
        }
        final incompatible = manager.incompatibilityReason(pack);
        if (incompatible != null) {
          return '$incompatible · အက်ပ်အသစ်လိုသည်';
        }
        return pack.installable
            ? 'Not installed · မတပ်ဆင်ရသေး'
            : 'Not hosted yet — download opens when models-v1 is '
                  'published · မရသေးပါ';
    }
  }

  IconData _stateIcon(ModelPack pack) {
    switch (widget.modelManager.stateOf(pack)) {
      case ModelState.installed:
        return Icons.check_circle;
      case ModelState.downloading:
        return Icons.downloading;
      case ModelState.verifying:
        return Icons.fact_check;
      case ModelState.failed:
        return Icons.error_outline;
      case ModelState.notInstalled:
        return widget.modelManager.isResumable(pack)
            ? Icons.pause_circle_outline
            : Icons.cloud_download_outlined;
    }
  }

  /// Primary action label by state: a kept partial resumes, a failure
  /// retries (which also resumes from any kept partial), anything
  /// else is a fresh download.
  ({String label, IconData icon}) _primaryAction(ModelPack pack) {
    final manager = widget.modelManager;
    if (manager.updateAvailable(pack)) {
      return (label: 'Update · အသစ်တင်', icon: Icons.system_update_alt);
    }
    if (manager.repairAvailable(pack)) {
      return (label: 'Repair · ပြန်ဒေါင်းလုဒ်', icon: Icons.build_outlined);
    }
    if (manager.stateOf(pack) == ModelState.failed) {
      return (label: 'Retry · ပြန်ကြိုးစား', icon: Icons.refresh);
    }
    if (manager.isResumable(pack)) {
      return (label: 'Resume · ဆက်ဒေါင်းလုဒ်', icon: Icons.play_arrow);
    }
    return (label: 'Download · ဒေါင်းလုဒ်', icon: Icons.download);
  }

  Future<void> _copySha256(ModelPack pack) async {
    await Clipboard.setData(ClipboardData(text: pack.sha256));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('SHA-256 copied · ကူးယူပြီး')));
  }

  Widget _detailRow(
    BuildContext context,
    IconData icon,
    String label,
    String value,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '$label: $value',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  Widget _packCard(BuildContext context, ModelPack pack) {
    final manager = widget.modelManager;
    final state = manager.stateOf(pack);
    final partBytes = manager.partBytesOf(pack);
    final showProgress =
        state == ModelState.downloading ||
        state == ModelState.verifying ||
        manager.isResumable(pack) ||
        (state == ModelState.failed && partBytes > 0);
    final error = manager.errorOf(pack);
    final note = manager.noteOf(pack);
    final primary = _primaryAction(pack);
    final canDelete =
        state == ModelState.installed ||
        manager.installedBytesOf(pack) > 0 ||
        partBytes > 0;
    final canVerify =
        state == ModelState.installed || manager.installedBytesOf(pack) > 0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    _stateIcon(pack),
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pack.name,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      StatusPill(
                        label: _stateLabel(pack),
                        icon: _stateIcon(pack),
                        positive: state == ModelState.installed,
                        warning: state == ModelState.failed,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(pack.purpose),
            if (manager.isNewPack(pack) ||
                manager.updateAvailable(pack) ||
                manager.repairAvailable(pack) ||
                !manager.isCompatible(pack)) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  if (manager.isNewPack(pack))
                    const Chip(
                      avatar: Icon(Icons.fiber_new_outlined, size: 16),
                      label: Text('New'),
                      visualDensity: VisualDensity.compact,
                    ),
                  if (manager.updateAvailable(pack))
                    const Chip(
                      avatar: Icon(Icons.system_update_alt, size: 16),
                      label: Text('Update available'),
                      visualDensity: VisualDensity.compact,
                    ),
                  if (manager.repairAvailable(pack))
                    const Chip(
                      avatar: Icon(Icons.build_outlined, size: 16),
                      label: Text('Repair available'),
                      visualDensity: VisualDensity.compact,
                    ),
                  if (!manager.isCompatible(pack))
                    const Chip(
                      avatar: Icon(Icons.upgrade_outlined, size: 16),
                      label: Text('Needs newer app'),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
            if (manager.updateAvailable(pack) || manager.repairAvailable(pack))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Installed v${manager.installedRecordOf(pack)?.version} '
                  '(${_formatBytes(manager.installedRecordOf(pack)?.sizeBytes ?? 0)}) '
                  '→ catalog v${pack.version} (${pack.sizeLabel}). '
                  'The old version keeps working until the new file '
                  'verifies.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            _detailRow(
              context,
              Icons.new_releases_outlined,
              'Version · ဗားရှင်း',
              '${pack.versionLabel} · pack v${pack.version}',
            ),
            _detailRow(
              context,
              Icons.storage_outlined,
              'Size · အရွယ်အစား',
              pack.sizeLabel,
            ),
            _detailRow(
              context,
              Icons.gavel_outlined,
              'License · လိုင်စင်',
              pack.license,
            ),
            _detailRow(
              context,
              Icons.attribution_outlined,
              'Attribution · မူရင်း',
              pack.attribution,
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.fingerprint, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SelectableText(
                      'SHA-256: ${pack.sha256Short}',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy, size: 18),
                    tooltip: 'Copy full SHA-256 · အပြည့်အစုံ ကူးယူ',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _copySha256(pack),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(_stateIcon(pack), size: 18),
                const SizedBox(width: 6),
                Expanded(child: Text(_stateLabel(pack))),
              ],
            ),
            if (partBytes > 0 && state != ModelState.installed)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${_formatBytes(partBytes)} of ${pack.sizeLabel} on '
                  'disk · ဒစ်ခ်ပေါ်တွင် ရှိပြီး',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(note, style: Theme.of(context).textTheme.bodySmall),
              ),
            if (showProgress) ...[
              const SizedBox(height: 8),
              FriendlyLinearProgress(
                value: state == ModelState.verifying
                    ? null
                    : manager.progressOf(pack),
                showPercent: state != ModelState.verifying,
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (state == ModelState.downloading)
                  FilledButton.icon(
                    onPressed: () => manager.cancel(pack),
                    icon: const Icon(Icons.cancel_outlined),
                    label: const Text('Cancel · ပယ်ဖျက်'),
                  ),
                if ((state != ModelState.installed ||
                        manager.updateAvailable(pack) ||
                        manager.repairAvailable(pack)) &&
                    state != ModelState.downloading &&
                    state != ModelState.verifying)
                  FilledButton.icon(
                    onPressed: manager.canInstall(pack)
                        ? () => manager.install(pack)
                        : null,
                    icon: Icon(primary.icon),
                    label: Text(primary.label),
                  ),
                if (canVerify &&
                    state != ModelState.downloading &&
                    state != ModelState.verifying)
                  OutlinedButton.icon(
                    onPressed: () => manager.verifyInstalled(pack),
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('Verify · စစ်ဆေး'),
                  ),
                if (canDelete &&
                    state != ModelState.downloading &&
                    state != ModelState.verifying)
                  TextButton.icon(
                    onPressed: () => manager.delete(pack),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete · ဖျက်'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final manager = widget.modelManager;
    final resumableCount = manager.catalog.where(manager.isResumable).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Models · မော်ဒယ်များ')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            LayoutBuilder(
              builder: (context, c) {
                final cols = c.maxWidth >= 720 ? 4 : 2;
                return GridView.count(
                  crossAxisCount: cols,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: c.maxWidth >= 720 ? 1.45 : 1.15,
                  children: [
                    SummaryBox(
                      icon: Icons.check_circle,
                      value:
                          '${manager.installedCount}/${manager.catalog.length}',
                      label: 'Installed · တပ်ဆင်ပြီး',
                    ),
                    SummaryBox(
                      icon: Icons.storage,
                      value: _formatBytes(_storageBytes),
                      label: 'Storage used · နေရာ',
                    ),
                    SummaryBox(
                      icon: Icons.pause_circle_outline,
                      value: '$resumableCount',
                      label: 'Can resume · ဆက်ဒေါင်းနိုင်',
                    ),
                    const SummaryBox(
                      icon: Icons.cloud_off,
                      value: 'Offline',
                      label: 'After download · ဒေါင်းပြီးရင်',
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.storage),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Storage used: ${_formatBytes(_storageBytes)} · '
                            'အသုံးပြုထားသော နေရာ',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Installed: ${manager.installedCount} of '
                      '${manager.catalog.length} packs'
                      '${resumableCount > 0 ? ' · $resumableCount partial '
                                'download${resumableCount == 1 ? '' : 's'} '
                                'can resume' : ''} · '
                      'တပ်ဆင်ပြီး ${manager.installedCount} ခု',
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Model packs download once, verify by SHA-256, then '
                      'work fully offline. Cancelled or interrupted '
                      'downloads keep their partial file and resume '
                      'where they stopped. · မော်ဒယ်များကို တစ်ကြိမ် '
                      'ဒေါင်းလုဒ်ပြီး အင်တာနက်မလိုဘဲ သုံးနိုင်သည်။',
                    ),
                    const SizedBox(height: 4),
                    Text(
                      rustCoreStatusLabel,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.cloud_sync_outlined, size: 18),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            manager.catalogProvenance.label,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        if (manager.checkingCatalog)
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: FriendlySpinner(size: 18),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          onPressed: manager.checkingCatalog
                              ? null
                              : () => manager.checkForModelUpdates(),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Check for model updates · စစ်ဆေး'),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Check model catalog automatically'),
                      subtitle: const Text(
                        'On opening Models, fetch the model list from '
                        'GitHub. Packs never download by themselves. '
                        'Turn off to stay fully offline here.',
                      ),
                      value: manager.remoteCatalogCheckEnabled,
                      onChanged: (value) =>
                          manager.setRemoteCatalogCheckEnabled(value),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (_loading) ...[
              const SkeletonList(
                count: 1,
                label: 'Checking models… · မော်ဒယ်များ စစ်နေသည်',
              ),
            ],
            LayoutBuilder(
              builder: (context, c) {
                final cols = c.maxWidth >= 1100
                    ? 3
                    : (c.maxWidth >= 720 ? 2 : 1);
                final w = (c.maxWidth - (cols - 1) * 12) / cols;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final pack in manager.catalog)
                      SizedBox(width: w, child: _packCard(context, pack)),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
