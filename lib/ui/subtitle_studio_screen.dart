/// Subtitle Studio: edit timed segments (text, timing, split/merge,
/// search/replace), dual original/Myanmar view, style presets,
/// timeline, video/style preview and SRT/VTT/ASS/TXT + styled
/// burn-in export with progress/cancel.
library;

import 'dart:io';

import 'package:flutter/material.dart';

import 'app_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../core/asr_service.dart';
import '../core/history_store.dart';
import '../core/subtitle_studio.dart';
import 'asr_widgets.dart';
import '../core/friendly_error.dart';

class SubtitleStudioScreen extends StatefulWidget {
  const SubtitleStudioScreen({
    super.key,
    required this.asrService,
    required this.historyStore,
    this.initialSegments = const [],
    this.myanmarSegments = const [],
    this.videoPath,
    this.title = 'Subtitle Studio',
    this.durationMs = 0,
  });

  final AsrService asrService;
  final HistoryStore historyStore;
  final List<HistorySegment> initialSegments;
  final List<HistorySegment> myanmarSegments;
  final String? videoPath;
  final String title;
  final int durationMs;

  @override
  State<SubtitleStudioScreen> createState() => _SubtitleStudioScreenState();
}

class _SubtitleStudioScreenState extends State<SubtitleStudioScreen> {
  late List<HistorySegment> _segments;
  late List<HistorySegment> _myanmar;
  bool _editMyanmar = false;
  int _selected = 0;
  SubtitleStyle _style = const SubtitleStyle();
  String _preset = 'Default';
  final _searchController = TextEditingController();
  final _replaceController = TextEditingController();
  String _status = '';
  String? _error;
  bool _exporting = false;
  double? _exportProgress;
  BurnInCancel? _cancel;
  VideoPlayerController? _video;
  bool _videoReady = false;

  List<HistorySegment> get _active => _editMyanmar ? _myanmar : _segments;
  set _active(List<HistorySegment> value) {
    if (_editMyanmar) {
      _myanmar = value;
    } else {
      _segments = value;
    }
  }

  bool get _hasDual => _myanmar.isNotEmpty;
  bool get _isVideo =>
      widget.videoPath != null && isVideoPath(widget.videoPath!);

  /// video_player has no official Windows/Linux implementation;
  /// those platforms get the style preview box instead (labelled).
  bool get _videoSupported => Platform.isAndroid || Platform.isMacOS;

  int get _totalMs {
    var end = widget.durationMs;
    for (final s in _active) {
      if (s.endMs > end) end = s.endMs;
    }
    return end;
  }

  @override
  void initState() {
    super.initState();
    _segments = List.of(widget.initialSegments);
    _myanmar = List.of(widget.myanmarSegments);
    _editMyanmar = _myanmar.isNotEmpty;
    if (_isVideo && _videoSupported) {
      _video = VideoPlayerController.file(File(widget.videoPath!))
        ..initialize()
            .then((_) {
              if (mounted) setState(() => _videoReady = true);
            })
            .catchError((Object _) {
              if (mounted) setState(() => _videoReady = false);
            });
    }
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _searchController.dispose();
    _replaceController.dispose();
    _video?.dispose();
    super.dispose();
  }

  void _updateSegment(int index, HistorySegment segment) {
    setState(() {
      final list = List.of(_active);
      list[index] = segment;
      _active = list;
    });
  }

