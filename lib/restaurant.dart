import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'api.dart';
import 'discounts.dart';
import 'night_theme.dart';
import 'orders.dart';
import 'kitchen.dart';
import 'order_alerts.dart';
import 'payment_history.dart';
import 'products.dart';
import 'push_notifications.dart';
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
  String? role;
  String loginProfile = 'waiter';
  String? error;
  bool busy = false;
  bool restoring = true;
  bool showTables = false;
  StreamSubscription<Map<String, dynamic>>? tablesSubscription;

  @override
  void initState() {
    super.initState();
    orderAlerts.onOpen(() => unawaited(openNotification()));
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
    final result = await api.request('/staff/tables');
    tables = _orderedTables(
      (result['tables'] as List).cast<Map<String, dynamic>>(),
    );
    role = result['role'] as String;
    if (mounted) {
      startTableUpdates();
      orderAlerts.start(api);
      unawaited(openNotification());
    }
  }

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
      'bill_requested' ||
      'payment_confirmed' => RegExp(r'^[a-f0-9-]{36}$').hasMatch(id ?? ''),
      _ => false,
    };
    if (!valid || id == null || type == null) return;
    Navigator.of(context)
      ..popUntil((route) => route.isFirst)
      ..push<void>(
        MaterialPageRoute(
          builder: (_) =>
              AlertDetailPage(api: api, type: type, id: id, role: role),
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

  void startTableUpdates() {
    if (tablesSubscription != null ||
        !['admin', 'waiter', 'cashier'].contains(role)) {
      return;
    }
    tablesSubscription = api.watchOrders('/staff/tables').listen((data) {
      if (mounted) {
        setState(
          () => tables = _orderedTables(
            (data['tables'] as List).cast<Map<String, dynamic>>(),
          ),
        );
      }
    }, onError: (Object _) {});
  }

  List<Map<String, dynamic>> _orderedTables(List<Map<String, dynamic>> rows) {
    int priority(Map<String, dynamic> table) {
      if ((table['callCount'] as num? ?? 0) > 0) return 0;
      if (table['status'] == 'bill_requested') return 1;
      if ((table['readyCount'] as num? ?? 0) > 0) return 2;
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
    final colors = Theme.of(context).colorScheme;
    final (state, accent) = switch (status) {
      'open' => ('Ocupada', colors.occupied),
      'bill_requested' => ('Pide la cuenta', colors.warning),
      'paid' => ('Pagada', colors.success),
      _ => ('Libre', colors.onSurfaceVariant),
    };
    final orders = (table['orderCount'] as num? ?? 0).toInt();
    final ready = (table['readyCount'] as num? ?? 0).toInt();
    final inProgress = (table['inProgressCount'] as num? ?? 0).toInt();
    final calls = (table['callCount'] as num? ?? 0).toInt();
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.table_restaurant_outlined),
            title: Text(label),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusLabel(state, color: accent),
                if (status != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    '$orders pedidos${ready > 0 ? ' · $ready listos' : ''}${inProgress > 0 ? ' · $inProgress en cocina' : ''}${calls > 0 ? ' · $calls llamadas' : ''}',
                  ),
                ],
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
                          role: role,
                        ),
                      ),
                    ),
                    child: const Text('Ver pedidos'),
                  ),
                if (status == 'open' && table['visitId'] != null)
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      final added = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(
                          builder: (_) => StaffOrderPage(
                            api: api,
                            visitId: table['visitId'] as String,
                            table: label,
                          ),
                        ),
                      );
                      if (added == true) await run(refresh);
                    },
                    icon: const Icon(Icons.add_shopping_cart),
                    label: const Text('Tomar pedido'),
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
      title: const Text('Cobros y cuentas'),
      subtitle: Text(
        billCount == 0
            ? 'No hay mesas esperando la cuenta'
            : '$billCount ${billCount == 1 ? 'mesa espera' : 'mesas esperan'} cobro',
      ),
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
          if (kIsWeb)
            IconButton(
              tooltip: 'Activar notificaciones en este dispositivo',
              onPressed: () => enablePush(context, api),
              icon: const Icon(Icons.notifications_active_outlined),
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
              if (role == 'waiter') ...[
                const SectionHeading('Salón y clientes'),
                Card(
                  child: ListTile(
                    leading: const _TileIcon(Icons.table_restaurant_outlined),
                    title: const Text('Mesas'),
                    subtitle: Text(
                      '${tables.where((table) => table['status'] != null).length} ocupadas · ${tables.where((table) => table['status'] == null).length} libres${waiterCallCount == 0 ? '' : ' · $waiterCallCount llamadas'}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: busy ? null : startTables,
                  ),
                ),
                const SectionHeading('Pedidos y entregas'),
                Card(
                  child: ListTile(
                    leading: const _TileIcon(Icons.receipt_long_outlined),
                    title: const Text('Pedidos'),
                    subtitle: Text(
                      readyOrderCount == 0
                          ? '$inProgressOrderCount pedidos en cocina · seguimiento por mesa'
                          : '$readyOrderCount listos para entregar · $inProgressOrderCount en cocina',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) =>
                            OrdersPage(api: api, staff: true, role: role),
                      ),
                    ),
                  ),
                ),
                const SectionHeading('Coordinación con cocina'),
                Card(
                  child: ListTile(
                    leading: const _TileIcon(Icons.support_agent),
                    title: const Text('Avisos de cocina'),
                    subtitle: const Text(
                      'Solicitudes de ayuda y productos agotados',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => KitchenRequestsPage(api: api),
                      ),
                    ),
                  ),
                ),
                const SectionHeading('Cobros'),
                _accountsCard(),
              ] else ...[
                if (role == 'admin')
                  Card(
                    child: ListTile(
                      leading: const _TileIcon(Icons.table_restaurant_outlined),
                      title: const Text('Mesas'),
                      subtitle: Text(
                        '${tables.where((table) => table['status'] != null).length} ocupadas de ${tables.length}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy ? null : startTables,
                    ),
                  ),
                if (role == 'admin')
                  Card(
                    child: ListTile(
                      leading: const _TileIcon(Icons.support_agent),
                      title: const Text('Avisos de cocina'),
                      subtitle: const Text(
                        'Ayuda solicitada por el equipo de cocina',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => KitchenRequestsPage(api: api),
                        ),
                      ),
                    ),
                  ),
                if (role == 'admin' || role == 'cashier') _accountsCard(),
                if (role == 'kitchen')
                  Card(
                    child: ListTile(
                      leading: const _TileIcon(Icons.soup_kitchen),
                      title: const Text('Cocina'),
                      subtitle: const Text(
                        'Cola de preparación, avisos y disponibilidad',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => KitchenPage(api: api),
                        ),
                      ),
                    ),
                  ),
                if (role == 'admin')
                  Card(
                    child: ListTile(
                      leading: const _TileIcon(Icons.receipt_long_outlined),
                      title: const Text('Pedidos'),
                      subtitle: Text(
                        role == 'waiter'
                            ? 'Entregas y asistencia en mesas'
                            : 'Pedidos y servicio completo',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) =>
                              OrdersPage(api: api, staff: true, role: role),
                        ),
                      ),
                    ),
                  ),
              ],
              if (role == 'admin' || role == 'cashier') ...[
                const SizedBox(height: 14),
                if (role == 'admin') const SectionHeading('Administración'),
                if (role == 'admin')
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.manage_accounts),
                      title: const Text('Usuarios y perfiles'),
                      subtitle: const Text(
                        'Crear accesos para cocina, garzón y caja',
                      ),
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(builder: (_) => UsersPage(api: api)),
                      ),
                    ),
                  ),
                if (role == 'admin' || role == 'cashier')
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.history),
                      title: const Text('Historial de boletas'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => PaymentHistoryPage(api: api),
                        ),
                      ),
                    ),
                  ),
                if (role == 'admin')
                  Card(
                    child: ListTile(
                      leading: const _TileIcon(Icons.restaurant_menu),
                      title: const Text('Platos'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy
                          ? null
                          : () => Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => ProductsPage(api: api),
                              ),
                            ),
                    ),
                  ),
                if (role == 'admin')
                  Card(
                    child: ListTile(
                      leading: const _TileIcon(Icons.local_offer_outlined),
                      title: const Text('Códigos de descuento'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy
                          ? null
                          : () => Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => DiscountsPage(api: api),
                              ),
                            ),
                    ),
                  ),
              ],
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
