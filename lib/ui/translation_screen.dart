import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/custom_dictionary.dart';
import '../core/history_store.dart';
import '../core/translate_service.dart';
import '../core/translation_workspace.dart';
import 'asr_widgets.dart' show exportTextFile;
import '../core/friendly_error.dart';

/// Translation workspace (v0.12): other-language text → Myanmar,
/// side by side, paragraph or sentence mode, glossary protection,
/// per-unit quality flag, history, copy/export. SMaLL-100 is
/// gist-level — labelled honestly, never presented as exact.
class TranslationScreen extends StatefulWidget {
  const TranslationScreen({
    super.key,
    required this.translateService,
    required this.historyStore,
    required this.workDir,
    this.customDictionaryStore,
    this.translateOverride,
  });

  final TranslateService translateService;
  final HistoryStore historyStore;
  final Directory workDir;
  final CustomDictionaryStore? customDictionaryStore;

  /// Test seam: replaces the SMaLL-100 call.
  final Future<String> Function(String)? translateOverride;

  @override
  State<TranslationScreen> createState() => _TranslationScreenState();
}

class _TranslationScreenState extends State<TranslationScreen> {
  final _input = TextEditingController();
  late final CustomDictionaryStore _dictionary;
  TranslationMode _mode = TranslationMode.paragraph;
  bool _protectGlossary = true;
  bool _busy = false;
  String _progress = '';
  List<TranslationUnit> _units = const [];

  bool get _ready =>
      widget.translateOverride != null ||
      widget.translateService.modelInstalled;

  @override
  void initState() {
    super.initState();
    _dictionary =
        widget.customDictionaryStore ??
        CustomDictionaryStore(
          file: File('${widget.workDir.path}/custom_dictionary.json'),
        );
    _dictionary.load();
    _dictionary.addListener(_onChanged);
    widget.historyStore.addListener(_onChanged);
  }

