import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/history_store.dart';
import '../core/model_catalog.dart';
import '../core/model_manager.dart';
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
  });

  final TtsService ttsService;
  final ModelManager modelManager;
  final HistoryStore historyStore;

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
  }

  @override
  void dispose() {
    _textController.dispose();
    _player?.dispose();
    super.dispose();
  }

  Future<void> _synthesize() async {
    final voice = _voice;
    final text = _textController.text.trim();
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
                    labelText: 'Burmese text · မြန်မာစာ',
                    hintText: 'ဒီမှာ စာရိုက်ပါ…',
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
