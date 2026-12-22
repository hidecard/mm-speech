/// Shared Dictate/Transcribe widgets: the honest model-not-installed
/// gate and transcript actions (copy / save to history / export).
library;

import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'app_ui.dart';
import 'package:flutter/services.dart';

import '../core/asr_service.dart';
import '../core/history_store.dart';
import '../core/model_catalog.dart';
import '../core/model_manager.dart';
import 'models_screen.dart';

/// Shown instead of the tool when the ASR model packs are missing.
/// Routes to Models; download buttons there are disabled with an
/// explanation until the models-v1 release is published.
class ModelGatePanel extends StatelessWidget {
  const ModelGatePanel({
    super.key,
    required this.asrService,
    required this.modelManager,
  });

  final AsrService asrService;
  final ModelManager modelManager;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.download_for_offline, size: 56),
              const SizedBox(height: 16),
              Text(
                'Burmese speech model not installed',
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Dictate and Transcribe run the freecoco Burmese ASR '
                'model on this device (39.4 MB download, then fully '
                'offline). Download the model packs to continue — '
                'Mm Speech never shows fake transcripts.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                icon: const Icon(Icons.download),
                label: const Text('Open Models · မော်ဒယ်များ'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ModelsScreen(modelManager: modelManager),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Whisper Base/Small picker for other-language transcription.
/// Honest size/quality copy: small is expected to be better but is
/// not measured in Mm Speech yet, and phone speed/memory for the
/// 250 MB pack are unverified. Not used for Burmese.
class WhisperModelPicker extends StatelessWidget {
  const WhisperModelPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final WhisperModel value;
  final ValueChanged<WhisperModel> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Whisper model · မော်ဒယ်အရွယ်အစား',
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final model in WhisperModel.values)
              ChoiceChip(
                label: Text('Whisper ${model.label}'),
                selected: value == model,
                onSelected: enabled ? (_) => onChanged(model) : null,
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(value.note, style: theme.textTheme.bodySmall),
        Text(
          'Other languages only — Burmese always uses freecoco.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// Download rows for a set of model packs (Whisper / SMaLL-100
/// gates): name, size, state, install/cancel/delete. Listens to the
/// manager so progress updates live.
class PackDownloadList extends StatelessWidget {
  const PackDownloadList({
    super.key,
    required this.packs,
    required this.modelManager,
  });

  final List<ModelPack> packs;
  final ModelManager modelManager;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: modelManager,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final pack in packs) _row(context, pack)],
      ),
    );
  }

  Widget _row(BuildContext context, ModelPack pack) {
    final theme = Theme.of(context);
    final state = modelManager.stateOf(pack);
    final error = modelManager.errorOf(pack);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${pack.name} · ${pack.sizeLabel}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              switch (state) {
                ModelState.installed
                    when modelManager.updateAvailable(pack) ||
                        modelManager.repairAvailable(pack) =>
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.system_update_alt, size: 18),
                    label: Text(
                      modelManager.updateAvailable(pack) ? 'Update' : 'Repair',
                    ),
                    onPressed: modelManager.canInstall(pack)
                        ? () => modelManager.install(pack)
                        : null,
                  ),
                ModelState.installed => const Chip(
                  avatar: Icon(Icons.check_circle, size: 16),
                  label: Text('Installed'),
                  visualDensity: VisualDensity.compact,
                ),
                ModelState.downloading ||
                ModelState.verifying => TextButton.icon(
                  icon: const Icon(Icons.cancel, size: 18),
                  label: Text(
                    state == ModelState.verifying
                        ? 'Verifying…'
                        : '${(modelManager.progressOf(pack) * 100).round()}%',
                  ),
                  onPressed: () => modelManager.cancel(pack),
                ),
                _ => FilledButton.tonalIcon(
                  icon: const Icon(Icons.download, size: 18),
                  label: Text(
                    modelManager.isCompatible(pack)
                        ? 'Download'
                        : 'Needs newer app',
                  ),
                  onPressed: modelManager.canInstall(pack)
                      ? () => modelManager.install(pack)
                      : null,
                ),
              },
            ],
          ),
          if (state == ModelState.downloading)
            FriendlyLinearProgress(value: modelManager.progressOf(pack)),
          if (error != null)
            Text(error, style: TextStyle(color: theme.colorScheme.error)),
        ],
      ),
    );
  }
}

