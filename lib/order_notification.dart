import 'order_models.dart';

enum OrderNotificationKind {
  readyForPickup('Your print order is ready for pickup.'),
  priceApproval('Review the updated price for your print order.'),
  pickupChanged('The shop changed your pickup time.');

  const OrderNotificationKind(this.message);
  final String message;

  static OrderNotificationKind? forChange(PrintOrder before, PrintOrder after) {
    if (before.status == OrderStatus.printing &&
        after.status == OrderStatus.readyForPickup) {
      return readyForPickup;
    }
    if (after.awaitsApproval &&
        after.revisedTotal != before.revisedTotal &&
        (after.status == OrderStatus.pending ||
            after.status == OrderStatus.accepted)) {
      return priceApproval;
    }
    final previousPickup =
        before.confirmedPickup ?? before.draft.preferredPickup;
    if (after.confirmedPickup case final pickup?
        when after.status == OrderStatus.accepted &&
            !pickup.isAtSameMomentAs(previousPickup)) {
      return pickupChanged;
    }
    return null;
  }

  Object? valueFor(PrintOrder order) => switch (this) {
    readyForPickup => null,
    priceApproval => order.revisedTotal,
    pickupChanged => order.confirmedPickup?.toUtc().toIso8601String(),
  };
}

class OrderNotification {
  const OrderNotification._({
    required this.id,
    required this.orderId,
    required this.ownerId,
    required this.kind,
  });

  static final _orderIdPattern = RegExp(
    r'^PP-[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{8}$',
  );
  static final _idPattern = RegExp(r'^[a-zA-Z0-9]{20}$');

  static OrderNotification? forCustomer(
    Map<String, dynamic> data,
    String customerId,
  ) {
    if (data['type'] != 'printpalOrderUpdate') return null;
    final id = data['notificationId'];
    final orderId = data['orderId'];
    final ownerId = data['ownerId'];
    final kind = OrderNotificationKind.values
        .where((kind) => kind.name == data['kind'])
        .firstOrNull;
    if (id is! String ||
        !_idPattern.hasMatch(id) ||
        orderId is! String ||
        !_orderIdPattern.hasMatch(orderId) ||
        ownerId is! String ||
        ownerId != customerId ||
        kind == null) {
      return null;
    }
    return OrderNotification._(
      id: id,
      orderId: orderId,
      ownerId: ownerId,
      kind: kind,
    );
  }

  final String id;
  final String orderId;
  final String ownerId;
  final OrderNotificationKind kind;
}
