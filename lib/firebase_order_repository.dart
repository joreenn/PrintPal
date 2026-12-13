import 'dart:async';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'cloudinary_pdf_service.dart';
import 'order_models.dart';
import 'order_notification.dart';
import 'order_repository.dart';
import 'order_store.dart' show OrderActionException;

class FirebaseOrderRepository implements OrderBackend {
  FirebaseOrderRepository({
    required FirebaseFirestore firestore,
    required FirebaseStorage? storage,
    required String uid,
    required bool isStaff,
    bool isGuest = false,
    CloudinaryPdfService? cloudinary,
  }) : assert(!isStaff || !isGuest),
       _firestore = firestore,
       _storage = storage,
       _uid = uid,
       _isStaff = isStaff,
       _isGuest = isGuest,
       _cloudinary = cloudinary;

  final FirebaseFirestore _firestore;
  final FirebaseStorage? _storage;
  final String _uid;
  final bool _isStaff;
  final bool _isGuest;
  final CloudinaryPdfService? _cloudinary;

  CollectionReference<Map<String, dynamic>> get _orders =>
      _firestore.collection('orders');

  CollectionReference<Map<String, dynamic>> get _payments =>
      _firestore.collection('payments');

  Query<Map<String, dynamic>> get _visibleOrders =>
      _isStaff ? _orders : _orders.where('ownerId', isEqualTo: _uid);

  DocumentReference<Map<String, dynamic>> get _guestOrder =>
      _firestore.collection('guestOrders').doc(_uid);

  DocumentReference<Map<String, dynamic>> get _rates =>
      _firestore.collection('settings').doc('rates');

  Reference _pdf(String ownerId, String id) {
    final storage = _storage;
    if (storage == null) {
      throw const OrderActionException('Firebase Storage is unavailable.');
    }
    return storage.ref('order-pdfs/$ownerId/$id/document.pdf');
  }

  @override
  Future<OrderData> load() async {
    final (orders, rates, payments) = await (
      _loadOrders(),
      _rates.get(),
      _loadPayments(),
    ).wait;
    return (orders: orders, rates: _decodeRates(rates), payments: payments);
  }

  Future<List<PaymentRecord>> _loadPayments() async =>
      _isStaff ? _decodePayments(await _payments.get()) : const [];

  Future<List<PrintOrder>> _loadOrders() async {
    if (!_isGuest) return _decodeOrders(await _visibleOrders.get());
    final id = _guestOrderId(await _guestOrder.get());
    return id == null ? [] : _decodeGuestOrder(await _orders.doc(id).get());
  }

  Stream<List<PrintOrder>> _watchOrders() {
    if (!_isGuest) return _visibleOrders.snapshots().map(_decodeOrders);

    return Stream.multi((controller) {
      StreamSubscription<List<PrintOrder>>? trackedOrder;
      var generation = 0;
      String? trackedId;

      void switchOrder(String? id) {
        if (id == trackedId && trackedOrder != null) return;
        trackedId = id;
        final current = ++generation;
        unawaited(trackedOrder?.cancel());
        trackedOrder = null;
        if (id == null) {
          controller.add([]);
          return;
        }

        trackedOrder = _orders
            .doc(id)
            .snapshots()
            .map(_decodeGuestOrder)
            .listen(
              (orders) {
                if (generation == current) controller.add(orders);
              },
              onError: (Object error, StackTrace stack) async {
                // Firestore can revoke the old order listener before delivering
                // the pointer's replacement event to the client.
                if (generation != current) return;
                if (error is FirebaseException &&
                    error.code == 'permission-denied') {
                  try {
                    final latest = await _guestOrder.get(
                      const GetOptions(source: Source.server),
                    );
                    if (generation != current) return;
                    final latestId = _guestOrderId(latest);
                    if (id != latestId) {
                      switchOrder(latestId);
                      return;
                    }
                  } catch (_) {
                    // Report the original listener error if we cannot refresh.
                  }
                }
                if (generation == current) controller.addError(error, stack);
              },
            );
      }

      final pointer = _guestOrder
          .snapshots()
          .map(_guestOrderId)
          .listen(
            switchOrder,
            onError: (Object error, StackTrace stack) {
              generation++;
              unawaited(trackedOrder?.cancel());
              trackedOrder = null;
              controller.addError(error, stack);
            },
          );
      controller.onCancel = () async {
        generation++;
        await Future.wait([
          pointer.cancel(),
          if (trackedOrder != null) trackedOrder!.cancel(),
        ]);
      };
    });
  }

