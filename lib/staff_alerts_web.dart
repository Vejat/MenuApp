import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';

import 'alert_preferences.dart';
import 'api.dart';

@JS('menuAppPlayStaffAlert')
external void _playStaffAlert(JSString type);
@JS('menuAppVibrateStaffAlert')
external void _vibrateStaffAlert(JSString type);

StreamSubscription<Map<String, dynamic>>? _subscription;
String? _session;
final Map<String, DateTime> _recent = {};

void startStaffAlerts(Api api, {void Function(Map<String, dynamic>)? onAlert}) {
  final session = api.session;
  if (session == null || _session == session) return;
  stopStaffAlerts();
  _session = session;
  _subscription = api.watchAlerts().listen((alert) {
    if (_session != session || api.session != session) return;
    onAlert?.call(alert);
    final type = alert['type'];
    final id = alert['id'];
    if (type is! String || id == null || type == 'order_ready') return;
    final key = '$type:$id';
    final now = DateTime.now();
    if (now.difference(_recent[key] ?? DateTime(0)) <
        const Duration(seconds: 6)) {
      return;
    }
    _recent[key] = now;
    if (_recent.length > 100) _recent.remove(_recent.keys.first);
    if (alertPreferences.soundEnabled) {
      try {
        _playStaffAlert(type.toJS);
      } catch (error) {
        debugPrint('Sonido web no disponible: $error');
      }
    }
    if (alertPreferences.vibrationEnabled) {
      try {
        _vibrateStaffAlert(type.toJS);
      } catch (error) {
        debugPrint('Vibración web no disponible: $error');
      }
    }
  }, onError: (Object _) {});
}

void stopStaffAlerts() {
  _session = null;
  unawaited(_subscription?.cancel());
  _subscription = null;
  _recent.clear();
}
