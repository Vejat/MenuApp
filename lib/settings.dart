import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'alert_preferences.dart';
import 'api.dart';
import 'night_theme.dart';
import 'push_notifications.dart';

class AlertSettingsPage extends StatefulWidget {
  const AlertSettingsPage({super.key, required this.api});
  final Api api;

  @override
  State<AlertSettingsPage> createState() => _AlertSettingsPageState();
}

class _AlertSettingsPageState extends State<AlertSettingsPage> {
  bool busy = false;

  Future<void> setSound(bool enabled) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (enabled && kIsWeb && !await enableStaffAlertSound()) {
        _message(
          'El navegador no permitió activar el sonido. Inténtalo otra vez.',
        );
        return;
      }
      await setPushAlertPreferences(
        widget.api,
        soundEnabled: enabled,
        vibrationEnabled: alertPreferences.vibrationEnabled,
      );
      await alertPreferences.setSound(enabled);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> activateSound() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final enabled = await enableStaffAlertSound();
      if (!enabled) {
        _message('No se pudo activar el audio en este navegador.');
        return;
      }
      await setPushAlertPreferences(
        widget.api,
        soundEnabled: true,
        vibrationEnabled: alertPreferences.vibrationEnabled,
      );
      await alertPreferences.setSound(true);
      _message('Sonido activado. Los pedidos y avisos ya pueden sonar.');
    } catch (_) {
      _message('No se pudo activar el sonido en este dispositivo.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> setNotifications(bool enabled) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final ok = await setPushSubscription(widget.api, enabled);
      if (!ok) {
        _message(
          enabled
              ? 'No se pudieron activar las notificaciones. Revisa el permiso del dispositivo.'
              : 'No se pudo actualizar la suscripción de notificaciones.',
        );
        return;
      }
      if (enabled) {
        await setPushAlertPreferences(
          widget.api,
          soundEnabled: alertPreferences.soundEnabled,
          vibrationEnabled: alertPreferences.vibrationEnabled,
        );
      }
      await alertPreferences.setNotifications(enabled);
      _message(
        enabled
            ? 'Notificaciones activadas.'
            : 'Notificaciones fuera de la app desactivadas.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> setVibration(bool enabled) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await setPushAlertPreferences(
        widget.api,
        soundEnabled: alertPreferences.soundEnabled,
        vibrationEnabled: enabled,
      );
      await alertPreferences.setVibration(enabled);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Configuración de avisos')),
    body: AnimatedBuilder(
      animation: alertPreferences,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionHeading(
            'Cómo quieres recibir los avisos',
            description: 'Los pendientes siguen visibles en Servicio y en Avisos de cocina aunque apagues sonido o notificaciones.',
          ),
          Card(
            child: SwitchListTile.adaptive(
              secondary: const Icon(Icons.notifications_active_outlined),
              title: const Text('Notificaciones fuera de la app'),
              subtitle: const Text(
                'Permite avisos del dispositivo cuando MenuApp no está al frente.',
              ),
              value: alertPreferences.notificationsEnabled,
              onChanged: busy ? null : setNotifications,
            ),
          ),
          Card(
            child: SwitchListTile.adaptive(
              secondary: const Icon(Icons.volume_up_outlined),
              title: const Text('Sonido'),
              subtitle: const Text(
                'Pedidos nuevos, pedidos listos, llamadas y avisos de cocina.',
              ),
              value: alertPreferences.soundEnabled,
              onChanged: busy ? null : setSound,
            ),
          ),
          if (kIsWeb)
            Padding(
              padding: const EdgeInsets.only(left: 8, right: 8, bottom: 8),
              child: FilledButton.tonalIcon(
                onPressed: busy ? null : activateSound,
                icon: const Icon(Icons.play_circle_outline),
                label: const Text('Activar sonido en este navegador'),
              ),
            ),
          Card(
            child: SwitchListTile.adaptive(
              secondary: const Icon(Icons.vibration),
              title: const Text('Vibración'),
              subtitle: const Text(
                'Vibra con los avisos si el dispositivo y el navegador lo permiten.',
              ),
              value: alertPreferences.vibrationEnabled,
              onChanged: busy ? null : setVibration,
            ),
          ),
          if (busy) const LinearProgressIndicator(),
        ],
      ),
    ),
  );
}
