import 'package:flutter/material.dart';

import '../core/model_catalog.dart';

/// Original compact voice picker (Smith: keep this style, not model
/// boxes). Speak: small voice cards with favourite/preview/Recent.
/// Reader: plain ChoiceChips. Switching progress is separate
/// (app_ui showSwitchingProgress) and unchanged.
String voiceShortName(ModelPack voice) =>
    voice.name.split('— ').last.split(' (').first.trim();

class VoiceSelector extends StatelessWidget {
  const VoiceSelector({
    super.key,
    required this.voices,
    required this.selectedId,
    required this.installedOf,
    required this.onSelect,
    this.compactChips = false,
    this.recentIds = const {},
    this.favoriteOf,
    this.onToggleFavorite,
    this.onPreview,
    this.enabled = true,
  });
  final List<ModelPack> voices;
  final String? selectedId;
  final bool Function(ModelPack) installedOf;
  final void Function(ModelPack) onSelect;
  final bool compactChips;
  final Set<String> recentIds;
  final bool Function(ModelPack)? favoriteOf;
  final void Function(ModelPack)? onToggleFavorite;
  final void Function(ModelPack)? onPreview;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (compactChips) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final v in voices)
            ChoiceChip(
              avatar: installedOf(v)
                  ? null
                  : const Icon(Icons.download_outlined, size: 16),
              label: Text(voiceShortName(v)),
              selected: selectedId == v.id,
              onSelected: enabled ? (_) => onSelect(v) : null,
            ),
        ],
      );
    }
    final theme = Theme.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final v in voices)
          SizedBox(
            width: 164,
            child: Card(
              margin: EdgeInsets.zero,
              color: selectedId == v.id
                  ? theme.colorScheme.primaryContainer
                  : null,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: selectedId == v.id
                      ? theme.colorScheme.primary
                      : theme.colorScheme.outlineVariant,
                  width: selectedId == v.id ? 2 : 1,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: enabled ? () => onSelect(v) : null,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            selectedId == v.id
                                ? Icons.check_circle
                                : Icons.record_voice_over_outlined,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              voiceShortName(v),
                              style: theme.textTheme.titleSmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        installedOf(v)
                            ? 'Installed · တပ်ဆင်ပြီး'
                            : 'Not downloaded · မဒေါင်းရသေး',
                        style: theme.textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (recentIds.contains(v.id))
                        Text('Recent', style: theme.textTheme.bodySmall),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (favoriteOf != null)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Favourite · အကြိုက်ဆုံး',
                              onPressed: onToggleFavorite == null
                                  ? null
                                  : () => onToggleFavorite!(v),
                              icon: Icon(
                                favoriteOf!(v) ? Icons.star : Icons.star_border,
                                size: 20,
                              ),
                            ),
                          if (onPreview != null)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: installedOf(v)
                                  ? 'Preview voice · အသံစမ်း'
                                  : 'Download in Models first',
                              onPressed: enabled && installedOf(v)
                                  ? () => onPreview!(v)
                                  : null,
                              icon: const Icon(
                                Icons.play_circle_outline,
                                size: 20,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
