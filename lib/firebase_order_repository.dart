import 'dart:async';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'order_models.dart';
import 'order_repository.dart';
import 'order_store.dart' show OrderActionException;

class FirebaseOrderRepository implements OrderBackend {
  FirebaseOrderRepository({
    required FirebaseFirestore firestore,
    required FirebaseStorage storage,
    required String uid,
    required bool isStaff,
  }) : _firestore = firestore,
       _storage = storage,
       _uid = uid,
       _isStaff = isStaff;

  final FirebaseFirestore _firestore;
  final FirebaseStorage _storage;
  final String _uid;
  final bool _isStaff;

  CollectionReference<Map<String, dynamic>> get _orders =>
      _firestore.collection('orders');

  Query<Map<String, dynamic>> get _visibleOrders =>
      _isStaff ? _orders : _orders.where('ownerId', isEqualTo: _uid);

  DocumentReference<Map<String, dynamic>> get _rates =>
      _firestore.collection('settings').doc('rates');

  Reference _pdf(String ownerId, String id) =>
      _storage.ref('order-pdfs/$ownerId/$id/document.pdf');

  @override
  Future<OrderData> load() async {
    final (orders, rates) = await (_visibleOrders.get(), _rates.get()).wait;
    return (orders: _decodeOrders(orders), rates: _decodeRates(rates));
  }

  @override
  Stream<OrderData> watch() => Stream.multi((controller) {
    List<PrintOrder>? orders;
    RateTable? rates;

    void emit() {
      final currentOrders = orders;
      final currentRates = rates;
      if (currentOrders != null && currentRates != null) {
        controller.add((orders: currentOrders, rates: currentRates));
      }
    }

    final orderUpdates = _visibleOrders
        .snapshots()
        .map(_decodeOrders)
        .listen(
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
    controller.onCancel = () async {
      await Future.wait([orderUpdates.cancel(), rateUpdates.cancel()]);
    };
  });

  @override
  Future<void> createOrder(PrintOrder order, Uint8List pdf) async {
    if (pdf.lengthInBytes > maxPdfBytes) {
      throw const OrderActionException(pdfSizeError);
    }

    final document = _orders.doc(order.id);
    final file = _pdf(_uid, order.id);
    await file.putData(pdf, SettableMetadata(contentType: 'application/pdf'));
    try {
      await _firestore.runTransaction<void>((transaction) async {
        // The order is still private to the uploader until this write succeeds.
        // Collision and ownership checks also run in the security rules.
        final rates = _decodeRates(await transaction.get(_rates));
        final current = rates[order.draft.paperSize];
        final quoted = order.quote.rate;
        if (current.blackAndWhite != quoted.blackAndWhite ||
            current.color != quoted.color) {
          throw const OrderActionException(
            'Rates changed. Reopen New Order to review the new prices.',
          );
        }
        transaction.set(document, {...order.toJson(), 'ownerId': _uid});
      });
    } catch (_) {
      try {
        // Storage rules preserve the file if the order write actually committed.
        await _deletePdf(file);
      } on FirebaseException {
        // Keep the original submission error.
      }
      rethrow;
    }
  }

  @override
  Future<PrintOrder> updateOrder(
    String id,
    PrintOrder Function(PrintOrder) change,
  ) => _firestore.runTransaction((transaction) async {
    final document = _orders.doc(id);
    final data = _requireOrder(await transaction.get(document));
    final current = PrintOrder.fromJson(data);
    if (current.deleting) {
      throw const OrderActionException('This order is being deleted.');
    }
    final updated = change(current);
    transaction.update(document, updated.toJson());
    return updated;
  });

  @override
  Future<void> deleteOrder(
    String id,
    void Function(PrintOrder) validate,
  ) async {
    if (!_isStaff) {
      throw const OrderActionException('Only shop staff can delete orders.');
    }

    final document = _orders.doc(id);
    final ownerId = await _firestore.runTransaction<String?>((
      transaction,
    ) async {
      final data = (await transaction.get(document)).data();
      if (data == null) return null;
      final order = PrintOrder.fromJson(data);
      validate(order);
      if (!order.deleting) {
        transaction.update(document, {'deleting': true});
      }
      return data['ownerId'] as String;
    });
    if (ownerId == null) return;

    // A saved marker makes an interrupted deletion safe to retry.
    await _deletePdf(_pdf(ownerId, id));
    await document.delete();
  }

  @override
  Future<void> updateRates(RateTable rates) => _rates.set(rates.toJson());

  @override
  Future<Uint8List> readPdf(String id) async {
    final data = _requireOrder(await _orders.doc(id).get());
    if (data['deleting'] == true) {
      throw const OrderActionException('This order is being deleted.');
    }
    final pdf = await _pdf(data['ownerId'] as String, id).getData(maxPdfBytes);
    if (pdf == null) {
      throw const OrderActionException('The PDF could not be opened.');
    }
    return pdf;
  }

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
      try {
        final order = PrintOrder.fromJson(document.data());
        if (_isStaff || !order.deleting) {
          orders.add(order);
        }
      } catch (error) {
        if (error is! TypeError &&
            error is! FormatException &&
            error is! ArgumentError) {
          rethrow;
        }
        // Firestore rules cannot verify every element of a page-number list.
        debugPrint('Unable to read Firestore order ${document.id}.');
      }
    }
    orders.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return orders;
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
