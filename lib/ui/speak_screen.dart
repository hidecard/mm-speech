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
import '../core/tts_project.dart';
import '../core/tts_service.dart';
import 'asr_widgets.dart' show formatMs;
import 'models_screen.dart';
import '../core/friendly_error.dart';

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
  double _volume = 1.0;
  double _pauseMs = 200;
  double _pitch = 0;
  List<TtsSegmentResult> _segments = [];
  late final VoicePrefsStore _voicePrefs;
  late final TtsProjectStore _projects;
  String? _projectId;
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
    _voicePrefs = VoicePrefsStore(
      file: File('${widget.ttsService.workDir.path}/voice_prefs.json'),
    );
    _projects = TtsProjectStore(
      file: File('${widget.ttsService.workDir.path}/tts_projects.json'),
    );
    _voicePrefs.addListener(_onDictionaryChanged);
    _voicePrefs.load();
    _projects.load();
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
    _voicePrefs.removeListener(_onDictionaryChanged);
    _voicePrefs.dispose();
    _projects.dispose();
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
        volume: _volume,
        pauseMs: _pauseMs.round(),
        pitchSemitones: _pitch,
        onSegments: (segs) => _segments = segs,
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
      await _voicePrefs.markRecent(voice.id);
      await player.play(DeviceFileSource(result.wavFile.path));
      if (mounted) await _showDoneDialog(result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = null;
        _error = e.toString().contains('cancelled')
            ? 'Cancelled · ရပ်လိုက်ပြီ'
            : friendlyError(e);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Completion dialog (Smith request: dialog, not only bottom status).
  Future<void> _showDoneDialog(TtsResult result) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: const Icon(Icons.check_circle_outline),
      title: const Text('Done · ပြီးပြီ'),
      content: Text(
        'Audio ready · ${formatMs(result.durationMs)}\n'
        'အသံထုတ်ပြီးပြီ၊ နားထောင်နေပါတယ်။',
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(dialogContext).pop();
            _exportWav();
          },
          child: const Text('Export WAV'),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(dialogContext).pop();
            _togglePlay();
          },
          child: const Text('Play / Pause'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Close · ပိတ်မယ်'),
        ),
      ],
    ),
  );

  /// Voice comparison: same sentence in every installed voice,
  /// played sequentially (honest: only installed voices).
  Future<void> _compareVoices() async {
    if (_busy) return;
    final installed = widget.ttsService.voices
        .where(widget.ttsService.voiceInstalled)
        .toList();
    if (installed.isEmpty) {
      setState(
        () => _error = 'No voice downloaded yet · Models မှာ download ပါ',
      );
      return;
    }
    for (final v in installed) {
      if (!mounted) return;
      setState(() {
        _voice = v;
        _status = 'Comparing: ${v.name}';
      });
      await _previewVoice(v);
      // Wait roughly for playback of the short preview.
      await Future<void>.delayed(const Duration(seconds: 3));
    }
    if (mounted) setState(() => _status = null);
  }

  Future<void> _previewVoice(ModelPack v) async {
    if (_busy || !widget.ttsService.voiceInstalled(v)) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Preview · အသံစမ်း…';
    });
    try {
      final seg = await widget.ttsService.synthesizeSegment(
        voice: v,
        text: 'မင်္ဂလာပါ။ ကျွန်တော် အသံစမ်းနေပါတယ်။',
        speed: _speed,
        volume: _volume,
        pitchSemitones: _pitch,
      );
      await _voicePrefs.markRecent(v.id);
      if (mounted) setState(() => _status = null);
      await player.play(DeviceFileSource(seg.wavFile.path));
    } catch (e) {
      if (mounted) {
        setState(() {
          _status = null;
          _error = friendlyError(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _regenerateSegment(int i) async {
    final voice = _voice;
    if (voice == null || _busy || i >= _segments.length) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Regenerating segment ${i + 1}…';
    });
    try {
      final seg = await widget.ttsService.synthesizeSegment(
        voice: voice,
        text: _segments[i].text,
        speed: _speed,
        volume: _volume,
        pitchSemitones: _pitch,
      );
      final segs = [..._segments]..[i] = seg;
      final result = await widget.ttsService.concatenateSegments(
        segs,
        pauseMs: _pauseMs.round(),
      );
      if (!mounted) return;
      setState(() {
        _segments = segs;
        _result = result;
        _status = 'Done · ${formatMs(result.durationMs)}';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _status = null;
          _error = friendlyError(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveProject() async {
    final voice = _voice;
    if (voice == null) return;
    final text = _textController.text.trim();
    final id = _projectId ?? 'tts-${DateTime.now().millisecondsSinceEpoch}';
    _projectId = id;
    await _projects.save(
      TtsProject(
        id: id,
        title: text.length > 40 ? '${text.substring(0, 40)}…' : text,
        text: text,
        voiceId: voice.id,
        speed: _speed,
        volume: _volume,
        pauseMs: _pauseMs.round(),
        pitchSemitones: _pitch,
        mode: _mode.name,
        segments: [
          for (final s in _segments)
            TtsSegmentData(
              text: s.text,
              wavPath: s.wavFile.path,
              durationMs: s.durationMs,
            ),
        ],
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Project saved · စီမံကိန်း သိမ်းပြီ')),
      );
    }
  }

  Future<void> _openProjects() async {
    await _projects.load();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('TTS Projects · စီမံကိန်းများ'),
        content: SizedBox(
          width: double.maxFinite,
          child: _projects.projects.isEmpty
              ? const Text('No projects yet · မရှိသေးပါ')
              : ListView(
                  shrinkWrap: true,
                  children: [
                    for (final proj in _projects.projects)
                      ListTile(
                        title: Text(
                          proj.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text('${proj.segments.length} segments'),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete),
                          onPressed: () async {
                            await _projects.delete(proj.id);
                            if (context.mounted) Navigator.of(context).pop();
                          },
                        ),
                        onTap: () {
                          Navigator.of(context).pop();
                          setState(() {
                            _projectId = proj.id;
                            _textController.text = proj.text;
                            _speed = proj.speed;
                            _volume = proj.volume;
                            _pauseMs = proj.pauseMs.toDouble();
                            _pitch = proj.pitchSemitones;
                            _mode = PronunciationMode.values.firstWhere(
                              (m) => m.name == proj.mode,
                              orElse: () => PronunciationMode.auto,
                            );
                            final v = widget.ttsService.voices.where(
                              (e) => e.id == proj.voiceId,
                            );
                            if (v.isNotEmpty) _voice = v.first;
                            _segments = [
                              for (final s in proj.segments)
                                if (s.wavPath != null)
                                  TtsSegmentResult(
                                    text: s.text,
                                    wavFile: File(s.wavPath!),
                                    durationMs: s.durationMs,
                                  ),
                            ];
                            _result = null;
                          });
                        },
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportMp3() async {
    final result = _result;
    if (result == null) return;
    try {
      final mp3 = await widget.ttsService.convertWavToMp3(result.wavFile);
      final bytes = await mp3.readAsBytes();
      final path = await FilePicker.saveFile(
        dialogTitle: 'Export MP3',
        fileName: 'mm-speech-speak.mp3',
        type: FileType.custom,
        allowedExtensions: const ['mp3'],
        bytes: bytes,
      );
      if (path != null && !Platform.isAndroid && !Platform.isIOS) {
        final f = File(path);
        if (await fileLengthOrZero(f) != bytes.length) {
          await f.writeAsBytes(bytes, flush: true);
        }
      }
      if (mounted && path != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('MP3 exported · သိမ်းပြီးပြီ')),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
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
      if (mounted) {
        setState(() => _error = 'Export failed: ${friendlyError(e)}');
      }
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
                  maxLength: 50000,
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
                      SizedBox(
                        width: MediaQuery.sizeOf(context).width < 600
                            ? MediaQuery.sizeOf(context).width - 32
                            : null,
                        child: Card(
                          margin: EdgeInsets.zero,
                          color: voice?.id == v.id
                              ? theme.colorScheme.primaryContainer
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 4,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.max,
                              children: [
                                Expanded(
                                  child: InkWell(
                                    onTap: _busy
                                        ? null
                                        : () => setState(() => _voice = v),
                                    child: Text(
                                      '${v.name.split('— ').last.split(' (').first}'
                                      '${widget.ttsService.voiceInstalled(v) ? '' : ' · ${v.sizeLabel}'}'
                                      '${_voicePrefs.recent.contains(v.id) ? ' · Recent' : ''}',
                                    ),
                                  ),
                                ),
                                InkWell(
                                  onTap: () => _voicePrefs.toggleFavorite(v.id),
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: Icon(
                                      _voicePrefs.isFavorite(v.id)
                                          ? Icons.star
                                          : Icons.star_border,
                                      size: 20,
                                    ),
                                  ),
                                ),
                                InkWell(
                                  onTap:
                                      (_busy ||
                                          !widget.ttsService.voiceInstalled(v))
                                      ? null
                                      : () => _previewVoice(v),
                                  child: const Padding(
                                    padding: EdgeInsets.all(6),
                                    child: Icon(
                                      Icons.play_circle_outline,
                                      size: 20,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _compareVoices,
                  icon: const Icon(Icons.compare),
                  label: const Text('Compare voices · အသံနှိုင်းယှဉ်'),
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
                Text(
                  'Volume · အသံပမာဏ ${_volume.toStringAsFixed(2)}',
                  style: theme.textTheme.bodySmall,
                ),
                Slider(
                  value: _volume,
                  min: 0,
                  max: 1.5,
                  divisions: 30,
                  onChanged: _busy ? null : (v) => setState(() => _volume = v),
                ),
                Text(
                  'Sentence pause · နားချိန် ${_pauseMs.round()} ms',
                  style: theme.textTheme.bodySmall,
                ),
                Slider(
                  value: _pauseMs,
                  min: 0,
                  max: 2000,
                  divisions: 40,
                  onChanged: _busy ? null : (v) => setState(() => _pauseMs = v),
                ),
                Text(
                  'Pitch · အသံနိမ့်မြင့် ${_pitch.toStringAsFixed(1)} semitones (DSP resample — duration changes too)',
                  style: theme.textTheme.bodySmall,
                ),
                Slider(
                  value: _pitch,
                  min: -6,
                  max: 6,
                  divisions: 24,
                  onChanged: _busy ? null : (v) => setState(() => _pitch = v),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.save),
                      label: const Text('Save Project'),
                      onPressed: _busy ? null : _saveProject,
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.folder_open),
                      label: const Text('Open Project'),
                      onPressed: _busy ? null : _openProjects,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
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
                if (_segments.length > 1) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Segments · အပိုင်းများ (${_segments.length})',
                    style: theme.textTheme.titleSmall,
                  ),
                  for (var i = 0; i < _segments.length; i++)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        _segments[i].text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(formatMs(_segments[i].durationMs)),
                      trailing: IconButton(
                        icon: const Icon(Icons.refresh),
                        tooltip: 'Regenerate segment',
                        onPressed: _busy ? null : () => _regenerateSegment(i),
                      ),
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
                        icon: const Icon(Icons.audiotrack),
                        label: const Text('Export MP3'),
                        onPressed: _exportMp3,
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
