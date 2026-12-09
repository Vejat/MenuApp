import 'dart:js_interop';

@JS('menuAppEnablePush')
external JSPromise<JSBoolean> _menuAppEnablePush(JSString token);
@JS('menuAppUnlockStaffAlerts')
external JSPromise<JSBoolean> _menuAppUnlockStaffAlerts();
@JS('menuAppRefreshPush')
external JSPromise<JSBoolean> _menuAppRefreshPush(JSString token);
@JS('menuAppDisablePush')
external JSPromise<JSBoolean> _menuAppDisablePush(JSString token);
@JS('menuAppSetStaffAlertPreferences')
external JSPromise<JSBoolean> _menuAppSetStaffAlertPreferences(
  JSString token,
  JSBoolean soundEnabled,
  JSBoolean vibrationEnabled,
);
@JS('menuAppNotificationPermission')
external JSString _menuAppNotificationPermission();

Future<bool> subscribe(String token) async {
  await _menuAppUnlockStaffAlerts().toDart;
  return (await _menuAppEnablePush(token.toJS).toDart).toDart;
}

Future<bool> unlockStaffAlertSound() async =>
    (await _menuAppUnlockStaffAlerts().toDart).toDart;

Future<bool> refreshSubscription(String token) async =>
    (await _menuAppRefreshPush(token.toJS).toDart).toDart;

Future<bool> disableSubscription(String token) async =>
    (await _menuAppDisablePush(token.toJS).toDart).toDart;

Future<bool> setAlertPreferences(
  String token, {
  required bool soundEnabled,
  required bool vibrationEnabled,
}) async => (await _menuAppSetStaffAlertPreferences(
  token.toJS,
  soundEnabled.toJS,
  vibrationEnabled.toJS,
).toDart).toDart;

Future<String> notificationPermission() async =>
    _menuAppNotificationPermission().toDart;
