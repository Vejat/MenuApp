import 'dart:js_interop';

@JS('menuAppEnablePush')
external JSPromise<JSBoolean> _menuAppEnablePush(JSString token);
@JS('menuAppUnlockStaffAlerts')
external JSPromise<JSBoolean> _menuAppUnlockStaffAlerts();
@JS('menuAppRefreshPush')
external JSPromise<JSBoolean> _menuAppRefreshPush(JSString token);

Future<bool> subscribe(String token) async {
  await _menuAppUnlockStaffAlerts().toDart;
  return (await _menuAppEnablePush(token.toJS).toDart).toDart;
}

Future<bool> unlockStaffAlertSound() async =>
    (await _menuAppUnlockStaffAlerts().toDart).toDart;

Future<bool> refreshSubscription(String token) async =>
    (await _menuAppRefreshPush(token.toJS).toDart).toDart;
