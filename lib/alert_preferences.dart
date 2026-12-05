import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';

class AlertPreferences extends ChangeNotifier {
  AlertPreferences._();

  static final instance = AlertPreferences._();
  static const _storage = FlutterSecureStorage();

  bool soundEnabled = true;
  bool vibrationEnabled = true;
  bool notificationsEnabled = !kIsWeb;
  bool loaded = false;

  String _key(String name) => 'staff_alert_${Api.base}_$name';

  Future<void> load() async {
    if (loaded) return;
    try {
      soundEnabled = await _readBool('sound', soundEnabled);
      vibrationEnabled = await _readBool('vibration', vibrationEnabled);
      notificationsEnabled = await _readBool(
        'notifications',
        notificationsEnabled,
      );
    } catch (_) {
      // Keep platform defaults if secure storage is unavailable.
    } finally {
      loaded = true;
      notifyListeners();
    }
  }

  Future<bool> _readBool(String name, bool fallback) async {
    final value = await _storage.read(key: _key(name));
    return value == null ? fallback : value == 'true';
  }

  Future<void> setSound(bool enabled) => _set('sound', enabled, () {
    soundEnabled = enabled;
  });

  Future<void> setVibration(bool enabled) => _set('vibration', enabled, () {
    vibrationEnabled = enabled;
  });

  Future<void> setNotifications(bool enabled) =>
      _set('notifications', enabled, () => notificationsEnabled = enabled);

  Future<void> _set(String name, bool value, VoidCallback update) async {
    update();
    notifyListeners();
    await _storage.write(key: _key(name), value: '$value');
  }
}

final alertPreferences = AlertPreferences.instance;