  Future<void> _export(String kind) async {
    final segments = kind.startsWith('dual-')
        ? dualSegments(_segments, _myanmar)
        : _active;
    if (kind.startsWith('dual-')) kind = kind.substring(5);
    if (segments.isEmpty) return;
    final content = switch (kind) {
      'srt' => makeSrtText(segments),
      'vtt' => makeVttText(segments),
      'ass' => makeAssText(segments, _style),
      _ => makeTxtText(segments),
    };
    final base = widget.title.replaceAll(RegExp(r'\.[^.]+$'), '');
    try {
      final saved = await exportTextFile(
        dialogTitle: 'Export ${kind.toUpperCase()}',
        fileName: '$base${_editMyanmar ? '.my' : ''}.$kind',
        content: content,
        extensions: [kind],
      );
      if (mounted && saved != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Saved $saved')));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Export failed: ${friendlyError(e)}');
      }
    }
  }

  Future<void> _burnIn() async {
    final path = widget.videoPath;
    if (path == null || _exporting || _active.isEmpty) return;
    setState(() {
      _exporting = true;
      _exportProgress = null;
      _error = null;
      _status = 'Burning subtitles into video…';
    });
    _cancel = BurnInCancel();
    try {
      final ffmpeg = await widget.asrService.ffmpegPath();
      if (ffmpeg.isEmpty) {
        throw StateError('Burn-in needs FFmpeg; none found on this device.');
      }
      final tmp = await getTemporaryDirectory();
      final srtPath =
          '${tmp.path}/mm_speech_studio_${DateTime.now().millisecondsSinceEpoch}.srt';
      await File(srtPath).writeAsString(makeSrtText(_active), flush: true);
      final base = widget.title.replaceAll(RegExp(r'\.[^.]+$'), '');
      final outputPath =
          '${tmp.path}/mm_speech_studio_'
          '${DateTime.now().millisecondsSinceEpoch}_subtitled.mp4';
      final encoder = await widget.asrService.burnInStyled(
        ffmpeg: ffmpeg,
        inputVideo: path,
        srtPath: srtPath,
        outputVideo: outputPath,
        forceStyle: _style.forceStyle,
        durationMs: _totalMs,
        cancel: _cancel,
        onProgress: (p) {
          if (mounted) setState(() => _exportProgress = p);
        },
      );
      final saved = await exportBytesFile(
        dialogTitle: 'Save video with burned subtitles',
        fileName: '${base}_subtitled.mp4',
        bytes: await File(outputPath).readAsBytes(),
        extensions: const ['mp4'],
      );
      if (mounted) {
        setState(
          () => _status = saved == null
              ? ''
              : 'Burned-in video saved ($encoder): $saved',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Burn-in failed: ${friendlyError(e)}');
      }
    } finally {
      if (mounted) {
        setState(() {
          _exporting = false;
          _exportProgress = null;
        });
      }
    }
  }

  Future<void> _saveHistory() async {
    if (_active.isEmpty) return;
    await widget.historyStore.add(
      kind: 'transcribe',
      title: widget.title,
      text: makeTxtText(_active).replaceAll('\n', ' '),
      segments: _active,
      durationMs: _totalMs,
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
      appBar: AppBar(
        title: const Text('Subtitle Studio · subtitle ပြင်ရန်'),
        actions: [
          IconButton(
            icon: const Icon(Icons.save),
            tooltip: 'Save to history',
            onPressed: _active.isEmpty ? null : _saveHistory,
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            final editor = _editorColumn(context);
            final side = _sideColumn(context);
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1280),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 3, child: editor),
                              const SizedBox(width: 20),
                              Expanded(flex: 2, child: side),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              side,
                              const SizedBox(height: 20),
                              editor,
                            ],
                          ),
                  ),
                ),
                if (_status.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(_status, style: theme.textTheme.bodyMedium),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _editorColumn(BuildContext context) {
    final theme = Theme.of(context);
    final segments = _active;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_hasDual) ...[
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Original')),
              ButtonSegment(value: true, label: Text('Myanmar · မြန်မာ')),
            ],
            selected: {_editMyanmar},
            onSelectionChanged: (s) => setState(() {
              _editMyanmar = s.first;
              _selected = 0;
            }),
          ),
          const SizedBox(height: 12),
        ],
        _timeline(context),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchController,
                decoration: const InputDecoration(
                  labelText: 'Search · ရှာ',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _replaceController,
                decoration: const InputDecoration(
                  labelText: 'Replace with',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: _searchController.text.isEmpty
                  ? null
                  : () {
                      final (updated, count) = replaceInSegments(
                        _active,
                        _searchController.text,
                        _replaceController.text,
                      );
                      setState(() {
                        _active = updated;
                        _status = 'Replaced $count occurrence(s)';
                      });
                    },
              child: const Text('Replace all'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (segments.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No segments yet. Transcribe a file first, then open '
                'Subtitle Studio from the result. '
                'အရင် transcribe လုပ်ပြီးမှ ဒီမှာ ပြင်ပါ။',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          )
        else
          for (var i = 0; i < segments.length; i++) _segmentCard(context, i),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('Add segment'),
          onPressed: () => setState(() {
            final start = segments.isEmpty ? 0 : segments.last.endMs;
            _active = [
              ...segments,
              HistorySegment(startMs: start, endMs: start + 2000, text: ''),
            ];
            _selected = segments.length;
          }),
        ),
      ],
    );
  }

  Widget _timeline(BuildContext context) {
    final theme = Theme.of(context);
    final segments = _active;
    final total = _totalMs;
    if (segments.isEmpty || total <= 0) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Timeline', style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        SizedBox(
          height: 44,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return Stack(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  for (var i = 0; i < segments.length; i++)
                    Positioned(
                      left: width * segments[i].startMs / total,
                      width:
                          (width *
                                  (segments[i].endMs - segments[i].startMs) /
                                  total)
                              .clamp(3, width),
                      top: 6,
                      bottom: 6,
                      child: GestureDetector(
                        onTap: () => setState(() => _selected = i),
                        child: Container(
                          decoration: BoxDecoration(
                            color: i == _selected
                                ? theme.colorScheme.primary
                                : theme.colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: theme.colorScheme.outlineVariant,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '${i + 1}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: i == _selected
                                  ? theme.colorScheme.onPrimary
                                  : theme.colorScheme.onPrimaryContainer,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        Text(
          '0:00 – ${formatMs(total)} · tap a block to select',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _segmentCard(BuildContext context, int i) {
    final theme = Theme.of(context);
    final seg = _active[i];
    final query = _searchController.text;
    final matches = query.isNotEmpty && seg.text.contains(query);
    final dualText = _hasDual
        ? (_editMyanmar
              ? (i < _segments.length ? _segments[i].text : '')
              : (i < _myanmar.length ? _myanmar[i].text : ''))
        : '';
    return Card(
      color: i == _selected ? theme.colorScheme.primaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  '#${i + 1}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (matches) ...[
                  const SizedBox(width: 8),
                  const Icon(Icons.search, size: 16),
                ],
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.call_split),
                  tooltip: 'Split',
                  onPressed: () => setState(() {
                    _active = splitSegment(_active, i);
                  }),
                ),
                IconButton(
                  icon: const Icon(Icons.merge_type),
                  tooltip: 'Merge with next',
                  onPressed: i + 1 >= _active.length
                      ? null
                      : () => setState(() {
                          _active = mergeSegment(_active, i);
                        }),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Delete',
                  onPressed: () => setState(() {
                    _active = [..._active]..removeAt(i);
                    if (_selected >= _active.length && _selected > 0) {
                      _selected--;
                    }
                  }),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: ValueKey('start-$i-${seg.startMs}-$_editMyanmar'),
                    initialValue: formatTimeMs(seg.startMs),
                    decoration: const InputDecoration(
                      labelText: 'Start (mm:ss.mmm)',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onFieldSubmitted: (value) {
                      final ms = parseTimeMs(value);
                      if (ms != null) {
                        _updateSegment(
                          i,
                          HistorySegment(
                            startMs: ms,
                            endMs: seg.endMs < ms ? ms : seg.endMs,
                            text: seg.text,
                          ),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    key: ValueKey('end-$i-${seg.endMs}-$_editMyanmar'),
                    initialValue: formatTimeMs(seg.endMs),
                    decoration: const InputDecoration(
                      labelText: 'End (mm:ss.mmm)',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onFieldSubmitted: (value) {
                      final ms = parseTimeMs(value);
                      if (ms != null) {
                        _updateSegment(
                          i,
                          HistorySegment(
                            startMs: seg.startMs,
                            endMs: ms < seg.startMs ? seg.startMs : ms,
                            text: seg.text,
                          ),
                        );
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey('text-$i-$_editMyanmar-${seg.text.hashCode}'),
              initialValue: seg.text,
              minLines: 1,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: _editMyanmar ? 'Myanmar text' : 'Subtitle text',
                border: const OutlineInputBorder(),
              ),
              onTap: () => setState(() => _selected = i),
              onChanged: (value) {
                final list = List.of(_active);
                list[i] = HistorySegment(
                  startMs: seg.startMs,
                  endMs: seg.endMs,
                  text: value,
                );
                _active = list;
              },
            ),
            if (dualText.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '${_editMyanmar ? 'Original' : 'Myanmar'}: $dualText',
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

  Widget _sideColumn(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _preview(context),
        const SizedBox(height: 16),
        Text('Style · ပုံစံ', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in subtitlePresets.entries)
              ChoiceChip(
                label: Text(entry.key),
                selected: _preset == entry.key,
                onSelected: (_) => setState(() {
                  _preset = entry.key;
                  _style = entry.value;
                }),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text('Font size ${_style.fontSize.round()}'),
        Slider(
          value: _style.fontSize,
          min: 14,
          max: 48,
          divisions: 34,
          onChanged: (v) => setState(() {
            _style = _style.copyWith(fontSize: v);
            _preset = 'Custom';
          }),
        ),
        Text('Background opacity ${(_style.backgroundOpacity * 100).round()}%'),
        Slider(
          value: _style.backgroundOpacity,
          min: 0,
          max: 1,
          divisions: 20,
          onChanged: (v) => setState(() {
            _style = _style.copyWith(backgroundOpacity: v);
            _preset = 'Custom';
          }),
        ),
        const SizedBox(height: 4),
        Text('Text color', style: theme.textTheme.bodySmall),
        _colorRow(
          colors: const [0xFFFFFFFF, 0xFFFFFF00, 0xFF00E5FF, 0xFF69F0AE],
          selected: _style.textColor,
          onPick: (c) => setState(() {
            _style = _style.copyWith(textColor: c);
            _preset = 'Custom';
          }),
        ),
        Text('Background color', style: theme.textTheme.bodySmall),
        _colorRow(
          colors: const [0xFF000000, 0xFF0B5394, 0xFF4A148C, 0xFFB71C1C],
          selected: _style.backgroundColor,
          onPick: (c) => setState(() {
            _style = _style.copyWith(backgroundColor: c);
            _preset = 'Custom';
          }),
        ),
        const SizedBox(height: 8),
        SegmentedButton<SubtitlePosition>(
          segments: const [
            ButtonSegment(
              value: SubtitlePosition.bottom,
              label: Text('Bottom'),
            ),
            ButtonSegment(
              value: SubtitlePosition.middle,
              label: Text('Middle'),
            ),
            ButtonSegment(value: SubtitlePosition.top, label: Text('Top')),
          ],
          selected: {_style.position},
          onSelectionChanged: (s) => setState(() {
            _style = _style.copyWith(position: s.first);
            _preset = 'Custom';
          }),
        ),
        const SizedBox(height: 8),
        SegmentedButton<SubtitleAlignment>(
          segments: const [
            ButtonSegment(value: SubtitleAlignment.left, label: Text('Left')),
            ButtonSegment(
              value: SubtitleAlignment.center,
              label: Text('Center'),
            ),
            ButtonSegment(value: SubtitleAlignment.right, label: Text('Right')),
          ],
          selected: {_style.alignment},
          onSelectionChanged: (s) => setState(() {
            _style = _style.copyWith(alignment: s.first);
            _preset = 'Custom';
          }),
        ),
        SwitchListTile(
          title: const Text('Bold'),
          value: _style.bold,
          onChanged: (v) => setState(() {
            _style = _style.copyWith(bold: v);
            _preset = 'Custom';
          }),
        ),
        Text('Outline ${_style.outlineWidth.round()}'),
        Slider(
          value: _style.outlineWidth,
          min: 0,
          max: 5,
          divisions: 5,
          onChanged: (v) => setState(() {
            _style = _style.copyWith(outlineWidth: v);
            _preset = 'Custom';
          }),
        ),
        Text('Shadow ${_style.shadowDepth.round()}'),
        Slider(
          value: _style.shadowDepth,
          min: 0,
          max: 5,
          divisions: 5,
          onChanged: (v) => setState(() {
            _style = _style.copyWith(shadowDepth: v);
            _preset = 'Custom';
          }),
        ),
        if (validateSegments(_active).isNotEmpty)
          Text(
            'Validation: ${validateSegments(_active).take(3).join('; ')}',
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: 8),
        Text('Export · ထုတ်ရန်', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final kind in ['srt', 'vtt', 'ass', 'txt'])
              FilledButton.tonalIcon(
                icon: const Icon(Icons.download),
                label: Text(kind.toUpperCase()),
                onPressed: _active.isEmpty ? null : () => _export(kind),
              ),
            if (_hasDual)
              for (final kind in ['dual-srt', 'dual-vtt', 'dual-ass'])
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.subtitles),
                  label: Text('Dual ${kind.substring(5).toUpperCase()}'),
                  onPressed: () => _export(kind),
                ),
            for (final kind in <String>[])
              FilledButton.tonalIcon(
                icon: const Icon(Icons.download),
                label: Text(kind.toUpperCase()),
                onPressed: _active.isEmpty ? null : () => _export(kind),
              ),
            if (_isVideo)
              FilledButton.icon(
                icon: const Icon(Icons.movie_creation),
                label: const Text('Burn into video'),
                onPressed: (_active.isEmpty || _exporting) ? null : _burnIn,
              ),
          ],
        ),
        if (_exporting) ...[
          const SizedBox(height: 12),
          FriendlyLinearProgress(value: _exportProgress),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.cancel),
            label: const Text('Cancel export'),
            onPressed: () => _cancel?.cancel(),
          ),
        ],
      ],
    );
  }

  Widget _colorRow({
    required List<int> colors,
    required int selected,
    required void Function(int) onPick,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Wrap(
        spacing: 8,
        children: [
          for (final color in colors)
            GestureDetector(
              onTap: () => onPick(color),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Color(color),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected == color
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.outlineVariant,
                    width: selected == color ? 3 : 1,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _preview(BuildContext context) {
    final theme = Theme.of(context);
    final seg = _active.isEmpty
        ? null
        : _active[_selected.clamp(0, _active.length - 1)];
    final alignment = switch ((_style.position, _style.alignment)) {
      (SubtitlePosition.top, SubtitleAlignment.left) => Alignment.topLeft,
      (SubtitlePosition.top, SubtitleAlignment.center) => Alignment.topCenter,
      (SubtitlePosition.top, SubtitleAlignment.right) => Alignment.topRight,
      (SubtitlePosition.middle, SubtitleAlignment.left) => Alignment.centerLeft,
      (SubtitlePosition.middle, SubtitleAlignment.center) => Alignment.center,
      (SubtitlePosition.middle, SubtitleAlignment.right) =>
        Alignment.centerRight,
      (SubtitlePosition.bottom, SubtitleAlignment.left) => Alignment.bottomLeft,
      (SubtitlePosition.bottom, SubtitleAlignment.center) =>
        Alignment.bottomCenter,
      (SubtitlePosition.bottom, SubtitleAlignment.right) =>
        Alignment.bottomRight,
    };
    final subtitleText = Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Color(
          _style.backgroundColor,
        ).withValues(alpha: _style.backgroundOpacity),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        seg?.text.trim().isNotEmpty == true
            ? seg!.text.trim()
            : 'မြန်မာ subtitle preview',
        textAlign: switch (_style.alignment) {
          SubtitleAlignment.left => TextAlign.left,
          SubtitleAlignment.center => TextAlign.center,
          SubtitleAlignment.right => TextAlign.right,
        },
        style: TextStyle(
          color: Color(_style.textColor),
          fontSize: _style.fontSize * 0.75,
          fontWeight: _style.bold ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Preview · ကြိုကြည့်', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        AspectRatio(
          aspectRatio: 16 / 9,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_videoReady && _video != null)
                  VideoPlayer(_video!)
                else
                  Container(
                    color: Colors.black87,
                    alignment: Alignment.center,
                    child: Icon(
                      _isVideo ? Icons.movie : Icons.subtitles,
                      color: Colors.white54,
                      size: 48,
                    ),
                  ),
                Align(alignment: alignment, child: subtitleText),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (_isVideo && _videoSupported)
          Row(
            children: [
              IconButton(
                icon: Icon(
                  (_video?.value.isPlaying ?? false)
                      ? Icons.pause
                      : Icons.play_arrow,
                ),
                tooltip: 'Play/pause preview',
                onPressed: _videoReady
                    ? () => setState(() {
                        if (_video!.value.isPlaying) {
                          _video!.pause();
                        } else {
                          _video!.play();
                        }
                      })
                    : null,
              ),
              Expanded(
                child: Text(
                  _videoReady
                      ? 'Video preview (selected segment style shown)'
                      : 'Loading video preview…',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          )
        else
          Text(
            _isVideo
                ? 'Style preview only on this platform (no video '
                      'player plugin for Windows/Linux); burn-in '
                      'still uses this style.'
                : 'Style preview — open from a video transcription '
                      'for burn-in.',
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
  }
}
