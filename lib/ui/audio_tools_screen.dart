/// Audio Tools workspace (v0.10.0): trim, merge, split by time,
/// waveform, volume, speed, silence removal, normalize, convert
/// WAV/MP3/FLAC/OGG/M4A — all through bundled/system FFmpeg with
/// encoder availability shown honestly per format.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'app_ui.dart';

import '../core/asr_service.dart';
import '../core/audio_tools.dart';
import '../core/friendly_error.dart';
import 'asr_widgets.dart';
import 'package:path_provider/path_provider.dart';

class _Op {
  const _Op(this.id, this.label, this.icon, {this.multi = false});
  final String id;
  final String label;
  final IconData icon;
  final bool multi;
}

const List<_Op> _ops = [
  _Op('trim', 'Trim · ဖြတ်', Icons.content_cut),
  _Op('merge', 'Merge · ပေါင်း', Icons.merge, multi: true),
  _Op('split', 'Split · ခွဲ', Icons.call_split),
  _Op('volume', 'Volume · အသံတိုး/လျှော့', Icons.volume_up),
  _Op('speed', 'Speed · အမြန်နှုန်း', Icons.speed),
  _Op('silence', 'Silence remove', Icons.volume_off),
  _Op('normalize', 'Normalize', Icons.equalizer),
  _Op('convert', 'Convert · format ပြောင်း', Icons.swap_horiz),
];

class AudioToolsScreen extends StatefulWidget {
  const AudioToolsScreen({super.key, required this.asrService});
  final AsrService asrService;

  @override
  State<AudioToolsScreen> createState() => _AudioToolsScreenState();
}

