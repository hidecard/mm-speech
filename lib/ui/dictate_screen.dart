/// Live Dictate: mic → Burmese text, pseudo-live. PCM16 16 kHz
/// stream is cut into short chunks (max ~4 s, earlier on a silence
/// gap after speech) and each chunk is transcribed as it completes,
/// so text appears while speaking. Post-processing per chunk:
/// custom-dictionary corrections, spoken punctuation commands
/// (ပုဒ်မ → ။, ကော်မာ → ၊) and conservative auto-punctuation — all
/// toggleable. Honest states only: permission denied, model missing
/// and engine errors are shown, never papered over.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'app_ui.dart';
import 'package:record/record.dart';

import '../core/asr_service.dart';
import '../core/custom_dictionary.dart';
import '../core/dictation_text.dart';
import '../core/history_store.dart';
import '../core/model_manager.dart';
import 'asr_widgets.dart';
import '../core/friendly_error.dart';

class DictateScreen extends StatefulWidget {
  const DictateScreen({
    super.key,
    required this.asrService,
    required this.modelManager,
    required this.historyStore,
    this.customDictionaryStore,
  });

  final AsrService asrService;
  final ModelManager modelManager;
  final HistoryStore historyStore;

  /// Shared with Speak when provided; otherwise the same file in the
  /// app support directory is opened directly.
  final CustomDictionaryStore? customDictionaryStore;

  @override
  State<DictateScreen> createState() => _DictateScreenState();
}

enum _DictateState { idle, recording, paused }

class _DictateScreenState extends State<DictateScreen> {
  static const int _sampleRate = 16000;

  /// Hard chunk cap; silence gaps flush earlier (see [_onAudio]).
  static const int _maxChunkSeconds = 4;
  static const double _silenceRms = 0.012;
  static const int _silenceFlushMs = 700;
  static const int _minSpeechMs = 1200;

  // Lazy: constructing AudioRecorder touches the platform channel,
  // which must not happen in the model-gate state or in tests.
  AudioRecorder? _recorder;
  AudioRecorder get _rec => _recorder ??= AudioRecorder();
  final TextEditingController _textController = TextEditingController();
  StreamSubscription<Uint8List>? _subscription;
  Timer? _timer;

  late final CustomDictionaryStore _dictionary;
  late final bool _ownsDictionary;

  _DictateState _state = _DictateState.idle;
  bool _transcribing = false;
  int _elapsedSeconds = 0;
  double _level = 0;
  String? _error;
  String? _partialNote;

  bool _autoPunctuation = true;
  bool _voiceCommands = true;
  bool _useDictionary = true;

  List<InputDevice> _devices = const [];
  InputDevice? _device;
  bool _devicesLoaded = false;

  final List<double> _pending = [];
  final List<HistorySegment> _segments = [];
  int _transcribedMs = 0;
  int _speechMsInChunk = 0;
  int _silenceMs = 0;
  Future<void> _queue = Future.value();

  bool get _recording => _state == _DictateState.recording;
  bool get _paused => _state == _DictateState.paused;
  bool get _active => _state != _DictateState.idle;

  @override
  void initState() {
    super.initState();
    _ownsDictionary = widget.customDictionaryStore == null;
    _dictionary =
        widget.customDictionaryStore ??
        CustomDictionaryStore(
          file: File('${widget.asrService.appDir.path}/custom_dictionary.json'),
        );
    _dictionary.addListener(_onDictionaryChanged);
    _dictionary.load();
    _textController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  void _onDictionaryChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    _subscription?.cancel();
    _recorder?.dispose();
    _dictionary.removeListener(_onDictionaryChanged);
    if (_ownsDictionary) _dictionary.dispose();
    _textController.dispose();
    super.dispose();
  }

