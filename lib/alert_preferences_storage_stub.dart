import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const _storage = FlutterSecureStorage();

Future<String?> readAlertPreference(String key) => _storage.read(key: key);

Future<void> writeAlertPreference(String key, String value) =>
    _storage.write(key: key, value: value);