  @override
  Stream<OrderData> watch() => Stream.multi((controller) {
    List<PrintOrder>? orders;
    RateTable? rates;
    List<PaymentRecord>? payments = _isStaff ? null : const [];

    void emit() {
      final currentOrders = orders;
      final currentRates = rates;
      final currentPayments = payments;
      if (currentOrders != null &&
          currentRates != null &&
          currentPayments != null) {
        controller.add((
          orders: currentOrders,
          rates: currentRates,
          payments: currentPayments,
        ));
      }
    }

    final orderUpdates = _watchOrders().listen(
      (value) {
        orders = value;
        emit();
      },
      onError: (Object error, StackTrace stack) {
        orders = null;
        controller.addError(error, stack);
      },
    );
    final rateUpdates = _rates
        .snapshots()
        .map(_decodeRates)
        .listen(
          (value) {
            rates = value;
            emit();
          },
          onError: (Object error, StackTrace stack) {
            rates = null;
            controller.addError(error, stack);
          },
        );
    final paymentUpdates = _isStaff
        ? _payments
              .snapshots(includeMetadataChanges: true)
              .map(_decodePayments)
              .listen(
                (value) {
                  payments = value;
                  emit();
                },
                onError: (Object error, StackTrace stack) {
                  payments = null;
                  controller.addError(error, stack);
                },
              )
        : null;
    controller.onCancel = () async {
      await Future.wait([
        orderUpdates.cancel(),
        rateUpdates.cancel(),
        if (paymentUpdates != null) paymentUpdates.cancel(),
      ]);
    };
  });

  @override
  Future<void> createOrder(PrintOrder order, Uint8List pdf) async {
    if (pdf.lengthInBytes > maxPdfBytes) {
      throw const OrderActionException(pdfSizeError);
    }

    if (_isGuest) {
      final currentId = _guestOrderId(await _guestOrder.get());
      if (currentId != null) {
        _requireGuestOrderFinished(await _orders.doc(currentId).get());
      }
    }

    final document = _orders.doc(order.id);
    final cloudinary = _cloudinary;
    if (cloudinary != null) {
      // The PDF server reconciles uploads that fail before it confirms receipt.
      await cloudinary.upload(order.id, pdf);
    }
    try {
      if (cloudinary == null) {
        await _pdf(
          _uid,
          order.id,
        ).putData(pdf, SettableMetadata(contentType: 'application/pdf'));
      }
      await _firestore.runTransaction<void>((transaction) async {
        // The order is still private to the uploader until this write succeeds.
        // Collision and ownership checks also run in the security rules.
        final rates = _decodeRates(await transaction.get(_rates));
        if (_isGuest) {
          final currentId = _guestOrderId(await transaction.get(_guestOrder));
          if (currentId != null) {
            _requireGuestOrderFinished(
              await transaction.get(_orders.doc(currentId)),
            );
          }
        }
        final current = rates[order.draft.paperSize];
        final quoted = order.quote.rate;
        if (current.blackAndWhite != quoted.blackAndWhite ||
            current.color != quoted.color) {
          throw const OrderActionException(
            'Rates changed. Reopen New Order to review the new prices.',
          );
        }
        transaction.set(document, {
          ...order.toJson(),
          'ownerId': _uid,
          if (cloudinary != null) 'pdfBackend': 'cloudinary',
        });
        if (_isGuest) transaction.set(_guestOrder, {'orderId': order.id});
      });
    } catch (_) {
      try {
        // The PDF backend preserves the file if the order write committed.
        if (cloudinary != null) {
          await cloudinary.delete(order.id);
        } else {
          await _deletePdf(_pdf(_uid, order.id));
        }
      } catch (_) {
        // Keep the original submission error.
      }
      rethrow;
    }
  }

  @override
  Future<OrderUpdate> updateOrder(
    String id,
    PrintOrder Function(PrintOrder) change,
  ) => _firestore.runTransaction((transaction) async {
    final document = _orders.doc(id);
    final data = _requireOrder(await transaction.get(document));
    final current = _readOrder(data);
    if (current.deleting) {
      throw const OrderActionException('This order is being deleted.');
    }
    var updated = change(current);
    if (!current.hasPayment && updated.hasPayment) {
      updated = updated.copyWith(paymentRecorded: true);
      final payment = PaymentRecord.forOrder(updated, staffUid: _uid);
      transaction.set(_payments.doc(id), {
        ...payment.toJson(),
        'orderCreatedAt': data['createdAt'],
        'collectedAt': FieldValue.serverTimestamp(),
      });
    }
    final updates = updated.toJson()..remove('rejectedAt');
    if (current.status == OrderStatus.pending &&
        updated.status == OrderStatus.rejected) {
      updates['rejectedAt'] = FieldValue.serverTimestamp();
    }
    if (OrderNotificationKind.forChange(current, updated) case final kind?
        when _cloudinary != null) {
      final notification = _firestore.collection('orderNotifications').doc();
      transaction.set(notification, {
        'orderId': id,
        'ownerId': data['ownerId'],
        'kind': kind.name,
        'value': kind.valueFor(updated),
        'createdAt': FieldValue.serverTimestamp(),
        'sendAfter': FieldValue.serverTimestamp(),
      });
      updates['notificationId'] = notification.id;
    }
    transaction.update(document, updates);
    // The payments listener provides the server-confirmed collection time.
    return (order: updated, payment: null);
  });

