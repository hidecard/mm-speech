import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/history_store.dart';
import '../core/zawgyi_converter.dart';
import 'asr_widgets.dart' show exportTextFile;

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

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  void _convert() {
    final input = _inputController.text;
    final detected = detectEncoding(input);
    var output = switch (_direction) {
      _Direction.zawgyiToUnicode => zawgyiToUnicode(input),
      _Direction.unicodeToZawgyi => unicodeToZawgyi(input),
      // Auto: Zawgyi → Unicode; mixed text normalized token by token;
      // already-Unicode stays Unicode (cleanup only).
      _Direction.auto =>
        detected == MyanmarEncoding.zawgyi
            ? zawgyiToUnicode(input)
            : normalizeMixedToUnicode(input),
    };
    if (_cleanup) output = cleanupText(output);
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
            const Divider(),
            Row(
              children: [
                Text('Output · ရလဒ်', style: theme.textTheme.titleMedium),
                const Spacer(),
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
              ],
            ),
          ],
        ),
      ),
    );
  }
}
