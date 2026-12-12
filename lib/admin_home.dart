import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'cashier_analytics.dart';
import 'cashier_home.dart';
import 'discounts.dart';
import 'kitchen.dart';
import 'night_theme.dart';
import 'orders.dart';
import 'payment_history.dart';
import 'products.dart';
import 'settings.dart';
import 'shift.dart';
import 'users.dart';

/// Inicio de administración: el restaurante en vivo, operación,
/// estadísticas y gestión.
class AdminHome extends StatefulWidget {
  const AdminHome({
    super.key,
    required this.api,
    required this.tables,
    required this.incidents,
    required this.stockouts,
    required this.kitchenHelp,
    required this.onTables,
    required this.tableTile,
    this.onLogout,
  });

  final Api api;
  final List<Map<String, dynamic>> tables;
  final int incidents;
  final int stockouts;
  final int kitchenHelp;
  final VoidCallback onTables;
  final Widget Function(Map<String, dynamic> table) tableTile;
  final VoidCallback? onLogout;

  @override
  State<AdminHome> createState() => _AdminHomeState();
}

class _AdminHomeState extends State<AdminHome> {
  late final feed = widget.api
      .watchOrders('/staff/orders')
      .asBroadcastStream(onCancel: (subscription) => subscription.cancel());
  int tab = 0;
  Timer? clock;
  Map<String, dynamic>? sales;
  List<Map<String, dynamic>> soldOut = [];
  List<Map<String, dynamic>> openIncidents = [];
  final Set<Object?> enabling = {};

  @override
  void initState() {
    super.initState();
    loadExtras();
    clock = Timer.periodic(const Duration(seconds: 60), (_) => loadExtras());
  }

  @override
  void didUpdateWidget(AdminHome old) {
    super.didUpdateWidget(old);
    if (old.stockouts != widget.stockouts ||
        old.incidents != widget.incidents) {
      loadExtras();
    }
  }

  @override
  void dispose() {
    clock?.cancel();
    super.dispose();
  }

  Future<void> loadExtras() async {
    try {
      final results = await Future.wait([
        widget.api.request('/staff/cashier/analytics?period=today'),
        widget.api.request('/admin/products'),
        widget.api.request('/staff/incidents'),
      ]);
      if (!mounted) return;
      setState(() {
        sales = results[0]['summary'] as Map<String, dynamic>?;
        soldOut = (results[1]['products'] as List)
            .cast<Map<String, dynamic>>()
            .where((product) => product['available'] != true)
            .toList();
        openIncidents = (results[2]['incidents'] as List)
            .cast<Map<String, dynamic>>()
            .where((incident) => incident['resolvedAt'] == null)
            .toList();
      });
    } catch (_) {
      // Se reintenta en el próximo ciclo; el resto del panel sigue en vivo.
    }
  }

