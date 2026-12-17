import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/history_store.dart';
import '../core/zawgyi_converter.dart';
import 'asr_widgets.dart' show exportTextFile;
import '../core/friendly_error.dart';

enum _Direction { auto, zawgyiToUnicode, unicodeToZawgyi }

/// Convert: Zawgyi ⇄ Unicode with auto-detection, mixed-encoding
/// normalization and light cleanup. Pure Dart, fully offline, no
/// model download needed.
class ConvertScreen extends StatefulWidget {
  const ConvertScreen({super.key, required this.historyStore});

  final HistoryStore historyStore;

  @override
  State<ConvertScreen> createState() => _ConvertScreenState();
}

class _ConvertScreenState extends State<ConvertScreen> {
  final _inputController = TextEditingController();
  _Direction _direction = _Direction.auto;
  bool _cleanup = true;
  String _output = '';
  MyanmarEncoding _detected = MyanmarEncoding.none;
  bool _compare = false;
  List<BatchConversionResult> _batch = const [];

  ConversionReport get _report =>
      analyzeConversion(_inputController.text, _output);

  String _convertText(String input) {
    final detected = detectEncoding(input);
    var output = switch (_direction) {
      _Direction.zawgyiToUnicode => zawgyiToUnicode(input),
      _Direction.unicodeToZawgyi => unicodeToZawgyi(input),
      _Direction.auto =>
        detected == MyanmarEncoding.zawgyi
            ? zawgyiToUnicode(input)
            : normalizeMixedToUnicode(input),
    };
    if (_cleanup) output = cleanupText(output);
    return output;
  }

