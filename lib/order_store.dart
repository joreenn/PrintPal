import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'order_input.dart';
import 'order_models.dart';
import 'order_repository.dart';

class OrderActionException implements Exception {
  const OrderActionException(this.message);
  final String message;

  @override
  String toString() => message;
}

class OrderStore extends ChangeNotifier {
  OrderStore._(
    this._repository,
    this._orders,
    this._rates,
    this._payments,
    this._currentOrderOnly,
  );

  static Future<OrderStore> open(
    OrderBackend repository, {
    bool currentOrderOnly = false,
  }) async {
    final state = await repository.load();
    final store = OrderStore._(
      repository,
      List.unmodifiable(state.orders),
      state.rates,
      List.unmodifiable(state.payments),
      currentOrderOnly,
    );
    store._watchOrders();
    return store;
  }

  final OrderBackend _repository;
  final bool _currentOrderOnly;
  final Random _random = Random.secure();
  List<PrintOrder> _orders;
  RateTable _rates;
  List<PaymentRecord> _payments;
  StreamSubscription<OrderData>? _subscription;
  Future<void> _pendingWrite = Future.value();
  bool _disposed = false;
  bool _syncFailed = false;
  bool _reconnecting = false;

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  List<PrintOrder> get orders => _orders;
  RateTable get rates => _rates;
  List<PaymentRecord> get payments => _payments;
  bool get syncFailed => _syncFailed;
  bool get reconnecting => _reconnecting;

  void _watchOrders() {
    _subscription = _repository.watch()?.listen(
      (state) {
        _syncFailed = false;
        _reconnecting = false;
        _publish(state.orders, state.rates, payments: state.payments);
      },
      onError: (Object error) {
        if (_disposed) return;
        _syncFailed = true;
        _reconnecting = false;
        debugPrint('PrintPal order updates failed (${error.runtimeType}).');
        notifyListeners();
      },
    );
  }

  Future<void> reconnect() async {
    if (!_syncFailed || _reconnecting || _disposed) return;
    _reconnecting = true;
    notifyListeners();
    await _subscription?.cancel();
    if (!_disposed) _watchOrders();
  }

  PrintOrder? order(String id) {
    for (final item in _orders) {
      if (item.id == id) return item;
    }
    return null;
  }

  Future<Uint8List> readPdf(String id) => _repository.readPdf(id);

  Future<String> place(
    OrderDraft draft,
    Uint8List pdf, {
    required PrintRate displayedRate,
  }) => _serialize(() async {
    _validateDraft(draft, pdf);
    final rate = _rates[draft.paperSize];
    if (rate.blackAndWhite != displayedRate.blackAndWhite ||
        rate.color != displayedRate.color) {
      throw const OrderActionException(
        'Rates changed. Reopen New Order to review the new prices.',
      );
    }
    String id;
    do {
      const characters = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
      final suffix = List.generate(
        8,
        (_) => characters[_random.nextInt(characters.length)],
      ).join();
      id = 'PP-$suffix';
    } while (order(id) != null ||
        _payments.any((payment) => payment.orderId == id));
    final item = PrintOrder(
      id: id,
      draft: draft,
      quote: PrintQuote(
        rate: rate,
        blackAndWhitePages: draft.pages.length - draft.colorPages.length,
        colorPages: draft.colorPages.length,
        copies: draft.copies,
      ),
      createdAt: DateTime.now(),
    );
    await _repository.createOrder(item, pdf);
    _publish([
      item,
      if (!_currentOrderOnly) ..._orders.where((order) => order.id != id),
    ], _rates);
    return id;
  });

  Future<void> accept(String id, DateTime pickup) => _update(id, (item) {
    _requirePending(item);
    if (!pickup.isAfter(DateTime.now())) {
      throw const OrderActionException('Choose a future pickup time.');
    }
    return item.copyWith(status: OrderStatus.accepted, confirmedPickup: pickup);
  });

  Future<void> revise(
    String id, {
    required int total,
    required String reason,
  }) => _update(id, (item) {
    if (item.status != OrderStatus.pending &&
        item.status != OrderStatus.accepted) {
      throw const OrderActionException('This order can no longer be revised.');
    }
    if (total <= 0 || total == item.total || reason.trim().isEmpty) {
      throw const OrderActionException(
        'Enter a different positive total and a reason.',
      );
    }
    return item.copyWith(
      revisedTotal: total,
      revisionReason: reason.trim(),
      revisionApproved: false,
    );
  });

  Future<void> reject(String id, String reason) => _update(id, (item) {
    _requirePending(item);
    if (reason.trim().isEmpty) {
      throw const OrderActionException(
        'Enter a reason for rejecting this order.',
      );
    }
    return item.copyWith(
      status: OrderStatus.rejected,
      rejectionReason: reason.trim(),
    );
  });

  Future<void> approveRevision(String id, int total) => _update(id, (item) {
    if (item.status == OrderStatus.rejected ||
        !item.awaitsApproval ||
        item.revisedTotal != total) {
      throw const OrderActionException(
        'This price revision is no longer available.',
      );
    }
    return item.copyWith(revisionApproved: true);
  });

