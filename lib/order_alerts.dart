import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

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

  void onAlert(void Function(Map<String, dynamic>)? callback) {
    _onAlert = callback;
  }

  void onOpen(VoidCallback? callback) {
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
    unawaited(_listen(api, session));
  }

  Future<void> _listen(Api api, String session) async {
    final available = await _invoke('prepare');
    if (!available || _session != session || api.session != session) return;
    _subscription = api.watchAlerts().listen((alert) {
      if (_session == session && api.session == session) {
        _deliver(alert);
        if (alertPreferences.soundEnabled) {
          unawaited(_invoke('playSound', alert));
        }
        if (alertPreferences.vibrationEnabled) {
          unawaited(_invoke('vibrate', alert));
        }
        if (alertPreferences.notificationsEnabled) {
          unawaited(_invoke('show', alert));
        }
      }
    }, onError: (Object _) {});
  }

  void _deliver(Map<String, dynamic> alert) => _onAlert?.call(alert);

  void stop() {
    web_alerts.stopStaffAlerts();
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
