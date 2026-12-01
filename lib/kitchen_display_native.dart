import 'package:flutter/services.dart';

const _channel = MethodChannel('menuapp/kitchen-display');

Future<void> setKitchenDisplayAwake(bool enabled) async {
  try {
    await _channel.invokeMethod<void>('setAwake', enabled);
  } on MissingPluginException {
    // Platforms without a native display wake lock can ignore this request.
  } on PlatformException {
    // The kitchen queue remains usable when screen wake is unavailable.
  }
}
