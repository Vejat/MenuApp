import 'package:flutter/material.dart';

import 'api.dart';
import 'push_notifications_stub.dart'
    if (dart.library.js_interop) 'push_notifications_web.dart'
    as platform;

Future<void> enablePush(BuildContext context, Api api) async {
  if (api.session == null) return;
  try {
    final ok = await platform.subscribe(api.session!);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? 'Notificaciones activadas en este dispositivo.' : 'En iPhone, agrega MenuApp a la pantalla de inicio y vuelve a abrirla desde el icono. Luego activa las notificaciones.',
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
    return enabled
        ? await platform.subscribe(token)
        : await platform.disableSubscription(token);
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
    return await platform.setAlertPreferences(
      token,
      soundEnabled: soundEnabled,
      vibrationEnabled: vibrationEnabled,
    );
  } catch (_) {
    return false;
  }
}

Future<bool> refreshPushSubscription(String token) async {
  try {
    return await platform.refreshSubscription(token);
  } catch (_) {
    return false;
  }
}
