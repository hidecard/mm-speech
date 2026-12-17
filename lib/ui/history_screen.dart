/// History: past dictations/transcriptions, stored only on this
/// device (JSON in the app support directory). Open, copy, export
/// SRT/VTT/TXT, delete.
library;

import 'package:flutter/material.dart';

import '../core/asr_service.dart';
import '../core/history_store.dart';
import 'asr_widgets.dart';
import '../core/friendly_error.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({
    super.key,
    required this.historyStore,
    required this.asrService,
  });

  final HistoryStore historyStore;
  final AsrService asrService;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('History · မှတ်တမ်း')),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: historyStore,
          builder: (context, _) {
            final entries = historyStore.entries;
            if (entries.isEmpty) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.history, size: 56),
                      SizedBox(height: 16),
                      Text(
                        'No history yet.\nSaved dictations and '
                        'transcriptions appear here, stored only on '
                        'this device.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: entries.length,
              itemBuilder: (context, index) {
                final entry = entries[index];
                final date = DateTime.fromMillisecondsSinceEpoch(
                  entry.createdAtMs,
                );
                return Card(
                  child: ListTile(
                    leading: Icon(
                      entry.kind == 'dictate'
                          ? Icons.mic
                          : entry.kind == 'speak'
                          ? Icons.record_voice_over
                          : entry.kind == 'convert'
                          ? Icons.swap_horiz
                          : Icons.subtitles,
                    ),
                    title: Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${date.year}-${date.month.toString().padLeft(2, '0')}-'
                      '${date.day.toString().padLeft(2, '0')} '
                      '${date.hour.toString().padLeft(2, '0')}:'
                      '${date.minute.toString().padLeft(2, '0')} · '
                      '${formatMs(entry.durationMs)} · '
                      '${entry.segments.length} segments',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'Delete',
                      onPressed: () => historyStore.delete(entry.id),
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _HistoryDetailScreen(
                          entry: entry,
                          asrService: asrService,
                          historyStore: historyStore,
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _HistoryDetailScreen extends StatelessWidget {
  const _HistoryDetailScreen({
    required this.entry,
    required this.asrService,
    required this.historyStore,
  });

  final HistoryEntry entry;
  final AsrService asrService;
  final HistoryStore historyStore;

  Future<void> _export(BuildContext context, String kind) async {
    try {
      final content = switch (kind) {
        'srt' => await asrService.makeSrt(entry.segments),
        'vtt' => await asrService.makeVtt(entry.segments),
        _ => entry.text,
      };
      if (content.trim().isEmpty) {
        throw StateError('Nothing to export.');
      }
      final saved = await exportTextFile(
        dialogTitle: 'Export ${kind.toUpperCase()}',
        fileName: 'mm-speech-${entry.id}.$kind',
        content: content,
        extensions: [kind],
      );
      if (context.mounted && saved != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Saved $saved')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: ${friendlyError(e)}')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(switch (entry.kind) {
          'dictate' => 'Dictation',
          'speak' => 'Speak',
          'convert' => 'Convert',
          _ => 'Transcription',
        }),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Delete',
            onPressed: () async {
              await historyStore.delete(entry.id);
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SelectableText(entry.text),
            const SizedBox(height: 16),
            TranscriptActions(
              text: entry.text,
              onSaveHistory: () {},
              showSave: false,
              extraActions: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.description),
                  label: const Text('TXT'),
                  onPressed: () => _export(context, 'txt'),
                ),
                if (entry.segments.isNotEmpty) ...[
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.subtitles),
                    label: const Text('SRT'),
                    onPressed: () => _export(context, 'srt'),
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.closed_caption),
                    label: const Text('VTT'),
                    onPressed: () => _export(context, 'vtt'),
                  ),
                ],
              ],
            ),
            if (entry.segments.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(
                'Segments · အပိုင်းများ',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              SegmentList(segments: entry.segments),
            ],
          ],
        ),
      ),
    );
  }
}
