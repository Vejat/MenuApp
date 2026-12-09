import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'api.dart';
import 'cashier_analytics.dart';
import 'discounts.dart';
import 'night_theme.dart';
import 'orders.dart';
import 'kitchen.dart';
import 'alert_preferences.dart';
import 'order_alerts.dart';
import 'payment_history.dart';
import 'products.dart';
import 'push_notifications.dart';
import 'settings.dart';
import 'shift.dart';
import 'users.dart';

class RestaurantPage extends StatefulWidget {
  const RestaurantPage({super.key});

  @override
  State<RestaurantPage> createState() => _RestaurantPageState();
}

class _RestaurantPageState extends State<RestaurantPage> {
  static const storage = FlutterSecureStorage();
  static const sessionKey = 'restaurant_session_${Api.base}';
  final api = Api();
  final orderAlerts = OrderAlerts();
  final username = TextEditingController();
  final password = TextEditingController();
  List<Map<String, dynamic>> tables = [];
  int pendingKitchenHelpCount = 0;
  int pendingStockoutCount = 0;
  String? role;
  String loginProfile = 'waiter';
  String? error;
  bool busy = false;
  bool restoring = true;
  bool showTables = false;
  String? pushBoundSession;
  StreamSubscription<Map<String, dynamic>>? tablesSubscription;

  @override
  void initState() {
    super.initState();
    orderAlerts.onOpen(() => unawaited(openNotification()));
    orderAlerts.onAlert(showStaffAlert);
    restore();
  }

  Future<void> restore() async {
    await run(() async {
      api.session = await storage.read(key: sessionKey);
      if (api.session != null) await refresh();
    });
    if (mounted) setState(() => restoring = false);
  }