  Future<void> _loadDevices() async {
    if (_devicesLoaded) return;
    _devicesLoaded = true;
    try {
      if (!await _rec.hasPermission()) return;
      final devices = await _rec.listInputDevices();
      if (mounted) setState(() => _devices = devices);
    } catch (_) {
      // Platform without device listing: default mic only, said so
      // in the UI when the list stays empty.
    }
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      if (!await _rec.hasPermission()) {
        setState(
          () => _error =
              'Microphone permission denied. Allow microphone access '
              'in system settings to dictate.',
        );
        return;
      }
      await _loadDevices();
      final stream = await _rec.startStream(
        RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: _sampleRate,
          numChannels: 1,
          device: _device,
          noiseSuppress: true,
          echoCancel: true,
          autoGain: true,
        ),
      );
      _pending.clear();
      _speechMsInChunk = 0;
      _silenceMs = 0;
      setState(() {
        _state = _DictateState.recording;
        _elapsedSeconds = 0;
      });
      _startTimer();
      _subscription = stream.listen(
        _onAudio,
        onError: (Object e) {
          if (mounted) {
            setState(() => _error = 'Microphone error: ${friendlyError(e)}');
          }
        },
      );
    } catch (e) {
      setState(() => _error = 'Cannot start microphone: ${friendlyError(e)}');
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _recording) setState(() => _elapsedSeconds++);
    });
  }

  Future<void> _pause() async {
    try {
      await _rec.pause();
    } catch (_) {
      // Some platforms cannot pause a stream; flushing what we have
      // and stopping the timer still gives an honest pause of text.
    }
    _flushChunk(final_: true);
    if (mounted) {
      setState(() {
        _state = _DictateState.paused;
        _level = 0;
      });
    }
  }

  Future<void> _resume() async {
    try {
      await _rec.resume();
      if (mounted) setState(() => _state = _DictateState.recording);
    } catch (e) {
      // Resume unsupported after pause on this platform: restart
      // the stream, keeping text/timer.
      final elapsed = _elapsedSeconds;
      await _stopStreamOnly();
      await _start();
      if (mounted) setState(() => _elapsedSeconds = elapsed);
    }
  }

  void _onAudio(Uint8List bytes) {
    if (!_recording) return;
    final data = ByteData.sublistView(bytes);
    var peak = 0.0;
    var sumSquares = 0.0;
    var count = 0;
    for (var i = 0; i + 1 < bytes.length; i += 2) {
      final sample = data.getInt16(i, Endian.little) / 32768.0;
      _pending.add(sample);
      peak = math.max(peak, sample.abs());
      sumSquares += sample * sample;
      count++;
    }
    if (count == 0) return;
    final rms = math.sqrt(sumSquares / count);
    final frameMs = (count * 1000) ~/ _sampleRate;
    if (rms >= _silenceRms) {
      _speechMsInChunk += frameMs;
      _silenceMs = 0;
    } else {
      _silenceMs += frameMs;
    }
    if (mounted) {
      // Smooth the level so the bar does not jitter per frame.
      setState(() => _level = math.max(peak, _level * 0.7));
    }
    final chunkMs = (_pending.length * 1000) ~/ _sampleRate;
    final silenceFlush =
        _speechMsInChunk >= _minSpeechMs && _silenceMs >= _silenceFlushMs;
    if (chunkMs >= _maxChunkSeconds * 1000 || silenceFlush) {
      _flushChunk(final_: false);
    }
  }

  /// Cut a chunk at the quietest point in the last 1 s (when the
  /// chunk is long enough) so words are not sliced mid-syllable,
  /// then transcribe it in order.
  void _flushChunk({required bool final_}) {
    if (_pending.isEmpty) return;
    // Pure-silence tail: nothing to transcribe.
    if (_speechMsInChunk == 0 && !final_) {
      _pending.clear();
      _silenceMs = 0;
      return;
    }
    var cut = _pending.length;
    if (!final_ && _pending.length > _sampleRate) {
      final windowStart = _pending.length - _sampleRate;
      var bestEnergy = double.infinity;
      for (var i = windowStart; i + 800 <= _pending.length; i += 400) {
        var energy = 0.0;
        for (var j = i; j < i + 800; j++) {
          energy += _pending[j] * _pending[j];
        }
        if (energy < bestEnergy) {
          bestEnergy = energy;
          cut = i + 400;
        }
      }
    }
    final chunk = _pending.sublist(0, cut);
    _pending.removeRange(0, cut);
    _speechMsInChunk = 0;
    _silenceMs = 0;
    final offsetMs = _transcribedMs;
    _transcribedMs += (chunk.length * 1000) ~/ _sampleRate;
    if (mounted) {
      setState(() => _partialNote = 'Listening… chunk sent for text');
    }
    _queue = _queue.then((_) => _transcribeChunk(chunk, offsetMs));
  }

  Future<void> _transcribeChunk(List<double> chunk, int offsetMs) async {
    if (mounted) setState(() => _transcribing = true);
    try {
      final result = await widget.asrService.transcribeSamples(
        chunk,
        _sampleRate,
      );
      if (!mounted) return;
      final processed = processDictationChunk(
        result.text,
        corrections: _useDictionary ? _dictionary.correctionsMap : const {},
        voiceCommands: _voiceCommands,
        autoPunctuation: _autoPunctuation,
      );
      if (processed.isNotEmpty) {
        _textController.text = joinDictationText(
          _textController.text,
          processed,
        );
        _textController.selection = TextSelection.collapsed(
          offset: _textController.text.length,
        );
        _segments.addAll(
          result.segments.map(
            (s) => HistorySegment(
              startMs: s.startMs + offsetMs,
              endMs: s.endMs + offsetMs,
              text: s.text,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Transcription failed: ${friendlyError(e)}');
      }
    } finally {
      if (mounted) {
        setState(() {
          _transcribing = false;
          _partialNote = null;
        });
      }
    }
  }

  Future<void> _stopStreamOnly() async {
    _timer?.cancel();
    await _subscription?.cancel();
    _subscription = null;
    try {
      await _recorder?.stop();
    } catch (_) {
      // Stream already ended.
    }
  }

  Future<void> _stop() async {
    await _stopStreamOnly();
    if (mounted) {
      setState(() {
        _state = _DictateState.idle;
        _level = 0;
      });
    }
    _flushChunk(final_: true);
  }

  Future<void> _saveHistory() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    await widget.historyStore.add(
      kind: 'dictate',
      title: text.length > 60 ? '${text.substring(0, 60)}…' : text,
      text: text,
      segments: List.of(_segments),
      durationMs: _transcribedMs,
    );
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Saved to history')));
    }
  }

  Future<void> _exportTxt() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    final path = await exportTextFile(
      dialogTitle: 'Export dictation TXT',
      fileName: 'dictation.txt',
      content: text,
      extensions: const ['txt'],
    );
    if (path != null && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Exported: $path')));
    }
  }

  Future<void> _openCorrections() => showDialog<void>(
    context: context,
    builder: (_) => _CorrectionsDialog(store: _dictionary),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Dictate · အသံပြော စာထွက်')),
      body: SafeArea(
        child: !widget.asrService.modelInstalled
            ? ModelGatePanel(
                asrService: widget.asrService,
                modelManager: widget.modelManager,
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 720;
                  final controls = _controls(theme);
                  final editor = _editor(theme);
                  return ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1100),
                          child: wide
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(flex: 2, child: controls),
                                    const SizedBox(width: 24),
                                    Expanded(flex: 3, child: editor),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    controls,
                                    const SizedBox(height: 16),
                                    editor,
                                  ],
                                ),
                        ),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }

  Widget _controls(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Speak Burmese — text appears live, chunk by chunk, fully '
          'offline. Say ပုဒ်မ for ။ and ကော်မာ for ၊ when voice '
          'commands are on. Edit freely.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (!_active)
              FilledButton.icon(
                icon: const Icon(Icons.mic),
                label: const Text('Start · စပြောမယ်'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                ),
                onPressed: _start,
              ),
            if (_recording)
              FilledButton.tonalIcon(
                icon: const Icon(Icons.pause),
                label: const Text('Pause · ခနနား'),
                onPressed: _pause,
              ),
            if (_paused)
              FilledButton.icon(
                icon: const Icon(Icons.play_arrow),
                label: const Text('Resume · ဆက်ပြော'),
                onPressed: _resume,
              ),
            if (_active)
              FilledButton.icon(
                icon: const Icon(Icons.stop),
                label: const Text('Stop · ရပ်မယ်'),
                onPressed: _stop,
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              _recording
                  ? Icons.fiber_manual_record
                  : _paused
                  ? Icons.pause_circle_outline
                  : Icons.mic_none,
              size: 18,
              color: _recording ? theme.colorScheme.error : null,
            ),
            const SizedBox(width: 6),
            Text(
              formatMs(_elapsedSeconds * 1000),
              style: theme.textTheme.titleMedium,
            ),
            if (_paused) const Text('  (paused)'),
          ],
        ),
        const SizedBox(height: 8),
        FriendlyLinearProgress(
          value: _recording ? _level.clamp(0, 1) : 0,
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
        ),
        const SizedBox(height: 8),
        if (_transcribing || _partialNote != null)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: FriendlySpinner(size: 18),
              ),
              const SizedBox(width: 8),
              Flexible(child: Text(_partialNote ?? 'Transcribing…')),
            ],
          ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
        ],
        const SizedBox(height: 16),
        if (_devices.isNotEmpty)
          DropdownButtonFormField<InputDevice?>(
            initialValue: _device,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Microphone · မိုက်ရွေး',
              border: OutlineInputBorder(),
            ),
            items: [
              const DropdownMenuItem<InputDevice?>(
                value: null,
                child: Text('Default microphone'),
              ),
              for (final d in _devices)
                DropdownMenuItem<InputDevice?>(
                  value: d,
                  child: Text(d.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _active ? null : (v) => setState(() => _device = v),
          )
        else
          Text(
            'Microphone: system default (device list appears after '
            'permission, where the platform supports it).',
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Auto punctuation · ပုဒ်ဖြတ် အလိုအလျောက်'),
          value: _autoPunctuation,
          onChanged: (v) => setState(() => _autoPunctuation = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Voice commands · ပုဒ်မ / ကော်မာ'),
          value: _voiceCommands,
          onChanged: (v) => setState(() => _voiceCommands = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            'Custom dictionary corrections '
            '(${_dictionary.corrections.length})',
          ),
          value: _useDictionary,
          onChanged: (v) => setState(() => _useDictionary = v),
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.menu_book_outlined),
          label: const Text('Dictionary · ကိုယ်ပိုင်စကားလုံး'),
          onPressed: _openCorrections,
        ),
      ],
    );
  }

  Widget _editor(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _textController,
          minLines: 8,
          maxLines: 18,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'ဒီမှာ စာထွက်လာမယ်… (ပြင်လို့ရတယ်)',
            labelText: 'Dictation · စာသား',
          ),
        ),
        const SizedBox(height: 12),
        TranscriptActions(
          text: _textController.text,
          onSaveHistory: _saveHistory,
          extraActions: [
            TextButton.icon(
              icon: const Icon(Icons.file_download_outlined),
              label: const Text('Export TXT'),
              onPressed: _textController.text.trim().isEmpty
                  ? null
                  : _exportTxt,
            ),
            TextButton.icon(
              icon: const Icon(Icons.clear),
              label: const Text('Clear'),
              onPressed: () => setState(() {
                _textController.clear();
                _segments.clear();
                _transcribedMs = 0;
                _elapsedSeconds = 0;
              }),
            ),
          ],
        ),
      ],
    );
  }
}