  Future<void> enable(Map<String, dynamic> product) async {
    setState(() => enabling.add(product['id']));
    try {
      await widget.api.request(
        '/admin/products/${product['id']}',
        body: {
          'name': product['name'],
          'category': product['category'],
          'price': product['price'],
          'available': true,
          'kitchenNotes': product['kitchen_notes'] ?? '',
          'allergens': product['allergens'] ?? '',
          'description': product['description'] ?? '',
        },
      );
      if (mounted) {
        setState(() => soldOut.remove(product));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${product['name']} vuelve a la carta.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    } finally {
      if (mounted) setState(() => enabling.remove(product['id']));
    }
  }

  Future<void> open(Widget page) async {
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => page));
    loadExtras();
  }

  Future<void> showOptions() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheetContext) {
      void go(Widget page) {
        Navigator.pop(sheetContext);
        open(page);
      }

      final colors = Theme.of(sheetContext).colorScheme;
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        children: [
          Text(
            'Opciones',
            style: Theme.of(sheetContext).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.volume_up_outlined),
            title: const Text('Sonidos y avisos'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => go(AlertSettingsPage(api: widget.api)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.edit_note),
            title: const Text('Registrar incidencia'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => go(IncidentReportPage(api: widget.api, isAdmin: true)),
          ),
          if (widget.onLogout != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.logout, color: colors.error),
              title: Text(
                'Cerrar sesión',
                style: TextStyle(color: colors.error),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                widget.onLogout?.call();
              },
            ),
        ],
      );
    },
  );

  int get managementBadge => widget.incidents + widget.stockouts;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: false,
      title: Text(switch (tab) {
        0 => 'En vivo',
        1 => 'Operación',
        2 => 'Estadísticas',
        _ => 'Gestión',
      }),
      actions: [
        IconButton(
          tooltip: 'Opciones',
          onPressed: showOptions,
          icon: const Icon(Icons.tune),
        ),
        const SizedBox(width: 8),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: (index) => setState(() => tab = index),
      destinations: [
        const NavigationDestination(
          icon: Icon(Icons.sensors_outlined),
          selectedIcon: Icon(Icons.sensors),
          label: 'En vivo',
        ),
        NavigationDestination(
          icon: Badge(
            isLabelVisible: widget.kitchenHelp > 0,
            label: Text('${widget.kitchenHelp}'),
            child: const Icon(Icons.storefront_outlined),
          ),
          selectedIcon: const Icon(Icons.storefront),
          label: 'Operación',
        ),
        const NavigationDestination(
          icon: Icon(Icons.insights_outlined),
          selectedIcon: Icon(Icons.insights),
          label: 'Estadísticas',
        ),
        NavigationDestination(
          icon: Badge(
            isLabelVisible: managementBadge > 0,
            label: Text('$managementBadge'),
            child: const Icon(Icons.tune_outlined),
          ),
          selectedIcon: const Icon(Icons.tune),
          label: 'Gestión',
        ),
      ],
    ),
    body: SafeArea(
      child: ScreenColumn(
        width: 720,
        child: IndexedStack(
          index: tab,
          children: [_live(), _operation(), _statistics(), _management()],
        ),
      ),
    ),
  );

  // ---------------------------------------------------------------- En vivo

  Widget _live() => StreamBuilder<Map<String, dynamic>>(
    stream: feed,
    builder: (context, snapshot) {
      final colors = Theme.of(context).colorScheme;
      final data = snapshot.data;
      final orders = (data?['orders'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      final visits = (data?['visits'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      final now = DateTime.now();
      int minutesSince(Object? value) => value == null
          ? 0
          : now.difference(DateTime.parse(value as String).toLocal()).inMinutes;
      final inKitchen = orders
          .where((o) => o['status'] == 'received' || o['status'] == 'preparing')
          .toList();
      final lateOrders = inKitchen
          .where((o) => minutesSince(o['createdAt']) >= 15)
          .toList();
      final waitingBills = visits
          .where(
            (v) =>
                v['status'] == 'bill_requested' &&
                minutesSince(v['billAt']) >= 5,
          )
          .toList();
      final calls = visits.where((v) => v['callId'] != null).toList();
      final occupied = widget.tables.where((t) => t['status'] != null).length;
      final todayTotal = (sales?['todayTotal'] as num? ?? 0).toInt();
      final todayCount = (sales?['todayCount'] as num? ?? 0).toInt();
      final lastWeek = (sales?['sameDayLastWeekTotal'] as num? ?? 0).toInt();

      final attention = <Widget>[
        for (final product in soldOut)
          _attentionRow(
            icon: Icons.no_food_outlined,
            color: colors.error,
            title: '${product['name']} agotado',
            subtitle: product['category'] as String? ?? '',
            action: FilledButton.tonal(
              onPressed: enabling.contains(product['id'])
                  ? null
                  : () => enable(product),
              child: const Text('Habilitar'),
            ),
          ),
        if (openIncidents.isNotEmpty)
          _attentionRow(
            icon: Icons.report_outlined,
            color: colors.error,
            title: openIncidents.length == 1
                ? '1 incidencia sin resolver'
                : '${openIncidents.length} incidencias sin resolver',
            subtitle: openIncidents.first['details'] as String? ?? '',
            action: FilledButton.tonal(
              onPressed: () => open(IncidentsPage(api: widget.api)),
              child: const Text('Revisar'),
            ),
          ),
        for (final visit in waitingBills)
          _attentionRow(
            icon: Icons.account_balance_wallet_outlined,
            color: colors.warning,
            title: '${visit['label']} espera la cuenta',
            subtitle:
                'Hace ${minutesSince(visit['billAt'])} min · ${clp((visit['total'] as num).toInt())}',
            action: OutlinedButton(
              onPressed: () => open(CashierHome(api: widget.api)),
              child: const Text('Ir a caja'),
            ),
          ),
        if (lateOrders.isNotEmpty)
          _attentionRow(
            icon: Icons.timer_outlined,
            color: colors.warning,
            title: lateOrders.length == 1
                ? '1 pedido atrasado en cocina'
                : '${lateOrders.length} pedidos atrasados en cocina',
            subtitle: lateOrders
                .map(
                  (o) => '${o['table']} · ${minutesSince(o['createdAt'])} min',
                )
                .join(' · '),
            action: OutlinedButton(
              onPressed: () => open(KitchenPage(api: widget.api)),
              child: const Text('Ver cocina'),
            ),
          ),
        if (calls.isNotEmpty)
          _attentionRow(
            icon: Icons.notifications_active_outlined,
            color: colors.warning,
            title: calls.length == 1
                ? '1 mesa llama al garzón'
                : '${calls.length} mesas llaman al garzón',
            subtitle: calls.map((v) => v['label']).join(' · '),
            action: OutlinedButton(
              onPressed: () =>
                  open(ServiceQueuePage(api: widget.api, role: 'admin')),
              child: const Text('Ver'),
            ),
          ),
        if (widget.kitchenHelp > 0)
          _attentionRow(
            icon: Icons.support_agent,
            color: colors.warning,
            title: 'Cocina pidió apoyo',
            subtitle:
                '${widget.kitchenHelp} aviso${widget.kitchenHelp == 1 ? '' : 's'} sin responder',
            action: OutlinedButton(
              onPressed: () => open(KitchenRequestsPage(api: widget.api)),
              child: const Text('Ver'),
            ),
          ),
      ];

      return RefreshIndicator(
        onRefresh: loadExtras,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ventas de hoy',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                    Text(
                      sales == null ? '—' : clp(todayTotal),
                      style: TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.w900,
                        color: colors.price,
                      ),
                    ),
                    if (sales != null) _comparison(todayTotal, lastWeek),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _metric(
                  'Mesas ocupadas',
                  '$occupied/${widget.tables.length}',
                  Icons.table_restaurant_outlined,
                ),
                const SizedBox(width: 8),
                _metric(
                  'En cocina',
                  '${inKitchen.length}',
                  Icons.soup_kitchen_outlined,
                ),
                const SizedBox(width: 8),
                _metric(
                  'Ticket prom.',
                  todayCount == 0 ? '—' : clp(todayTotal ~/ todayCount),
                  Icons.receipt_long_outlined,
                ),
              ],
            ),
            const SizedBox(height: 20),
            _heading('Requiere tu atención', attention.length),
            if (attention.isEmpty)
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_outline, color: colors.success),
                    const SizedBox(width: 12),
                    const Expanded(child: Text('Todo en orden.')),
                  ],
                ),
              )
            else
              ...attention,
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(child: _heading('Mesas', null)),
                TextButton(
                  onPressed: widget.onTables,
                  child: const Text('Ver todas'),
                ),
              ],
            ),
            _floor(visits),
          ],
        ),
      );
    },
  );

  Widget _comparison(int today, int lastWeek) {
    final colors = Theme.of(context).colorScheme;
    if (lastWeek == 0) {
      return Text(
        'Sin ventas el mismo día de la semana pasada a esta hora',
        style: TextStyle(color: colors.onSurfaceVariant),
      );
    }
    final change = ((today - lastWeek) * 100 / lastWeek).round();
    final up = change >= 0;
    return Row(
      children: [
        Icon(
          up ? Icons.trending_up : Icons.trending_down,
          size: 18,
          color: up ? colors.success : colors.error,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '${up ? '+' : ''}$change % vs. el mismo día de la semana pasada a esta hora',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ),
      ],
    );
  }

  Widget _metric(String label, String value, IconData icon) {
    final colors = Theme.of(context).colorScheme;
    return Expanded(
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: colors.onSurfaceVariant),
              const SizedBox(height: 6),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(String text, int? count) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
    child: Row(
      children: [
        Text(
          text,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
        ),
        if (count != null && count > 0) ...[
          const SizedBox(width: 8),
          Badge(label: Text('$count')),
        ],
      ],
    ),
  );

  Widget _attentionRow({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required Widget action,
  }) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: color.withValues(alpha: .15),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          action,
        ],
      ),
    ),
  );

  Widget _floor(List<Map<String, dynamic>> visits) {
    final colors = Theme.of(context).colorScheme;
    if (widget.tables.isEmpty) {
      return Text(
        'Aún no hay mesas creadas.',
        style: TextStyle(color: colors.onSurfaceVariant),
      );
    }
    (String, Color) state(Map<String, dynamic> table) {
      if ((table['callCount'] as num? ?? 0) > 0) {
        return ('Llama', colors.warning);
      }
      return switch (table['status']) {
        'bill_requested' => ('Cuenta', colors.warning),
        'open' => ('Ocupada', colors.occupied),
        'paid' => ('Pagada', colors.success),
        _ => ('Libre', colors.outline),
      };
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final columns = (box.maxWidth / 110).floor().clamp(3, 7);
            final width = (box.maxWidth - 8 * (columns - 1)) / columns;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final table in widget.tables)
                  SizedBox(
                    width: width,
                    child: Builder(
                      builder: (context) {
                        final (label, color) = state(table);
                        final free = table['status'] == null;
                        return Material(
                          color: free
                              ? colors.surfaceContainerHigh
                              : Color.alphaBlend(
                                  color.withValues(alpha: .16),
                                  colors.surface,
                                ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: free
                                  ? Colors.transparent
                                  : color.withValues(alpha: .6),
                            ),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => open(
                              Scaffold(
                                appBar: AppBar(
                                  title: Text(table['label'] as String),
                                ),
                                body: ListView(
                                  padding: const EdgeInsets.all(16),
                                  children: [widget.tableTile(table)],
                                ),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 10,
                                horizontal: 8,
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    table['label'] as String,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: free
                                          ? colors.onSurfaceVariant
                                          : color,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- Operación

  Widget _operation() => ListView(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
    children: [
      Text(
        'Abre cada pantalla tal como la ve tu equipo, para supervisar o ayudar en una hora punta.',
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: 14),
      LayoutBuilder(
        builder: (context, box) {
          final width = (box.maxWidth - 10) / 2;
          Widget tile(
            IconData icon,
            String title,
            String subtitle,
            VoidCallback onTap, {
            int count = 0,
          }) => SizedBox(
            width: width,
            child: Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Badge(
                        isLabelVisible: count > 0,
                        label: Text('$count'),
                        child: Icon(
                          icon,
                          size: 30,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 2,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              tile(
                Icons.soup_kitchen_outlined,
                'Cocina',
                'Cola de preparación',
                () => open(
                  KitchenPage(api: widget.api, alerts: widget.kitchenHelp),
                ),
              ),
              tile(
                Icons.room_service_outlined,
                'Servicio',
                'Llamadas, platos listos y cuentas',
                () => open(ServiceQueuePage(api: widget.api, role: 'admin')),
              ),
              tile(
                Icons.point_of_sale_outlined,
                'Caja',
                'Cobrar, boletas y resumen',
                () => open(CashierHome(api: widget.api)),
              ),
              tile(
                Icons.table_restaurant_outlined,
                'Mesas',
                'Abrir mesas y códigos QR',
                widget.onTables,
              ),
              tile(
                Icons.support_agent,
                'Avisos de cocina',
                'Apoyo pedido y agotados',
                () => open(KitchenRequestsPage(api: widget.api)),
                count: widget.kitchenHelp,
              ),
              tile(
                Icons.list_alt_outlined,
                'Todos los pedidos',
                'Pedidos de todas las mesas',
                () => open(
                  OrdersPage(api: widget.api, staff: true, role: 'admin'),
                ),
              ),
            ],
          );
        },
      ),
    ],
  );

  // ---------------------------------------------------------------- Estadísticas

  Widget _statistics() => ListView(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
    children: [
      Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: ListTile(
          leading: const Icon(Icons.groups_outlined),
          title: const Text('Actividad del equipo'),
          subtitle: const Text('Mesas atendidas, entregas y demoras de hoy'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(ShiftPage(api: widget.api)),
        ),
      ),
      CashierStatisticsMenu(api: widget.api),
    ],
  );

  // ---------------------------------------------------------------- Gestión

  Widget _management() {
    Widget group(String title, List<Widget> rows) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              title.toUpperCase(),
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
              ),
            ),
          ),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(children: rows),
          ),
        ],
      ),
    );
    Widget row(
      IconData icon,
      String title,
      String subtitle,
      Widget page, {
      int count = 0,
    }) => ListTile(
      leading: Icon(icon),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (count > 0) Badge(label: Text('$count')),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: () => open(page),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        group('Carta', [
          row(
            Icons.restaurant_menu,
            'Platos',
            'Precios, fotos, descripción y disponibilidad',
            ProductsPage(api: widget.api),
          ),
          row(
            Icons.no_food_outlined,
            'Agotados',
            'Volver a habilitar platos',
            ProductsPage(api: widget.api, onlyUnavailable: true),
            count: widget.stockouts,
          ),
        ]),
        group('Personas', [
          row(
            Icons.event_available_outlined,
            'Equipo de hoy',
            'Elegir quién trabaja en la jornada',
            ShiftRosterPage(api: widget.api),
          ),
          row(
            Icons.manage_accounts_outlined,
            'Usuarios y perfiles',
            'Cuentas y contraseñas del personal',
            UsersPage(api: widget.api),
          ),
        ]),
        group('Negocio', [
          row(
            Icons.sell_outlined,
            'Códigos de descuento',
            'Crear y administrar promociones',
            DiscountsPage(api: widget.api),
          ),
          row(
            Icons.receipt_long_outlined,
            'Boletas',
            'Pagos confirmados',
            PaymentHistoryPage(api: widget.api),
          ),
          row(
            Icons.report_outlined,
            'Incidencias',
            'Revisar y resolver reportes del personal',
            IncidentsPage(api: widget.api),
            count: widget.incidents,
          ),
        ]),
      ],
    );
  }
}
