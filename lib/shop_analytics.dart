import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'order_models.dart';
import 'order_rejection_reason.dart';
import 'print_pal_layout.dart';
import 'rejected_orders.dart';

class ShopAnalytics extends StatefulWidget {
  const ShopAnalytics({
    super.key,
    required this.orders,
    this.payments = const [],
    this.syncNotice,
    this.detachedHeading = true,
  });

  final List<PrintOrder> orders;
  final List<PaymentRecord> payments;
  final Widget? syncNotice;
  final bool detachedHeading;

  @override
  State<ShopAnalytics> createState() => _ShopAnalyticsState();
}

enum _Period {
  week(7, '7 days'),
  month(30, '30 days'),
  custom(null, 'Custom');

  const _Period(this.days, this.label);
  final int? days;
  final String label;
}

enum _Metric {
  orders('Orders'),
  paid('Payments');

  const _Metric(this.label);
  final String label;

  String heading(_AnalyticsTotals totals) => switch (this) {
    orders => totals.daysPerBar == 1 ? 'Orders by day' : 'Orders over time',
    paid when totals.hasLegacyPayments && !totals.hasDatedPayments =>
      'Paid totals by order date',
    paid when totals.hasLegacyPayments =>
      'Payments by date (older orders use order dates)',
    paid => 'Paid totals by payment date',
  };

  int value(_DateTotals bucket) => switch (this) {
    orders => bucket.orders,
    paid => bucket.paid,
  };

  String format(MaterialLocalizations labels, int amount) => switch (this) {
    orders => labels.formatDecimal(amount),
    paid => '₱${labels.formatDecimal(amount)}',
  };
}

class _DateTotals {
  _DateTotals(this.start, this.end);

  final DateTime start;
  final DateTime end;
  int orders = 0;
  int paid = 0;
}