  Future<void> advance(
    String id, {
    required OrderStatus expectedStatus,
  }) => _update(id, (item) {
    if (item.status != expectedStatus) {
      throw const OrderActionException(
        'The order status has changed. Check the latest status and try again.',
      );
    }
    if (item.awaitsApproval) {
      throw const OrderActionException(
        'Wait for the customer to approve the revised total.',
      );
    }
    return switch (item.status) {
      OrderStatus.accepted => item.copyWith(status: OrderStatus.printing),
      OrderStatus.printing => item.copyWith(status: OrderStatus.readyForPickup),
      _ => throw const OrderActionException(
        'This order cannot move to the next status.',
      ),
    };
  });

  Future<void> complete(String id) => _update(id, (item) {
    if (item.status != OrderStatus.readyForPickup) {
      throw const OrderActionException(
        'The order must be ready for pickup first.',
      );
    }
    return item.copyWith(status: OrderStatus.completed, paid: true);
  });

  Future<void> updateRates(RateTable rates) => _serialize(() async {
    await _repository.updateRates(rates);
    _publish(_orders, rates);
  });

  Future<void> delete(String id) => _serialize(() async {
    PaymentRecord? payment;
    try {
      payment = await _repository.deleteOrder(id, (item) {
        if (item.status != OrderStatus.completed &&
            item.status != OrderStatus.rejected) {
          throw const OrderActionException(
            'Only completed or rejected orders can be deleted.',
          );
        }
      });
    } catch (_) {
      try {
        final state = await _repository.load();
        _publish(state.orders, state.rates, payments: state.payments);
      } catch (error) {
        debugPrint('PrintPal could not refresh orders (${error.runtimeType}).');
      }
      rethrow;
    }
    _rememberPayment(payment);
    _publish(_orders.where((order) => order.id != id), _rates);
  });

  Future<void> _update(String id, PrintOrder Function(PrintOrder) change) =>
      _serialize(() async {
        if (order(id) == null) {
          throw const OrderActionException('Order not found.');
        }
        final (order: updated, :payment) = await _repository.updateOrder(id, (
          item,
        ) {
          if (item.deleting) {
            throw const OrderActionException('This order is being deleted.');
          }
          return change(item);
        });
        _rememberPayment(payment);
        _publish(
          _orders.map((item) {
            if (item.id != id) return item;
            // The Firestore listener can deliver the server timestamp first.
            if (updated.status == OrderStatus.rejected &&
                updated.rejectedAt == null &&
                item.status == OrderStatus.rejected &&
                item.rejectedAt != null) {
              return item;
            }
            return updated;
          }),
          _rates,
        );
      });

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _pendingWrite.then((_) => action());
    _pendingWrite = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  void _rememberPayment(PaymentRecord? payment) {
    if (_disposed ||
        payment == null ||
        _payments.any((item) => item.orderId == payment.orderId)) {
      return;
    }
    _payments = List.unmodifiable([..._payments, payment]);
  }

  void _publish(
    Iterable<PrintOrder> orders,
    RateTable rates, {
    List<PaymentRecord>? payments,
  }) {
    if (_disposed) return;
    _orders = List.unmodifiable(orders);
    _rates = rates;
    if (payments != null) _payments = List.unmodifiable(payments);
    notifyListeners();
  }

  void _requirePending(PrintOrder item) {
    if (item.status != OrderStatus.pending) {
      throw const OrderActionException('This order is no longer pending.');
    }
  }

  void _validateDraft(OrderDraft draft, Uint8List pdf) {
    if (pdf.isEmpty || !draft.fileName.toLowerCase().endsWith('.pdf')) {
      throw const OrderActionException('Choose a PDF to print.');
    }
    if (pdf.lengthInBytes > maxPdfBytes) {
      throw const OrderActionException(pdfSizeError);
    }
    final pages = draft.pages.toSet();
    final colorPages = draft.colorPages.toSet();
    if (draft.copies < 1 || draft.copies > maxPrintCopies) {
      throw const OrderActionException(printCopiesError);
    }
    if (pages.length > maxPrintPages) {
      throw const OrderActionException(printPagesError);
    }
    if (pages.isEmpty ||
        pages.length != draft.pages.length ||
        pages.any((page) => page < 1 || page > draft.pageCount) ||
        colorPages.length != draft.colorPages.length ||
        !pages.containsAll(colorPages) ||
        (draft.mode == PrintMode.blackAndWhite && colorPages.isNotEmpty) ||
        (draft.mode == PrintMode.mixed && colorPages.isEmpty) ||
        (draft.mode == PrintMode.color && colorPages.length != pages.length)) {
      throw const OrderActionException('Check your copies and selected pages.');
    }
    final message =
        validateCustomerName(draft.customerName) ??
        validateContactNumber(draft.phone) ??
        validatePrintingInstructions(draft.instructions);
    if (message != null) {
      throw OrderActionException(message);
    }
    if (!draft.preferredPickup.isAfter(DateTime.now())) {
      throw const OrderActionException('Choose a future pickup time.');
    }
  }
}
