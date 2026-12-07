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