class _AnalyticsTotals {
  _AnalyticsTotals(
    List<PrintOrder> orders,
    List<PaymentRecord> payments,
    DateTimeRange range,
  ) {
    final start = _calendarDay(range.start);
    final days = _calendarDay(range.end).difference(start).inDays + 1;
    const maxBars = 30;
    daysPerBar = (days + maxBars - 1) ~/ maxBars;
    activity = [
      for (var offset = 0; offset < days; offset += daysPerBar)
        _DateTotals(
          start.add(Duration(days: offset)),
          start.add(Duration(days: math.min(offset + daysPerBar, days) - 1)),
        ),
    ];

    for (final order in orders) {
      if (order.deleting) continue;
      final day = _calendarDay(order.createdAt.toLocal());
      final offset = day.difference(start).inDays;
      if (offset >= 0 && offset < days) {
        received++;
        activity[offset ~/ daysPerBar].orders++;
        statuses.update(order.status, (count) => count + 1, ifAbsent: () => 1);
      }
      if (order.status == OrderStatus.rejected) {
        final rejectionDay = _calendarDay(
          (order.rejectedAt ?? order.createdAt).toLocal(),
        );
        final rejectionOffset = rejectionDay.difference(start).inDays;
        if (rejectionOffset < 0 || rejectionOffset >= days) continue;
        rejectedOrders.add(order);
        final reason = OrderRejectionReason.fromFeedback(order.rejectionReason);
        rejectionReasons.update(
          reason,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }

    final recordedIds = payments.map((payment) => payment.orderId).toSet();
    final reportPayments = [
      ...payments,
      for (final order in orders)
        if (order.hasPayment &&
            !order.paymentRecorded &&
            !recordedIds.contains(order.id))
          PaymentRecord.forOrder(order),
    ];
    for (final payment in reportPayments) {
      final day = _calendarDay(payment.reportDate.toLocal());
      final offset = day.difference(start).inDays;
      if (offset < 0 || offset >= days) continue;
      paid += payment.amount;
      activity[offset ~/ daysPerBar].paid += payment.amount;
      if (payment.collectedAt == null) {
        hasLegacyPayments = true;
      } else {
        hasDatedPayments = true;
      }
    }
  }

  // Use UTC calendar dates to count local days across daylight saving changes.
  static DateTime _calendarDay(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);

  late final List<_DateTotals> activity;
  late final int daysPerBar;
  final statuses = <OrderStatus, int>{};
  final rejectedOrders = <PrintOrder>[];
  final rejectionReasons = <OrderRejectionReason, int>{};
  int received = 0;
  int paid = 0;
  bool hasLegacyPayments = false;
  bool hasDatedPayments = false;
}

class _ShopAnalyticsState extends State<ShopAnalytics> {
  _Period _period = _Period.week;
  DateTimeRange? _customRange;
  _Metric _metric = _Metric.orders;

  DateTimeRange _range(DateTime today) {
    if (_period == _Period.custom) return _customRange!;
    return DateTimeRange(
      start: DateTime(today.year, today.month, today.day - _period.days! + 1),
      end: today,
    );
  }

  Future<void> _selectPeriod(_Period period) async {
    if (period != _Period.custom) {
      setState(() => _period = period);
      return;
    }

    final today = DateUtils.dateOnly(DateTime.now());
    final current = _customRange ?? _range(today);
    var firstDate = DateTime(today.year - 1, today.month, today.day);
    for (final order in widget.orders) {
      final date = DateUtils.dateOnly(order.createdAt.toLocal());
      if (date.isBefore(firstDate)) firstDate = date;
    }
    for (final payment in widget.payments) {
      final date = DateUtils.dateOnly(payment.reportDate.toLocal());
      if (date.isBefore(firstDate)) firstDate = date;
    }
    if (current.start.isBefore(firstDate)) firstDate = current.start;

    final range = await showDateRangePicker(
      context: context,
      firstDate: firstDate,
      lastDate: today,
      initialDateRange: current.end.isAfter(today) ? null : current,
      helpText: 'Analytics dates',
      saveText: 'Apply',
      confirmText: 'Apply',
    );
    if (!mounted || range == null) return;
    setState(() {
      _customRange = range;
      _period = _Period.custom;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labels = MaterialLocalizations.of(context);
    final range = _range(DateUtils.dateOnly(DateTime.now()));
    final totals = _AnalyticsTotals(widget.orders, widget.payments, range);
    final hasActivity = totals.received > 0 || totals.paid > 0;
    final rejectedCount = totals.rejectedOrders.length;
    final dateFormat =
        _period == _Period.custom || range.start.year != range.end.year
        ? labels.formatShortDate
        : labels.formatShortMonthDay;

    final sections = <Widget>[
      if (widget.syncNotice case final notice?) ...[
        notice,
        const SizedBox(height: 16),
      ],
      Text(
        _formatRange(range.start, range.end, dateFormat),
        style: theme.textTheme.bodyLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final period in _Period.values)
            ChoiceChip(
              label: Text(period.label),
              selected: _period == period,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (_) => _selectPeriod(period),
            ),
        ],
      ),
      const SizedBox(height: 20),
      _Summary(totals: totals),
      const SizedBox(height: 16),
      if (!hasActivity && rejectedCount == 0)
        PrintPalSection(
          title: 'No orders in this period',
          children: [
            Text(
              widget.orders.isEmpty
                  ? 'Orders will appear here once they are placed.'
                  : 'Choose another date range.',
            ),
          ],
        )
      else if (hasActivity) ...[
        PrintPalSection(
          title: _metric.heading(totals),
          children: [
            SegmentedButton<_Metric>(
              segments: [
                for (final metric in _Metric.values)
                  ButtonSegment(value: metric, label: Text(metric.label)),
              ],
              selected: {_metric},
              onSelectionChanged: (selected) =>
                  setState(() => _metric = selected.single),
              showSelectedIcon: false,
              expandedInsets: EdgeInsets.zero,
              style: _segmentStyle,
            ),
            _ActivityChart(
              buckets: totals.activity,
              daysPerBar: totals.daysPerBar,
              metric: _metric,
            ),
          ],
        ),
      ],
      if (totals.received > 0) ...[
        const SizedBox(height: 16),
        PrintPalSection(
          title: 'Order status',
          children: [_StatusChart(totals: totals)],
        ),
      ],
      if (totals.received > 0 || rejectedCount > 0) ...[
        if (hasActivity) const SizedBox(height: 16),
        PrintPalSection(
          title: 'Rejection reasons',
          children: [
            if (rejectedCount > 0)
              _CategoryBar(
                label: 'Rejected orders',
                count: rejectedCount,
                isRejection: true,
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => RejectedOrdersScreen(
                      orders: totals.rejectedOrders,
                      dateRange: _formatRange(
                        range.start,
                        range.end,
                        labels.formatShortDate,
                      ),
                    ),
                  ),
                ),
              ),
            _RejectionChart(totals: totals),
          ],
        ),
      ],
    ];
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: PrintPalPageHeading(
            title: 'Analytics',
            detached: widget.detachedHeading,
          ),
        ),
        SliverPadding(
          padding: PrintPalLayout.pagePadding,
          sliver: SliverList.list(children: sections),
        ),
      ],
    );
  }
}