  @override
  Future<PaymentRecord?> deleteOrder(
    String id,
    void Function(PrintOrder) validate,
  ) async {
    if (!_isStaff) {
      throw const OrderActionException('Only shop staff can delete orders.');
    }

    final document = _orders.doc(id);
    final pdfLocation = await _firestore
        .runTransaction<
          ({String ownerId, bool cloudinary, PaymentRecord? payment})?
        >((transaction) async {
          final data = (await transaction.get(document)).data();
          if (data == null) return null;
          final order = _readOrder(data);
          validate(order);
          final usesCloudinary = data['pdfBackend'] == 'cloudinary';
          final ownerId = data['ownerId'] as String;
          if (usesCloudinary) {
            _requireCloudinary();
          } else {
            _pdf(ownerId, id);
          }
          PaymentRecord? payment;
          if (order.hasPayment) {
            final reference = _payments.doc(id);
            final saved = (await transaction.get(reference)).data();
            if (saved != null) {
              payment = _readPayment(saved);
            } else {
              if (order.paymentRecorded) {
                throw const OrderActionException(
                  'The recorded payment could not be found.',
                );
              }
              payment = PaymentRecord.forOrder(order);
              transaction.set(reference, {
                ...payment.toJson(),
                'orderCreatedAt': data['createdAt'],
              });
            }
          }
          if (!order.deleting) {
            transaction.update(document, {'deleting': true});
          }
          return (
            ownerId: ownerId,
            cloudinary: usesCloudinary,
            payment: payment,
          );
        });
    if (pdfLocation == null) return null;

    // A saved marker makes an interrupted deletion safe to retry.
    if (pdfLocation.cloudinary) {
      await _requireCloudinary().delete(id);
    } else {
      await _deletePdf(_pdf(pdfLocation.ownerId, id));
    }
    await document.delete();
    return pdfLocation.payment;
  }

  @override
  Future<void> updateRates(RateTable rates) => _rates.set(rates.toJson());

  @override
  Future<Uint8List> readPdf(String id) async {
    final data = _requireOrder(await _orders.doc(id).get());
    if (data['deleting'] == true) {
      throw const OrderActionException('This order is being deleted.');
    }
    if (data['pdfBackend'] == 'cloudinary') {
      return _requireCloudinary().read(id);
    }
    final pdf = await _pdf(data['ownerId'] as String, id).getData(maxPdfBytes);
    if (pdf == null) {
      throw const OrderActionException('The PDF could not be opened.');
    }
    return pdf;
  }

  CloudinaryPdfService _requireCloudinary() =>
      _cloudinary ??
      (throw const OrderActionException('The PDF service is unavailable.'));

  Future<void> _deletePdf(Reference file) async {
    try {
      await file.delete();
    } on FirebaseException catch (error) {
      if (error.code != 'object-not-found') rethrow;
    }
  }

  List<PrintOrder> _decodeOrders(QuerySnapshot<Map<String, dynamic>> snapshot) {
    final orders = <PrintOrder>[];
    for (final document in snapshot.docs) {
      final order = _decodeOrder(document);
      if (order != null) orders.add(order);
    }
    orders.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return orders;
  }

  List<PaymentRecord> _decodePayments(
    QuerySnapshot<Map<String, dynamic>> snapshot,
  ) => [
    for (final document in snapshot.docs)
      if (!document.metadata.hasPendingWrites) _readPayment(document.data()),
  ];

  static PaymentRecord _readPayment(Map<String, dynamic> data) =>
      PaymentRecord.fromJson({
        ...data,
        'collectedAt': (data['collectedAt'] as Timestamp?)
            ?.toDate()
            .toUtc()
            .toIso8601String(),
      });

  String? _guestOrderId(DocumentSnapshot<Map<String, dynamic>> snapshot) =>
      snapshot.data()?['orderId'] as String?;

  void _requireGuestOrderFinished(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    if (!snapshot.exists) return;
    final status = snapshot.data()?['status'];
    if (status != OrderStatus.completed.name &&
        status != OrderStatus.rejected.name) {
      throw const OrderActionException(
        'Wait until your current order is finished before placing another.',
      );
    }
  }

  List<PrintOrder> _decodeGuestOrder(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) => [?_decodeOrder(snapshot)];

  PrintOrder? _decodeOrder(DocumentSnapshot<Map<String, dynamic>> snapshot) {
    final data = snapshot.data();
    if (data == null) return null;
    try {
      final order = _readOrder(data);
      return _isStaff || !order.deleting ? order : null;
    } catch (error) {
      if (error is! TypeError &&
          error is! FormatException &&
          error is! ArgumentError) {
        rethrow;
      }
      // Firestore rules cannot verify every element of a page-number list.
      debugPrint('Unable to read Firestore order ${snapshot.id}.');
      return null;
    }
  }

  static PrintOrder _readOrder(Map<String, dynamic> data) {
    final order = PrintOrder.fromJson(data);
    final timestamp = data['rejectedAt'];
    return timestamp is Timestamp
        ? order.copyWith(rejectedAt: timestamp.toDate())
        : order;
  }

  RateTable _decodeRates(DocumentSnapshot<Map<String, dynamic>> snapshot) {
    final data = snapshot.data();
    return data == null ? RateTable.defaults : RateTable.fromJson(data);
  }

  Map<String, dynamic> _requireOrder(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data();
    if (data == null) {
      throw const OrderActionException('Order not found.');
    }
    return data;
  }
}
