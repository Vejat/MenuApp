import 'dart:js_interop';

@JS('menuAppKitchenScreenAwake')
external JSPromise<JSBoolean> _setKitchenScreenAwake(JSBoolean enabled);

Future<void> setKitchenDisplayAwake(bool enabled) async {
  try {
    await _setKitchenScreenAwake(enabled.toJS).toDart;
  } catch (_) {
    // Wake Lock requires browser support and a secure context.
  }
}