String _formatRange(
  DateTime start,
  DateTime end,
  String Function(DateTime) format,
) => DateUtils.isSameDay(start, end)
    ? format(start)
    : '${format(start)} – ${format(end)}';

const _segmentStyle = ButtonStyle(
  minimumSize: WidgetStatePropertyAll(Size(0, 48)),
);

class _Summary extends StatelessWidget {
  const _Summary({required this.totals});

  final _AnalyticsTotals totals;

  @override
  Widget build(BuildContext context) {
    final labels = MaterialLocalizations.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 12.0;
        final minPairWidth =
            272 * MediaQuery.textScalerOf(context).scale(14) / 14;
        final width = constraints.maxWidth >= minPairWidth
            ? (constraints.maxWidth - gap) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            SizedBox(
              width: width,
              child: _MetricCard(
                label: 'Orders placed',
                value: _Metric.orders.format(labels, totals.received),
                emphasis: true,
              ),
            ),
            SizedBox(
              width: width,
              child: _MetricCard(
                label: 'Paid total',
                value: _Metric.paid.format(labels, totals.paid),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    this.emphasis = false,
  });

  final String label;
  final String value;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = emphasis ? colors.onPrimaryContainer : colors.onSurface;
    return Card(
      color: emphasis ? colors.primaryContainer : colors.surface,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(color: foreground),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: theme.textTheme.headlineSmall?.copyWith(color: foreground),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityChart extends StatelessWidget {
  const _ActivityChart({
    required this.buckets,
    required this.daysPerBar,
    required this.metric,
  });

  final List<_DateTotals> buckets;
  final int daysPerBar;
  final _Metric metric;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final labels = MaterialLocalizations.of(context);
    final values = buckets.map(metric.value).toList(growable: false);
    final peak = values.reduce(math.max);
    if (peak == 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(
          metric == _Metric.paid
              ? 'No paid orders in this period.'
              : 'No orders in this period.',
        ),
      );
    }
    final middle = (peak / 2).ceil();
    final ceiling = peak == 1 ? 1 : middle * 2;
    final formatAxisDate = buckets.first.start.year == buckets.last.end.year
        ? labels.formatShortMonthDay
        : labels.formatShortDate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: DefaultTextStyle(
            style: theme.textTheme.bodySmall!.copyWith(
              color: colors.onSurfaceVariant,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            child: Table(
              columnWidths: const {
                0: IntrinsicColumnWidth(),
                1: FlexColumnWidth(),
              },
              children: [
                TableRow(
                  children: [
                    SizedBox(
                      height: 136,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _tick(labels, ceiling),
                            if (ceiling > 1) _tick(labels, middle),
                            _tick(labels, 0),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 136,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Column(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Divider(
                                  height: 1,
                                  color: colors.outlineVariant,
                                ),
                                if (ceiling > 1)
                                  Divider(
                                    height: 1,
                                    color: colors.outlineVariant,
                                  ),
                                Divider(
                                  height: 1,
                                  color: colors.outlineVariant,
                                ),
                              ],
                            ),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final value in values)
                                  Expanded(
                                    child: FractionallySizedBox(
                                      alignment: Alignment.bottomCenter,
                                      widthFactor: 0.66,
                                      heightFactor: value / ceiling,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: metric == _Metric.paid
                                              ? colors.secondary
                                              : colors.primary,
                                          borderRadius:
                                              const BorderRadius.vertical(
                                                top: Radius.circular(4),
                                              ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                TableRow(
                  children: [
                    const SizedBox.shrink(),
                    if (buckets.length == 1)
                      Center(child: Text(formatAxisDate(buckets.single.start)))
                    else
                      Row(
                        children: [
                          Expanded(
                            child: Text(formatAxisDate(buckets.first.start)),
                          ),
                          if (buckets.length > 2)
                            Expanded(
                              child: Text(
                                formatAxisDate(
                                  buckets[buckets.length ~/ 2].start,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          Expanded(
                            child: Text(
                              formatAxisDate(buckets.last.end),
                              textAlign: TextAlign.end,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (daysPerBar > 1) ...[
          const SizedBox(height: 8),
          Text('Each bar groups up to $daysPerBar days.'),
        ],
        const SizedBox(height: 4),
        ExpansionTile(
          title: Text(daysPerBar == 1 ? 'Daily breakdown' : 'Date breakdown'),
          tilePadding: EdgeInsets.zero,
          shape: const Border(),
          collapsedShape: const Border(),
          children: [
            for (final bucket in buckets)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  _formatRange(
                    bucket.start,
                    bucket.end,
                    daysPerBar == 1
                        ? labels.formatFullDate
                        : labels.formatShortDate,
                  ),
                ),
                subtitle: Text(metric.format(labels, metric.value(bucket))),
              ),
          ],
        ),
      ],
    );
  }

  Widget _tick(MaterialLocalizations labels, int value) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 72),
    child: Text(metric.format(labels, value)),
  );
}

class _StatusChart extends StatelessWidget {
  const _StatusChart({required this.totals});

  final _AnalyticsTotals totals;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final status in OrderStatus.values)
        if (totals.statuses[status] case final count?)
          _CategoryBar(
            label: status.label,
            count: count,
            share: count / totals.received,
            isRejection: status == OrderStatus.rejected,
          ),
    ],
  );
}

class _RejectionChart extends StatelessWidget {
  const _RejectionChart({required this.totals});

  final _AnalyticsTotals totals;

  @override
  Widget build(BuildContext context) {
    final reasons = totals.rejectionReasons.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        return byCount != 0 ? byCount : a.key.index.compareTo(b.key.index);
      });
    if (reasons.isEmpty) return const Text('No rejections in this period.');
    final rejected = totals.rejectedOrders.length;
    return Column(
      children: [
        for (final reason in reasons)
          _CategoryBar(
            label: reason.key.label,
            count: reason.value,
            share: reason.value / rejected,
            isRejection: true,
          ),
      ],
    );
  }
}

class _CategoryBar extends StatelessWidget {
  const _CategoryBar({
    required this.label,
    required this.count,
    required this.isRejection,
    this.share,
    this.onTap,
  });

  final String label;
  final int count;
  final double? share;
  final bool isRejection;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final labels = MaterialLocalizations.of(context);
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          MergeSemantics(
            child: Row(
              children: [
                Expanded(child: Text(label)),
                const SizedBox(width: 8),
                Text(
                  labels.formatDecimal(count),
                  style: theme.textTheme.titleSmall,
                ),
                if (onTap != null) ...[
                  const SizedBox(width: 8),
                  const ExcludeSemantics(
                    child: Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ],
            ),
          ),
          if (share case final portion?) ...[
            const SizedBox(height: 6),
            ExcludeSemantics(
              child: LinearProgressIndicator(
                value: portion,
                minHeight: 8,
                borderRadius: BorderRadius.circular(8),
                backgroundColor: colors.surfaceContainerLow,
                color: isRejection ? colors.error : colors.primary,
              ),
            ),
          ],
        ],
      ),
    );
    if (onTap == null) return content;
    final radius = BorderRadius.circular(12);
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label: '$label, ${labels.formatDecimal(count)}',
      hint: 'View rejected orders',
      onTap: onTap,
      child: Material(
        color: colors.errorContainer,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: content,
          ),
        ),
      ),
    );
  }
}
