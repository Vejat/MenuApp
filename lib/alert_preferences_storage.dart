import 'alert_preferences_storage_stub.dart'
    if (dart.library.js_interop) 'alert_preferences_storage_web.dart'
    as platform;

Future<String?> readAlertPreference(String key) =>
    platform.readAlertPreference(key);

Future<void> writeAlertPreference(String key, String value) =>
    platform.writeAlertPreference(key, value);
