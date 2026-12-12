import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_pal/order_models.dart';
import 'package:print_pal/order_repository.dart';
import 'package:print_pal/order_store.dart';

void main() {
  test(
    'a mixed order keeps its quote and needs approval before printing',
    () async {
      final directory = await Directory.systemTemp.createTemp('printpal_test_');
      addTearDown(() => directory.delete(recursive: true));
      final repository = OrderRepository(directory);
      final store = await OrderStore.open(repository);
      addTearDown(store.dispose);
      final pickup = DateTime.now().add(const Duration(days: 1));
      final draft = OrderDraft(
        fileName: 'research.pdf',
        pageCount: 10,
        pages: List.generate(10, (index) => index + 1),
        colorPages: const [9, 10],
        paperSize: PaperSize.a4,
        mode: PrintMode.mixed,
        doubleSided: true,
        copies: 2,
        instructions: 'Keep pages in original order.',
        customerName: 'Demo Customer',
        phone: '09123456789',
        preferredPickup: pickup,
      );
      final displayedRate = store.rates[PaperSize.a4];
      // This test starts after the PDF picker and renderer have validated the file.
      final pdf = Uint8List.fromList('%PDF-1.7'.codeUnits);
      final id = await store.place(draft, pdf, displayedRate: displayedRate);
      expect(store.order(id)?.quote.blackAndWhiteSubtotal, 64);
      expect(store.order(id)?.quote.colorSubtotal, 48);
      expect(store.order(id)?.total, 112);
      await expectLater(store.delete(id), throwsA(isA<OrderActionException>()));

      await store.updateRates(
        RateTable({
          PaperSize.short: store.rates[PaperSize.short],
          PaperSize.a4: const PrintRate(blackAndWhite: 5, color: 14),
          PaperSize.long: store.rates[PaperSize.long],
        }),
      );
      expect(store.order(id)?.total, 112);
      await expectLater(
        store.place(draft, pdf, displayedRate: displayedRate),
        throwsA(isA<OrderActionException>()),
      );

      await store.accept(id, pickup);
      await store.revise(id, total: 120, reason: 'Corrected printing quote');
      await expectLater(
        store.advance(id, expectedStatus: OrderStatus.accepted),
        throwsA(isA<OrderActionException>()),
      );
      expect(store.order(id)?.status, OrderStatus.accepted);
      await expectLater(
        store.approveRevision(id, 112),
        throwsA(isA<OrderActionException>()),
      );
      await store.approveRevision(id, 120);
      await store.advance(id, expectedStatus: OrderStatus.accepted);
      expect(store.order(id)?.status, OrderStatus.printing);
      await expectLater(
        store.advance(id, expectedStatus: OrderStatus.accepted),
        throwsA(isA<OrderActionException>()),
      );
      expect(store.order(id)?.status, OrderStatus.printing);
      await store.advance(id, expectedStatus: OrderStatus.printing);
      expect(store.order(id)?.status, OrderStatus.readyForPickup);
      final beforePayment = DateTime.now();
      await store.complete(id);
      final payment = store.payments.single;
      expect(payment.orderId, id);
      expect(payment.amount, 120);
      expect(payment.method, 'payAtPickup');
      expect(payment.collectedAt!.isBefore(beforePayment), isFalse);
      expect(payment.collectedAt!.isAfter(DateTime.now()), isFalse);
      await expectLater(
        store.complete(id),
        throwsA(isA<OrderActionException>()),
      );
      expect(store.payments, [payment]);

      final reopened = await OrderStore.open(repository);
      addTearDown(reopened.dispose);
      expect(reopened.order(id)?.status, OrderStatus.completed);
      expect(reopened.order(id)?.paid, isTrue);
      expect(reopened.order(id)?.paymentRecorded, isTrue);
      expect(reopened.order(id)?.total, 120);
      expect(reopened.order(id)?.quote.total, 112);
      expect(await reopened.readPdf(id), pdf);
      expect(reopened.rates[PaperSize.a4].color, 14);

      await reopened.delete(id);
      expect(reopened.order(id), isNull);
      expect(reopened.payments.single.toJson(), payment.toJson());
      final saved = await repository.load();
      expect(saved.orders, isEmpty);
      expect(saved.payments.single.toJson(), payment.toJson());
      await expectLater(
        reopened.readPdf(id),
        throwsA(isA<FileSystemException>()),
      );
    },
  );

  test('deleting an older paid order preserves an undated payment', () async {
    final directory = await Directory.systemTemp.createTemp('printpal_test_');
    addTearDown(() => directory.delete(recursive: true));
    final placed = DateTime.utc(2026, 12, 7, 3);
    final order = PrintOrder(
      id: 'PP-2345ABCD',
      status: OrderStatus.completed,
      createdAt: placed,
      paid: true,
      draft: OrderDraft(
        fileName: 'legacy.pdf',
        pageCount: 1,
        pages: const [1],
        colorPages: const [],
        paperSize: PaperSize.a4,
        mode: PrintMode.blackAndWhite,
        doubleSided: false,
        copies: 2,
        instructions: '',
        customerName: 'Demo Customer',
        phone: '09123456789',
        preferredPickup: placed.add(const Duration(days: 1)),
      ),
      quote: PrintQuote(
        rate: RateTable.defaults[PaperSize.a4],
        blackAndWhitePages: 1,
        colorPages: 0,
        copies: 2,
      ),
    );
    await File.fromUri(directory.uri.resolve('orders.json')).writeAsString(
      jsonEncode({
        'orders': [order.toJson()],
        'rates': RateTable.defaults.toJson(),
      }),
    );
    final repository = OrderRepository(directory);
    final store = await OrderStore.open(repository);
    addTearDown(store.dispose);
    expect(store.payments, isEmpty);
    await store.delete(order.id);

    final saved = await repository.load();
    final payment = saved.payments.single;
    expect(saved.orders, isEmpty);
    expect(payment.orderId, order.id);
    expect(payment.amount, 8);
    expect(payment.collectedAt, isNull);
    expect(payment.staffUid, isNull);
    expect(payment.reportDate, placed);
    expect(store.payments.single.toJson(), payment.toJson());
  });
}
