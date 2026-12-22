import 'package:flutter/material.dart';

/// Shared user-friendly UI pieces used on every screen: animated
/// skeleton placeholders while data loads, labelled progress instead
/// of bare spinners, status pills and friendly empty states.
/// Icons only, no emoji; colours come from the theme so light/dark
/// and system settings are respected everywhere.

class SkeletonBox extends StatefulWidget {
  const SkeletonBox({super.key, this.width, this.height = 16, this.radius = 8});
  final double? width;
  final double height;
  final double radius;
  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Honour the platform "disable animations" accessibility setting
    // (also what widget tests enable): a repeating skeleton would
    // otherwise schedule frames forever, so pumpAndSettle in CI
    // timed out on every screen showing a loading state. Static
    // mid-opacity box still reads as a placeholder.
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
      _c.value = 0.5;
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.surfaceContainerHighest;
    return FadeTransition(
      opacity: Tween(begin: .45, end: 1.0).animate(_c),
      child: Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: base,
          borderRadius: BorderRadius.circular(widget.radius),
        ),
      ),
    );
  }
}

/// Placeholder card that mirrors a real card's shape while loading.
class SkeletonCard extends StatelessWidget {
  const SkeletonCard({super.key, this.lines = 3});
  final int lines;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              SkeletonBox(width: 44, height: 44, radius: 14),
              SizedBox(width: 12),
              Expanded(child: SkeletonBox(height: 18)),
            ],
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < lines; i++) ...[
            SkeletonBox(height: 13, width: i == lines - 1 ? 180 : null),
            const SizedBox(height: 9),
          ],
          const SkeletonBox(width: 120, height: 34, radius: 12),
        ],
      ),
    ),
  );
}

class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.count = 4, this.label});
  final int count;
  final String? label;
  @override
  Widget build(BuildContext context) => Semantics(
    label: label ?? 'Loading · ခဏစောင့်ပါ',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label != null) ...[
          Row(
            children: [
              const FriendlySpinner(size: 18),
              const SizedBox(width: 10),
              Expanded(child: Text(label!)),
            ],
          ),
          const SizedBox(height: 12),
        ],
        for (var i = 0; i < count; i++) ...[
          const SkeletonCard(),
          const SizedBox(height: 12),
        ],
      ],
    ),
  );
}

class FriendlySpinner extends StatelessWidget {
  const FriendlySpinner({super.key, this.size = 22, this.strokeWidth = 2.5});
  final double size;
  final double strokeWidth;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    // Indeterminate spinner animates forever; with animations
    // disabled show a static arc instead (accessibility + tests
    // can pumpAndSettle).
    child: CircularProgressIndicator(
      strokeWidth: strokeWidth,
      value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
    ),
  );
}

/// Rounded, taller progress bar with an optional % label — clearer
/// than the default thin line on every screen.
class FriendlyLinearProgress extends StatelessWidget {
  const FriendlyLinearProgress({
    super.key,
    this.value,
    this.showPercent = false,
    this.minHeight = 9,
    this.borderRadius,
  });
  final double? value;
  final bool showPercent;
  final double minHeight;
  final BorderRadiusGeometry? borderRadius;
  @override
  Widget build(BuildContext context) {
    final bar = ClipRRect(
      borderRadius: borderRadius ?? BorderRadius.circular(99),
      child: LinearProgressIndicator(
        // Static half bar when animations are disabled; the % label
        // below still only shows for a real (non-null) value, so no
        // fake percentage is invented.
        value: value ?? (MediaQuery.disableAnimationsOf(context) ? 0.5 : null),
        minHeight: minHeight,
      ),
    );
    if (!showPercent || value == null) return bar;
    return Row(
      children: [
        Expanded(child: bar),
        const SizedBox(width: 10),
        Text(
          '${(value!.clamp(0, 1) * 100).toStringAsFixed(0)}%',
          style: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
      ],
    );
  }
}

/// Full-area loading state: spinner + plain words, never a bare dot.
class FriendlyLoading extends StatelessWidget {
  const FriendlyLoading({
    super.key,
    this.label = 'Loading… · ခဏစောင့်ပါ',
    this.icon = Icons.hourglass_top,
  });
  final String label;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 64,
                height: 64,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
                ),
              ),
              Icon(icon, color: Theme.of(context).colorScheme.primary),
            ],
          ),
          const SizedBox(height: 16),
          Text(label, textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}