class _AudioToolsScreenState extends State<AudioToolsScreen> {
  late final AudioToolsService _service = AudioToolsService(widget.asrService);
  _Op _op = _ops.first;
  List<String> _inputs = [];
  List<double> _peaks = [];
  Set<String> _encoders = {};
  String _format = 'wav';
  double _startSec = 0;
  double _endSec = 0; // 0 = to end
  double _volumeDb = 0;
  double _speed = 1;
  double _splitSec = 60;
  bool _busy = false;
  String _status = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _service.availableEncoders().then((e) {
      if (mounted) setState(() => _encoders = e);
    });
  }

  Future<void> _pick() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [...audioExtensions, ...videoExtensions],
      allowMultiple: _op.multi,
    );
    final paths =
        picked?.files.map((f) => f.path).whereType<String>().toList() ?? [];
    if (paths.isEmpty) return;
    setState(() {
      _inputs = paths;
      _peaks = [];
      _error = null;
      _status = '';
    });
    try {
      final peaks = await _service.waveformPeaks(paths.first);
      if (mounted) setState(() => _peaks = peaks);
    } catch (e) {
      if (mounted) setState(() => _error = 'Waveform: ${friendlyError(e)}');
    }
  }

  String get _baseName => _inputs.isEmpty
      ? 'audio'
      : _inputs.first
            .split(Platform.pathSeparator)
            .last
            .replaceAll(RegExp(r'\.[^.]+$'), '');

  Future<void> _run() async {
    if (_inputs.isEmpty || _busy) return;
    if (_op.multi && _inputs.length < 2) {
      setState(() => _error = 'Merge needs at least 2 files.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Working…';
    });
    try {
      final String output;
      var saveAfter = false;
      if (_op.id == 'split') {
        final dir = await FilePicker.getDirectoryPath(
          dialogTitle: 'Folder for split parts',
        );
        if (dir == null) {
          setState(() => _status = '');
          return;
        }
        output = '$dir/$_baseName-part-%03d.$_format';
      } else {
        // Android saveFile needs bytes: generate to temp first.
        final tmp = await getTemporaryDirectory();
        output =
            '${tmp.path}/mm_speech_${_baseName}_${_op.id}_'
            '${DateTime.now().millisecondsSinceEpoch}.$_format';
        saveAfter = true;
      }
      final encoder = await _service.run(
        operation: _op.id,
        inputs: _inputs,
        output: output,
        startMs: (_startSec * 1000).round(),
        endMs: (_endSec * 1000).round(),
        value: switch (_op.id) {
          'volume' => _volumeDb,
          'speed' => _speed,
          'split' => _splitSec,
          _ => 0,
        },
      );
      var savedTo = output;
      if (saveAfter) {
        savedTo =
            await exportBytesFile(
              dialogTitle: 'Save audio',
              fileName: '${_baseName}_${_op.id}.$_format',
              bytes: await File(output).readAsBytes(),
              extensions: [_format],
            ) ??
            '';
        if (savedTo.isEmpty) {
          if (mounted) setState(() => _status = '');
          return;
        }
      }
      if (mounted) {
        setState(() => _status = 'Done ($encoder): $savedTo');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = friendlyError(e);
          _status = '';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged, {
    String Function(double)? fmt,
  }) {
    return Row(
      children: [
        SizedBox(width: 150, child: Text(label)),
        Expanded(
          child: Slider(value: value, min: min, max: max, onChanged: onChanged),
        ),
        SizedBox(
          width: 70,
          child: Text(fmt?.call(value) ?? value.toStringAsFixed(1)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Audio Tools · အသံကိရိယာ')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final op in _ops)
                      ChoiceChip(
                        avatar: Icon(op.icon, size: 18),
                        label: Text(op.label),
                        selected: _op.id == op.id,
                        onSelected: (_) => setState(() {
                          _op = op;
                          if (!op.multi && _inputs.length > 1) {
                            _inputs = [_inputs.first];
                          }
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: _pick,
                      icon: const Icon(Icons.folder_open),
                      label: Text(_op.multi ? 'Pick files (2+)' : 'Pick file'),
                    ),
                    Text(
                      _inputs.isEmpty
                          ? 'No file picked'
                          : _inputs
                                .map(
                                  (p) => p.split(Platform.pathSeparator).last,
                                )
                                .join(', '),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Card(
                  child: SizedBox(
                    height: 110,
                    child: _peaks.isEmpty
                        ? const Center(child: Text('Waveform · အသံလှိုင်း'))
                        : CustomPaint(
                            painter: _WaveformPainter(
                              _peaks,
                              theme.colorScheme.primary,
                            ),
                            size: Size.infinite,
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                if (_op.id == 'trim') ...[
                  _slider('Start', _startSec, 0, 3600, (v) {
                    setState(() => _startSec = v);
                  }, fmt: formatSeconds),
                  _slider(
                    'End (0 = end)',
                    _endSec,
                    0,
                    3600,
                    (v) {
                      setState(() => _endSec = v);
                    },
                    fmt: (v) => v == 0 ? 'end' : formatSeconds(v),
                  ),
                ],
                if (_op.id == 'volume')
                  _slider(
                    'Volume dB',
                    _volumeDb,
                    -24,
                    24,
                    (v) {
                      setState(() => _volumeDb = v);
                    },
                    fmt: (v) => '${v.toStringAsFixed(0)} dB',
                  ),
                if (_op.id == 'speed')
                  _slider('Speed', _speed, 0.25, 4, (v) {
                    setState(() => _speed = v);
                  }, fmt: (v) => '${v.toStringAsFixed(2)}×'),
                if (_op.id == 'split')
                  _slider('Seconds / part', _splitSec, 5, 1800, (v) {
                    setState(() => _splitSec = v);
                  }, fmt: (v) => '${v.round()}s'),
                const SizedBox(height: 8),
                Text('Output format', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final f in audioFormats)
                      ChoiceChip(
                        label: Text(
                          formatAvailable(f, _encoders)
                              ? f.label
                              : '${f.label} (encoder missing)',
                        ),
                        selected: _format == f.ext,
                        onSelected: formatAvailable(f, _encoders)
                            ? (_) => setState(() => _format = f.ext)
                            : null,
                      ),
                  ],
                ),
                if (_encoders.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'FFmpeg not found yet — formats enable when the '
                      'bundled/system FFmpeg is located.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _busy || _inputs.isEmpty ? null : _run,
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: FriendlySpinner(size: 18),
                        )
                      : const Icon(Icons.play_arrow),
                  label: Text('Run ${_op.label}'),
                ),
                if (_status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_status),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      _error!,
                      style: TextStyle(color: theme.colorScheme.error),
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

class _WaveformPainter extends CustomPainter {
  _WaveformPainter(this.peaks, this.color);
  final List<double> peaks;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = math.max(1, size.width / peaks.length * 0.6);
    final mid = size.height / 2;
    for (var i = 0; i < peaks.length; i++) {
      final x = (i + 0.5) * size.width / peaks.length;
      final h = math.max(1.0, peaks[i] * (size.height - 8));
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2), paint);
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) => old.peaks != peaks;
}
