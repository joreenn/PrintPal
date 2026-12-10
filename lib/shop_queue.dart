import 'package:flutter/material.dart';

import 'order_models.dart';

enum ShopQueueFilter {
  active('Active', Icons.print_outlined, 'No active orders'),
  today('Today’s pickups', Icons.event_outlined, 'No confirmed pickups today'),
  ready('Ready', Icons.inventory_2_outlined, 'Nothing ready for pickup'),
  history('History', Icons.history, 'No order history');

  const ShopQueueFilter(this.label, this.icon, this.emptyMessage);

  final String label;
  final IconData icon;
  final String emptyMessage;

  bool includes(PrintOrder order, DateTime now) => switch (this) {
    active => const {
      OrderStatus.pending,
      OrderStatus.accepted,
      OrderStatus.printing,
    }.contains(order.status),
    today =>
      !order.deleting &&
          const {
            OrderStatus.accepted,
            OrderStatus.printing,
            OrderStatus.readyForPickup,
          }.contains(order.status) &&
          DateUtils.isSameDay(order.confirmedPickup?.toLocal(), now.toLocal()),
    ready => order.status == OrderStatus.readyForPickup,
    history =>
      order.status == OrderStatus.completed ||
          order.status == OrderStatus.rejected,
  };

  List<PrintOrder> visibleOrders(
    Iterable<PrintOrder> orders, {
    required DateTime now,
    required String query,
  }) {
    if (query.trim().isNotEmpty) {
      final search = _searchKey(query);
      if (search.isEmpty) return [];
      return orders
          .where((order) => _searchKey(order.id).contains(search))
          .toList()
        ..sort(_decisionFirst);
    }
    final visible = orders.where((order) => includes(order, now)).toList();
    if (this == active) {
      visible.sort(_decisionFirst);
    } else if (this == today) {
      visible.sort((a, b) {
        final time = a.confirmedPickup!.compareTo(b.confirmedPickup!);
        return time != 0 ? time : a.id.compareTo(b.id);
      });
    }
    return visible;
  }

  static final _searchSeparators = RegExp(r'[\s-]+');

  static String _searchKey(String value) =>
      value.toUpperCase().replaceAll(_searchSeparators, '');

  static int _decisionFirst(PrintOrder a, PrintOrder b) {
    final aPending = a.status == OrderStatus.pending;
    final bPending = b.status == OrderStatus.pending;
    if (aPending != bPending) return aPending ? -1 : 1;
    final byDate = aPending
        ? a.createdAt.compareTo(b.createdAt)
        : b.createdAt.compareTo(a.createdAt);
    return byDate != 0 ? byDate : a.id.compareTo(b.id);
  }
}
