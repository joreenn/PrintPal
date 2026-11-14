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
      await store.complete(id);

      final reopened = await OrderStore.open(repository);
      addTearDown(reopened.dispose);
      expect(reopened.order(id)?.status, OrderStatus.completed);
      expect(reopened.order(id)?.paid, isTrue);
      expect(reopened.order(id)?.total, 120);
      expect(reopened.order(id)?.quote.total, 112);
      expect(await reopened.readPdf(id), pdf);
      expect(reopened.rates[PaperSize.a4].color, 14);

      await reopened.delete(id);
      expect(reopened.order(id), isNull);
      expect((await repository.load()).orders, isEmpty);
      await expectLater(
        reopened.readPdf(id),
        throwsA(isA<FileSystemException>()),
      );
    },
  );
}