/// Manage dictation corrections: heard-form → correct word/name.
class _CorrectionsDialog extends StatefulWidget {
  const _CorrectionsDialog({required this.store});

  final CustomDictionaryStore store;

  @override
  State<_CorrectionsDialog> createState() => _CorrectionsDialogState();
}

class _CorrectionsDialogState extends State<_CorrectionsDialog> {
  final _heard = TextEditingController();
  final _correct = TextEditingController();

  @override
  void dispose() {
    _heard.dispose();
    _correct.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_heard.text.trim().isEmpty || _correct.text.trim().isEmpty) return;
    await widget.store.upsertCorrection(_heard.text, _correct.text);
    _heard.clear();
    _correct.clear();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final corrections = widget.store.corrections;
    return AlertDialog(
      title: const Text('Custom dictionary · ကိုယ်ပိုင်စကားလုံး'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Words the model mishears → the correct spelling '
              '(names, tech terms). Applied to every chunk.',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 150,
                  child: TextField(
                    controller: _heard,
                    decoration: const InputDecoration(
                      labelText: 'Heard · ကြားတာ',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const Icon(Icons.arrow_forward, size: 18),
                SizedBox(
                  width: 150,
                  child: TextField(
                    controller: _correct,
                    decoration: const InputDecoration(
                      labelText: 'Correct · အမှန်',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                FilledButton(onPressed: _add, child: const Text('Add')),
              ],
            ),
            const SizedBox(height: 12),
            if (corrections.isEmpty)
              const Text('No corrections yet. e.g. အက်တူသင်း → AtuThin')
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: corrections.length,
                  itemBuilder: (context, i) {
                    final e = corrections[i];
                    return ListTile(
                      dense: true,
                      title: Text('${e.word} → ${e.reading}'),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          await widget.store.removeCorrection(e.word);
                          if (mounted) setState(() {});
                        },
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
