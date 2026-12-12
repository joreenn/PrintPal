import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'order_models.dart';

typedef OrderData = ({
  List<PrintOrder> orders,
  RateTable rates,
  List<PaymentRecord> payments,
});
typedef OrderUpdate = ({PrintOrder order, PaymentRecord? payment});

abstract interface class OrderBackend {
  Future<OrderData> load();
  Stream<OrderData>? watch();
  Future<void> createOrder(PrintOrder order, Uint8List pdf);
  Future<OrderUpdate> updateOrder(
    String id,
    PrintOrder Function(PrintOrder) change,
  );
  Future<PaymentRecord?> deleteOrder(
    String id,
    void Function(PrintOrder) validate,
  );
  Future<void> updateRates(RateTable rates);
  Future<Uint8List> readPdf(String id);
}

/// Stores the order history and submitted documents on the current device.
class OrderRepository implements OrderBackend {
  OrderRepository(this._directory);

  final Directory _directory;

  File _file(String name) => File.fromUri(_directory.uri.resolve(name));

  File get _state => _file('orders.json');
  File get _backup => _file('orders.json.bak');

  File _pdf(String id) {
    if (id.isEmpty || RegExp(r'[^a-zA-Z0-9_-]').hasMatch(id)) {
      throw ArgumentError.value(id, 'id', 'Invalid order ID');
    }
    return _file('order-$id.pdf');
  }

  @override
  Future<OrderData> load() async {
    final snapshot = await _state.exists() ? _state : _backup;
    if (!await snapshot.exists()) {
      return (
        orders: <PrintOrder>[],
        rates: RateTable.defaults,
        payments: <PaymentRecord>[],
      );
    }

    final data =
        jsonDecode(await snapshot.readAsString()) as Map<String, dynamic>;
    final orders = data['orders'] as List<dynamic>;
    return (
      orders: orders
          .map((order) => PrintOrder.fromJson(order as Map<String, dynamic>))
          .toList(),
      rates: RateTable.fromJson(data['rates'] as Map<String, dynamic>),
      payments: [
        for (final payment in data['payments'] as List<dynamic>? ?? [])
          PaymentRecord.fromJson(payment as Map<String, dynamic>),
      ],
    );
  }

  @override
  Stream<OrderData>? watch() => null;

  @override
  Future<void> createOrder(PrintOrder order, Uint8List pdf) async {
    final state = await load();
    if (state.payments.any((payment) => payment.orderId == order.id)) {
      throw StateError('An earlier payment uses this order number.');
    }
    await _savePdf(order.id, pdf);
    try {
      await _save(
        orders: [order, ...state.orders],
        rates: state.rates,
        payments: state.payments,
      );
    } catch (_) {
      await _discardTemporary(_pdf(order.id));
      rethrow;
    }
  }

  @override
  Future<OrderUpdate> updateOrder(
    String id,
    PrintOrder Function(PrintOrder) change,
  ) async {
    final state = await load();
    final index = state.orders.indexWhere((order) => order.id == id);
    if (index == -1) throw StateError('Order not found.');
    final current = state.orders[index];
    var updated = change(current);
    if (current.status == OrderStatus.pending &&
        updated.status == OrderStatus.rejected) {
      updated = updated.copyWith(rejectedAt: DateTime.now());
    }
    PaymentRecord? payment;
    if (!current.hasPayment && updated.hasPayment) {
      payment = PaymentRecord.forOrder(updated, collectedAt: DateTime.now());
      updated = updated.copyWith(paymentRecorded: true);
    } else if (updated.deleting &&
        updated.hasPayment &&
        !state.payments.any((payment) => payment.orderId == id)) {
      if (updated.paymentRecorded) {
        throw StateError('The recorded payment could not be found.');
      }
      payment = PaymentRecord.forOrder(updated);
    }
    if (payment != null) state.payments.add(payment);
    state.orders[index] = updated;
    await _save(
      orders: state.orders,
      rates: state.rates,
      payments: state.payments,
    );
    return (order: updated, payment: payment);
  }

  @override
  Future<PaymentRecord?> deleteOrder(
    String id,
    void Function(PrintOrder) validate,
  ) async {
    final result = await updateOrder(id, (order) {
      validate(order);
      return order.copyWith(deleting: true);
    });
    final state = await load();
    final pdf = _pdf(id);
    if (await pdf.exists()) await pdf.delete();
    await _save(
      orders: state.orders.where((order) => order.id != id).toList(),
      rates: state.rates,
      payments: state.payments,
      removePrevious: true,
    );
    return result.payment;
  }

  @override
  Future<void> updateRates(RateTable rates) async {
    final state = await load();
    await _save(orders: state.orders, rates: rates, payments: state.payments);
  }

  Future<void> _save({
    required List<PrintOrder> orders,
    required RateTable rates,
    required List<PaymentRecord> payments,
    bool removePrevious = false,
  }) async {
    await _directory.create(recursive: true);
    final temporary = _file('orders.json.tmp');
    try {
      final data = {
        'orders': orders.map((order) => order.toJson()).toList(),
        'rates': rates.toJson(),
        'payments': payments.map((payment) => payment.toJson()).toList(),
      };
      await temporary.writeAsString(jsonEncode(data), flush: true);

      // Preserve the last snapshot if the app stops between the two renames.
      if (await _state.exists()) {
        await _state.rename(_backup.path);
      }
      await temporary.rename(_state.path);
      if (removePrevious) await _discardTemporary(_backup);
    } catch (_) {
      await _discardTemporary(temporary);
      rethrow;
    }
  }

  Future<void> _savePdf(String id, Uint8List bytes) async {
    final destination = _pdf(id);
    if (await destination.exists()) {
      throw StateError('A PDF already exists for this order.');
    }
    await _directory.create(recursive: true);

    final temporary = File('${destination.path}.tmp');
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(destination.path);
    } catch (_) {
      await _discardTemporary(temporary);
      rethrow;
    }
  }

  @override
  Future<Uint8List> readPdf(String id) => _pdf(id).readAsBytes();

  Future<void> _discardTemporary(File temporary) async {
    try {
      if (await temporary.exists()) {
        await temporary.delete();
      }
    } on FileSystemException {
      // Keep the original write error. A later save can replace the temp file.
    }
  }
}
