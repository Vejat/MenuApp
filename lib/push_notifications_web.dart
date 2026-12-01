import 'dart:js_interop';

@JS('menuAppEnablePush')
external JSPromise<JSBoolean> _menuAppEnablePush(JSString token);
@JS('menuAppUnlockStaffAlerts')
external JSPromise<JSBoolean> _menuAppUnlockStaffAlerts();

Future<bool> subscribe(String token) async {
  await _menuAppUnlockStaffAlerts().toDart;
  return (await _menuAppEnablePush(token.toJS).toDart).toDart;
}
