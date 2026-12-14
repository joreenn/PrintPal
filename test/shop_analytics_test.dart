import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_pal/order_display.dart';
import 'package:print_pal/order_models.dart';
import 'package:print_pal/order_rejection_reason.dart';
import 'package:print_pal/print_pal_theme.dart';
import 'package:print_pal/shop_analytics.dart';

void main() {
  testWidgets('filters by order date and totals completed paid orders', (
    tester,
  ) async {
    final now = DateTime.now();
    DateTime daysAgo(int days) => DateTime(now.year, now.month, now.day - days);
    final orders = [
      _order(daysAgo(0), OrderStatus.pending),
      _order(daysAgo(6), OrderStatus.completed, paid: true, revisedTotal: 15),
      _order(daysAgo(7), OrderStatus.completed, paid: true),
      _order(daysAgo(1), OrderStatus.completed, paid: true, deleting: true),
      _order(daysAgo(-1), OrderStatus.completed, paid: true),
    ];

    await tester.pumpWidget(_screen(orders));
    expect(_metricValue('Orders placed', '2'), findsOneWidget);
    expect(_metricValue('Paid total', '₱19'), findsOneWidget);
    expect(find.text('Orders by day'), findsOneWidget);

    await tester.tap(find.text('30 days'));
    await tester.pumpAndSettle();
    expect(_metricValue('Orders placed', '3'), findsOneWidget);
    expect(_metricValue('Paid total', '₱23'), findsOneWidget);

    await tester.tap(find.text('Payments'));
    await tester.pumpAndSettle();
    expect(find.text('Paid totals by order date'), findsOneWidget);
    final breakdown = find.text('Daily breakdown');
    await tester.scrollUntilVisible(breakdown.hitTestable(), 150);
    await tester.pumpAndSettle();
    await tester.tap(breakdown.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('₱15'), findsOneWidget);
    expect(find.text('₱4'), findsNWidgets(2));
  });

  testWidgets(
    'payments are grouped by collection date and survive order removal',
    (tester) async {
      final today = DateUtils.dateOnly(DateTime.now());
      final placed = DateTime(today.year, today.month, today.day - 9);
      final order = _order(
        placed,
        OrderStatus.completed,
        paid: true,
        revisedTotal: 120,
      );
      final payment = PaymentRecord.forOrder(
        order,
        collectedAt: today.add(const Duration(hours: 9)),
        staffUid: 'shop-staff',
      );
      await tester.pumpWidget(_screen([order], payments: [payment]));
      expect(_metricValue('Orders placed', '0'), findsOneWidget);
      expect(_metricValue('Paid total', '₱120'), findsOneWidget);

      await tester.tap(find.text('Payments'));
      await tester.pumpAndSettle();
      expect(find.text('Paid totals by payment date'), findsOneWidget);
      await _chooseCustomDates(tester, placed, placed);
      expect(_metricValue('Orders placed', '1'), findsOneWidget);
      expect(_metricValue('Paid total', '₱0'), findsOneWidget);

      await _chooseCustomDates(tester, today, today);
      await tester.pumpWidget(_screen([], payments: [payment]));
      await tester.pumpAndSettle();
      expect(_metricValue('Orders placed', '0'), findsOneWidget);
      expect(_metricValue('Paid total', '₱120'), findsOneWidget);
      expect(find.text('Paid totals by payment date'), findsOneWidget);
    },
  );

  testWidgets('fits a narrow screen with larger text and live order changes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_screen([], scale: 2));
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    final picker = find.byType(DateRangePickerDialog);
    expect(picker, findsOneWidget);
    Navigator.of(tester.element(picker)).pop();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('No orders in this period'), 160);
    await tester.pumpAndSettle();
    expect(find.text('No orders in this period'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('30 days'), -160);
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 days'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _screen([_order(DateTime.now(), OrderStatus.pending)], scale: 2),
    );
    await tester.pumpAndSettle();
    expect(_metricValue('Orders placed', '1'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Payments'), 160);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Payments'));
    await tester.pumpAndSettle();
    expect(find.text('No paid orders in this period.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom dates include both ends and can be chosen again', (
    tester,
  ) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final start = DateTime(today.year, today.month, today.day - 10);
    final end = DateTime(today.year, today.month, today.day - 8);
    final nextDay = DateTime(end.year, end.month, end.day + 1);
    final orders = [
      _order(start.subtract(const Duration(seconds: 1)), OrderStatus.pending),
      _order(
        start.toUtc(),
        OrderStatus.completed,
        paid: true,
        revisedTotal: 15,
      ),
      _order(nextDay.subtract(const Duration(seconds: 1)), OrderStatus.pending),
      _order(nextDay, OrderStatus.completed, paid: true),
      _order(today, OrderStatus.pending),
    ];
    await tester.pumpWidget(_screen(orders));
    await _chooseCustomDates(tester, start, end);

    expect(_metricValue('Orders placed', '2'), findsOneWidget);
    expect(_metricValue('Paid total', '₱15'), findsOneWidget);
    expect(find.text('Orders by day'), findsOneWidget);

    await _chooseCustomDates(tester, end, end);
    expect(_metricValue('Orders placed', '1'), findsOneWidget);
    expect(_metricValue('Paid total', '₱0'), findsOneWidget);

    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    final picker = find.byType(DateRangePickerDialog);
    expect(picker, findsOneWidget);
    Navigator.of(tester.element(picker)).pop();
    await tester.pumpAndSettle();
    expect(_metricValue('Orders placed', '1'), findsOneWidget);

    await tester.tap(find.text('30 days'));
    await tester.pumpAndSettle();
    expect(_metricValue('Orders placed', '5'), findsOneWidget);
  });

  testWidgets('long custom ranges group the chart and include older orders', (
    tester,
  ) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final start = DateTime(today.year, today.month, today.day - 400);
    final orders = [
      _order(start, OrderStatus.completed, paid: true),
      _order(today, OrderStatus.pending),
    ];
    await tester.pumpWidget(_screen(orders));
    await _chooseCustomDates(tester, start, today);

    expect(_metricValue('Orders placed', '2'), findsOneWidget);
    expect(_metricValue('Paid total', '₱4'), findsOneWidget);
    expect(find.text('Orders over time'), findsOneWidget);
    expect(find.text('Each bar groups up to 14 days.'), findsOneWidget);
    expect(find.text('Date breakdown'), findsOneWidget);
  });

  testWidgets('rejection chart ranks reasons in the selected date range', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final today = DateUtils.dateOnly(DateTime.now());
    DateTime daysAgo(int days) =>
        DateTime(today.year, today.month, today.day - days);
    final unreadable = OrderRejectionReason.unreadablePdf.feedback!;
    final paper = OrderRejectionReason.paperUnavailable.feedback!;
    final pickup = OrderRejectionReason.pickupUnavailable.feedback!;
    final orders = [
      _order(today, OrderStatus.rejected, rejectionReason: paper),
      _order(today, OrderStatus.rejected, rejectionReason: unreadable),
      _order(
        daysAgo(1),
        OrderStatus.rejected,
        rejectionReason: '$unreadable\n\nThe last page did not open.',
      ),
      _order(daysAgo(1), OrderStatus.rejected, rejectionReason: 'Legacy note'),
      _order(
        today,
        OrderStatus.rejected,
        rejectionReason: paper,
        deleting: true,
      ),
      _order(daysAgo(10), OrderStatus.rejected, rejectionReason: pickup),
    ];
    await tester.pumpWidget(_screen(orders, scale: 1.5));
    await tester.scrollUntilVisible(find.text('Other'), 180);
    expect(_reasonCount('Unreadable PDF', '2'), findsOneWidget);
    expect(_reasonCount('Paper size unavailable', '1'), findsOneWidget);
    expect(_reasonCount('Other', '1'), findsOneWidget);
    expect(find.text('Pickup time unavailable'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Unreadable PDF')).dy,
      lessThan(tester.getTopLeft(find.text('Paper size unavailable')).dy),
    );

    await _chooseCustomDates(tester, daysAgo(10), daysAgo(10));
    await tester.scrollUntilVisible(find.text('Pickup time unavailable'), 180);
    expect(_reasonCount('Pickup time unavailable', '1'), findsOneWidget);
    expect(find.text('Unreadable PDF'), findsNothing);
    expect(find.text('Other'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rejection details show matching orders, exact reasons and times', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final today = DateUtils.dateOnly(DateTime.now());
    DateTime day(int offset) =>
        DateTime(today.year, today.month, today.day + offset);
    final newestStamp = day(-1).add(const Duration(hours: 10, minutes: 5));
    final earlierStamp = day(-1).add(const Duration(hours: 9, minutes: 40));
    final unreadable =
        '${OrderRejectionReason.unreadablePdf.feedback}\n\nBlank page 2.';
    final paper = OrderRejectionReason.paperUnavailable.feedback!;
    final orders = [
      _order(
        day(-2),
        OrderStatus.rejected,
        id: 'PP-LEGACY23',
        rejectionReason: 'Original note.',
      ),
      _order(
        day(-1),
        OrderStatus.rejected,
        id: 'PP-PAPER234',
        rejectionReason: paper,
        rejectedAt: earlierStamp,
      ),
      _order(
        day(-5),
        OrderStatus.rejected,
        id: 'PP-PDF23456',
        rejectionReason: unreadable,
        rejectedAt: newestStamp,
      ),
      _order(
        day(-2),
        OrderStatus.rejected,
        id: 'PP-OUTSIDE5',
        rejectionReason: 'Rejected after the selected dates.',
        rejectedAt: today,
      ),
      _order(
        day(-2),
        OrderStatus.rejected,
        id: 'PP-DELETED5',
        rejectionReason: 'Removed order.',
        rejectedAt: earlierStamp,
        deleting: true,
      ),
    ];
    final samples =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? copied;
    samples.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => samples.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(_screen(orders));
    await _chooseCustomDates(tester, day(-2), day(-1));
    final rejected = find.bySemanticsLabel('Rejected orders, 3');
    await tester.scrollUntilVisible(rejected.hitTestable(), 170);
    await tester.tap(rejected.hitTestable());
    await tester.pumpAndSettle();
    final title = find.text('Rejected orders');
    expect(title, findsOneWidget);
    expect(find.text('3 records'), findsOneWidget);
    expect(find.text('PP-PDF23456'), findsOneWidget);
    expect(find.text(unreadable), findsOneWidget);
    expect(
      find.text(
        'Rejected ${formatOrderDateTime(tester.element(title), newestStamp, includeYear: true)}',
      ),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text('PP-PDF23456')).dy,
      lessThan(tester.getTopLeft(find.text('PP-PAPER234')).dy),
    );

    await tester.scrollUntilVisible(
      find.text('Rejection time unavailable'),
      130,
    );
    expect(find.text('Original note.'), findsOneWidget);
    expect(find.text('PP-OUTSIDE5'), findsNothing);
    expect(find.text('PP-DELETED5'), findsNothing);
    final reasonFilter = find.byType(
      DropdownButtonFormField<OrderRejectionReason>,
    );
    await tester.scrollUntilVisible(reasonFilter.hitTestable(), -160);
    expect(find.text('All reasons'), findsOneWidget);
    await tester.tap(reasonFilter.hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unreadable PDF').last);
    await tester.pumpAndSettle();
    expect(find.text('1 of 3 records'), findsOneWidget);
    expect(find.text('PP-PAPER234'), findsNothing);
    await tester.tap(find.byTooltip('Copy order number'));
    await tester.pumpAndSettle();
    expect(copied, 'PP-PDF23456');
    expect(find.text('Order number copied.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows recent rejections even when no orders were placed', (
    tester,
  ) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final older = DateTime(today.year, today.month, today.day - 8);
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final order = _order(
      older,
      OrderStatus.rejected,
      rejectedAt: yesterday,
      rejectionReason: OrderRejectionReason.unreadablePdf.feedback!,
    );

    await tester.pumpWidget(_screen([order]));
    final rejected = find.bySemanticsLabel('Rejected orders, 1');
    await tester.scrollUntilVisible(rejected.hitTestable(), 160);
    expect(_reasonCount('Unreadable PDF', '1'), findsOneWidget);
    await tester.tap(rejected.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(order.id), findsOneWidget);
  });
}

Future<void> _chooseCustomDates(
  WidgetTester tester,
  DateTime start,
  DateTime end,
) async {
  final custom = find.text('Custom').hitTestable();
  await tester.scrollUntilVisible(custom, -160);
  await tester.pumpAndSettle();
  await tester.tap(custom);
  await tester.pumpAndSettle();
  final picker = find.byType(DateRangePickerDialog);
  final labels = MaterialLocalizations.of(tester.element(picker));
  await tester.tap(find.byTooltip(labels.inputDateModeButtonLabel));
  await tester.pumpAndSettle();
  final fields = find.descendant(of: picker, matching: find.byType(TextField));
  await tester.enterText(fields.at(0), labels.formatCompactDate(start));
  await tester.enterText(fields.at(1), labels.formatCompactDate(end));
  await tester.tap(find.text('Apply'));
  await tester.pumpAndSettle();
  expect(picker, findsNothing);
}

Finder _metricValue(String label, String value) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Card)),
  matching: find.text(value),
);