  @override
  void dispose() {
    unawaited(tablesSubscription?.cancel());
    orderAlerts.onOpen(null);
    orderAlerts.onAlert(null);
    orderAlerts.stop();
    username.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (failure) {
      if (failure is ApiException && failure.status == 401) {
        await clearSession();
      }
      error = apiMessage(failure);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh() async {
    await alertPreferences.load();
    final result = await api.request('/staff/tables');
    applyTableData(result);
    role = result['role'] as String;
    if (mounted) {
      startTableUpdates();
      orderAlerts.start(api);
      await orderAlerts.prepareNativeNotifications();
      await bindExistingPushSubscription();
      unawaited(openNotification());
    }
  }

  Future<void> bindExistingPushSubscription() async {
    final session = api.session;
    if (session == null || pushBoundSession == session) return;
    pushBoundSession = session;
    if (!alertPreferences.notificationsEnabled) {
      final removed = await setPushSubscription(api, false);
      if (!removed && mounted && api.session == session)
        pushBoundSession = null;
      return;
    }
    final bound = await refreshPushSubscription(session);
    if (bound && mounted && api.session == session) {
      await setPushAlertPreferences(
        api,
        soundEnabled: alertPreferences.soundEnabled,
        vibrationEnabled: alertPreferences.vibrationEnabled,
      );
    } else if (!bound && mounted && api.session == session) {
      pushBoundSession = null;
      await alertPreferences.setNotifications(false);
    }
  }

  void applyTableData(Map<String, dynamic> data) {
    tables = _orderedTables(
      (data['tables'] as List).cast<Map<String, dynamic>>(),
    );
    final counts = data['pendingAlerts'] as Map<String, dynamic>?;
    pendingKitchenHelpCount = (counts?['kitchenHelp'] as num? ?? 0).toInt();
    pendingStockoutCount = (counts?['stockouts'] as num? ?? 0).toInt();
  }

  void openAlertSettings() => Navigator.of(
    context,
  ).push<void>(MaterialPageRoute(builder: (_) => AlertSettingsPage(api: api)));

  Future<void> openNotification() async {
    final session = api.session;
    if (role == null || session == null) return;
    final alert =
        await orderAlerts.takeOpenedAlert() ??
        (kIsWeb && Uri.base.queryParameters['alert'] != null
            ? {
                'type': Uri.base.queryParameters['alert']!,
                'id': Uri.base.queryParameters['id'] ?? '',
              }
            : null);
    if (!mounted || api.session != session || alert == null) return;
    final id = alert['id'];
    final type = alert['type'];
    final valid = switch (type) {
      'new_order' ||
      'order_ready_for_pickup' ||
      'order_unready' ||
      'waiter_called' ||
      'kitchen_help' => int.tryParse(id ?? '') != null,
      'product_unavailable' => int.tryParse(id ?? '') != null,
      'kitchen_help_acknowledged' ||
      'product_stockout_acknowledged' ||
      'staff_incident' => int.tryParse(id ?? '') != null,
      'bill_requested' ||
      'payment_confirmed' ||
      'bill_reopened' => RegExp(r'^[a-f0-9-]{36}$').hasMatch(id ?? ''),
      _ => false,
    };
    if (!valid || id == null || type == null) return;
    openStaffAlertDetail(type, id);
  }

  void openStaffAlertDetail(String type, String id) {
    if (role == null || !mounted) return;
    Navigator.of(context)
      ..popUntil((route) => route.isFirst)
      ..push<void>(
        MaterialPageRoute(
          builder: (_) =>
              AlertDetailPage(api: api, type: type, id: id, role: role),
        ),
      );
  }

  void showStaffAlert(Map<String, dynamic> alert) {
    final type = alert['type'] as String?;
    if (!mounted ||
        (role != 'waiter' && !(role == 'admin' && type == 'staff_incident'))) {
      return;
    }
    final table = alert['table'] as String? ?? 'Restaurante';
    final id = alert['id'];
    final (icon, text) = switch (type) {
      'order_ready_for_pickup' => (
        Icons.room_service_outlined,
        alert['body'] as String? ?? '$table · Pedido #$id listo para retirar.',
      ),
      'order_unready' => (
        Icons.soup_kitchen_outlined,
        alert['body'] as String? ?? '$table · Pedido #$id volvió a cocina.',
      ),
      'bill_requested' => (
        Icons.receipt_long_outlined,
        alert['body'] as String? ?? '$table pidió la cuenta.',
      ),
      'waiter_called' => (
        Icons.notifications_active_outlined,
        alert['body'] as String? ?? '$table solicita asistencia.',
      ),
      'kitchen_help' => (
        Icons.support_agent,
        alert['body'] as String? ?? 'Cocina solicita apoyo.',
      ),
      'product_unavailable' => (
        Icons.inventory_2_outlined,
        alert['body'] as String? ?? 'Cocina informó un producto agotado.',
      ),
      'staff_incident' => (
        Icons.notification_important_outlined,
        alert['body'] as String? ?? 'El personal reportó una incidencia.',
      ),
      _ => (null, null),
    };
    if (icon == null || text == null || type == null || id == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 8),
        content: Row(
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.onInverseSurface),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
        action: SnackBarAction(
          label: type == 'order_ready_for_pickup' ? 'Ver pedido' : 'Abrir',
          onPressed: () => openStaffAlertDetail(type, '$id'),
        ),
      ),
    );
  }

  Future<void> login() async {
    final result = await api.request(
      '/staff/login',
      body: {
        'username': username.text,
        'password': password.text,
        'profile': loginProfile,
      },
    );
    if (!mounted) return;
    final token = result['session'] as String;
    await storage.write(key: sessionKey, value: token);
    api.session = token;
    if (!mounted) return;
    TextInput.finishAutofillContext();
    password.clear();
    await refresh();
  }

  Future<void> logout() async {
    await api.request('/staff/logout', body: {});
    await clearSession();
  }

  Future<void> clearSession() async {
    stopTables();
    orderAlerts.stop();
    api.session = null;
    role = null;
    tables = [];
    showTables = false;
    await storage.delete(key: sessionKey);
  }

