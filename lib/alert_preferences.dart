import 'package:flutter/foundation.dart';

import 'api.dart';
import 'alert_preferences_storage.dart';

class AlertPreferences extends ChangeNotifier {
  AlertPreferences._();

  static final instance = AlertPreferences._();

  bool soundEnabled = true;
  bool vibrationEnabled = true;
  bool notificationsEnabled = !kIsWeb;
  bool notificationsPreferenceKnown = false;
  bool loaded = false;

  String _key(String name) => 'staff_alert_${Api.base}_$name';

  Future<void> load() async {
    if (loaded) return;
    soundEnabled = await _readBool('sound', soundEnabled);
    vibrationEnabled = await _readBool('vibration', vibrationEnabled);
    String? storedNotifications;
    try {
      storedNotifications = await readAlertPreference(_key('notifications'));
    } catch (_) {
      // Preserve the platform default when browser storage is unavailable.
    }
    if (storedNotifications != null) {
      notificationsEnabled = storedNotifications == 'true';
      notificationsPreferenceKnown = true;
    }
    loaded = true;
    notifyListeners();
  }

  Future<bool> _readBool(String name, bool fallback) async {
    try {
      final value = await readAlertPreference(_key(name));
      return value == null ? fallback : value == 'true';
    } catch (_) {
      return fallback;
    }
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
    await writeAlertPreference(_key(name), '$value');
    if (name == 'notifications') notificationsPreferenceKnown = true;
  }
}

final alertPreferences = AlertPreferences.instance;
