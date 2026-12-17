import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/custom_dictionary.dart';
import '../core/history_store.dart';
import '../core/model_catalog.dart';
import '../core/model_manager.dart';
import '../core/pronunciation.dart';
import '../core/tts_service.dart';
import 'asr_widgets.dart' show formatMs;
import 'models_screen.dart';

/// Speak: Burmese text → Nara AI voice, fully offline. Voice packs
/// download on demand (173 MB each, only the chosen one); synthesis
/// is chunked with progress + cancel; playback via audioplayers,
/// WAV export via save dialog.
class SpeakScreen extends StatefulWidget {
  const SpeakScreen({
    super.key,
    required this.ttsService,
    required this.modelManager,
    required this.historyStore,
    this.customDictionaryStore,
  });

  final TtsService ttsService;
  final ModelManager modelManager;
  final HistoryStore historyStore;

  /// Optional so existing callers keep working: when omitted, the
  /// store is created in the app support directory
  /// ([TtsService.workDir], the same directory history.json lives in).
  final CustomDictionaryStore? customDictionaryStore;

  @override
  State<SpeakScreen> createState() => _SpeakScreenState();
}

class _SpeakScreenState extends State<SpeakScreen> {
  final _textController = TextEditingController(
    text: 'မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။',
  );
  AudioPlayer? _player;

