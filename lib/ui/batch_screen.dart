/// Batch Transcription (v0.10.0): queue many audio/video files,
/// per-file status/progress, cancel, retry failed, export TXT/SRT
/// per file. Sequential on purpose — on-device models are heavy.
library;

import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'app_ui.dart';

import '../core/asr_service.dart';
import '../core/batch_transcribe.dart';
import '../core/history_store.dart';
import 'asr_widgets.dart';

class BatchScreen extends StatefulWidget {
  const BatchScreen({
    super.key,
    required this.asrService,
    required this.historyStore,
  });
  final AsrService asrService;
  final HistoryStore historyStore;

  @override
  State<BatchScreen> createState() => _BatchScreenState();
}

class _BatchScreenState extends State<BatchScreen> {
  String _language = 'my';
  WhisperModel _whisperModel = WhisperModel.base;
  late BatchQueue _queue;

  @override
  void initState() {
    super.initState();
    _queue = BatchQueue(
      runner: asrBatchRunner(
        widget.asrService,
        _language,
        whisperModel: _whisperModel,
      ),
    );
    _queue.addListener(_onChanged);
    widget.asrService.modelManager.addListener(_onChanged);
    widget.asrService.loadWhisperModel().then((model) {
      if (!mounted || model == _whisperModel) return;
      setState(() => _whisperModel = model);
      _replaceQueue();
    });
  }

  /// Rebuild the queue with the current language/model runner,
  /// keeping queued items.
  void _replaceQueue() {
    final items = List<BatchItem>.of(_queue.items);
    _queue.removeListener(_onChanged);
    _queue.cancelAll();
    _queue.dispose();
    _queue = BatchQueue(
      runner: asrBatchRunner(
        widget.asrService,
        _language,
        whisperModel: _whisperModel,
      ),
    )..items.addAll(items);
    _queue.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.asrService.modelManager.removeListener(_onChanged);
    _queue.removeListener(_onChanged);
    _queue.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _pick() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [...audioExtensions, ...videoExtensions],
      allowMultiple: true,
    );
    final paths = picked?.files.map((f) => f.path).whereType<String>() ?? [];
    _queue.addFiles(paths);
  }

  Future<void> _export(BatchItem item, String format) async {
    final content = batchExportText(item, format);
    if (content.trim().isEmpty) return;
    final path = await exportBytesFile(
      dialogTitle: 'Save ${format.toUpperCase()}',
      fileName: '${item.baseName}.$format',
      bytes: utf8.encode(content),
      extensions: [format],
    );
    if (path == null) return;
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Saved: $path')));
    }
  }

  Future<void> _saveHistory(BatchItem item) async {
    final r = item.result;
    if (r == null) return;
    await widget.historyStore.add(
      kind: 'transcribe',
      title: item.name,
      text: r.text,
      segments: r.segments,
      durationMs: r.durationMs,
    );
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Saved to history')));
    }
  }

  IconData _icon(BatchStatus s) => switch (s) {
    BatchStatus.queued => Icons.schedule,
    BatchStatus.running => Icons.sync,
    BatchStatus.done => Icons.check_circle,
    BatchStatus.failed => Icons.error_outline,
    BatchStatus.cancelled => Icons.cancel_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Batch · ဖိုင်အများကြီး စာထုတ်')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Queue audio/video files; they transcribe one by one '
                  'on-device. Cancel applies before the next file/stage '
                  '(a running native transcription cannot be interrupted).',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final (code, label) in transcribeLanguages)
                      ChoiceChip(
                        label: Text(label),
                        selected: _language == code,
                        onSelected: _queue.running
                            ? null
                            : (_) => setState(() {
                                _language = code;
                                _replaceQueue();
                              }),
                      ),
                  ],
                ),
                if (_language != 'my') ...[
                  const SizedBox(height: 12),
                  WhisperModelPicker(
                    value: _whisperModel,
                    enabled: !_queue.running,
                    onChanged: (model) {
                      if (model == _whisperModel) return;
                      showSwitchingProgress<void>(
                        context,
                        title: 'Switching model · မော်ဒယ်ပြောင်းနေသည်',
                        subtitle: 'Whisper ${model.label}',
                        icon: Icons.model_training_outlined,
                        task: () async {
                          if (mounted) {
                            setState(() {
                              _whisperModel = model;
                              _replaceQueue();
                            });
                          }
                          await widget.asrService.saveWhisperModel(model);
                        },
                      );
                    },
                  ),
                  if (!widget.asrService.whisperInstalledFor(
                    _whisperModel,
                  )) ...[
                    const SizedBox(height: 12),
                    PackGatePanel(
                      title: 'Other-language model not installed',
                      body:
                          'Batch transcription in this language runs '
                          'Whisper ${_whisperModel.label} on this device '
                          '(${(widget.asrService.whisperMissingSizeBytesFor(_whisperModel) / (1000 * 1000)).toStringAsFixed(1)} MB '
                          'still to download, then fully offline).',
                      packs: widget.asrService.whisperPacksFor(_whisperModel),
                      modelManager: widget.asrService.modelManager,
                    ),
                  ],
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _pick,
                      icon: const Icon(Icons.library_add),
                      label: const Text('Add files'),
                    ),
                    FilledButton.icon(
                      onPressed: _queue.running || _queue.items.isEmpty
                          ? null
                          : _queue.run,
                      icon: const Icon(Icons.play_arrow),
                      label: Text(
                        'Start (${_queue.doneCount}/${_queue.items.length} done)',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _queue.failedCount == 0
                          ? null
                          : () {
                              _queue.retryFailed();
                              _queue.run();
                            },
                      icon: const Icon(Icons.replay),
                      label: Text('Retry failed (${_queue.failedCount})'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _queue.items.isEmpty ? null : _queue.cancelAll,
                      icon: const Icon(Icons.stop_circle_outlined),
                      label: const Text('Cancel all'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_queue.items.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'No files yet — Add files to build the queue.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                for (final item in _queue.items)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(_icon(item.status)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  item.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall,
                                ),
                              ),
                              Text(item.status.name),
                            ],
                          ),
                          const SizedBox(height: 6),
                          FriendlyLinearProgress(
                            value: item.status == BatchStatus.running
                                ? item.progress
                                : item.progress,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            item.error ?? item.stage,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: item.error != null
                                  ? theme.colorScheme.error
                                  : null,
                            ),
                          ),
                          if (item.result != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                item.result!.text,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          Wrap(
                            spacing: 4,
                            children: [
                              TextButton(
                                onPressed: item.result == null
                                    ? null
                                    : () => _export(item, 'txt'),
                                child: const Text('TXT'),
                              ),
                              TextButton(
                                onPressed: item.result == null
                                    ? null
                                    : () => _export(item, 'srt'),
                                child: const Text('SRT'),
                              ),
                              TextButton(
                                onPressed: item.result == null
                                    ? null
                                    : () => _saveHistory(item),
                                child: const Text('History'),
                              ),
                              if (item.status == BatchStatus.failed ||
                                  item.status == BatchStatus.cancelled)
                                TextButton(
                                  onPressed: () => _queue.retry(item),
                                  child: const Text('Retry'),
                                ),
                              if (item.status == BatchStatus.queued ||
                                  item.status == BatchStatus.running)
                                TextButton(
                                  onPressed: () => _queue.cancel(item),
                                  child: const Text('Cancel'),
                                ),
                              if (item.status != BatchStatus.running)
                                TextButton(
                                  onPressed: () => _queue.remove(item),
                                  child: const Text('Remove'),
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
        ),
      ),
    );
  }
}