Finder _reasonCount(String label, String value) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Row)),
  matching: find.text(value),
);

Widget _screen(
  List<PrintOrder> orders, {
  double scale = 1,
  List<PaymentRecord> payments = const [],
}) => MaterialApp(
  theme: printPalTheme(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(
    body: ShopAnalytics(orders: orders, payments: payments),
  ),
);

PrintOrder _order(
  DateTime date,
  OrderStatus status, {
  bool paid = false,
  bool deleting = false,
  int? revisedTotal,
  String? rejectionReason,
  DateTime? rejectedAt,
  String id = 'PP-2345ABCD',
}) => PrintOrder(
  id: id,
  draft: OrderDraft(
    fileName: 'sample.pdf',
    pageCount: 1,
    pages: const [1],
    colorPages: const [],
    paperSize: PaperSize.a4,
    mode: PrintMode.blackAndWhite,
    doubleSided: false,
    copies: 1,
    instructions: '',
    customerName: 'Sample',
    phone: '09990000000',
    preferredPickup: date.add(const Duration(days: 1)),
  ),
  quote: const PrintQuote(
    rate: PrintRate(blackAndWhite: 4, color: 12),
    blackAndWhitePages: 1,
    colorPages: 0,
    copies: 1,
  ),
  createdAt: date,
  status: status,
  paid: paid,
  deleting: deleting,
  revisedTotal: revisedTotal,
  revisionApproved: revisedTotal != null,
  rejectionReason: rejectionReason,
  rejectedAt: rejectedAt,
);
