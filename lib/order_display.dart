import 'package:flutter/material.dart';

import 'order_models.dart';

class OrderStatusBadge extends StatelessWidget {
  const OrderStatusBadge({
    super.key,
    required this.order,
    this.announceChanges = false,
  });

  final PrintOrder order;
  final bool announceChanges;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (icon, background, foreground) = switch (order.status) {
      _ when order.deleting => (
        Icons.delete_outline,
        colors.surfaceContainerHigh,
        colors.onSurfaceVariant,
      ),
      OrderStatus.pending => (
        Icons.schedule_outlined,
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      OrderStatus.accepted => (
        Icons.event_available_outlined,
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      OrderStatus.printing => (
        Icons.print_outlined,
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      OrderStatus.readyForPickup => (
        Icons.inventory_2_outlined,
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      OrderStatus.completed => (
        Icons.check_circle_outline,
        colors.secondaryContainer,
        colors.onSecondaryContainer,
      ),
      OrderStatus.rejected => (
        Icons.cancel_outlined,
        colors.errorContainer,
        colors.onErrorContainer,
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            ExcludeSemantics(child: Icon(icon, size: 16, color: foreground)),
            Flexible(
              child: Semantics(
                liveRegion: announceChanges,
                child: Text(
                  order.deleting ? 'Deletion pending' : order.status.label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class OrderRejectionFeedback extends StatelessWidget {
  const OrderRejectionFeedback({super.key, this.reason, this.maxLines});

  final String? reason;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final message = reason?.trim() ?? '';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            Text(
              'Shop feedback',
              style: theme.textTheme.titleSmall?.copyWith(
                color: colors.onErrorContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              message.isEmpty ? 'No reason provided.' : message,
              maxLines: maxLines,
              overflow: maxLines == null ? null : TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onErrorContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String formatOrderDateTime(
  BuildContext context,
  DateTime value, {
  bool includeYear = false,
}) {
  final local = value.toLocal();
  final labels = MaterialLocalizations.of(context);
  final date = includeYear
      ? labels.formatShortDate(local)
      : labels.formatMediumDate(local);
  return '$date · '
      '${labels.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}

String formatPageRanges(List<int> pages) {
  if (pages.isEmpty) return '';
  final ranges = <String>[];
  var first = pages.first;
  var last = first;
  for (final page in pages.skip(1)) {
    if (page == last + 1) {
      last = page;
    } else {
      ranges.add(first == last ? '$first' : '$first–$last');
      first = last = page;
    }
  }
  ranges.add(first == last ? '$first' : '$first–$last');
  return ranges.join(', ');
}
