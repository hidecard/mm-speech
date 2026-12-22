import 'dart:async';
import 'package:flutter/material.dart';

import '../core/asr_service.dart';
import '../core/history_store.dart';
import '../core/model_manager.dart';
import '../core/rust_bridge.dart';
import '../core/translate_service.dart';
import '../core/tts_service.dart';
import 'app_ui.dart';
import 'audio_tools_screen.dart';
import 'batch_screen.dart';
import 'convert_screen.dart';
import 'dictate_screen.dart';
import 'history_screen.dart';
import 'models_screen.dart';
import 'projects_screen.dart';
import 'reader_screen.dart';
import 'speak_screen.dart';
import 'subtitle_studio_screen.dart';
import 'tool_screen.dart';
import 'transcribe_screen.dart';
import 'translation_screen.dart';

class ToolInfo {
  const ToolInfo({
    required this.titleEn,
    required this.titleMy,
    required this.description,
    required this.icon,
    required this.milestone,
  });

  final String titleEn;
  final String titleMy;
  final String description;
  final IconData icon;

  /// Milestone that ships the real tool; null once shipped.
  final String? milestone;
}

/// The five dashboard workspaces. Titles stay short single words where
/// the fuller name lives in the description (e.g. Transcribe is
/// "Transcribe & Subtitle", Speak is "Text to Speech (Speak)").
const List<ToolInfo> tools = [
  ToolInfo(
    titleEn: 'Dictate',
    titleMy: 'အသံပြော စာထွက်',
    description: 'Speak Burmese, get text. Offline, on-device.',
    icon: Icons.mic,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Transcribe',
    titleMy: 'စာနှင့် subtitle ထုတ်',
    description: 'Transcribe & Subtitle: audio/video to text + subtitles.',
    icon: Icons.subtitles,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Subtitle Studio',
    titleMy: 'subtitle ပြင်ရန်',
    description:
        'Subtitle Studio: edit timing/text, style, timeline, '
        'SRT/VTT/ASS export and styled burn-in.',
    icon: Icons.movie_edit,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Speak',
    titleMy: 'စာမှ အသံထုတ်',
    description: 'Text to Speech: Burmese text to AI voice, WAV export.',
    icon: Icons.record_voice_over,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Translation',
    titleMy: 'အခြားဘာသာ → မြန်မာ',
    description:
        'Translation workspace: other language → Myanmar side by side, '
        'paragraph/sentence, glossary protection, quality flags.',
    icon: Icons.translate,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Batch',
    titleMy: 'ဖိုင်အများကြီး စာထုတ်',
    description:
        'Batch Transcription: queue files, retry failed, TXT/SRT each.',
    icon: Icons.queue_music,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Audio Tools',
    titleMy: 'အသံကိရိယာ',
    description:
        'Audio Tools: trim, merge, split, waveform, volume, speed, '
        'silence removal, normalize, convert WAV/MP3/FLAC/OGG/M4A.',
    icon: Icons.graphic_eq,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Reader',
    titleMy: 'PDF စာအုပ်ဖတ်',
    description:
        'Reader: PDF/EPUB/TXT import, page selection, read aloud '
        'with Myanmar voice, bookmark, WAV/MP3 export.',
    icon: Icons.menu_book,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Projects',
    titleMy: 'စီမံကိန်း + စစ်ဆေး',
    description:
        'Project Workspace: projects, export presets, diagnostics, '
        'recovery and model benchmark info.',
    icon: Icons.folder_open,
    milestone: null,
  ),
  ToolInfo(
    titleEn: 'Convert',
    titleMy: 'Zawgyi ⇄ Unicode',
    description: 'Zawgyi/Unicode Convert: fix Burmese text encoding.',
    icon: Icons.swap_horiz,
    milestone: null,
  ),
];

/// One row of the MODEL STATUS summary, grouping catalog packs by id
/// prefix. ASR/Whisper/Translation need every pack installed to count
/// as ready; TTS is ready with any one voice installed.
class _ModelGroup {
  const _ModelGroup({
    required this.label,
    required this.detail,
    required this.icon,
    required this.idPrefix,
    required this.anyReady,
  });

  final String label;
  final String detail;
  final IconData icon;
  final String idPrefix;
  final bool anyReady;
}

