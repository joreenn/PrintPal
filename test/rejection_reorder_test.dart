import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_pal/customer_order.dart';
import 'package:print_pal/order_details.dart';
import 'package:print_pal/order_models.dart';
import 'package:print_pal/order_repository.dart';
import 'package:print_pal/order_store.dart';

void main() {
  test('the local rejection timestamp is saved with the decision', () async {
    final directory = await Directory.systemTemp.createTemp(
      'printpal_rejection_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final repository = OrderRepository(directory);
    final order = _sampleOrder();
    await repository.createOrder(
      order,
      Uint8List.fromList('%PDF-1.7'.codeUnits),
    );
    final store = await OrderStore.open(repository);
    addTearDown(store.dispose);

    final before = DateTime.now();
    await store.reject(order.id, 'Print settings unavailable.');
    final saved = (await repository.load()).orders.single;
    expect(saved.rejectedAt, isNotNull);
    expect(saved.rejectedAt!.isBefore(before), isFalse);
    expect(saved.rejectedAt!.isAfter(DateTime.now()), isFalse);
    expect(saved.rejectedAt, store.order(order.id)?.rejectedAt);
    expect(saved.rejectionReason, 'Print settings unavailable.');
    await expectLater(
      store.reject(order.id, 'Second decision'),
      throwsA(isA<OrderActionException>()),
    );
    expect(
      (await repository.load()).orders.single.rejectedAt,
      saved.rejectedAt,
    );
    final legacy = saved.toJson()..remove('rejectedAt');
    expect(PrintOrder.fromJson(legacy).rejectedAt, isNull);
  });

  test(
    'a confirmed timestamp survives the completion of the same write',
    () async {
      final timestamp = DateTime.utc(2026, 12, 10, 8, 15, 42);
      final backend = _FirestoreTimestampBackend(_sampleOrder(), timestamp);
      addTearDown(backend.updates.close);
      final store = await OrderStore.open(backend);
      addTearDown(store.dispose);

      await store.reject(backend.order.id, 'Shop closed.');
      expect(store.order(backend.order.id)?.rejectedAt, timestamp);
    },
  );

  testWidgets('staff feedback is required and kept if saving fails', (
    tester,
  ) async {
    final backend = _TestBackend(_sampleOrder());
    final store = await OrderStore.open(backend);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: OrderDetailsScreen(
          store: store,
          orderId: backend.order.id,
          isStaff: true,
        ),
      ),
    );

    await tester.tap(find.text('Reject order'));
    await tester.pumpAndSettle();
    final reject = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('Reject order'),
    );
    await tester.tap(reject);
    await tester.pumpAndSettle();
    expect(find.text('Choose a rejection reason.'), findsOneWidget);

    await tester.tap(find.text('Reason'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other').last);
    await tester.pumpAndSettle();
    await tester.tap(reject);
    await tester.pumpAndSettle();
    expect(find.text('Enter a reason for the customer.'), findsOneWidget);
    expect(backend.order.status, OrderStatus.pending);

    await tester.tap(find.text('Other'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unreadable PDF').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Page three is blank.');

    backend.failNextUpdate = true;
    await tester.tap(reject);
    await tester.pumpAndSettle();
    expect(find.text('Could not reject the order. Try again.'), findsOneWidget);
    expect(find.text('Page three is blank.'), findsOneWidget);
    expect(backend.order.status, OrderStatus.pending);

    await tester.tap(reject);
    await tester.pumpAndSettle();
    const feedback =
        'The shop could not open your PDF. Export a readable copy and upload it again.'
        '\n\nPage three is blank.';
    expect(backend.order.status, OrderStatus.rejected);
    expect(backend.order.rejectionReason, feedback);
    expect(find.byType(AlertDialog), findsNothing);

    PrintOrder? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: OrderDetailsScreen(
          store: store,
          orderId: backend.order.id,
          isStaff: false,
          onReorder: (order) => selected = order,
        ),
      ),
    );
    expect(find.text(feedback), findsOneWidget);
    await tester.tap(find.text('Fix and reorder'));
    expect(selected?.id, backend.order.id);
  });

  testWidgets('reorder keeps settings and can recover if the PDF is missing', (
    tester,
  ) async {
    final previous = _sampleOrder().copyWith(
      status: OrderStatus.rejected,
      rejectionReason: 'Choose a different pickup time.',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NewPrintOrderScreen(
          rates: RateTable.defaults,
          previousOrder: previous,
          readOriginalPdf: () async => throw StateError('Missing PDF'),
          onSubmit: (_, _) async => throw StateError('Unexpected submission'),
          onPlaced: (_) => fail('The order was placed without a PDF'),
        ),
      ),
    );

    expect(find.text('Choose a different pickup time.'), findsOneWidget);
    await tester.tap(find.text('Use original PDF'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Could not open the original PDF. Choose a PDF from your device.',
      ),
      findsOneWidget,
    );
    expect(find.text('Choose PDF'), findsOneWidget);
    await tester.ensureVisible(find.text('1, 3–4'));
    await tester.pumpAndSettle();
    expect(find.text('1, 3–4'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    final review = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Review order'),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      ),
    );
    expect(review.onPressed, isNull);
    expect(tester.takeException(), isNull);
  });
}

PrintOrder _sampleOrder() => PrintOrder(
  id: 'PP-2345ABCD',
  createdAt: DateTime.now(),
  draft: OrderDraft(
    fileName: 'sample.pdf',
    pageCount: 5,
    pages: const [1, 3, 4],
    colorPages: const [3],
    paperSize: PaperSize.a4,
    mode: PrintMode.mixed,
    doubleSided: true,
    copies: 2,
    instructions: 'Keep pages in order.',
    customerName: 'Sample Customer',
    phone: '09123456789',
    preferredPickup: DateTime.now().add(const Duration(days: 1)),
  ),
  quote: const PrintQuote(
    rate: PrintRate(blackAndWhite: 4, color: 12),
    colorPages: 1,
    blackAndWhitePages: 2,
    copies: 2,
  ),
);

class _TestBackend extends Fake implements OrderBackend {
  _TestBackend(this.order);

  PrintOrder order;
  bool failNextUpdate = false;

  @override
  Future<OrderData> load() async =>
      (orders: [order], rates: RateTable.defaults, payments: <PaymentRecord>[]);

  @override
  Stream<OrderData>? watch() => null;

  @override
  Future<OrderUpdate> updateOrder(
    String id,
    PrintOrder Function(PrintOrder) change,
  ) async {
    if (failNextUpdate) {
      failNextUpdate = false;
      throw StateError('Save failed');
    }
    order = change(order);
    return (order: order, payment: null);
  }
}

class _FirestoreTimestampBackend extends _TestBackend {
  _FirestoreTimestampBackend(super.order, this.timestamp);

  final DateTime timestamp;
  final updates = StreamController<OrderData>.broadcast(sync: true);

  @override
  Stream<OrderData> watch() => updates.stream;

  @override
  Future<OrderUpdate> updateOrder(
    String id,
    PrintOrder Function(PrintOrder) change,
  ) async {
    final pendingTimestamp = await super.updateOrder(id, change);
    order = pendingTimestamp.order.copyWith(rejectedAt: timestamp);
    updates.add((orders: [order], rates: RateTable.defaults, payments: []));
    return pendingTimestamp;
  }
}