/// Gate panel for a pack set that is not installed yet (other-
/// language Whisper, SMaLL-100 translation): honest sizes + inline
/// download, no fake results.
class PackGatePanel extends StatelessWidget {
  const PackGatePanel({
    super.key,
    required this.title,
    required this.body,
    required this.packs,
    required this.modelManager,
  });

  final String title;
  final String body;
  final List<ModelPack> packs;
  final ModelManager modelManager;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.download_for_offline, size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(body, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            PackDownloadList(packs: packs, modelManager: modelManager),
          ],
        ),
      ),
    );
  }
}

String formatMs(int ms) {
  final totalSeconds = ms ~/ 1000;
  final m = totalSeconds ~/ 60;
  final s = totalSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Copy / save-to-history / export-file actions for a transcript.
class TranscriptActions extends StatelessWidget {
  const TranscriptActions({
    super.key,
    required this.text,
    required this.onSaveHistory,
    this.extraActions = const [],
    this.showSave = true,
  });

  final String text;
  final VoidCallback onSaveHistory;
  final List<Widget> extraActions;
  final bool showSave;

  @override
  Widget build(BuildContext context) {
    final enabled = text.trim().isNotEmpty;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.tonalIcon(
          icon: const Icon(Icons.copy),
          label: const Text('Copy · ကူးယူ'),
          onPressed: enabled
              ? () async {
                  await Clipboard.setData(ClipboardData(text: text));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Copied to clipboard')),
                    );
                  }
                }
              : null,
        ),
        if (showSave)
          FilledButton.tonalIcon(
            icon: const Icon(Icons.save),
            label: const Text('Save to history'),
            onPressed: enabled ? onSaveHistory : null,
          ),
        ...extraActions,
      ],
    );
  }
}

/// Save text content via the platform save dialog. Returns the path
/// written, or null when the user cancelled.
Future<String?> exportTextFile({
  required String dialogTitle,
  required String fileName,
  required String content,
  required List<String> extensions,
}) async {
  final path = await FilePicker.saveFile(
    dialogTitle: dialogTitle,
    fileName: fileName,
    type: FileType.custom,
    allowedExtensions: extensions,
    bytes: Uint8List.fromList(utf8.encode(content)),
  );
  if (path == null) return null;
  // On desktop saveFile only picks the path; write the bytes ourselves
  // when the platform did not.
  final file = File(path);
  if (await fileLengthOrZero(file) == 0) {
    await file.writeAsString(content, flush: true);
  }
  return path;
}

/// Save already-generated bytes via the platform save dialog.
/// Android/iOS require [bytes] in saveFile, so generate the file
/// first (temp), then call this — never saveFile for a future path.
Future<String?> exportBytesFile({
  required String dialogTitle,
  required String fileName,
  required List<int> bytes,
  required List<String> extensions,
}) async {
  final data = Uint8List.fromList(bytes);
  final path = await FilePicker.saveFile(
    dialogTitle: dialogTitle,
    fileName: fileName,
    type: FileType.custom,
    allowedExtensions: extensions,
    bytes: data,
  );
  if (path == null) return null;
  if (!Platform.isAndroid && !Platform.isIOS) {
    final file = File(path);
    if (await fileLengthOrZero(file) != data.length) {
      await file.writeAsBytes(data, flush: true);
    }
  }
  return path;
}

/// Timestamped segment list (subtitle preview / history detail).
class SegmentList extends StatelessWidget {
  const SegmentList({super.key, required this.segments});

  final List<HistorySegment> segments;

  @override
  Widget build(BuildContext context) {
    if (segments.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final seg in segments)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 92,
                  child: Text(
                    '${formatMs(seg.startMs)}–${formatMs(seg.endMs)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                Expanded(child: Text(seg.text)),
              ],
            ),
          ),
      ],
    );
  }
}
