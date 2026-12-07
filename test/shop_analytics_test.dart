import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_pal/order_models.dart';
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
    expect(_metricValue('Paid total', '₱15'), findsOneWidget);
    expect(find.text('Orders by day'), findsOneWidget);

    await tester.tap(find.text('30 days'));
    await tester.pumpAndSettle();
    expect(_metricValue('Orders placed', '3'), findsOneWidget);
    expect(_metricValue('Paid total', '₱19'), findsOneWidget);

    await tester.tap(find.text('Payments'));
    await tester.pumpAndSettle();
    expect(find.text('Paid totals by order date'), findsOneWidget);
    await tester.ensureVisible(find.text('Daily breakdown'));
    await tester.tap(find.text('Daily breakdown'));
    await tester.pumpAndSettle();
    expect(find.text('₱15'), findsOneWidget);
    expect(find.text('₱4'), findsOneWidget);
  });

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
}

Future<void> _chooseCustomDates(
  WidgetTester tester,
  DateTime start,
  DateTime end,
) async {
  await tester.tap(find.text('Custom'));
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

Widget _screen(List<PrintOrder> orders, {double scale = 1}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(body: ShopAnalytics(orders: orders)),
);

PrintOrder _order(
  DateTime date,
  OrderStatus status, {
  bool paid = false,
  bool deleting = false,
  int? revisedTotal,
}) => PrintOrder(
  id: 'PP-2345ABCD',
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
);