  Future<void> _importFiles() async {
    final picked = await FilePicker.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: ['txt', 'md'],
    );
    if (picked == null) return;
    final results = <BatchConversionResult>[];
    for (final file in picked.files) {
      final name = file.name;
      try {
        final bytes =
            file.bytes ??
            (file.path != null ? await File(file.path!).readAsBytes() : null);
        if (bytes == null) throw const FormatException('Cannot read file');
        final input = utf8.decode(bytes);
        final output = _convertText(input);
        results.add(
          BatchConversionResult(
            name: name,
            input: input,
            output: output,
            report: analyzeConversion(input, output),
          ),
        );
      } catch (e) {
        results.add(
          BatchConversionResult(
            name: name,
            input: '',
            output: '',
            report: analyzeConversion('', ''),
            error: friendlyError(e),
          ),
        );
      }
    }
    if (mounted) setState(() => _batch = results);
  }

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  void _convert() {
    final input = _inputController.text;
    final detected = detectEncoding(input);
    final output = _convertText(input);
    setState(() {
      _detected = detected;
      _output = output;
    });
  }

  void _swap() {
    if (_output.isEmpty) return;
    setState(() {
      _inputController.text = _output;
      _direction = switch (_direction) {
        _Direction.zawgyiToUnicode => _Direction.unicodeToZawgyi,
        _Direction.unicodeToZawgyi => _Direction.zawgyiToUnicode,
        _Direction.auto => _Direction.auto,
      };
    });
    _convert();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    setState(() => _inputController.text = text);
    _convert();
  }

  Future<void> _saveHistory() async {
    if (_output.isEmpty) return;
    await widget.historyStore.add(
      kind: 'convert',
      title: _output.split('\n').first,
      text: _output,
      segments: const [],
      durationMs: 0,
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
      appBar: AppBar(title: const Text('Convert · Zawgyi ⇄ Unicode')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Paste Burmese text — encoding is detected automatically. '
              'Fully offline, no model needed.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            SegmentedButton<_Direction>(
              segments: const [
                ButtonSegment(
                  value: _Direction.auto,
                  icon: Icon(Icons.auto_fix_high),
                  label: Text('Auto'),
                ),
                ButtonSegment(
                  value: _Direction.zawgyiToUnicode,
                  label: Text('To Unicode'),
                ),
                ButtonSegment(
                  value: _Direction.unicodeToZawgyi,
                  label: Text('To Zawgyi'),
                ),
              ],
              selected: {_direction},
              onSelectionChanged: (selection) {
                setState(() => _direction = selection.first);
                _convert();
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _inputController,
              minLines: 5,
              maxLines: 10,
              decoration: const InputDecoration(
                labelText: 'Input · ထည့်ရန်',
                hintText: 'ဒီမှာ စာထည့်ပါ…',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => _convert(),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(
                  avatar: const Icon(Icons.search, size: 18),
                  label: Text('Detected: ${_detected.label}'),
                ),
                Text(
                  '${_inputController.text.length} chars',
                  style: theme.textTheme.bodySmall,
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.content_paste),
                  label: const Text('Paste · ကူးထည့်'),
                  onPressed: _paste,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.clear),
                  label: const Text('Clear'),
                  onPressed: () {
                    setState(() {
                      _inputController.clear();
                      _output = '';
                      _detected = MyanmarEncoding.none;
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Clean up spacing · နေရာလွတ် ရှင်း'),
              subtitle: const Text(
                'Collapse extra spaces and blank lines in the output',
              ),
              value: _cleanup,
              onChanged: (value) {
                setState(() => _cleanup = value);
                _convert();
              },
            ),
            if (_inputController.text.isNotEmpty) ...[
              _highlight(context),
              const SizedBox(height: 8),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.assessment_outlined),
                  title: const Text('Conversion report'),
                  subtitle: Text(
                    '${_report.summary}\n'
                    '${_report.myanmarChars} Myanmar chars of '
                    '${_report.totalChars} · output ${_report.outputChars} chars'
                    '${_report.isMixed ? ' · mixed encoding' : ''}',
                  ),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Before / after compare'),
                value: _compare,
                onChanged: (v) => setState(() => _compare = v),
              ),
              if (_compare) _compareView(context),
            ],
            const Divider(),
            Row(
              children: [
                // Expanded+ellipsis, not Spacer: at large system
                // text on a 360 phone the two labels together are
                // wider than the row and overflowed.
                Expanded(
                  child: Text(
                    'Output · ရလဒ်',
                    style: theme.textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${_output.length} chars',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 120),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: theme.colorScheme.outline),
                borderRadius: BorderRadius.circular(8),
                color: theme.colorScheme.surfaceContainerLowest,
              ),
              child: _output.isEmpty
                  ? Text(
                      'Converted text appears here…',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    )
                  : SelectableText(_output),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy · ကူးယူ'),
                  onPressed: _output.isEmpty
                      ? null
                      : () async {
                          await Clipboard.setData(ClipboardData(text: _output));
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Copied to clipboard'),
                              ),
                            );
                          }
                        },
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.swap_vert),
                  label: const Text('Swap · လှန်'),
                  onPressed: _output.isEmpty ? null : _swap,
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.save),
                  label: const Text('Save to history'),
                  onPressed: _output.isEmpty ? null : _saveHistory,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.download),
                  label: const Text('Export TXT'),
                  onPressed: _output.isEmpty
                      ? null
                      : () async {
                          final path = await exportTextFile(
                            dialogTitle: 'Export converted text',
                            fileName: 'mm-speech-convert.txt',
                            content: _output,
                            extensions: ['txt'],
                          );
                          if (path != null && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Saved to $path')),
                            );
                          }
                        },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Import files (batch)'),
                  onPressed: _importFiles,
                ),
              ],
            ),
            if (_batch.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Batch results (${_batch.length} files)',
                style: theme.textTheme.titleMedium,
              ),
              for (final r in _batch)
                Card(
                  child: ListTile(
                    leading: Icon(
                      r.error != null
                          ? Icons.error_outline
                          : Icons.description_outlined,
                    ),
                    title: Text(r.name),
                    subtitle: Text(
                      r.error != null ? 'Failed: ${r.error}' : r.report.summary,
                    ),
                    trailing: r.error != null
                        ? null
                        : Wrap(
                            children: [
                              IconButton(
                                icon: const Icon(Icons.copy),
                                tooltip: 'Copy converted ${r.name}',
                                onPressed: () => Clipboard.setData(
                                  ClipboardData(text: r.output),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.download),
                                tooltip: 'Export converted ${r.name}',
                                onPressed: () => exportTextFile(
                                  dialogTitle: 'Export ${r.name}',
                                  fileName: r.name.replaceAll(
                                    RegExp(r'\.(txt|md)$'),
                                    '-converted.txt',
                                  ),
                                  content: r.output,
                                  extensions: ['txt'],
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              OutlinedButton.icon(
                icon: const Icon(Icons.download),
                label: const Text('Export all converted (one TXT)'),
                onPressed: () => exportTextFile(
                  dialogTitle: 'Export batch conversions',
                  fileName: 'mm-speech-convert-batch.txt',
                  content: _batch
                      .where((r) => r.error == null)
                      .map((r) => '===== ${r.name} =====\n${r.output}')
                      .join('\n\n'),
                  extensions: ['txt'],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _highlight(BuildContext context) {
    final theme = Theme.of(context);
    Color bg(MyanmarEncoding e) => switch (e) {
      MyanmarEncoding.zawgyi => theme.colorScheme.errorContainer,
      MyanmarEncoding.unicode => theme.colorScheme.primaryContainer,
      MyanmarEncoding.unknown => theme.colorScheme.surfaceContainerHighest,
      MyanmarEncoding.none => Colors.transparent,
    };
    final lines = lineEncodings(_inputController.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          children: [
            Chip(
              label: const Text('Zawgyi line'),
              backgroundColor: bg(MyanmarEncoding.zawgyi),
              visualDensity: VisualDensity.compact,
            ),
            Chip(
              label: const Text('Unicode line'),
              backgroundColor: bg(MyanmarEncoding.unicode),
              visualDensity: VisualDensity.compact,
            ),
            Chip(
              label: const Text('Not sure'),
              backgroundColor: bg(MyanmarEncoding.unknown),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(color: theme.colorScheme.outline),
            borderRadius: BorderRadius.circular(8),
          ),
          child: SelectableText.rich(
            TextSpan(
              children: [
                for (var i = 0; i < lines.length; i++)
                  TextSpan(
                    text: lines[i].line + (i < lines.length - 1 ? '\n' : ''),
                    style: TextStyle(backgroundColor: bg(lines[i].encoding)),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _compareView(BuildContext context) {
    final theme = Theme.of(context);
    Widget pane(String title, String text) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 100),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.outline),
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(text),
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 900
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                pane('Before', _inputController.text),
                const SizedBox(width: 16),
                pane('After', _output),
              ],
            )
          : Column(
              children: [
                Row(children: [pane('Before', _inputController.text)]),
                const SizedBox(height: 12),
                Row(children: [pane('After', _output)]),
              ],
            ),
    );
  }
}
