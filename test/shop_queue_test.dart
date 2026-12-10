import 'package:flutter_test/flutter_test.dart';
import 'package:print_pal/order_models.dart';
import 'package:print_pal/shop_queue.dart';

void main() {
  final today = DateTime(2026, 12, 10);

  test('active queue prioritizes pending orders and search covers history', () {
    final oldestPending = _order('PP-ABCD2345', OrderStatus.pending, today);
    final recent = today.add(const Duration(hours: 1));
    final newerPending = _order('PP-EFGH2345', OrderStatus.pending, recent);
    final accepted = _order('PP-JKLM2345', OrderStatus.accepted, recent);
    final completed = _order('PP-NPQR2345', OrderStatus.completed, today);
    final orders = [completed, accepted, newerPending, oldestPending];

    final active = ShopQueueFilter.active;
    expect(active.visibleOrders(orders, now: today, query: ''), [
      oldestPending,
      newerPending,
      accepted,
    ]);
    expect(
      active.visibleOrders(orders, now: today, query: '  pp npqr-2345  '),
      [completed],
    );
    expect(
      ShopQueueFilter.today.visibleOrders(orders, now: today, query: 'efgh'),
      [newerPending],
    );
    expect(active.visibleOrders(orders, now: today, query: 'unknown'), isEmpty);
  });

  test('today includes only open confirmed pickups on the local date', () {
    final early = _order(
      'PP-ABCD2345',
      OrderStatus.readyForPickup,
      today,
      confirmedPickup: today.toUtc(),
    );
    final late = _order(
      'PP-EFGH2345',
      OrderStatus.printing,
      today,
      confirmedPickup: today.add(const Duration(hours: 18)).toUtc(),
    );
    final orders = [
      late,
      _order('PP-JKLM2345', OrderStatus.pending, today),
      _order(
        'PP-NPQR2345',
        OrderStatus.accepted,
        today,
        confirmedPickup: today.subtract(const Duration(minutes: 1)),
      ),
      _order(
        'PP-STUV2345',
        OrderStatus.readyForPickup,
        today,
        confirmedPickup: DateTime(2026, 12, 11),
      ),
      _order(
        'PP-WXYZ2345',
        OrderStatus.completed,
        today,
        confirmedPickup: today.add(const Duration(hours: 10)),
      ),
      early,
    ];

    expect(ShopQueueFilter.today.visibleOrders(orders, now: today, query: ''), [
      early,
      late,
    ]);
  });
}

PrintOrder _order(
  String id,
  OrderStatus status,
  DateTime createdAt, {
  DateTime? confirmedPickup,
}) => PrintOrder(
  id: id,
  status: status,
  createdAt: createdAt,
  confirmedPickup: confirmedPickup,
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
    preferredPickup: createdAt,
  ),
  quote: const PrintQuote(
    rate: PrintRate(blackAndWhite: 4, color: 12),
    blackAndWhitePages: 1,
    colorPages: 0,
    copies: 1,
  ),
);
