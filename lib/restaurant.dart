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
  int pendingIncidentCount = 0;
  String? role;
  String? staffUsername;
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
      if (!alertPreferences.notificationsPreferenceKnown) return;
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
    }
  }

  void applyTableData(Map<String, dynamic> data) {
    role = data['role'] as String? ?? role;
    staffUsername = data['username'] as String?;
    tables = _orderedTables(
      (data['tables'] as List).cast<Map<String, dynamic>>(),
    );
    final counts = data['pendingAlerts'] as Map<String, dynamic>?;
    pendingKitchenHelpCount = (counts?['kitchenHelp'] as num? ?? 0).toInt();
    pendingStockoutCount = (counts?['stockouts'] as num? ?? 0).toInt();
    pendingIncidentCount = (counts?['incidents'] as num? ?? 0).toInt();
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

  Future<void> openStaffAlertDetail(String type, String id) async {
    if (role == null || !mounted) return;
    final navigator = Navigator.of(context);
    navigator.popUntil((route) => route.isFirst);
    await navigator.push<void>(
      MaterialPageRoute(
        builder: (_) =>
            AlertDetailPage(api: api, type: type, id: id, role: role),
      ),
    );
    if (mounted && role == 'admin') {
      try {
        applyTableData(await api.request('/staff/tables'));
        if (mounted) setState(() {});
      } catch (_) {}
    }
  }

  void showStaffAlert(Map<String, dynamic> alert) {
    final type = alert['type'] as String?;
    if (!mounted ||
        (role != 'waiter' &&
            !(role == 'admin' &&
                [
                  'staff_incident',
                  'product_unavailable',
                  'kitchen_help',
                ].contains(type)))) {
      return;
    }
    if (role == 'admin') {
      setState(() {
        if (type == 'staff_incident') pendingIncidentCount++;
        if (type == 'product_unavailable') pendingStockoutCount++;
        if (type == 'kitchen_help') pendingKitchenHelpCount++;
      });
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
          label: switch (type) {
            'staff_incident' => 'Resolver',
            'product_unavailable' => 'Reponer',
            'kitchen_help' => 'Atender',
            'order_ready_for_pickup' => 'Ver pedido',
            _ => 'Abrir',
          },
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
    staffUsername = null;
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
  }) => PanelActionCard(
    icon: icon,
    title: title,
    subtitle: subtitle,
    onTap: onTap,
  );

  Future<void> _openAdminShortcut(Widget page) async {
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;
    try {
      applyTableData(await api.request('/staff/tables'));
      if (mounted) setState(() {});
    } catch (_) {}
  }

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
      if (role == 'waiter' &&
          table['status'] != null &&
          table['assignedWaiter'] != staffUsername) {
        return 3;
      }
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

  int get billCount => _tablesForWaiter
      .where((table) => table['status'] == 'bill_requested')
      .length;
  List<Map<String, dynamic>> get _tablesForWaiter => role == 'waiter'
      ? staffUsername == null
            ? const []
            : tables
                  .where((table) => table['assignedWaiter'] == staffUsername)
                  .toList()
      : tables;
  int get readyOrderCount => _tablesForWaiter.fold<int>(
    0,
    (sum, table) => sum + ((table['readyCount'] as num?)?.toInt() ?? 0),
  );
  int get inProgressOrderCount => _tablesForWaiter.fold<int>(
    0,
    (sum, table) => sum + ((table['inProgressCount'] as num?)?.toInt() ?? 0),
  );
  int get waiterCallCount => _tablesForWaiter.fold<int>(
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
    final outsideWaiterAssignment =
        role == 'waiter' &&
        status != null &&
        table['assignedWaiter'] != staffUsername;
    final ready = outsideWaiterAssignment
        ? 0
        : (table['readyCount'] as num? ?? 0).toInt();
    final calls = outsideWaiterAssignment
        ? 0
        : (table['callCount'] as num? ?? 0).toInt();
    final colors = Theme.of(context).colorScheme;
    final (state, accent, icon) = calls > 0
        ? (
            '$calls ${calls == 1 ? 'llamada pendiente' : 'llamadas pendientes'}',
            colors.warning,
            Icons.notifications_active_outlined,
          )
        : ready > 0
        ? (
            '$ready ${ready == 1 ? 'pedido listo' : 'pedidos listos'} para retirar',
            colors.success,
            Icons.room_service_outlined,
          )
        : switch (status) {
            'open' => (
              'Ocupada',
              colors.occupied,
              Icons.table_restaurant_outlined,
            ),
            'bill_requested' when !outsideWaiterAssignment => (
              'Cuenta solicitada',
              colors.warning,
              Icons.receipt_long_outlined,
            ),
            'bill_requested' => (
              'Ocupada',
              colors.occupied,
              Icons.table_restaurant_outlined,
            ),
            'paid' => ('Pagada', colors.success, Icons.task_alt_outlined),
            _ => (
              'Disponible',
              colors.success,
              Icons.table_restaurant_outlined,
            ),
          };
    final needsAttention =
        !outsideWaiterAssignment &&
        (calls > 0 || ready > 0 || status == 'bill_requested');
    return Card(
      key: ValueKey(id),
      clipBehavior: Clip.antiAlias,
      color: needsAttention
          ? Color.alphaBlend(accent.withValues(alpha: .08), colors.surface)
          : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: accent.withValues(alpha: needsAttention ? .58 : .22),
          width: needsAttention ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: accent.withValues(alpha: .14),
                  foregroundColor: accent,
                  child: Icon(icon, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [StatusLabel(state, color: accent)],
                      ),
                      if (status != null && table['assignedWaiter'] is String)
                        Padding(
                          padding: const EdgeInsets.only(top: 7),
                          child: Text(
                            'Garzón asignado · ${table['assignedWaiter']}',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (status == null)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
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
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Abrir mesa'),
                  ),
                  if (url != null)
                    FilledButton.tonalIcon(
                      onPressed: busy
                          ? null
                          : () => showQr(label, url, fixed: fixedUrl != null),
                      icon: const Icon(Icons.qr_code_2),
                      label: const Text('Ver QR'),
                    ),
                ],
              )
            else ...[
              LayoutBuilder(
                builder: (context, constraints) {
                  final stacked = constraints.maxWidth < 390;
                  Widget actionContent(IconData icon, String text) => stacked
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(icon, size: 16),
                            const SizedBox(height: 2),
                            Text(text, maxLines: 1),
                          ],
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(icon, size: 16),
                            const SizedBox(width: 4),
                            Flexible(child: Text(text, maxLines: 1)),
                          ],
                        );
                  final style = ButtonStyle(
                    minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
                    visualDensity: VisualDensity.compact,
                    padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    ),
                    textStyle: WidgetStatePropertyAll(
                      TextStyle(
                        fontSize: stacked ? 10 : 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );

                  return Row(
                    children: [
                      if (url != null) ...[
                        Expanded(
                          child: OutlinedButton(
                            style: style,
                            onPressed: busy
                                ? null
                                : () => showQr(
                                    label,
                                    url,
                                    fixed: fixedUrl != null,
                                  ),
                            child: actionContent(Icons.qr_code_2, 'Ver QR'),
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: TextButton(
                          style: style,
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
                          child: actionContent(
                            Icons.receipt_long_outlined,
                            'Ver pedidos',
                          ),
                        ),
                      ),
                      if (role == 'waiter' &&
                          !outsideWaiterAssignment &&
                          status == 'open' &&
                          table['visitId'] is String) ...[
                        const SizedBox(width: 4),
                        Expanded(
                          child: FilledButton.tonal(
                            style: style,
                            onPressed: () => Navigator.of(context).push<bool>(
                              MaterialPageRoute(
                                builder: (_) => StaffOrderPage(
                                  api: api,
                                  visitId: table['visitId'] as String,
                                  table: label,
                                ),
                              ),
                            ),
                            child: actionContent(
                              Icons.add_shopping_cart_outlined,
                              'Tomar pedido',
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _accountsCard() => PanelActionCard(
    icon: Icons.account_balance_wallet_outlined,
    title: 'Cuentas',
    subtitle: 'Solicitudes de cuenta',
    count: billCount,
    highlightCount: true,
    onTap: () => Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            OrdersPage(api: api, staff: true, account: true, role: role),
      ),
    ),
  );

  Widget _alertEntry({
    required IconData icon,
    required String title,
    required String subtitle,
    required int count,
    required VoidCallback onTap,
  }) => PanelActionCard(
    icon: icon,
    title: title,
    subtitle: subtitle,
    count: count,
    onTap: onTap,
  );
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
              _TableFloorSummary(
                tables: tables,
                attentionCount: serviceAlertCount,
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
                PanelActionCard(
                  icon: Icons.notification_important_outlined,
                  title: 'Resolver incidencias',
                  subtitle: 'Abrir los reportes pendientes del personal',
                  count: pendingIncidentCount,
                  highlightCount: true,
                  onTap: () => _openAdminShortcut(
                    ShiftPage(api: api, initialTabIndex: 2),
                  ),
                ),
                PanelActionCard(
                  icon: Icons.groups_outlined,
                  title: 'Equipo de la jornada',
                  subtitle: 'Organizar quién trabaja hoy y quién queda fuera',
                  onTap: () => _openAdminShortcut(
                    ShiftPage(api: api, initialTabIndex: 1),
                  ),
                ),
                PanelActionCard(
                  icon: Icons.inventory_2_outlined,
                  title: 'Revisar productos agotados',
                  subtitle: 'Abrir la carta y volver a habilitar los productos',
                  count: pendingStockoutCount,
                  highlightCount: true,
                  onTap: () => _openAdminShortcut(
                    ProductsPage(api: api, onlyUnavailable: true),
                  ),
                ),
                PanelActionCard(
                  icon: Icons.support_agent,
                  title: 'Atender solicitudes de cocina',
                  subtitle: 'Revisar los avisos que requieren apoyo del salón',
                  count: pendingKitchenHelpCount,
                  highlightCount: true,
                  onTap: () =>
                      _openAdminShortcut(KitchenRequestsPage(api: api)),
                ),
              ] else if (role == 'waiter') ...[
                PanelActionCard(
                  icon: Icons.table_restaurant_outlined,
                  title: 'Mesas',
                  subtitle:
                      '${tables.where((table) => table['status'] != null).length} de ${tables.length} mesas ocupadas',
                  onTap: busy ? null : startTables,
                ),
                PanelActionCard(
                  icon: Icons.support_agent,
                  title: 'Solicitudes de cocina',
                  subtitle: 'Solicitudes de apoyo y productos agotados',
                  count: kitchenAlertCount,
                  highlightCount: true,
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => KitchenRequestsPage(api: api),
                    ),
                  ),
                ),
                _accountsCard(),
                PanelActionCard(
                  icon: Icons.notifications_active_outlined,
                  title: 'Servicio',
                  subtitle: 'Pedidos listos, llamadas y cuentas solicitadas',
                  count: serviceAlertCount,
                  highlightCount: true,
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => ServiceQueuePage(api: api, role: role!),
                    ),
                  ),
                ),
              ] else if (role == 'cashier') ...[
                PanelActionCard(
                  icon: Icons.point_of_sale_outlined,
                  title: 'Caja',
                  subtitle: 'Cuentas y boletas pagadas',
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => CashierPanelPage(api: api),
                    ),
                  ),
                ),
                PanelActionCard(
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
                PanelActionCard(
                  icon: Icons.soup_kitchen,
                  title: 'Cocina',
                  subtitle: 'Cola de pedidos, avisos y disponibilidad',
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => KitchenPage(api: api)),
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
                PanelActionCard(
                  icon: Icons.notification_important_outlined,
                  title: 'Incidencia',
                  subtitle: 'Informar un problema a administración',
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => IncidentReportPage(api: api),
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

class _TableFloorSummary extends StatelessWidget {
  const _TableFloorSummary({
    required this.tables,
    required this.attentionCount,
  });

  final List<Map<String, dynamic>> tables;
  final int attentionCount;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final available = tables.where((table) => table['status'] == null).length;
    final occupied = tables.length - available;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 15),
        child: Row(
          children: [
            Expanded(
              child: _FloorMetric(
                label: 'Libres',
                value: available,
                color: colors.success,
              ),
            ),
            _FloorDivider(color: colors.outlineVariant),
            Expanded(
              child: _FloorMetric(
                label: 'Ocupadas',
                value: occupied,
                color: colors.occupied,
              ),
            ),
            _FloorDivider(color: colors.outlineVariant),
            Expanded(
              child: _FloorMetric(
                label: 'Por atender',
                value: attentionCount,
                color: attentionCount > 0 ? colors.warning : colors.success,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FloorMetric extends StatelessWidget {
  const _FloorMetric({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(
        '$value',
        style: Theme.of(context).textTheme.headlineSmall
            ?.copyWith(color: color, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 2),
      Text(
        label,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ],
  );
}

class _FloorDivider extends StatelessWidget {
  const _FloorDivider({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) =>
      Container(width: 1, height: 38, color: color);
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
            PanelActionCard(
              icon: Icons.account_balance_wallet_outlined,
              title: 'Cuentas',
              subtitle: 'Revisar y cobrar cuentas abiertas',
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
            PanelActionCard(
              icon: Icons.receipt_long_outlined,
              title: 'Historial de boletas',
              subtitle: 'Pagos registrados',
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => PaymentHistoryPage(api: api)),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