  AudioPlayer get player {
    final existing = _player;
    if (existing != null) return existing;
    final created = AudioPlayer();
    created.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _playing = false);
    });
    created.onPlayerStateChanged.listen((state) {
      if (mounted) setState(() => _playing = state == PlayerState.playing);
    });
    _player = created;
    return created;
  }

  static const _pronunciation = PronunciationEngine();
  late final CustomDictionaryStore _dictionary;
  late final bool _ownsDictionary;
  PronunciationMode _mode = PronunciationMode.auto;

  ModelPack? _voice;
  double _speed = 1.0;
  bool _busy = false;
  bool _playing = false;
  String? _status;
  String? _error;
  TtsResult? _result;

  @override
  void initState() {
    super.initState();
    final voices = widget.ttsService.voices;
    _voice = voices.isEmpty ? null : voices.first;
    _ownsDictionary = widget.customDictionaryStore == null;
    _dictionary =
        widget.customDictionaryStore ??
        CustomDictionaryStore(
          file: File(
            '${widget.ttsService.workDir.path}/custom_dictionary.json',
          ),
        );
    _dictionary.addListener(_onDictionaryChanged);
    _dictionary.load();
  }

  void _onDictionaryChanged() {
    if (mounted) setState(() {});
  }

  /// What the voice will actually read for the current text/mode.
  PronunciationAnalysis get _analysis => _pronunciation.analyze(
    _textController.text,
    mode: _mode,
    customDictionary: _dictionary.asMap,
  );

  Future<void> _openDictionary() => showDialog<void>(
    context: context,
    builder: (_) => _CustomDictionaryDialog(store: _dictionary),
  );

  @override
  void dispose() {
    _textController.dispose();
    _dictionary.removeListener(_onDictionaryChanged);
    if (_ownsDictionary) _dictionary.dispose();
    _player?.dispose();
    super.dispose();
  }

  Future<void> _synthesize() async {
    final voice = _voice;
    // Synthesize the reading text (English → Myanmar phonetics etc.);
    // the field keeps the original text untouched.
    final text = _analysis.reading.trim();
    if (voice == null || text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Synthesizing… အသံထုတ်နေတယ်';
      _result = null;
    });
    try {
      final result = await widget.ttsService.synthesize(
        voice: voice,
        text: text,
        speed: _speed,
        onProgress: (done, total) {
          if (mounted && total > 1) {
            setState(() => _status = 'Synthesizing $done/$total chunks…');
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _status = 'Done · ${formatMs(result.durationMs)} · ပြီးပြီ';
      });
      await player.play(DeviceFileSource(result.wavFile.path));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = null;
        _error = e.toString().contains('cancelled')
            ? 'Cancelled · ရပ်လိုက်ပြီ'
            : '$e';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _togglePlay() async {
    final result = _result;
    if (result == null) return;
    if (_playing) {
      await player.pause();
    } else {
      await player.play(DeviceFileSource(result.wavFile.path));
    }
  }

  Future<void> _exportWav() async {
    final result = _result;
    if (result == null) return;
    try {
      final bytes = await result.wavFile.readAsBytes();
      final path = await FilePicker.saveFile(
        dialogTitle: 'Export WAV',
        fileName: 'mm-speech-speak.wav',
        type: FileType.custom,
        allowedExtensions: const ['wav'],
        bytes: bytes,
      );
      if (!mounted) return;
      if (path != null && !Platform.isAndroid && !Platform.isIOS) {
        // Desktop save dialogs return a path without writing bytes.
        final file = File(path);
        if (await fileLengthOrZero(file) != bytes.length) {
          await file.writeAsBytes(bytes, flush: true);
        }
      }
      if (mounted && path != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('WAV exported · သိမ်းပြီးပြီ')),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Export failed: $e');
    }
  }

  Future<void> _saveHistory() async {
    final result = _result;
    final voice = _voice;
    if (result == null || voice == null) return;
    await widget.historyStore.add(
      kind: 'speak',
      title: voice.name,
      text: _textController.text.trim(),
      segments: const [],
      durationMs: result.durationMs,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Saved to History · သိမ်းပြီးပြီ')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Speak · စာမှ အသံထုတ်')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.modelManager,
          builder: (context, _) {
            final voices = widget.ttsService.voices;
            final voice = _voice;
            final installed =
                voice != null && widget.ttsService.voiceInstalled(voice);
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  controller: _textController,
                  minLines: 4,
                  maxLines: 10,
                  maxLength: 5000,
                  decoration: const InputDecoration(
                    labelText: 'Text · မြန်မာစာ / English',
                    hintText: 'ဒီမှာ စာရိုက်ပါ… Hello World',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                Text('Voice · အသံ', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final v in voices)
                      ChoiceChip(
                        label: Text(
                          '${v.name.split('— ').last.split(' (').first}'
                          '${widget.ttsService.voiceInstalled(v) ? '' : ' · ${v.sizeLabel}'}',
                        ),
                        selected: voice?.id == v.id,
                        onSelected: _busy
                            ? null
                            : (_) => setState(() => _voice = v),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Icon(Icons.speed, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Speed · အမြန်နှုန်း ${_speed.toStringAsFixed(2)}×',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: _speed,
                  min: 0.5,
                  max: 2.0,
                  divisions: 30,
                  label: '${_speed.toStringAsFixed(2)}×',
                  onChanged: _busy ? null : (v) => setState(() => _speed = v),
                ),
                if (!installed && voice != null) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Voice not installed · အသံ မဒေါင်းရသေး',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${voice.name} is a ${voice.sizeLabel} '
                            'download, then Speak works fully offline. '
                            'Only the voice you pick is downloaded.',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            icon: const Icon(Icons.download),
                            label: const Text('Open Models · မော်ဒယ်များ'),
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => ModelsScreen(
                                  modelManager: widget.modelManager,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                const SizedBox(height: 12),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Pronunciation · အသံထွက်ပုံ',
                      style: theme.textTheme.titleSmall,
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.menu_book, size: 18),
                      label: Text(
                        'Dictionary · အဘိဓာန် (${_dictionary.length})',
                      ),
                      onPressed: _busy ? null : _openDictionary,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mode in PronunciationMode.values)
                      ChoiceChip(
                        label: Text(mode.label),
                        selected: _mode == mode,
                        onSelected: _busy
                            ? null
                            : (_) => setState(() => _mode = mode),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                _ReadingPreview(analysis: _analysis),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        icon: const Icon(Icons.record_voice_over),
                        label: const Text('Speak · အသံထုတ်'),
                        onPressed:
                            (_busy ||
                                !installed ||
                                _textController.text.trim().isEmpty)
                            ? null
                            : _synthesize,
                      ),
                    ),
                    if (_busy) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.stop),
                        label: const Text('Cancel'),
                        onPressed: widget.ttsService.cancel,
                      ),
                    ],
                  ],
                ),
                if (_busy) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
                if (_status != null) ...[
                  const SizedBox(height: 12),
                  Text(_status!, style: theme.textTheme.bodyMedium),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                if (_result != null) ...[
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                        label: Text(_playing ? 'Pause' : 'Play · နားထောင်'),
                        onPressed: _togglePlay,
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.save_alt),
                        label: const Text('Export WAV'),
                        onPressed: _exportWav,
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.history),
                        label: const Text('Save to History'),
                        onPressed: _saveHistory,
                      ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Original vs reading preview: shows exactly what the voice will
/// read, updating live as the text, mode or dictionary changes.
class _ReadingPreview extends StatelessWidget {
  const _ReadingPreview({required this.analysis});

