import 'package:flutter_test/flutter_test.dart';
import 'package:print_pal/order_models.dart';
import 'package:print_pal/order_notification.dart';

void main() {
  test(
    'alerts cover ready orders, revised prices, and different pickup times',
    () {
      final pending = _order();
      final printing = pending.copyWith(status: OrderStatus.printing);
      expect(
        OrderNotificationKind.forChange(
          printing,
          printing.copyWith(status: OrderStatus.readyForPickup),
        ),
        OrderNotificationKind.readyForPickup,
      );

      final revised = pending.copyWith(revisedTotal: 20);
      expect(
        OrderNotificationKind.forChange(pending, revised),
        OrderNotificationKind.priceApproval,
      );
      expect(OrderNotificationKind.priceApproval.valueFor(revised), 20);
      expect(
        OrderNotificationKind.forChange(
          revised,
          revised.copyWith(revisionApproved: true),
        ),
        isNull,
      );

      final confirmed = pending.copyWith(
        status: OrderStatus.accepted,
        confirmedPickup: pending.draft.preferredPickup,
      );
      expect(OrderNotificationKind.forChange(pending, confirmed), isNull);
      final changed = confirmed.copyWith(
        confirmedPickup: pending.draft.preferredPickup.add(
          const Duration(hours: 1),
        ),
      );
      expect(
        OrderNotificationKind.forChange(pending, changed),
        OrderNotificationKind.pickupChanged,
      );
      expect(OrderNotificationKind.forChange(changed, changed), isNull);
    },
  );

  test(
    'a notification can only target its intended customer and a valid order',
    () {
      const data = {
        'type': 'printpalOrderUpdate',
        'notificationId': '1234567890mnopqrstuv',
        'ownerId': 'customer-a',
        'orderId': 'PP-2345ABCD',
        'kind': 'readyForPickup',
      };
      final notice = OrderNotification.forCustomer(data, 'customer-a');
      expect(notice?.orderId, 'PP-2345ABCD');
      expect(notice?.kind, OrderNotificationKind.readyForPickup);
      expect(OrderNotification.forCustomer(data, 'customer-b'), isNull);
      expect(
        OrderNotification.forCustomer({...data, 'kind': 'other'}, 'customer-a'),
        isNull,
      );
      expect(
        OrderNotification.forCustomer({
          ...data,
          'orderId': 'invalid',
        }, 'customer-a'),
        isNull,
      );
    },
  );
}

PrintOrder _order() {
  final pickup = DateTime.utc(2026, 12, 15, 4);
  return PrintOrder(
    id: 'PP-2345ABCD',
    createdAt: pickup.subtract(const Duration(days: 1)),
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
      customerName: 'Sample Customer',
      phone: '09123456789',
      preferredPickup: pickup,
    ),
    quote: PrintQuote(
      rate: RateTable.defaults[PaperSize.a4],
      blackAndWhitePages: 1,
      colorPages: 0,
      copies: 1,
    ),
  );
}