  @override
  void dispose() {
    _dictionary.removeListener(_onChanged);
    if (widget.customDictionaryStore == null) _dictionary.dispose();
    widget.historyStore.removeListener(_onChanged);
    _input.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _translate() async {
    final text = _input.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _progress = '';
    });
    try {
      final units = await translateUnits(
        text,
        mode: _mode,
        translate:
            widget.translateOverride ?? widget.translateService.translate,
        glossary: _protectGlossary ? _dictionary.glossaryMap : const {},
        onProgress: (done, total) {
          if (mounted) setState(() => _progress = '$done / $total');
        },
      );
      if (mounted) setState(() => _units = units);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Translation failed: ${friendlyError(e)}')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = '';
        });
      }
    }
  }

  Future<void> _copy(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$label copied')));
    }
  }

  Future<void> _saveHistory() async {
    if (_units.isEmpty) return;
    await widget.historyStore.add(
      kind: 'translate',
      title: _units.first.source,
      text: myanmarText(_units),
      segments: const [],
      durationMs: 0,
    );
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Saved to history')));
    }
  }

  Future<void> _addGlossary() async {
    final term = TextEditingController();
    final myanmar = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add glossary term'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: term,
              decoration: const InputDecoration(
                labelText: 'Source term (e.g. name, tech word)',
              ),
            ),
            TextField(
              controller: myanmar,
              decoration: const InputDecoration(
                labelText: 'Myanmar form to keep',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (ok == true && term.text.trim().isNotEmpty) {
      try {
        await _dictionary.upsertGlossary(term.text, myanmar.text);
      } on ArgumentError catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(friendlyError(e))));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sizeMb = (widget.translateService.totalSizeBytes / 1000000)
        .toStringAsFixed(0);
    final history = widget.historyStore.entries
        .where((e) => e.kind == 'translate')
        .take(5)
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Translation · မြန်မာသို့ ပြန်')),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Other language → Myanmar, fully on-device. '
                          'Gist-level: check names, numbers and negation.',
                          style: theme.textTheme.bodyMedium,
                        ),
                        if (!_ready) ...[
                          const SizedBox(height: 12),
                          Card(
                            child: ListTile(
                              leading: const Icon(Icons.download_outlined),
                              title: const Text(
                                'Translation model not downloaded',
                              ),
                              subtitle: Text(
                                'Download the SMaLL-100 packs '
                                '(about $sizeMb MB) in Models first.',
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SegmentedButton<TranslationMode>(
                              segments: const [
                                ButtonSegment(
                                  value: TranslationMode.paragraph,
                                  icon: Icon(Icons.view_agenda_outlined),
                                  label: Text('Paragraph'),
                                ),
                                ButtonSegment(
                                  value: TranslationMode.sentence,
                                  icon: Icon(Icons.format_list_bulleted),
                                  label: Text('Sentence'),
                                ),
                              ],
                              selected: {_mode},
                              onSelectionChanged: (s) =>
                                  setState(() => _mode = s.first),
                            ),
                            FilterChip(
                              avatar: const Icon(
                                Icons.shield_outlined,
                                size: 18,
                              ),
                              label: const Text('Protect glossary'),
                              selected: _protectGlossary,
                              onSelected: (v) =>
                                  setState(() => _protectGlossary = v),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _input,
                          minLines: 5,
                          maxLines: 12,
                          decoration: const InputDecoration(
                            labelText: 'Original text',
                            hintText: 'Paste English / other-language text…',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilledButton.icon(
                              icon: const Icon(Icons.translate),
                              label: Text(
                                _busy
                                    ? 'Translating $_progress'
                                    : 'Translate · ပြန်',
                              ),
                              onPressed: _ready && !_busy ? _translate : null,
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.content_paste),
                              label: const Text('Paste'),
                              onPressed: () async {
                                final data = await Clipboard.getData(
                                  Clipboard.kTextPlain,
                                );
                                if (data?.text != null) {
                                  setState(() => _input.text = data!.text!);
                                }
                              },
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.clear),
                              label: const Text('Clear'),
                              onPressed: () => setState(() {
                                _input.clear();
                                _units = const [];
                              }),
                            ),
                          ],
                        ),
                        if (_units.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              // Expanded+ellipsis, not Spacer: same
                              // large-text phone overflow as Convert's
                              // output header row.
                              Expanded(
                                child: Text(
                                  'Original / Myanmar',
                                  style: theme.textTheme.titleMedium,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${_units.where((u) => u.quality == 'check').length}'
                                ' to check',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          for (final unit in _units) ...[
                            _unitCard(context, unit, wide),
                            const SizedBox(height: 8),
                          ],
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                icon: const Icon(Icons.copy),
                                label: const Text('Copy Myanmar'),
                                onPressed: () =>
                                    _copy(myanmarText(_units), 'Myanmar'),
                              ),
                              FilledButton.tonalIcon(
                                icon: const Icon(Icons.copy_all),
                                label: const Text('Copy bilingual'),
                                onPressed: () =>
                                    _copy(bilingualText(_units), 'Bilingual'),
                              ),
                              FilledButton.tonalIcon(
                                icon: const Icon(Icons.save),
                                label: const Text('Save to history'),
                                onPressed: _saveHistory,
                              ),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.download),
                                label: const Text('Export TXT'),
                                onPressed: () async {
                                  final path = await exportTextFile(
                                    dialogTitle: 'Export translation',
                                    fileName: 'mm-speech-translation.txt',
                                    content: bilingualText(_units),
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
                        const SizedBox(height: 24),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Glossary · အဘိဓာန်',
                              style: theme.textTheme.titleMedium,
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.add),
                              label: const Text('Add term'),
                              onPressed: _addGlossary,
                            ),
                          ],
                        ),
                        Text(
                          'Protected terms keep your Myanmar form exactly.',
                          style: theme.textTheme.bodySmall,
                        ),
                        if (_dictionary.glossary.isEmpty)
                          const ListTile(
                            leading: Icon(Icons.menu_book_outlined),
                            title: Text('No glossary terms yet'),
                          )
                        else
                          for (final e in _dictionary.glossary)
                            ListTile(
                              dense: true,
                              title: Text('${e.word} → ${e.reading}'),
                              trailing: IconButton(
                                icon: const Icon(Icons.delete_outline),
                                tooltip: 'Delete ${e.word}',
                                onPressed: () =>
                                    _dictionary.removeGlossary(e.word),
                              ),
                            ),
                        if (history.isNotEmpty) ...[
                          const SizedBox(height: 24),
                          Text(
                            'Recent translations',
                            style: theme.textTheme.titleMedium,
                          ),
                          for (final e in history)
                            ListTile(
                              leading: const Icon(Icons.translate),
                              title: Text(
                                e.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                e.text,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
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

  Widget _unitCard(BuildContext context, TranslationUnit unit, bool wide) {
    final theme = Theme.of(context);
    final check = unit.quality == 'check';
    final original = SelectableText(unit.source);
    final myanmar = SelectableText(unit.translated);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Chip(
              avatar: Icon(
                check ? Icons.warning_amber : Icons.check_circle_outline,
                size: 18,
              ),
              label: Text(check ? 'Check this' : 'Looks OK'),
              visualDensity: VisualDensity.compact,
            ),
            if (unit.missingGlossary.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'Glossary term dropped by model: '
                '${unit.missingGlossary.join(', ')}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: original),
                  const SizedBox(width: 16),
                  Expanded(child: myanmar),
                ],
              )
            else ...[
              original,
              const Divider(),
              myanmar,
            ],
          ],
        ),
      ),
    );
  }
}