const List<_ModelGroup> _modelGroups = [
  _ModelGroup(
    label: 'ASR models',
    detail: 'Myanmar speech recognition · မြန်မာအသံ မှတ်မိ',
    icon: Icons.mic,
    idPrefix: 'freecoco',
    anyReady: false,
  ),
  _ModelGroup(
    label: 'Whisper models',
    detail: 'Other-language transcription · အခြားဘာသာ စာထုတ်',
    icon: Icons.language,
    idPrefix: 'whisper-',
    anyReady: false,
  ),
  _ModelGroup(
    label: 'Translation models',
    detail: 'Other language to Myanmar · မြန်မာသို့ ဘာသာပြန်',
    icon: Icons.translate,
    idPrefix: 'small100-',
    anyReady: false,
  ),
  _ModelGroup(
    label: 'TTS voices',
    detail: 'Burmese text to speech · စာမှ အသံထုတ်',
    icon: Icons.record_voice_over,
    idPrefix: 'nara-',
    anyReady: true,
  ),
];

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.modelManager,
    required this.asrService,
    required this.ttsService,
    required this.translateService,
    required this.historyStore,
  });

  final ModelManager modelManager;
  final AsrService asrService;
  final TtsService ttsService;
  final TranslateService translateService;
  final HistoryStore historyStore;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _loading = true;
  Timer? _loadingTimer;
  @override
  void initState() {
    super.initState();
    widget.modelManager.addListener(_onChanged);
    widget.historyStore.addListener(_onChanged);
    // Reconcile model state with disk and pick up saved history, so
    // the dashboard never shows stale status on a fresh launch.
    Future.wait([
      widget.modelManager.refresh(),
      widget.historyStore.load(),
    ]).catchError((_) => <void>[]).then((_) {
      if (mounted) setState(() => _loading = false);
    });
  }

  @override
  void didUpdateWidget(HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.modelManager != widget.modelManager) {
      oldWidget.modelManager.removeListener(_onChanged);
      widget.modelManager.addListener(_onChanged);
      widget.modelManager.refresh();
    }
    if (oldWidget.historyStore != widget.historyStore) {
      oldWidget.historyStore.removeListener(_onChanged);
      widget.historyStore.addListener(_onChanged);
      widget.historyStore.load();
    }
  }

  @override
  void dispose() {
    widget.modelManager.removeListener(_onChanged);
    widget.historyStore.removeListener(_onChanged);
    _loadingTimer?.cancel();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Widget _toolScreen(ToolInfo tool) {
    switch (tool.titleEn) {
      case 'Dictate':
        return DictateScreen(
          asrService: widget.asrService,
          modelManager: widget.modelManager,
          historyStore: widget.historyStore,
        );
      case 'Translation':
        return TranslationScreen(
          translateService: widget.translateService,
          historyStore: widget.historyStore,
          workDir: widget.asrService.appDir,
        );
      case 'Transcribe':
        return TranscribeScreen(
          asrService: widget.asrService,
          translateService: widget.translateService,
          modelManager: widget.modelManager,
          historyStore: widget.historyStore,
        );
      case 'Subtitle Studio':
        // Opens with the newest transcription's segments when one
        // exists; otherwise the honest empty state guides the user
        // to transcribe first.
        final recent = widget.historyStore.entries
            .where((e) => e.segments.isNotEmpty)
            .firstOrNull;
        return SubtitleStudioScreen(
          asrService: widget.asrService,
          historyStore: widget.historyStore,
          initialSegments: recent?.segments ?? const [],
          title: recent?.title ?? 'Subtitle Studio',
          durationMs: recent?.durationMs ?? 0,
        );
      case 'Speak':
        return SpeakScreen(
          ttsService: widget.ttsService,
          modelManager: widget.modelManager,
          historyStore: widget.historyStore,
        );
      case 'Batch':
        return BatchScreen(
          asrService: widget.asrService,
          historyStore: widget.historyStore,
        );
      case 'Audio Tools':
        return AudioToolsScreen(asrService: widget.asrService);
      case 'Reader':
        return ReaderScreen(
          ttsService: widget.ttsService,
          modelManager: widget.modelManager,
          historyStore: widget.historyStore,
        );
      case 'Projects':
        return ProjectsScreen(
          appDir: widget.asrService.appDir,
          historyStore: widget.historyStore,
          modelManager: widget.modelManager,
        );
      case 'Convert':
        return ConvertScreen(historyStore: widget.historyStore);
      default:
        return ToolScreen(tool: tool, modelManager: widget.modelManager);
    }
  }

  void _openHistory() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HistoryScreen(
          historyStore: widget.historyStore,
          asrService: widget.asrService,
        ),
      ),
    );
  }

  void _openModels() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ModelsScreen(modelManager: widget.modelManager),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mm Speech'),
        actions: [
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'History',
            onPressed: _openHistory,
          ),
          IconButton(
            icon: const Icon(Icons.download_for_offline),
            tooltip: 'Models',
            onPressed: _openModels,
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final columns = width >= 1024 ? 5 : (width >= 720 ? 3 : 2);
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _header(context),
                        const SizedBox(height: 16),
                        if (_loading)
                          const SkeletonList(
                            count: 1,
                            label: 'Loading your studio… · ခဏစောင့်ပါ',
                          )
                        else
                          _summaryBoxes(context, width),
                        const SizedBox(height: 24),
                        _sectionHeader(
                          context,
                          'WORKSPACES',
                          'လုပ်ငန်းခွင်များ',
                        ),
                        const SizedBox(height: 12),
                        _workspaceGrid(context, columns),
                        const SizedBox(height: 24),
                        _sectionHeader(
                          context,
                          'RECENT PROJECTS',
                          'မကြာသေးမီက လုပ်ခဲ့သည်များ',
                        ),
                        const SizedBox(height: 12),
                        _recentProjects(context),
                        const SizedBox(height: 24),
                        _sectionHeader(
                          context,
                          'MODEL STATUS',
                          'မော်ဒယ် အခြေအနေ',
                        ),
                        const SizedBox(height: 12),
                        _modelStatus(context),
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

  Widget _summaryBoxes(BuildContext context, double width) {
    final installed = widget.modelManager.installedCount;
    final total = widget.modelManager.catalog.length;
    final boxes = [
      SummaryBox(
        icon: Icons.apps,
        value: '${tools.length}',
        label: 'Workspaces · လုပ်ငန်းခွင်',
      ),
      SummaryBox(
        icon: Icons.download_for_offline,
        value: '$installed/$total',
        label: 'Models ready · မော်ဒယ်',
      ),
      SummaryBox(
        icon: Icons.history,
        value: '${widget.historyStore.entries.length}',
        label: 'Saved projects · သိမ်းထား',
      ),
      const SummaryBox(
        icon: Icons.cloud_off,
        value: 'Offline',
        label: 'Works without internet · အင်တာနက်မလို',
      ),
    ];
    final cols = width >= 720 ? 4 : 2;
    return GridView.count(
      crossAxisCount: cols,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: width >= 720 ? 1.45 : 1.15,
      children: boxes,
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [colors.primaryContainer, colors.secondaryContainer],
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.graphic_eq,
                size: 36,
                color: colors.onPrimaryContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Offline Myanmar Speech & Language Studio',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: colors.onPrimaryContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'မြန်မာအသံနဲ့ စာ — internet မလိုဘဲ သုံးနိုင်သည်',
            style: theme.textTheme.titleMedium?.copyWith(
              color: colors.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Offline Burmese dictation, transcription, translation, '
            'text to speech and Zawgyi/Unicode conversion for Android, '
            'Windows, macOS and Linux.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: 12),
          Chip(
            avatar: Icon(
              rustCoreReady ? Icons.check_circle : Icons.info_outline,
              size: 18,
            ),
            label: Text(rustCoreStatusLabel),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title, String titleMy) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
            letterSpacing: 1.2,
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            titleMy,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _workspaceGrid(BuildContext context, int columns) {
    final theme = Theme.of(context);
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        mainAxisExtent: 204,
      ),
      itemCount: tools.length,
      itemBuilder: (context, index) {
        final tool = tools[index];
        return Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => _toolScreen(tool))),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    backgroundColor: theme.colorScheme.primaryContainer,
                    foregroundColor: theme.colorScheme.onPrimaryContainer,
                    child: Icon(tool.icon),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    tool.titleEn,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    tool.titleMy,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: Text(
                      tool.description,
                      style: theme.textTheme.bodySmall,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(
                    Icons.arrow_forward,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _recentProjects(BuildContext context) {
    final theme = Theme.of(context);
    // HistoryStore.entries is newest first.
    final entries = widget.historyStore.entries.take(5).toList();
    if (entries.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Icon(
                Icons.folder_open_outlined,
                size: 32,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('No projects yet', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      'Saved dictations, transcriptions, speech and '
                      'conversions will appear here. '
                      'သိမ်းထားသည်များ ဒီမှာ ပေါ်လာပါမည်။',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 56),
            ListTile(
              leading: CircleAvatar(
                backgroundColor: theme.colorScheme.secondaryContainer,
                foregroundColor: theme.colorScheme.onSecondaryContainer,
                child: Icon(_kindIcon(entries[i].kind)),
              ),
              title: Text(
                entries[i].title.isEmpty
                    ? 'Untitled project'
                    : entries[i].title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${_kindLabel(entries[i].kind)} · '
                '${_formatDate(entries[i].createdAtMs)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openHistory,
            ),
          ],
          if (widget.historyStore.entries.length > entries.length) ...[
            const Divider(height: 1, indent: 56),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('View all history'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openHistory,
            ),
          ],
        ],
      ),
    );
  }

  Widget _modelStatus(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < _modelGroups.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 56),
            _modelGroupTile(context, _modelGroups[i]),
          ],
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: const Icon(Icons.download_for_offline),
            title: const Text('Models'),
            subtitle: const Text(
              'Downloadable on-device model packs (SHA-256 verified)',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openModels,
          ),
        ],
      ),
    );
  }

  Widget _modelGroupTile(BuildContext context, _ModelGroup group) {
    final theme = Theme.of(context);
    final packs = widget.modelManager.catalog
        .where((pack) => pack.id.startsWith(group.idPrefix))
        .toList();
    final installed = packs
        .where(
          (pack) => widget.modelManager.stateOf(pack) == ModelState.installed,
        )
        .length;
    // Whisper is ready with the shared vocab plus any one size pair
    // (tiny, base or small) — not all seven packs.
    final whisperReady =
        group.idPrefix == 'whisper-' &&
        packs.any(
          (pack) =>
              pack.id == 'whisper-vocab' &&
              widget.modelManager.stateOf(pack) == ModelState.installed,
        ) &&
        (['whisper-base-encoder', 'whisper-base-decoder'].every(
              (id) => packs.any(
                (pack) =>
                    pack.id == id &&
                    widget.modelManager.stateOf(pack) == ModelState.installed,
              ),
            ) ||
            ['whisper-tiny-encoder', 'whisper-tiny-decoder'].every(
              (id) => packs.any(
                (pack) =>
                    pack.id == id &&
                    widget.modelManager.stateOf(pack) == ModelState.installed,
              ),
            ) ||
            ['whisper-small-encoder', 'whisper-small-decoder'].every(
              (id) => packs.any(
                (pack) =>
                    pack.id == id &&
                    widget.modelManager.stateOf(pack) == ModelState.installed,
              ),
            ));
    final ready =
        packs.isNotEmpty &&
        (group.anyReady
            ? installed > 0
            : group.idPrefix == 'whisper-'
            ? whisperReady
            : installed == packs.length);
    // Custom row, not ListTile: a long "Not downloaded (x/y)" status
    // as ListTile.trailing consumes the whole tile width on a phone.
    final statusColor = ready
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: _openModels,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: theme.colorScheme.tertiaryContainer,
              foregroundColor: theme.colorScheme.onTertiaryContainer,
              child: Icon(group.icon),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(group.label, style: theme.textTheme.titleMedium),
                  Text(
                    group.detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        ready ? Icons.check_circle : Icons.download_outlined,
                        size: 16,
                        color: statusColor,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          ready
                              ? 'Ready'
                              : 'Not downloaded ($installed/${packs.length})',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: statusColor,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }

  IconData _kindIcon(String kind) {
    switch (kind) {
      case 'dictate':
        return Icons.mic;
      case 'speak':
        return Icons.record_voice_over;
      case 'convert':
        return Icons.swap_horiz;
      case 'translate':
        return Icons.translate;
      case 'transcribe':
      default:
        return Icons.subtitles;
    }
  }

  String _kindLabel(String kind) {
    switch (kind) {
      case 'dictate':
        return 'Dictation';
      case 'speak':
        return 'Text to speech';
      case 'convert':
        return 'Conversion';
      case 'translate':
        return 'Translation';
      case 'transcribe':
        return 'Transcription';
      default:
        return kind.isEmpty ? 'Project' : kind;
    }
  }

  String _formatDate(int createdAtMs) {
    final date = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
    String two(int value) => value.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)} '
        '${two(date.hour)}:${two(date.minute)}';
  }
}
