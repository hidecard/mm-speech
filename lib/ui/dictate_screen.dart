/// Dictate: mic → Burmese text. Chunked pseudo-live: PCM16 16 kHz
/// stream is cut into ~8 s pieces (at the quietest recent point) and
/// each piece is transcribed as it completes, so text appears while
/// speaking. Honest states only — permission denied, model missing
/// and engine errors are shown, never papered over.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:record/record.dart';

import '../core/asr_service.dart';
import '../core/history_store.dart';
import '../core/model_manager.dart';
import 'asr_widgets.dart';

class DictateScreen extends StatefulWidget {
  const DictateScreen({
    super.key,
    required this.asrService,
    required this.modelManager,
    required this.historyStore,
  });

  final AsrService asrService;
  final ModelManager modelManager;
  final HistoryStore historyStore;

  @override
  State<DictateScreen> createState() => _DictateScreenState();
}

class _DictateScreenState extends State<DictateScreen> {
  static const int _sampleRate = 16000;
  static const int _chunkSeconds = 8;

  // Lazy: constructing AudioRecorder touches the platform channel,
  // which must not happen in the model-gate state or in tests.
  AudioRecorder? _recorder;
  AudioRecorder get _rec => _recorder ??= AudioRecorder();
  final TextEditingController _textController = TextEditingController();
  StreamSubscription<Uint8List>? _subscription;
  Timer? _timer;

  bool _recording = false;
  bool _transcribing = false;
  int _elapsedSeconds = 0;
  double _level = 0;
  String? _error;
  final List<double> _pending = [];
  final List<HistorySegment> _segments = [];
  int _transcribedMs = 0;
  Future<void> _queue = Future.value();

  @override
  void initState() {
    super.initState();
    _textController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _subscription?.cancel();
    _recorder?.dispose();
    _textController.dispose();
    super.dispose();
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
      final stream = await _rec.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: _sampleRate,
          numChannels: 1,
        ),
      );
      _pending.clear();
      setState(() {
        _recording = true;
        _elapsedSeconds = 0;
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _elapsedSeconds++);
      });
      _subscription = stream.listen(
        _onAudio,
        onError: (Object e) {
          if (mounted) setState(() => _error = 'Microphone error: $e');
        },
      );
    } catch (e) {
      setState(() => _error = 'Cannot start microphone: $e');
    }
  }

  void _onAudio(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    var peak = 0.0;
    for (var i = 0; i + 1 < bytes.length; i += 2) {
      final sample = data.getInt16(i, Endian.little) / 32768.0;
      _pending.add(sample);
      peak = math.max(peak, sample.abs());
    }
    if (mounted) setState(() => _level = peak);
    if (_pending.length >= _sampleRate * _chunkSeconds) {
      _flushChunk(final_: false);
    }
  }

  /// Cut a chunk at the quietest point in the last 2 s so words are
  /// not sliced mid-syllable, then transcribe it in order.
  void _flushChunk({required bool final_}) {
    if (_pending.isEmpty) return;
    var cut = _pending.length;
    if (!final_ && _pending.length > _sampleRate * 2) {
      final windowStart = _pending.length - _sampleRate * 2;
      var bestEnergy = double.infinity;
      // 50 ms energy windows over the last 2 seconds.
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
    final offsetMs = _transcribedMs;
    _transcribedMs += (chunk.length * 1000) ~/ _sampleRate;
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
      if (result.text.isNotEmpty) {
        final current = _textController.text;
        _textController.text = current.isEmpty
            ? result.text
            : '$current ${result.text}';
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
      if (mounted) setState(() => _error = 'Transcription failed: $e');
    } finally {
      if (mounted) setState(() => _transcribing = false);
    }
  }

  Future<void> _stop() async {
    _timer?.cancel();
    await _subscription?.cancel();
    _subscription = null;
    try {
      await _recorder?.stop();
    } catch (_) {
      // Stream already ended; pending audio still transcribes below.
    }
    if (mounted) {
      setState(() {
        _recording = false;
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
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    'Speak Burmese — text appears chunk by chunk, '
                    'fully offline. Edit freely; the model emits no '
                    'punctuation, so treat this as a draft.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: Column(
                      children: [
                        FilledButton.icon(
                          icon: Icon(_recording ? Icons.stop : Icons.mic),
                          label: Text(
                            _recording
                                ? 'Stop · ရပ်မယ် (${formatMs(_elapsedSeconds * 1000)})'
                                : 'Start dictating · စပြောမယ်',
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 16,
                            ),
                          ),
                          onPressed: _recording ? _stop : _start,
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: 220,
                          child: LinearProgressIndicator(
                            value: _recording ? _level.clamp(0, 1) : 0,
                            minHeight: 6,
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (_transcribing)
                          const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 8),
                              Text('Transcribing chunk…'),
                            ],
                          ),
                      ],
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 16),
                  TextField(
                    controller: _textController,
                    minLines: 6,
                    maxLines: 14,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      hintText: 'ဒီမှာ စာထွက်လာမယ်…',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TranscriptActions(
                    text: _textController.text,
                    onSaveHistory: _saveHistory,
                    extraActions: [
                      TextButton.icon(
                        icon: const Icon(Icons.clear),
                        label: const Text('Clear'),
                        onPressed: () => setState(() {
                          _textController.clear();
                          _segments.clear();
                          _transcribedMs = 0;
                        }),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}