  void showQr(String label, String url, {bool fixed = false}) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 12),
                QrImageView(
                  data: url,
                  size: 248,
                  padding: const EdgeInsets.all(20),
                  backgroundColor: Colors.white,
                  semanticsLabel: 'Código QR de $label',
                ),
                const SizedBox(height: 12),
                Text(
                  fixed
                      ? 'Este QR se imprime una vez y se deja en la mesa.'
                      : 'Escanea el QR para abrir la carta.',
                ),
                if (fixed)
                  TextButton(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: url));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Enlace copiado.')),
                        );
                      }
                    },
                    child: const Text('Copiar enlace'),
                  ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cerrar'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void startTables() {
    setState(() => showTables = true);
    unawaited(run(refresh));
  }

  Widget _adminHomeButton({
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
  }) => Card(
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 132,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _TileIcon(icon),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _adminAction({
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
  }) => Card(
    child: ListTile(
      leading: _TileIcon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    ),
  );

  void openAdminSection(String section) {
    void push(Widget page) =>
        Navigator.of(context)
            .push<void>(MaterialPageRoute(builder: (_) => page));

    final List<Widget> actions = switch (section) {
      'Cocina' => [
        _adminAction(
          title: 'Panel de cocina',
          subtitle: 'Cola de preparación, platos listos y avisos',
          icon: Icons.soup_kitchen,
          onTap: () => push(KitchenPage(api: api)),
        ),
        _adminAction(
          title: 'Avisos de cocina',
          subtitle: 'Solicitudes de apoyo y productos agotados',
          icon: Icons.support_agent,
          onTap: () => push(KitchenRequestsPage(api: api)),
        ),
      ],
      'Garzón' => [
        _adminAction(
          title: 'Mesas',
          subtitle:
              '${tables.where((table) => table['status'] != null).length} ocupadas de ${tables.length}',
          icon: Icons.table_restaurant_outlined,
          onTap: () {
            Navigator.of(context).pop();
            startTables();
          },
        ),
        _adminAction(
          title: 'Avisos de cocina',
          subtitle: 'Solicitudes de apoyo y productos agotados',
          icon: Icons.support_agent,
          onTap: () => push(KitchenRequestsPage(api: api)),
        ),
        _adminAction(
          title: 'Cuentas',
          subtitle: 'Revisar solicitudes de pago',
          icon: Icons.account_balance_wallet_outlined,
          onTap: () => push(
            OrdersPage(api: api, staff: true, account: true, role: 'admin'),
          ),
        ),
        _adminAction(
          title: 'Servicio',
          subtitle: 'Pedidos listos y garzón encargado de cada entrega',
          icon: Icons.room_service_outlined,
          onTap: () => push(ServiceQueuePage(api: api, role: 'admin')),
        ),
        _adminAction(
          title: 'Todos los pedidos',
          subtitle: 'Revisar pedidos de todas las mesas',
          icon: Icons.receipt_long_outlined,
          onTap: () => push(OrdersPage(api: api, staff: true, role: 'admin')),
        ),
      ],
      'Estadísticas' => [
        _adminAction(
          title: 'Actividad y equipo',
          subtitle: 'Mesas, entregas, cocina e incidencias de hoy',
          icon: Icons.groups_outlined,
          onTap: () => push(ShiftPage(api: api)),
        ),
        CashierStatisticsMenu(api: api),
        _adminAction(
          title: 'Historial de boletas',
          subtitle: 'Consultar pagos confirmados',
          icon: Icons.history,
          onTap: () => push(PaymentHistoryPage(api: api)),
        ),
      ],
      _ => [
        _adminAction(
          title: 'Usuarios y perfiles',
          subtitle: 'Crear accesos para cocina, garzón y caja',
          icon: Icons.manage_accounts,
          onTap: () => push(UsersPage(api: api)),
        ),
        _adminAction(
          title: 'Platos',
          subtitle: 'Editar carta, precios y disponibilidad',
          icon: Icons.restaurant_menu,
          onTap: () => push(ProductsPage(api: api)),
        ),
        _adminAction(
          title: 'Códigos de descuento',
          subtitle: 'Crear y administrar promociones',
          icon: Icons.local_offer_outlined,
          onTap: () => push(DiscountsPage(api: api)),
        ),
      ],
    };
    push(_AdminSectionPage(title: section, children: actions));
  }

  void startTableUpdates() {
    if (tablesSubscription != null ||
        !['admin', 'waiter', 'cashier'].contains(role)) {
      return;
    }
    tablesSubscription = api.watchOrders('/staff/tables').listen((data) {
      if (mounted) {
        setState(() => applyTableData(data));
      }
    }, onError: (Object _) {});
  }

  List<Map<String, dynamic>> _orderedTables(List<Map<String, dynamic>> rows) {
    int priority(Map<String, dynamic> table) {
      if ((table['callCount'] as num? ?? 0) > 0) return 0;
      if ((table['readyCount'] as num? ?? 0) > 0) return 1;
      if (table['status'] == 'bill_requested') return 2;
      if (table['status'] == null) return 4;
      return 3;
    }

    return rows..sort((a, b) {
      final byPriority = priority(a).compareTo(priority(b));
      return byPriority != 0
          ? byPriority
          : (a['label'] as String).compareTo(b['label'] as String);
    });
  }

  int get billCount =>
      tables.where((table) => table['status'] == 'bill_requested').length;
  int get readyOrderCount => tables.fold<int>(
    0,
    (sum, table) => sum + ((table['readyCount'] as num?)?.toInt() ?? 0),
  );
  int get inProgressOrderCount => tables.fold<int>(
    0,
    (sum, table) => sum + ((table['inProgressCount'] as num?)?.toInt() ?? 0),
  );
  int get waiterCallCount => tables.fold<int>(
    0,
    (sum, table) => sum + ((table['callCount'] as num?)?.toInt() ?? 0),
  );
  int get serviceAlertCount => readyOrderCount + waiterCallCount + billCount;
  int get kitchenAlertCount => pendingKitchenHelpCount + pendingStockoutCount;

  void stopTables() {
    unawaited(tablesSubscription?.cancel());
    tablesSubscription = null;
  }

  Widget tableTile(Map<String, dynamic> table) {
    final id = table['id'] as int;
    final label = table['label'] as String;
    final fixedUrl = table['tableQrUrl'] as String?;
    final url = fixedUrl ?? table['qrUrl'] as String?;
    final status = table['status'] as String?;
    final ready = (table['readyCount'] as num? ?? 0).toInt();
    final calls = (table['callCount'] as num? ?? 0).toInt();
    final colors = Theme.of(context).colorScheme;
    final (state, accent) = calls > 0
        ? (
            '$calls ${calls == 1 ? 'llamada pendiente' : 'llamadas pendientes'}',
            colors.warning,
          )
        : ready > 0
        ? (
            '$ready ${ready == 1 ? 'pedido listo' : 'pedidos listos'} · retirar',
            colors.success,
          )
        : switch (status) {
            'open' => ('Ocupada', colors.occupied),
            'bill_requested' => ('Pide la cuenta', colors.warning),
            'paid' => ('Pagada', colors.success),
            _ => ('Libre', colors.onSurfaceVariant),
          };
    return Card(
      color: calls > 0
          ? colors.errorContainer
          : ready > 0 || status == 'bill_requested'
          ? colors.primaryContainer
          : null,
      child: Column(
        children: [
          ListTile(
            leading: Badge(
              isLabelVisible: ready > 0 || calls > 0,
              label: Text('${calls > 0 ? calls : ready}'),
              child: Icon(
                calls > 0
                    ? Icons.notifications_active_outlined
                    : ready > 0
                    ? Icons.room_service_outlined
                    : Icons.table_restaurant_outlined,
                color: calls > 0
                    ? colors.warning
                    : ready > 0
                    ? colors.success
                    : null,
              ),
            ),
            title: Text(label),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusLabel(state, color: accent),
                if (status != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      table['assignedWaiter'] is String
                          ? 'Garzón asignado · ${table['assignedWaiter']}'
                          : 'Sin garzón asignado',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Wrap(
              spacing: 8,
              children: [
                if (status == null)
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            final result = await api.request(
                              '/staff/tables/$id/open',
                              body: {},
                            );
                            await refresh();
                            if (mounted) {
                              showQr(label, result['qrUrl'] as String);
                            }
                          }),
                    child: const Text('Abrir mesa'),
                  ),
                if (url != null)
                  FilledButton.tonal(
                    onPressed: busy
                        ? null
                        : () => showQr(label, url, fixed: fixedUrl != null),
                    child: const Text('Ver QR'),
                  ),
                if (status != null)
                  TextButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => OrdersPage(
                          api: api,
                          staff: true,
                          table: label,
                          visitId: table['visitId'] as String?,
                          role: role,
                        ),
                      ),
                    ),
                    child: const Text('Ver pedidos'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _accountsCard() => Card(
    color: billCount > 0
        ? Theme.of(context).colorScheme.primaryContainer
        : null,
    child: ListTile(
      leading: const _TileIcon(Icons.account_balance_wallet_outlined),
      title: const Text('Cuentas'),
      trailing: billCount > 0
          ? Badge(label: Text('$billCount'))
          : const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              OrdersPage(api: api, staff: true, account: true, role: role),
        ),
      ),
    ),
  );

  Widget _alertEntry({
    required IconData icon,
    required String title,
    required String subtitle,
    required int count,
    required VoidCallback onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: count > 0 ? colors.primaryContainer : null,
      child: ListTile(
        leading: Badge(
          isLabelVisible: count > 0,
          label: Text('$count'),
          child: _TileIcon(icon),
        ),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: role != null && showTables
          ? BackButton(
              onPressed: () {
                setState(() => showTables = false);
              },
            )
          : null,
      title: Text(
        role == null
            ? 'MenuApp Restaurante'
            : (showTables ? 'Mesas' : 'Inicio'),
      ),
      actions: [
        if (role != null) ...[
          IconButton(
            tooltip: 'Configuración de avisos',
            onPressed: openAlertSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
          IconButton(
            tooltip: 'Actualizar',
            onPressed: busy ? null : () => run(refresh),
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Cerrar sesión',
            onPressed: busy ? null : () => run(logout),
            icon: const Icon(Icons.logout),
          ),
        ],
      ],
    ),
    body: SafeArea(
      child: ScreenColumn(
        width: role == null ? 440 : 600,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (role != null && showTables) ...[
              SectionHeading(
                '${tables.where((table) => table['status'] != null).length} ocupadas de ${tables.length}',
              ),
              ...tables.map(tableTile),
            ] else if (role != null) ...[
              SectionHeading(switch (role!) {
                'admin' => 'Panel de administración',
                'kitchen' => 'Panel de cocina',
                'cashier' => 'Panel de caja',
                _ => 'Panel de garzón',
              }),
              if (role == 'admin') ...[
                LayoutBuilder(
                  builder: (context, constraints) => Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final item in const [
                        ('Cocina', 'Preparación y avisos', Icons.soup_kitchen),
                        (
                          'Garzón',
                          'Mesas, pedidos y entregas',
                          Icons.room_service_outlined,
                        ),
                        (
                          'Estadísticas',
                          'Ventas y rendimiento',
                          Icons.query_stats,
                        ),
                        (
                          'Administración',
                          'Usuarios, carta y descuentos',
                          Icons.admin_panel_settings_outlined,
                        ),
                      ])
                        SizedBox(
                          width: (constraints.maxWidth - 12) / 2,
                          child: _adminHomeButton(
                            title: item.$1,
                            subtitle: item.$2,
                            icon: item.$3,
                            onTap: () => openAdminSection(item.$1),
                          ),
                        ),
                    ],
                  ),
                ),
              ] else if (role == 'waiter') ...[
                Card(
                  child: ListTile(
                    leading: const _TileIcon(Icons.table_restaurant_outlined),
                    title: const Text('Mesas'),
                    subtitle: Text(
                      '${tables.where((table) => table['status'] != null).length} ocupadas de ${tables.length}',
                    ),
                    trailing: readyOrderCount + waiterCallCount > 0
                        ? Badge(
                            label: Text('${readyOrderCount + waiterCallCount}'),
                            child: const Icon(
                              Icons.notifications_active_outlined,
                            ),
                          )
                        : const Icon(Icons.chevron_right),
                    onTap: busy ? null : startTables,
                  ),
                ),
                _alertEntry(
                  icon: Icons.support_agent,
                  title: 'Avisos de cocina',
                  subtitle: 'Agotados y solicitudes que requieren atención',
                  count: kitchenAlertCount,
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => KitchenRequestsPage(api: api),
                    ),
                  ),
                ),
                _accountsCard(),
                _alertEntry(
                  icon: Icons.notifications_active_outlined,
                  title: 'Servicio',
                  subtitle: 'Pedidos listos, llamadas y solicitudes de cuenta',
                  count: serviceAlertCount,
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => ServiceQueuePage(api: api, role: role!),
                    ),
                  ),
                ),
                Card(
                  child: ListTile(
                    leading: const _TileIcon(Icons.receipt_long_outlined),
                    title: const Text('Todos los pedidos'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) =>
                            OrdersPage(api: api, staff: true, role: role),
                      ),
                    ),
                  ),
                ),
              ] else if (role == 'cashier') ...[
                const SectionHeading(
                  'Panel de caja',
                  description: 'Accede a las tareas de caja o revisa el rendimiento del local.',
                ),
                _CashierAreaCard(
                  icon: Icons.point_of_sale_outlined,
                  title: 'Caja',
                  subtitle: 'Cuentas y boletas pagadas',
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => CashierPanelPage(api: api),
                    ),
                  ),
                ),
                _CashierAreaCard(
                  icon: Icons.query_stats,
                  title: 'Estadísticas',
                  subtitle: 'Ventas, servicio y operación del restaurante',
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => CashierStatisticsPage(api: api),
                    ),
                  ),
                ),
              ] else if (role == 'kitchen') ...[
                Card(
                  child: ListTile(
                    leading: const _TileIcon(Icons.soup_kitchen),
                    title: const Text('Cocina'),
                    subtitle: const Text(
                      'Cola de pedidos, avisos y disponibilidad',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(builder: (_) => KitchenPage(api: api)),
                    ),
                  ),
                ),
                _alertEntry(
                  icon: Icons.support_agent,
                  title: 'Avisos de cocina',
                  subtitle: 'Solicitudes de apoyo y productos agotados',
                  count: kitchenAlertCount,
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => KitchenRequestsPage(api: api),
                    ),
                  ),
                ),
              ],
              if (role != null && role != 'admin')
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.notification_important_outlined),
                    title: const Text('Incidencia'),
                    subtitle: const Text(
                      'Informar un problema a administración',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => IncidentReportPage(api: api),
                      ),
                    ),
                  ),
                ),
            ] else if (!restoring && api.session != null) ...[
              FilledButton(
                onPressed: busy ? null : () => run(refresh),
                child: const Text('Reintentar conexión'),
              ),
              TextButton(
                onPressed: busy ? null : () => run(logout),
                child: const Text('Cerrar sesión'),
              ),
            ] else if (!restoring) ...[
              const SectionHeading('Elige tu perfil'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final item in const [
                    ('admin', 'Administrador', Icons.admin_panel_settings),
                    ('kitchen', 'Cocina', Icons.soup_kitchen),
                    ('waiter', 'Garzón', Icons.room_service),
                    ('cashier', 'Caja', Icons.point_of_sale),
                  ])
                    ChoiceChip(
                      avatar: Icon(item.$3, size: 18),
                      label: Text(item.$2),
                      selected: loginProfile == item.$1,
                      onSelected: busy
                          ? null
                          : (_) => setState(() => loginProfile = item.$1),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              SectionHeading(switch (loginProfile) {
                'admin' => 'Ingreso de administración',
                'kitchen' => 'Ingreso de cocina',
                'cashier' => 'Ingreso de caja',
                _ => 'Ingreso de garzón',
              }),
              AutofillGroup(
                child: Column(
                  children: [
                    TextField(
                      enabled: !busy,
                      controller: username,
                      decoration: const InputDecoration(labelText: 'Usuario'),
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.username],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      enabled: !busy,
                      controller: password,
                      obscureText: true,
                      autofillHints: const [AutofillHints.password],
                      decoration: const InputDecoration(
                        labelText: 'Contraseña',
                      ),
                      onSubmitted: (_) {
                        if (!busy) run(login);
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: busy ? null : () => run(login),
                child: const Text('Iniciar sesión'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _AdminSectionPage extends StatelessWidget {
  const _AdminSectionPage({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      child: ScreenColumn(
        width: 600,
        child: ListView(padding: const EdgeInsets.all(16), children: children),
      ),
    ),
  );
}

class _TileIcon extends StatelessWidget {
  const _TileIcon(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: colors.brightness == Brightness.dark
            ? colors.secondaryContainer
            : colors.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: colors.onPrimaryContainer, size: 22),
    );
  }
}

class _CashierAreaCard extends StatelessWidget {
  const _CashierAreaCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(icon, color: colors.onPrimaryContainer, size: 28),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CashierPanelPage extends StatelessWidget {
  const CashierPanelPage({super.key, required this.api});
  final Api api;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Caja')),
    body: SafeArea(
      child: ScreenColumn(
        width: 600,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const SectionHeading(
              'Caja',
              description: 'Gestiona las cuentas abiertas y consulta las boletas pagadas.',
            ),
            Card(
              child: ListTile(
                leading: const _TileIcon(Icons.account_balance_wallet_outlined),
                title: const Text('Cuentas'),
                subtitle: const Text('Revisar y cobrar cuentas abiertas'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => OrdersPage(
                      api: api,
                      staff: true,
                      account: true,
                      role: 'cashier',
                    ),
                  ),
                ),
              ),
            ),
            Card(
              child: ListTile(
                leading: const _TileIcon(Icons.receipt_long_outlined),
                title: const Text('Historial de boletas'),
                subtitle: const Text('Pagos registrados'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => PaymentHistoryPage(api: api),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
