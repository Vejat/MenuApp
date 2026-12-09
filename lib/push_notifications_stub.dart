Future<bool> subscribe(String token) async => false;

Future<bool> unlockStaffAlertSound() async => true;
Future<bool> refreshSubscription(String token) async => false;

Future<bool> disableSubscription(String token) async => true;

Future<bool> setAlertPreferences(
  String token, {
  required bool soundEnabled,
  required bool vibrationEnabled,
}) async => true;

Future<String> notificationPermission() async => 'unsupported';
