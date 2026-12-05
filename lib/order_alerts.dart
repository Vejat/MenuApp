import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'alert_preferences.dart';
import 'api.dart';
import 'staff_alerts_stub.dart'
    if (dart.library.js_interop) 'staff_alerts_web.dart'
    as web_alerts;

class OrderAlerts {
  static const _channel = MethodChannel('menuapp/orders');
  StreamSubscription<Map<String, dynamic>>? _subscription;
  String? _session;
  void Function(Map<String, dynamic>)? _onAlert;
  VoidCallback? _onOpen;
  Map<String, String>? _openedFromPush;
  final Map<String, DateTime> _recent = {};
  StreamSubscription<RemoteMessage>? _foregroundPush;
  StreamSubscription<RemoteMessage>? _openedPush;
  StreamSubscription<String>? _tokenRefresh;

  void onAlert(void Function(Map<String, dynamic>)? callback) {
    _onAlert = callback;
  }

  Future<void> prepareNativeNotifications() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      await _invoke('prepare');
    }
  }

  void onOpen(VoidCallback? callback) {
    _onOpen = callback;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _channel.setMethodCallHandler(
      callback == null
          ? null
          : (call) async {
              if (call.method == 'alertOpened') callback();
            },
    );
  }

  Future<Map<String, String>?> takeOpenedAlert() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    final pushAlert = _openedFromPush;
    _openedFromPush = null;
    if (pushAlert != null) return pushAlert;
    try {
      return await _channel.invokeMapMethod<String, String>('takeOpenedAlert');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  void start(Api api) {
    final session = api.session;
    if (session == null || _session == session) {
      return;
    }
    _session = session;
    if (kIsWeb) {
      web_alerts.startStaffAlerts(api, onAlert: _deliver);
      return;
    }
    if (defaultTargetPlatform != TargetPlatform.android) return;
    _foregroundPush = FirebaseMessaging.onMessage.listen((message) {
      _handleAlert(_messageData(message));
    });
    _openedPush = FirebaseMessaging.onMessageOpenedApp.listen(
      _handleOpenedPush,
    );
    _tokenRefresh = FirebaseMessaging.instance.onTokenRefresh.listen((token) {
      if (_session == session && api.session == session) {
        unawaited(
          api.request('/push/mobile/subscribe', body: {'token': token}),
        );
      }
    });
    unawaited(
      FirebaseMessaging.instance.getInitialMessage().then((message) {
        if (message != null) _handleOpenedPush(message);
      }),
    );
    unawaited(_listen(api, session));
  }

  Map<String, dynamic> _messageData(RemoteMessage message) => {
    ...message.data,
    if (message.notification?.title != null)
      'title': message.notification!.title,
    if (message.notification?.body != null) 'body': message.notification!.body,
  };

  void _handleOpenedPush(RemoteMessage message) {
    _openedFromPush = {
      'type': message.data['type'] ?? '',
      'id': message.data['id'] ?? '',
    };
    _handleAlert(_messageData(message));
    _onOpen?.call();
  }

  void _handleAlert(Map<String, dynamic> alert) {
    final type = alert['type']?.toString();
    final id = alert['id']?.toString();
    if (type == null || id == null) return;
    final key = '$type:$id';
    final now = DateTime.now();
    final previous = _recent[key];
    _recent.removeWhere((_, time) => now.difference(time).inSeconds > 10);
    if (previous != null && now.difference(previous).inSeconds < 10) return;
    _recent[key] = now;
    _deliver(alert);
    if (alertPreferences.soundEnabled) unawaited(_invoke('playSound', alert));
    if (alertPreferences.vibrationEnabled) unawaited(_invoke('vibrate', alert));
    if (alertPreferences.notificationsEnabled) {
      _invoke('show', {
        ...alert,
        'table': alert['table']?.toString() ?? 'MenuApp',
      });
    }
  }

  Future<void> _listen(Api api, String session) async {
    final available = await _invoke('prepare');
    if (!available || _session != session || api.session != session) return;
    _subscription = api.watchAlerts().listen((alert) {
      if (_session == session && api.session == session) {
        _handleAlert(alert);
      }
    }, onError: (Object _) {});
  }

  void _deliver(Map<String, dynamic> alert) => _onAlert?.call(alert);

  void stop() {
    web_alerts.stopStaffAlerts();
    unawaited(_foregroundPush?.cancel());
    unawaited(_openedPush?.cancel());
    unawaited(_tokenRefresh?.cancel());
    _foregroundPush = null;
    _openedPush = null;
    _tokenRefresh = null;
    _session = null;
    final subscription = _subscription;
    _subscription = null;
    if (subscription != null) {
      unawaited(subscription.cancel());
      unawaited(_invoke('clear'));
    }
  }

  Future<bool> _invoke(String method, [Map<String, dynamic>? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
      return true;
    } on PlatformException catch (error) {
      debugPrint('No se pudo procesar una notificación: ${error.code}');
    } on MissingPluginException {
      // The channel is only implemented by the Android application.
    }
    return false;
  }
}