  final PronunciationAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final original = analysis.original.trim();
    final reading = analysis.reading.trim();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Reading Preview · ဖတ်မည့်စာ',
              style: theme.textTheme.titleSmall,
            ),
            if (analysis.changed && original.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Original · မူရင်း', style: theme.textTheme.labelSmall),
              SelectableText(original, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 6),
            if (analysis.changed)
              Text('Reading · အသံထွက်', style: theme.textTheme.labelSmall),
            SelectableText(
              reading.isEmpty ? '—' : reading,
              style: theme.textTheme.bodyLarge,
            ),
            if (analysis.unknownWords.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'Unknown, left as-is · မသိသေးသောစကားလုံး: '
                '${analysis.unknownWords.join(', ')}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Custom dictionary manager: search, add, edit, delete and
/// import/export JSON (via text field + clipboard, no file picker).
class _CustomDictionaryDialog extends StatefulWidget {
  const _CustomDictionaryDialog({required this.store});

  final CustomDictionaryStore store;

  @override
  State<_CustomDictionaryDialog> createState() =>
      _CustomDictionaryDialogState();
}

class _CustomDictionaryDialogState extends State<_CustomDictionaryDialog> {
  final _searchController = TextEditingController();
  final _wordController = TextEditingController();
  final _readingController = TextEditingController();
  String? _editingWord;
  String? _error;

  @override
  void dispose() {
    _searchController.dispose();
    _wordController.dispose();
    _readingController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    try {
      final editing = _editingWord;
      if (editing == null) {
        await widget.store.upsert(
          _wordController.text,
          _readingController.text,
        );
      } else {
        await widget.store.update(
          editing,
          _wordController.text,
          _readingController.text,
        );
      }
      if (!mounted) return;
      setState(() {
        _editingWord = null;
        _error = null;
        _wordController.clear();
        _readingController.clear();
      });
    } on ArgumentError catch (e) {
      setState(() => _error = '${e.message}');
    }
  }

  void _edit(CustomDictionaryEntry entry) {
    setState(() {
      _editingWord = entry.word;
      _error = null;
      _wordController.text = entry.word;
      _readingController.text = entry.reading;
    });
  }

  Future<void> _export() async {
    final json = widget.store.exportJson();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Export JSON · ထုတ်ယူရန်'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(child: SelectableText(json)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.copy),
            label: const Text('Copy · ကူးရန်'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: json));
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _import() async {
    final controller = TextEditingController();
    String? importError;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Import JSON · သွင်းရန်'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  minLines: 4,
                  maxLines: 10,
                  decoration: const InputDecoration(
                    hintText: '{"Hello": "ဟယ်လို"}',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (importError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    importError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton.icon(
              icon: const Icon(Icons.content_paste),
              label: const Text('Paste'),
              onPressed: () async {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                if (data?.text != null) controller.text = data!.text!;
              },
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  final count = await widget.store.importJson(controller.text);
                  if (!context.mounted) return;
                  Navigator.of(context).pop();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Imported $count entries')),
                  );
                } on FormatException catch (e) {
                  setDialogState(() => importError = e.message);
                }
              },
              child: const Text('Import · သွင်းရန်'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Custom Dictionary · စိတ်ကြိုက်အဘိဓာန်'),
      content: SizedBox(
        width: double.maxFinite,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Custom readings override the default dictionary.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _searchController,
                decoration: const InputDecoration(
                  labelText: 'Search · ရှာရန်',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _wordController,
                      decoration: const InputDecoration(
                        labelText: 'English word',
                        hintText: 'Hello',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _readingController,
                      decoration: const InputDecoration(
                        labelText: 'Myanmar reading · အသံထွက်',
                        hintText: 'ဟယ်လို',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _save,
                    child: Text(_editingWord == null ? 'Add' : 'Save'),
                  ),
                  if (_editingWord != null)
                    IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: 'Cancel edit',
                      onPressed: () => setState(() {
                        _editingWord = null;
                        _wordController.clear();
                        _readingController.clear();
                      }),
                    ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
              const SizedBox(height: 8),
              Flexible(
                child: ListenableBuilder(
                  listenable: widget.store,
                  builder: (context, _) {
                    final entries = widget.store.search(_searchController.text);
                    if (entries.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          'No custom entries yet · '
                          'စိတ်ကြိုက်စကားလုံး မရှိသေးပါ',
                        ),
                      );
                    }
                    return ListView.builder(
                      shrinkWrap: true,
                      itemCount: entries.length,
                      itemBuilder: (context, i) {
                        final entry = entries[i];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(entry.word),
                          subtitle: Text(entry.reading),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit, size: 20),
                                tooltip: 'Edit',
                                onPressed: () => _edit(entry),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete, size: 20),
                                tooltip: 'Delete',
                                onPressed: () =>
                                    widget.store.remove(entry.word),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.upload),
          label: const Text('Import'),
          onPressed: _import,
        ),
        TextButton.icon(
          icon: const Icon(Icons.download),
          label: const Text('Export'),
          onPressed: _export,
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done · ပြီးပြီ'),
        ),
      ],
    );
  }
}
