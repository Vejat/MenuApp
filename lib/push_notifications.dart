import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'api.dart';
import 'push_notifications_stub.dart'
    if (dart.library.js_interop) 'push_notifications_web.dart'
    as platform;

Future<void> enablePush(BuildContext context, Api api) async {
  if (api.session == null) return;
  try {
    final ok = await setPushSubscription(api, true);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Notificaciones activadas en este dispositivo.'
              : defaultTargetPlatform == TargetPlatform.android
              ? 'No se pudieron activar. Revisa los permisos de notificación de Android.'
              : 'En iPhone, agrega MenuApp a la pantalla de inicio y vuelve a abrirla desde el icono. Luego activa las notificaciones.',
        ),
      ),
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudieron activar las notificaciones. Revisa los permisos del navegador.',
          ),
        ),
      );
    }
  }
}

Future<bool> enableStaffAlertSound() => platform.unlockStaffAlertSound();

Future<bool> setPushSubscription(Api api, bool enabled) async {
  final token = api.session;
  if (token == null) return false;
  try {
    if (kIsWeb) {
      return enabled
          ? await platform.subscribe(token)
          : await platform.disableSubscription(token);
    }
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    if (!enabled) {
      await api.request('/push/mobile/unsubscribe', body: {});
      return true;
    }
    final permission = await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    if (permission.authorizationStatus == AuthorizationStatus.denied) {
      return false;
    }
    final deviceToken = await FirebaseMessaging.instance.getToken();
    if (deviceToken == null) return false;
    await api.request('/push/mobile/subscribe', body: {'token': deviceToken});
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> setPushAlertPreferences(
  Api api, {
  required bool soundEnabled,
  required bool vibrationEnabled,
}) async {
  final token = api.session;
  if (token == null) return false;
  try {
    if (kIsWeb) {
      return await platform.setAlertPreferences(
        token,
        soundEnabled: soundEnabled,
        vibrationEnabled: vibrationEnabled,
      );
    }
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    await api.request(
      '/push/preferences',
      body: {
        'soundEnabled': soundEnabled,
        'vibrationEnabled': vibrationEnabled,
      },
    );
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> refreshPushSubscription(String token) async {
  try {
    if (kIsWeb) return await platform.refreshSubscription(token);
    final api = Api()..session = token;
    return await setPushSubscription(api, true);
  } catch (_) {
    return false;
  }
}

Future<String> getNotificationPermission() async {
  if (!kIsWeb) return 'unsupported';
  try {
    return await platform.notificationPermission();
  } catch (_) {
    return 'unsupported';
  }
}
