import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_pal/customer_order.dart';
import 'package:print_pal/order_input.dart';
import 'package:print_pal/order_models.dart';
import 'package:print_pal/order_repository.dart';
import 'package:print_pal/order_store.dart';

void main() {
  test('placing an order requires an 11-digit contact number', () async {
    final directory = await Directory.systemTemp.createTemp(
      'printpal_contact_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final repository = OrderRepository(directory);
    final store = await OrderStore.open(repository);
    addTearDown(store.dispose);
    final pdf = Uint8List.fromList('%PDF-1.7'.codeUnits);
    final rate = store.rates[PaperSize.a4];

    for (final phone in [
      '0917123456',
      '091712345678',
      '0917A234567',
      '+639171234567',
    ]) {
      await expectLater(
        store.place(_draft(phone: phone), pdf, displayedRate: rate),
        throwsA(
          isA<OrderActionException>().having(
            (error) => error.message,
            'message',
            'Enter an 11-digit contact number.',
          ),
        ),
      );
    }
    expect((await repository.load()).orders, isEmpty);

    final id = await store.place(
      _draft(phone: '09171234567'),
      pdf,
      displayedRate: rate,
    );
    expect(store.order(id)?.draft.phone, '09171234567');
  });

  test(
    'contact formatting retains the leading zero and requires 11 digits',
    () {
      const formatted = ' (0917) 123-4567 ';
      expect(validateContactNumber(formatted), isNull);
      expect(contactNumberDigits(formatted), '09171234567');
      expect(validateContactNumber('   '), 'Enter your contact number.');
    },
  );

  test('checkout allows real names and catches oversized notes', () {
    expect(validateCustomerName('   '), 'Enter your name.');
    expect(validateCustomerName('1234'), isNotNull);
    expect(validateCustomerName("João O’Neil"), isNull);
    expect(validateCustomerName('李'), isNull);
    expect(validatePrintingInstructions(''), isNull);
    expect(
      validatePrintingInstructions('A' * maxPrintingInstructionsLength),
      isNull,
    );
    expect(
      validatePrintingInstructions('A' * (maxPrintingInstructionsLength + 1)),
      isNotNull,
    );
  });

  testWidgets(
    'copies displays an error for malformed quantities without changing them',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: NewPrintOrderScreen(
            rates: RateTable.defaults,
            onSubmit: (_, _) async =>
                throw StateError('Unexpected order submission.'),
            onPlaced: (_) => fail('Unexpected order submission.'),
          ),
        ),
      );
      final copies = find.widgetWithText(TextFormField, 'Copies');
      await tester.ensureVisible(copies);
      for (final quantity in ['1.5', '-2', '0', '10000', '0x10']) {
        await tester.enterText(copies, quantity);
        await tester.pumpAndSettle();
        expect(find.text(printCopiesError), findsOneWidget);
        expect(tester.widget<TextFormField>(copies).controller?.text, quantity);
      }
      await tester.enterText(copies, '2');
      await tester.pumpAndSettle();
      expect(find.text(printCopiesError), findsNothing);
      expect(parseCopyCount('9999'), 9999);
    },
  );
}

OrderDraft _draft({required String phone}) => OrderDraft(
  fileName: 'sample.pdf',
  pageCount: 1,
  pages: const [1],
  colorPages: const [],
  paperSize: PaperSize.a4,
  mode: PrintMode.blackAndWhite,
  doubleSided: false,
  copies: 1,
  instructions: '',
  customerName: 'Sample Customer',
  phone: phone,
  preferredPickup: DateTime.now().add(const Duration(days: 1)),
);
