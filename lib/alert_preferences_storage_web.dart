import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:web/web.dart' as web;

const _legacyStorage = FlutterSecureStorage();

Future<String?> readAlertPreference(String key) async {
  try {
    final value = web.window.localStorage.getItem(key);
    if (value != null) return value;
  } on Object {
    // Fall back to settings saved by the previous web storage implementation.
  }

  try {
    final legacyValue = await _legacyStorage.read(key: key);
    if (legacyValue != null) {
      try {
        web.window.localStorage.setItem(key, legacyValue);
      } on Object {
        // The migrated value can still be used for this session.
      }
    }
    return legacyValue;
  } on Object {
    return null;
  }
}

Future<void> writeAlertPreference(String key, String value) async {
  try {
    web.window.localStorage.setItem(key, value);
  } on Object {
    await _legacyStorage.write(key: key, value: value);
  }
}
