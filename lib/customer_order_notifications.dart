import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';

import 'order_notification.dart';

class CustomerOrderNotifications {
  CustomerOrderNotifications({
    required this.ownerId,
    required this.onOpened,
    required this.onForeground,
  });

  final String ownerId;
  final ValueChanged<OrderNotification> onOpened;
  final ValueChanged<OrderNotification> onForeground;
  final _messaging = FirebaseMessaging.instance;
  final _devices = FirebaseFirestore.instance.collection('notificationDevices');
  final _installationIds = <String>{};
  final _subscriptions = <StreamSubscription<Object?>>[];
  AppLifecycleListener? _lifecycle;
  bool _active = true;
  bool _disposed = false;
  bool _registering = false;
  bool _permitted = false;
  String? _lastOpened;
  String? _lastForeground;

  bool get _currentAccount =>
      !_disposed &&
      _active &&
      FirebaseAuth.instance.currentUser?.uid == ownerId;

  void start() {
    _subscriptions.addAll([
      _messaging.onRegistered.listen(
        (id) => unawaited(_rememberDevice(id)),
        onError: _logError,
      ),
      FirebaseMessaging.onMessage.listen(
        (message) => _receive(message, opened: false),
        onError: _logError,
      ),
      FirebaseMessaging.onMessageOpenedApp.listen(
        (message) => _receive(message, opened: true),
        onError: _logError,
      ),
    ]);
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_register()));
    unawaited(_readInitialMessage());
    unawaited(_register(askPermission: true));
  }

  Future<void> _register({bool askPermission = false}) async {
    if (!_currentAccount || _registering) return;
    _registering = true;
    try {
      if (!await _messaging.isSupported() || !_currentAccount) return;
      final settings = askPermission
          ? await _messaging.requestPermission()
          : await _messaging.getNotificationSettings();
      _permitted =
          settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
      if (_permitted && _currentAccount) await _messaging.register();
    } catch (error) {
      _logError(error);
    } finally {
      _registering = false;
    }
  }

  Future<void> _rememberDevice(String id) async {
    if (!_currentAccount ||
        !_permitted ||
        !RegExp(r'^[a-zA-Z0-9_-]{22}$').hasMatch(id)) {
      return;
    }
    _installationIds.add(id);
    try {
      await _devices.doc(id).set({
        'ownerId': ownerId,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (error) {
      _logError(error);
    }
  }

  Future<void> _readInitialMessage() async {
    try {
      final message = await _messaging.getInitialMessage();
      if (message != null) _receive(message, opened: true);
    } catch (error) {
      _logError(error);
    }
  }

  void _receive(RemoteMessage message, {required bool opened}) {
    if (!_currentAccount) return;
    final notice = OrderNotification.forCustomer(message.data, ownerId);
    if (notice == null) return;

    if (opened) {
      if (_lastOpened == notice.id) return;
      _lastOpened = notice.id;
      onOpened(notice);
    } else {
      if (_lastForeground == notice.id) return;
      _lastForeground = notice.id;
      onForeground(notice);
    }
  }

  Future<void> suspendForSignOut() async {
    _active = false;
    try {
      await Future.wait([
        for (final id in _installationIds) _devices.doc(id).delete(),
        if (_permitted) _messaging.unregister(),
      ]).timeout(const Duration(seconds: 3));
    } catch (error) {
      _logError(error);
    }
  }

  void resumeIfSignedIn() {
    _active = true;
    unawaited(_register());
  }

  void dispose() {
    _disposed = true;
    _lifecycle?.dispose();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
  }

  void _logError(Object error) {
    debugPrint(
      'PrintPal notification operation failed (${error.runtimeType}).',
    );
  }
}
