import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'order_display.dart';
import 'order_models.dart';
import 'order_rejection_reason.dart';
import 'print_pal_layout.dart';

class RejectedOrdersScreen extends StatefulWidget {
  const RejectedOrdersScreen({
    super.key,
    required this.orders,
    required this.dateRange,
  });

  final List<PrintOrder> orders;
  final String dateRange;

  @override
  State<RejectedOrdersScreen> createState() => _RejectedOrdersScreenState();
}

class _RejectedOrdersScreenState extends State<RejectedOrdersScreen> {
  late final _orders = [...widget.orders]..sort(_newestFirst);
  late final _reasons = _orders
      .map((order) => OrderRejectionReason.fromFeedback(order.rejectionReason))
      .toSet();
  OrderRejectionReason? _reason;

  static int _newestFirst(PrintOrder a, PrintOrder b) {
    final aTime = a.rejectedAt;
    final bTime = b.rejectedAt;
    if (aTime == null && bTime != null) return 1;
    if (aTime != null && bTime == null) return -1;
    final byTime = (bTime ?? b.createdAt).compareTo(aTime ?? a.createdAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labels = MaterialLocalizations.of(context);
    final reason = _reason;
    final visible = reason == null
        ? _orders
        : _orders
              .where(
                (order) =>
                    OrderRejectionReason.fromFeedback(order.rejectionReason) ==
                    reason,
              )
              .toList();
    final count = labels.formatDecimal(visible.length);
    final total = labels.formatDecimal(_orders.length);

    return Scaffold(
      appBar: AppBar(title: const Text('Rejected orders')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: PrintPalLayout.contentWidth,
            ),
            child: ListView.builder(
              padding: PrintPalLayout.pagePadding,
              itemCount: visible.length + 1,
              itemBuilder: (context, index) {
                if (index > 0) {
                  return _RejectedOrderCard(order: visible[index - 1]);
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      Text(
                        'Orders placed ${widget.dateRange}',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (_reasons.length > 1)
                        DropdownButtonFormField<OrderRejectionReason>(
                          initialValue: reason,
                          isExpanded: true,
                          itemHeight: null,
                          decoration: const InputDecoration(
                            labelText: 'Reason',
                          ),
                          items: [
                            const DropdownMenuItem(child: Text('All reasons')),
                            for (final value in OrderRejectionReason.values)
                              if (_reasons.contains(value))
                                DropdownMenuItem(
                                  value: value,
                                  child: Text(value.label),
                                ),
                          ],
                          onChanged: (value) => setState(() => _reason = value),
                        ),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          reason == null
                              ? '$count ${visible.length == 1 ? 'record' : 'records'}'
                              : '$count of $total records',
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _RejectedOrderCard extends StatelessWidget {
  const _RejectedOrderCard({required this.order});

  final PrintOrder order;

  Future<void> _copyOrderNumber(BuildContext context) async {
    var message = 'Order number copied.';
    try {
      await Clipboard.setData(ClipboardData(text: order.id));
    } on PlatformException {
      message = 'Could not copy the order number.';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final date = order.rejectedAt;
    final reason = order.rejectionReason?.trim();
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(order.id, style: theme.textTheme.titleMedium),
                      Text(
                        order.draft.fileName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => _copyOrderNumber(context),
                  tooltip: 'Copy order number',
                  icon: const Icon(Icons.content_copy_outlined),
                ),
              ],
            ),
            if (date != null)
              Text(
                'Rejected ${formatOrderDateTime(context, date, includeYear: true)}',
              )
            else ...[
              const Text('Rejection time unavailable'),
              Text(
                'Placed ${formatOrderDateTime(context, order.createdAt, includeYear: true)}',
              ),
            ],
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(
                      OrderRejectionReason.fromFeedback(reason).label,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: colors.onErrorContainer,
                      ),
                    ),
                    Text(
                      reason == null || reason.isEmpty
                          ? 'No reason recorded.'
                          : reason,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onErrorContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