class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.icon,
    this.positive = false,
    this.warning = false,
  });
  final String label;
  final IconData icon;
  final bool positive;
  final bool warning;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final bg = positive
        ? c.primaryContainer
        : warning
        ? c.errorContainer
        : c.surfaceContainerHighest;
    final fg = positive
        ? c.onPrimaryContainer
        : warning
        ? c.onErrorContainer
        : c.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: fg,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class FriendlyEmptyState extends StatelessWidget {
  const FriendlyEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: c.primaryContainer,
              foregroundColor: c.onPrimaryContainer,
              child: Icon(icon, size: 28),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.onSurfaceVariant),
            ),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

/// Small summary box (icon + big value + label) for dashboard/models.
class SummaryBox extends StatelessWidget {
  const SummaryBox({
    super.key,
    required this.icon,
    required this.value,
    required this.label,
  });
  final IconData icon;
  final String value;
  final String label;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: c.primary),
          const SizedBox(height: 6),
          Text(
            value,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// Progress box shown while a voice / model switch is happening
/// (Smith: "ပြောင်းတဲ့ အချိန် process bar ကိုပြောတာ" — the progress
/// bar at switching time). Same model-box shape as the voice/model
/// cards: icon box + name + status pill, with a clear progress bar
/// underneath. Indeterminate on purpose — switching has no honest
/// percentage, so no fake % is shown.
class SwitchingProgressDialog extends StatelessWidget {
  const SwitchingProgressDialog({
    super.key,
    required this.title,
    required this.subtitle,
    this.icon = Icons.swap_horiz,
  });

  /// e.g. 'Switching voice · အသံပြောင်းနေသည်'
  final String title;

  /// The voice/model being switched to, e.g. 'Thazin · Installed'.
  final String subtitle;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        content: Semantics(
          liveRegion: true,
          label: '$title. $subtitle. Please wait.',
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: c.primaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(icon, color: c.onPrimaryContainer),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            subtitle,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: c.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const StatusPill(
                            label: 'Switching · ပြောင်းနေသည်',
                            icon: Icons.sync,
                            positive: true,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const FriendlyLinearProgress(minHeight: 10),
                const SizedBox(height: 10),
                Text(
                  'ခဏစောင့်ပါ — ပြီးရင် ဒီ box အလိုအလျောက် ပိတ်သွားမယ်။',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.onSurfaceVariant,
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

/// Run [task] (the actual switch: select + save preference) behind a
/// [SwitchingProgressDialog] progress box, then close it. The box
/// cannot be dismissed by tapping outside or pressing back while the
/// switch runs. A short minimum display keeps the bar from flashing
/// past unseen when the switch itself is instant on this device;
/// errors from [task] still propagate after the box closes.
Future<T> showSwitchingProgress<T>(
  BuildContext context, {
  required String title,
  required String subtitle,
  IconData icon = Icons.swap_horiz,
  Duration minimumDisplay = const Duration(milliseconds: 450),
  required Future<T> Function() task,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final shownAt = DateTime.now();
  // ignore: unawaited_futures
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        SwitchingProgressDialog(title: title, subtitle: subtitle, icon: icon),
  );
  try {
    final result = await task();
    final elapsed = DateTime.now().difference(shownAt);
    if (elapsed < minimumDisplay) {
      await Future<void>.delayed(minimumDisplay - elapsed);
    }
    return result;
  } finally {
    if (navigator.canPop()) navigator.pop();
  }
}
