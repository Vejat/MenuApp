import 'dart:math';

import 'package:flutter/material.dart';

import 'api.dart';
import 'checkout.dart';
import 'guest_menu.dart';
import 'night_theme.dart';
import 'products.dart';
import 'settings.dart';

const _steps = ['Recibido', 'En preparación', 'Listo', 'Entregado'];
const _stepIcons = [
  Icons.receipt_long_outlined,
  Icons.restaurant_outlined,
  Icons.room_service_outlined,
  Icons.task_alt,
];

int _orderStep(Object? status) => switch (status) {
  'received' => 0,
  'preparing' => 1,
  'ready' => 2,
  _ => 3,
};

Color _stepColor(ColorScheme colors, int step) => switch (step) {
  0 => colors.secondary,
  1 => colors.preparing,
  2 => colors.brightness == Brightness.dark ? colors.primary : colors.success,
  _ => colors.onSurfaceVariant,
};

String _orderTime(BuildContext context, Map<String, dynamic> order) {
  final time = DateTime.parse(order['createdAt'] as String).toLocal();
  return MaterialLocalizations.of(
    context,
  ).formatTimeOfDay(TimeOfDay.fromDateTime(time), alwaysUse24HourFormat: true);
}

class StaffOrderPage extends StatefulWidget {
  const StaffOrderPage({
    super.key,
    required this.api,
    required this.visitId,
    required this.table,
  });

  final Api api;
  final String visitId;
  final String table;

  @override
  State<StaffOrderPage> createState() => _StaffOrderPageState();
}

class _StaffOrderPageState extends State<StaffOrderPage> {
  late Future<List<Product>> products = loadProducts();
  final quantities = <int, int>{};
  final notes = <int, String>{};
  bool sending = false;
  bool refreshCatalogRequired = false;
  String? error;
  String requestKey = _newRequestKey();

  static String _newRequestKey() => List.generate(
    32,
    (_) => Random.secure().nextInt(16).toRadixString(16),
  ).join();

  Future<List<Product>> loadProducts() async {
    final result = await widget.api.request('/staff/catalog');
    return (result['products'] as List).cast<Product>();
  }

  void changeQuantity(int id, int amount) {
    final next = (quantities[id] ?? 0) + amount;
    if (next > 99) return;
    if (amount > 0 && !quantities.containsKey(id) && quantities.length >= 50) {
      setState(
        () => error = 'Un pedido puede incluir hasta 50 productos distintos.',
      );
      return;
    }
    setState(() {
      if (next <= 0) {
        quantities.remove(id);
        notes.remove(id);
      } else {
        quantities[id] = next;
      }
      requestKey = _newRequestKey();
      error = null;
    });
  }

  Future<void> openDish(Product product) async {
    if (sending) return;
    final id = product['id'] as int;
    final choice = await showModalBottomSheet<DishChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => DishSheet(
        product: product,
        quantity: quantities[id] ?? 0,
        note: notes[id] ?? '',
      ),
    );
    if (choice == null || !mounted) return;
    changeQuantity(id, choice.quantity - (quantities[id] ?? 0));
    setState(() {
      if (choice.note.isEmpty || !quantities.containsKey(id)) {
        notes.remove(id);
      } else {
        notes[id] = choice.note;
      }
      requestKey = _newRequestKey();
    });
  }

  Widget stepper(Product product) {
    final id = product['id'] as int;
    final quantity = quantities[id] ?? 0;
    if (quantity == 0) {
      return IconButton.filledTonal(
        tooltip: 'Agregar ${product['name']}',
        onPressed: sending ? null : () => changeQuantity(id, 1),
        icon: const Icon(Icons.add),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.filledTonal(
          tooltip: 'Quitar uno',
          onPressed: sending ? null : () => changeQuantity(id, -1),
          icon: const Icon(Icons.remove),
        ),
        SizedBox(
          width: 28,
          child: Text(
            '$quantity',
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        IconButton.filled(
          tooltip: 'Agregar uno',
          onPressed: sending ? null : () => changeQuantity(id, 1),
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }

  Future<void> submit(List<Product> all) async {
    if (quantities.isEmpty || sending) return;
    setState(() {
      sending = true;
      error = null;
      refreshCatalogRequired = false;
    });
    try {
      final result = await widget.api.request(
        '/staff/visits/${widget.visitId}/orders',
        body: {
          'key': requestKey,
          'lines': [
            for (final entry in quantities.entries)
              {
                'id': entry.key,
                'quantity': entry.value,
                'price':
                    (all.firstWhere((item) => item['id'] == entry.key)['price']
                            as num)
                        .toInt(),
                if (notes[entry.key] case final note?) 'customerNotes': note,
              },
          ],
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Pedido #${result['id']} enviado a cocina.')),
      );
      Navigator.pop(context, true);
    } catch (failure) {
      if (mounted) {
        setState(() {
          error = apiMessage(failure);
          refreshCatalogRequired =
              failure is ApiException && failure.status == 409;
        });
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Nuevo pedido · ${widget.table}')),
    body: FutureBuilder<List<Product>>(
      future: products,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(apiMessage(snapshot.error)),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => setState(() => products = loadProducts()),
                  child: const Text('Recargar carta'),
                ),
              ],
            ),
          );
        }
        final all = snapshot.data;
        if (all == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final total = all.fold<int>(
          0,
          (sum, item) =>
              sum +
              ((item['price'] as num).toInt() *
                  (quantities[item['id'] as int] ?? 0)),
        );
        return Column(
          children: [
            Expanded(
              child: all.isEmpty
                  ? const Center(child: Text('No hay productos disponibles.'))
                  : GuestMenu(
                      products: all,
                      header: const [],
                      onOpen: openDish,
                      controls: stepper,
                    ),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  children: [
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    if (refreshCatalogRequired)
                      TextButton.icon(
                        onPressed: () => setState(() {
                          quantities.clear();
                          requestKey = _newRequestKey();
                          refreshCatalogRequired = false;
                          error = null;
                          products = loadProducts();
                        }),
                        icon: const Icon(Icons.refresh),
                        label: const Text(
                          'Actualizar carta y vaciar el pedido',
                        ),
                      ),
                  ],
                ),
              ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(switch (quantities.values.fold<int>(
                            0,
                            (sum, q) => sum + q,
                          )) {
                            1 => '1 producto',
                            final count => '$count productos',
                          }, style: Theme.of(context).textTheme.labelLarge),
                          Text(
                            clp(total),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ],
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: sending || quantities.isEmpty
                          ? null
                          : () => submit(all),
                      icon: sending
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.send),
                      label: Text(sending ? 'Enviando' : 'Enviar a cocina'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class OrdersPage extends StatefulWidget {
  const OrdersPage({
    super.key,
    required this.api,
    this.staff = false,
    this.account = false,
    this.embedded = false,
    this.table,
    this.visitId,
    this.role,
  });

  final Api api;
  final bool staff;
  final bool account;
  final bool embedded;
  final String? table;
  final String? visitId;
  final String? role;

  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  late final path = widget.staff ? '/staff/orders' : '/guest/orders';
  late final updates = widget.api
      .watchOrders(path)
      .asBroadcastStream(onCancel: (subscription) => subscription.cancel());

  @override
  Widget build(BuildContext context) {
    final title = widget.account
        ? (widget.staff ? 'Cuentas' : 'Cuenta')
        : (widget.staff ? widget.table ?? 'Pedidos' : 'Pedidos');
    final feed = StreamBuilder(
      stream: updates,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          final error = snapshot.error;
          return Center(
            child: Text(
              error is ApiException && error.status == 401
                  ? error.message
                  : 'Reconectando a los pedidos…',
            ),
          );
        }
        final rows = snapshot.data?['orders'] as List?;
        if (rows == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final orders = rows
            .cast<Map<String, dynamic>>()
            .where(
              (order) => widget.table == null || order['table'] == widget.table,
            )
            .toList();
        if (widget.staff && widget.role == 'waiter') {
          int priority(Object? status) => switch (status) {
            'ready' => 0,
            'preparing' => 1,
            'received' => 2,
            _ => 3,
          };
          orders.sort((a, b) {
            final byStatus = priority(a['status'])
                .compareTo(priority(b['status']));
            if (byStatus != 0) return byStatus;
            return DateTime.parse(a['createdAt'] as String)
                .compareTo(DateTime.parse(b['createdAt'] as String));
          });
        }
        final visits = (snapshot.data?['visits'] as List? ?? const [])
            .cast<Map<String, dynamic>>();
        final summary = snapshot.data?['summary'] as Map<String, dynamic>?;
        final visibleVisits = visits
            .where(
              (visit) =>
                  (widget.table == null || visit['label'] == widget.table) &&
                  (widget.account
                      ? visit['orderCount'] != 0 || visit['review'] == true
                      : visit['callId'] != null),
            )
            .toList();
        if (widget.account) {
          int priority(Object? status) => switch (status) {
            'bill_requested' => 0,
            'paid' => 2,
            _ => 1,
          };
          visibleVisits.sort((a, b) {
            final order = priority(a['status'])
                .compareTo(priority(b['status']));
            return order == 0
                ? (a['label'] as String).compareTo(b['label'] as String)
                : order;
          });
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.embedded) SectionHeading(title),
            if (widget.staff && widget.account)
              _AccountQueueSummary(visits: visibleVisits),
            if (widget.account && summary != null && summary['orderCount'] != 0)
              VisitCheckout(
                key: ValueKey(summary['id']),
                api: widget.api,
                visit: summary,
                staff: false,
              ),
            if (widget.account && !widget.staff && summary?['orderCount'] == 0)
              const Card(
                child: ListTile(
                  title: Text(
                    'Aquí verás tu cuenta después del primer pedido.',
                  ),
                ),
              ),
            for (final visit in visibleVisits)
              if (widget.account)
                accountCard(
                  context,
                  visit,
                  orders.where((order) => order['visitId'] == visit['id']),
                )
              else
                VisitCheckout(
                  key: ValueKey(visit['id']),
                  api: widget.api,
                  visit: visit,
                  staff: true,
                  role: widget.role,
                  alertsOnly: true,
                ),
            if (widget.staff && widget.account && visibleVisits.isEmpty)
              const Center(child: Text('Sin cuentas abiertas.')),
            if (orders.isEmpty && !widget.account)
              Center(
                child: Text(
                  widget.staff
                      ? 'Sin pedidos por ahora. Los nuevos aparecen aquí solos.'
                      : 'Aquí verás tus pedidos cuando envíes el primero.',
                  textAlign: TextAlign.center,
                ),
              ),
            if (widget.account && !widget.staff && orders.isNotEmpty)
              _ConsumptionDetails(orders: orders),
            if (!widget.staff &&
                !widget.account &&
                orders.any((order) => _orderStep(order['status']) < 2))
              GuestReadyNotice(api: widget.api),
            if (!widget.account)
              if (widget.staff && widget.table == null)
                ...groupedOrders(orders)
              else
                for (final order in orders) orderCard(order),
          ],
        );
      },
    );
    return widget.embedded
        ? feed
        : Scaffold(
            appBar: AppBar(
              title: Text(title),
              actions: [
                if (widget.staff &&
                    widget.role == 'waiter' &&
                    widget.table != null &&
                    widget.visitId != null)
                  IconButton(
                    tooltip: 'Agregar pedido',
                    icon: const Icon(Icons.add),
                    onPressed: () => Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => StaffOrderPage(
                          api: widget.api,
                          visitId: widget.visitId!,
                          table: widget.table!,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            body: ScreenColumn(child: feed),
          );
  }

  Widget accountCard(
    BuildContext context,
    Map<String, dynamic> visit,
    Iterable<Map<String, dynamic>> orders,
  ) {
    final colors = Theme.of(context).colorScheme;
    final (label, color) = switch (visit['status']) {
      'bill_requested' => ('Pide la cuenta', colors.warning),
      'paid' => ('Pagada', colors.success),
      _ => ('Ocupada', colors.occupied),
    };
    final method = paymentMethods[visit['method']];
    return Card(
      key: PageStorageKey(visit['id']),
      color: Color.alphaBlend(
        color.withValues(
          alpha: visit['status'] == 'bill_requested' ? .07 : .025,
        ),
        colors.surface,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: color.withValues(
            alpha: visit['status'] == 'bill_requested' ? .55 : .3,
          ),
          width: visit['status'] == 'bill_requested' ? 1.5 : 1,
        ),
      ),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: .14),
          foregroundColor: color,
          child: Icon(
            visit['status'] == 'paid'
                ? Icons.task_alt_outlined
                : visit['status'] == 'bill_requested'
                ? Icons.receipt_long_outlined
                : Icons.table_restaurant_outlined,
          ),
        ),
        title: Row(
          children: [
            Expanded(child: Text(visit['label'] as String)),
            const SizedBox(width: 8),
            Text(
              clp((visit['total'] as num).toInt()),
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(color: colors.price, fontWeight: FontWeight.w800),
            ),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusLabel(label, color: color),
              if (method != null) Text(method),
              if (visit['review'] == true)
                StatusLabel('Saldo por revisar', color: colors.error),
            ],
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
        children: [
          if (orders.isNotEmpty)
            _ConsumptionDetails(orders: orders, initiallyExpanded: true),
          VisitCheckout(
            api: widget.api,
            visit: visit,
            staff: true,
            role: widget.role,
            showSummary: false,
          ),
        ],
      ),
    );
  }

  Iterable<Widget> groupedOrders(List<Map<String, dynamic>> orders) {
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final order in orders) {
      groups.putIfAbsent(order['table'] as String, () => []).add(order);
    }
    final sorted = groups.entries.toList();
    sorted.sort((a, b) {
      final aReady = a.value.any((order) => order['status'] == 'ready');
      final bReady = b.value.any((order) => order['status'] == 'ready');
      if (aReady != bReady) return aReady ? -1 : 1;
      final aPending = a.value.any((order) => order['status'] != 'delivered');
      final bPending = b.value.any((order) => order['status'] != 'delivered');
      return aPending == bPending ? 0 : (aPending ? -1 : 1);
    });
    return sorted.map((group) {
      final count = group.value.length;
      final pending = group.value
          .where((order) => order['status'] != 'delivered')
          .length;
      return Card(
        key: ValueKey(group.key),
        child: ExpansionTile(
          maintainState: true,
          leading: const Icon(Icons.table_restaurant_outlined),
          title: Text(group.key),
          subtitle: Text(
            "${count == 1 ? '1 pedido' : '$count pedidos'} · $pending por entregar",
          ),
          childrenPadding: const EdgeInsets.symmetric(horizontal: 12),
          children: group.value.map(orderCard).toList(),
        ),
      );
    });
  }

  Widget orderCard(Map<String, dynamic> order) {
    final id = order['id'] as int;
    final step = _orderStep(order['status']);
    final units = (order['lines'] as List).fold<int>(
      0,
      (total, line) => total + (line['quantity'] as int),
    );
    final theme = Theme.of(context);
    final accent = _stepColor(theme.colorScheme, step);
    return Card(
      key: ValueKey(id),
      child: ListTile(
        title: Text('Pedido #$id'),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_orderTime(context, order)} · $units ${units == 1 ? 'plato' : 'platos'} · ${clp((order['total'] as num).toInt())}',
              ),
              if (widget.staff &&
                  order['assignedWaiter'] is String &&
                  (order['assignedWaiter'] as String).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    'Garzón a cargo · ${order['assignedWaiter']}',
                    style: TextStyle(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              if (widget.staff && order['createdBy'] != null)
                Text('Tomado por ${order['createdBy']}'),
              const SizedBox(height: 4),
              StatusLabel(_steps[step], color: accent),
              if (!widget.staff) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (var index = 0; index < _steps.length; index++)
                      Expanded(
                        child: Container(
                          height: 4,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: index <= step
                                ? accent
                                : theme.colorScheme.outlineVariant,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        trailing: IconButton(
          tooltip: 'Ver detalle del pedido $id',
          onPressed: () => openOrder(order),
          icon: const Icon(Icons.chevron_right),
        ),
        onTap: () => openOrder(order),
      ),
    );
  }

  void openOrder(Map<String, dynamic> order) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: .9,
      child: _OrderDetail(
        api: widget.api,
        updates: updates,
        initialOrder: order,
        staff: widget.staff,
        role: widget.role,
      ),
    ),
  );
}

class ServiceQueuePage extends StatefulWidget {
  const ServiceQueuePage({
    super.key,
    required this.api,
    required this.role,
    this.embedded = false,
  });
  final Api api;
  final String role;

  /// Inicio del garzón: solo las tareas pendientes, sin página propia.
  final bool embedded;

  @override
  State<ServiceQueuePage> createState() => _ServiceQueuePageState();
}

class _ServiceQueuePageState extends State<ServiceQueuePage> {
  late final updates = widget.api
      .watchOrders('/staff/orders')
      .asBroadcastStream(onCancel: (subscription) => subscription.cancel());
  final Set<int> busyOrders = {};

  Future<void> markDelivered(Map<String, dynamic> order) async {
    final id = order['id'] as int;
    setState(() => busyOrders.add(id));
    try {
      await widget.api.request(
        '/staff/orders/$id/advance',
        body: {'status': 'ready'},
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    } finally {
      if (mounted) setState(() => busyOrders.remove(id));
    }
  }

  (
    List<Map<String, dynamic>>,
    List<Map<String, dynamic>>,
    List<Map<String, dynamic>>,
  )
  _split(Map<String, dynamic> data) {
    final orders = (data['orders'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    final visits = (data['visits'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    DateTime readyAt(Map<String, dynamic> order) => DateTime.parse(
      order['readyAt'] as String? ?? order['createdAt'] as String,
    );
    return (
      orders.where((order) => order['status'] == 'ready').toList()
        ..sort((a, b) => readyAt(a).compareTo(readyAt(b))),
      visits.where((visit) => visit['callId'] != null).toList(),
      visits.where((visit) => visit['status'] == 'bill_requested').toList(),
    );
  }

  Widget _billCard(Map<String, dynamic> visit) {
    final colors = Theme.of(context).colorScheme;
    final method = paymentMethods[visit['method']];
    return Card(
      color: Color.alphaBlend(
        colors.warning.withValues(alpha: .10),
        colors.surface,
      ),
      child: ListTile(
        leading: Icon(Icons.receipt_long_outlined, color: colors.warning),
        title: Text('${visit['label']} pide la cuenta'),
        subtitle: Text(
          [?method, clp((visit['total'] as num).toInt())].join(' · '),
        ),
        trailing: FilledButton.tonal(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => OrdersPage(
                api: widget.api,
                staff: true,
                account: true,
                role: widget.role,
                table: visit['label'] as String,
              ),
            ),
          ),
          child: const Text('Cobrar'),
        ),
      ),
    );
  }

  Widget tasks(
    List<Map<String, dynamic>> ready,
    List<Map<String, dynamic>> calls,
    List<Map<String, dynamic>> bills,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (ready.isEmpty && calls.isEmpty && bills.isEmpty)
        Card(
          child: ListTile(
            leading: Icon(
              Icons.task_alt,
              color: Theme.of(context).colorScheme.success,
            ),
            title: const Text('Todo al día'),
            subtitle: const Text(
              'Aquí aparecen los pedidos listos, llamadas y cuentas.',
            ),
          ),
        ),
      for (final visit in calls)
        VisitCheckout(
          key: ValueKey('call-${visit['callId']}'),
          api: widget.api,
          visit: visit,
          staff: true,
          role: 'waiter',
          alertsOnly: true,
        ),
      for (final order in ready) _readyCard(order),
      for (final visit in bills) _billCard(visit),
    ],
  );

  @override
  Widget build(BuildContext context) => widget.embedded
      ? StreamBuilder<Map<String, dynamic>>(
          stream: updates,
          builder: (context, snapshot) {
            final data = snapshot.data;
            if (data == null) {
              return snapshot.hasError
                  ? Text(apiMessage(snapshot.error))
                  : const LinearProgressIndicator();
            }
            final (ready, calls, bills) = _split(data);
            return tasks(ready, calls, bills);
          },
        )
      : Scaffold(
          appBar: AppBar(
            title: Text(
              widget.role == 'admin'
                  ? 'Servicio · todas las mesas'
                  : 'Servicio',
            ),
            actions: [
              IconButton(
                tooltip: 'Configuración de avisos',
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => AlertSettingsPage(api: widget.api),
                  ),
                ),
                icon: const Icon(Icons.settings_outlined),
              ),
            ],
          ),
          body: StreamBuilder<Map<String, dynamic>>(
            stream: updates,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(child: Text(apiMessage(snapshot.error)));
              }
              final data = snapshot.data;
              if (data == null) {
                return const Center(child: CircularProgressIndicator());
              }
              final orders = (data['orders'] as List? ?? const [])
                  .cast<Map<String, dynamic>>();
              final visits = (data['visits'] as List? ?? const [])
                  .cast<Map<String, dynamic>>();
              final ready =
                  orders.where((order) => order['status'] == 'ready').toList()
                    ..sort(
                      (a, b) =>
                          DateTime.parse(
                            a['readyAt'] as String? ?? a['createdAt'] as String,
                          ).compareTo(
                            DateTime.parse(
                              b['readyAt'] as String? ??
                                  b['createdAt'] as String,
                            ),
                          ),
                    );
              final calls = visits
                  .where((visit) => visit['callId'] != null)
                  .toList();
              final bills = visits
                  .where((visit) => visit['status'] == 'bill_requested')
                  .toList();
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _serviceOverview(ready.length, calls.length, bills.length),
                  SectionHeading(
                    'Pedidos listos para llevar · ${ready.length}',
                  ),
                  if (ready.isEmpty)
                    const Card(
                      child: ListTile(title: Text('No hay pedidos listos.')),
                    ),
                  for (final order in ready) _readyCard(order),
                  SectionHeading('Llamadas de mesas · ${calls.length}'),
                  if (calls.isEmpty)
                    const Card(
                      child: ListTile(
                        title: Text('No hay llamadas pendientes.'),
                      ),
                    ),
                  for (final visit in calls)
                    VisitCheckout(
                      key: ValueKey('call-${visit['callId']}'),
                      api: widget.api,
                      visit: visit,
                      staff: true,
                      role: 'waiter',
                      alertsOnly: true,
                    ),
                  SectionHeading('Solicitudes de cuenta · ${bills.length}'),
                  if (bills.isEmpty)
                    const Card(
                      child: ListTile(
                        title: Text('No hay cuentas solicitadas.'),
                      ),
                    ),
                  for (final visit in bills)
                    VisitCheckout(
                      key: ValueKey('bill-${visit['id']}'),
                      api: widget.api,
                      visit: visit,
                      staff: true,
                      role: 'waiter',
                    ),
                ],
              );
            },
          ),
        );

  Widget _serviceOverview(int ready, int calls, int bills) {
    final colors = Theme.of(context).colorScheme;
    final pending = ready + calls + bills;
    return Card(
      color: Color.alphaBlend(
        (pending > 0 ? colors.primary : colors.success).withValues(alpha: .08),
        colors.surface,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: (pending > 0 ? colors.primary : colors.success).withValues(
            alpha: .38,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor:
                      (pending > 0 ? colors.primary : colors.success)
                          .withValues(alpha: .14),
                  foregroundColor: pending > 0
                      ? colors.primary
                      : colors.success,
                  child: Icon(
                    pending > 0
                        ? Icons.notifications_active_outlined
                        : Icons.task_alt_outlined,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    pending == 0 ? 'Todo atendido' : 'Pendiente por atender',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  '$pending',
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _ServiceMiniMetric(
                  icon: Icons.room_service_outlined,
                  label: 'Listos',
                  value: ready,
                ),
                _ServiceMiniMetric(
                  icon: Icons.notifications_none_outlined,
                  label: 'Llamadas',
                  value: calls,
                ),
                _ServiceMiniMetric(
                  icon: Icons.receipt_long_outlined,
                  label: 'Cuentas',
                  value: bills,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _readyCard(Map<String, dynamic> order) {
    final id = order['id'] as int;
    final lines = (order['lines'] as List).cast<Map<String, dynamic>>();
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: Color.alphaBlend(
        colors.success.withValues(alpha: .08),
        colors.surface,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colors.success.withValues(alpha: .55),
          width: 1.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.room_service_outlined, color: colors.success),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${order['table']} · Pedido #$id',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                StatusLabel('LISTO', color: colors.success),
              ],
            ),
            const SizedBox(height: 8),
            if (order['assignedWaiter'] is String &&
                (order['assignedWaiter'] as String).isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: colors.success.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(Icons.room_service_outlined, color: colors.success),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.role == 'waiter'
                            ? 'LLÉVALO A ${order['table']}'.toUpperCase()
                            : 'ENTREGA A · ${order['assignedWaiter']}',
                        style: TextStyle(
                          color: colors.success,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            for (final line in lines)
              Text('${line['quantity']} × ${line['name']}'),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: busyOrders.contains(id)
                  ? null
                  : () => markDelivered(order),
              icon: const Icon(Icons.check_circle_outline),
              label: Text(
                busyOrders.contains(id) ? 'Actualizando…' : 'Marcar entregado',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServiceMiniMetric extends StatelessWidget {
  const _ServiceMiniMetric({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: colors.onSurfaceVariant),
          const SizedBox(width: 7),
          Text('$value', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(width: 5),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _AccountQueueSummary extends StatelessWidget {
  const _AccountQueueSummary({required this.visits});
  final List<Map<String, dynamic>> visits;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final requested = visits
        .where((visit) => visit['status'] == 'bill_requested')
        .toList();
    final amount = requested.fold<int>(
      0,
      (sum, visit) => sum + (visit['total'] as num).toInt(),
    );
    return Card(
      color: Color.alphaBlend(
        colors.warning.withValues(alpha: .08),
        colors.surface,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.warning.withValues(alpha: .38)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: colors.warning.withValues(alpha: .14),
              foregroundColor: colors.warning,
              child: const Icon(Icons.account_balance_wallet_outlined),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Cuentas solicitadas',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '${requested.length} mesas · ${visits.length} cuentas en lista',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              clp(amount),
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(color: colors.price, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConsumptionDetails extends StatelessWidget {
  const _ConsumptionDetails({
    required this.orders,
    this.initiallyExpanded = false,
  });

  final Iterable<Map<String, dynamic>> orders;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) => Card(
    child: ExpansionTile(
      initiallyExpanded: initiallyExpanded,
      title: const Text('Detalle del consumo'),
      subtitle: Text(
        orders.length == 1 ? '1 pedido' : '${orders.length} pedidos',
      ),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final order in orders) ...[
          const Divider(),
          Text(
            'Pedido #${order['id']} · ${clp((order['total'] as num).toInt())}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final line in order['lines'] as List)
            Text(
              "${line['quantity']} × ${line['name']} · ${clp((line['price'] as num).toInt())} c/u",
            ),
        ],
      ],
    ),
  );
}

class AlertDetailPage extends StatefulWidget {
  const AlertDetailPage({
    super.key,
    required this.api,
    required this.type,
    required this.id,
    this.staff = true,
    this.role,
  });

  final Api api;
  final String type;
  final String id;
  final bool staff;
  final String? role;

  @override
  State<AlertDetailPage> createState() => _AlertDetailPageState();
}

class _AlertDetailPageState extends State<AlertDetailPage> {
  late final updates = widget.api
      .watchOrders(
        widget.staff
            ? widget.role == 'kitchen'
                  ? '/staff/kitchen/queue'
                  : '/staff/orders'
            : '/guest/orders',
      )
      .asBroadcastStream(onCancel: (subscription) => subscription.cancel());
  late final payment = widget.api.request('/staff/visits/${widget.id}/payment');
  late final kitchenCall = widget.api.request(
    '/staff/kitchen/help/${widget.id}',
  );
  late final stockout = widget.api.request(
    '/staff/kitchen/stockouts/${widget.id}',
  );
  late final incident = widget.api.request('/staff/incidents/${widget.id}');
  bool attendingCall = false;
  bool attendedCall = false;
  bool acknowledgingStockout = false;
  bool stockoutAcknowledged = false;
  bool resolvingIncident = false;
  bool incidentResolved = false;

  @override
  Widget build(BuildContext context) {
    final title = switch (widget.type) {
      'new_order' || 'order_ready' => 'Detalle del pedido',
      'order_ready_for_pickup' => 'Pedido listo para retirar',
      'order_unready' => 'Pedido vuelve a preparación',
      'bill_requested' => 'Cuenta de la mesa',
      'waiter_called' => 'Llamada al mesero',
      'kitchen_help' => 'Aviso de cocina',
      'product_unavailable' => 'Producto agotado',
      'kitchen_help_acknowledged' => 'Apoyo en camino',
      'product_stockout_acknowledged' => 'Producto agotado informado',
      'staff_incident' => 'Incidencia importante',
      'bill_reopened' => 'Cuenta reabierta',
      _ => 'Pago confirmado',
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ScreenColumn(
        child: widget.type == 'staff_incident'
            ? FutureBuilder<Map<String, dynamic>>(
                future: incident,
                builder: buildIncident,
              )
            : widget.type == 'product_unavailable' ||
                  widget.type == 'product_stockout_acknowledged'
            ? FutureBuilder<Map<String, dynamic>>(
                future: stockout,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return message(apiMessage(snapshot.error));
                  }
                  final stockout =
                      snapshot.data?['stockout'] as Map<String, dynamic>?;
                  if (stockout == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final acknowledged =
                      stockoutAcknowledged ||
                      stockout['acknowledgedAt'] != null;
                  final resolved = stockout['resolvedAt'] != null;
                  return ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      Card(
                        child: ListTile(
                          leading: Icon(
                            Icons.inventory_2_outlined,
                            color: Theme.of(context).colorScheme.error,
                          ),
                          title: Text(
                            stockout['name'] as String,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          subtitle: Text(
                            '${stockout['category']} · Reportó ${stockout['reportedBy']}',
                          ),
                        ),
                      ),
                      Text(
                        resolved
                            ? 'RESUELTO · Administración volvió a habilitar este producto.'
                            : widget.role == 'waiter'
                            ? 'Informa al cliente y ofrece una alternativa disponible.'
                            : 'Cocina informó que este producto está agotado. Revisa su disponibilidad cuando se reponga.',
                      ),
                      if (!resolved && widget.role == 'admin') ...[
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => ProductsPage(
                                api: widget.api,
                                onlyUnavailable: true,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text(
                            'Abrir carta para reponer el producto',
                          ),
                        ),
                      ],
                      if (acknowledged)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            'Aviso atendido por ${stockout['acknowledgedBy']}.',
                          ),
                        )
                      else if (!resolved &&
                          widget.type == 'product_unavailable' &&
                          (widget.role == 'waiter' || widget.role == 'admin'))
                        Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: FilledButton.icon(
                            onPressed: acknowledgingStockout
                                ? null
                                : () async {
                                    setState(
                                      () => acknowledgingStockout = true,
                                    );
                                    try {
                                      await widget.api.request(
                                        '/staff/kitchen/stockouts/${widget.id}/acknowledge',
                                        body: {},
                                      );
                                      if (!context.mounted) return;
                                      setState(() {
                                        acknowledgingStockout = false;
                                        stockoutAcknowledged = true;
                                      });
                                    } catch (error) {
                                      if (!mounted) return;
                                      setState(
                                        () => acknowledgingStockout = false,
                                      );
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(
                                              content: Text(apiMessage(error)),
                                            ),
                                          );
                                    }
                                  },
                            icon: const Icon(Icons.check),
                            label: Text(
                              acknowledgingStockout
                                  ? 'Guardando'
                                  : 'Marcar como informado',
                            ),
                          ),
                        ),
                    ],
                  );
                },
              )
            : widget.type == 'payment_confirmed'
            ? FutureBuilder(future: payment, builder: buildPayment)
            : widget.type == 'kitchen_help' ||
                  widget.type == 'kitchen_help_acknowledged'
            ? FutureBuilder(future: kitchenCall, builder: buildKitchenHelp)
            : StreamBuilder(stream: updates, builder: buildActiveDetail),
      ),
    );
  }

  Widget buildIncident(
    BuildContext context,
    AsyncSnapshot<Map<String, dynamic>> snapshot,
  ) {
    if (snapshot.hasError) return message(apiMessage(snapshot.error));
    final incident = snapshot.data?['incident'] as Map<String, dynamic>?;
    if (incident == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final colors = Theme.of(context).colorScheme;
    final resolved = incidentResolved || incident['resolvedAt'] != null;
    final createdAt = DateTime.parse(incident['createdAt'] as String).toLocal();
    final localizations = MaterialLocalizations.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: colors.errorContainer,
          child: ListTile(
            leading: Icon(
              Icons.notification_important_outlined,
              color: colors.onErrorContainer,
            ),
            title: Text(
              'Reportada por ${incident['username']}',
              style: TextStyle(color: colors.onErrorContainer),
            ),
            subtitle: Text(
              '${switch (incident['role']) {
                'kitchen' => 'Cocina',
                'waiter' => 'Garzón',
                'cashier' => 'Caja',
                _ => 'Personal',
              }} · ${localizations.formatMediumDate(createdAt)} · ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(createdAt), alwaysUse24HourFormat: true)}',
              style: TextStyle(
                color: colors.onErrorContainer.withValues(alpha: .82),
              ),
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              incident['details'] as String,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  resolved
                      ? 'Incidencia resuelta${incident['resolvedBy'] == null ? '' : ' por ${incident['resolvedBy']}'}.'
                      : 'Esta incidencia requiere revisión de administración.',
                ),
                if (!resolved) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: resolvingIncident
                        ? null
                        : () async {
                            setState(() => resolvingIncident = true);
                            try {
                              await widget.api.request(
                                '/staff/incidents/${widget.id}/resolve',
                                body: {},
                              );
                              if (mounted) {
                                setState(() => incidentResolved = true);
                              }
                            } catch (error) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(apiMessage(error))),
                                );
                              }
                            } finally {
                              if (mounted) {
                                setState(() => resolvingIncident = false);
                              }
                            }
                          },
                    icon: const Icon(Icons.check_circle_outline),
                    label: Text(
                      resolvingIncident
                          ? 'Guardando…'
                          : 'Marcar incidencia como resuelta',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget buildActiveDetail(
    BuildContext context,
    AsyncSnapshot<Map<String, dynamic>> snapshot,
  ) {
    if (snapshot.hasError) return message(apiMessage(snapshot.error));
    final data = snapshot.data;
    if (data == null) return const Center(child: CircularProgressIndicator());
    if (widget.type == 'new_order' ||
        widget.type == 'order_ready' ||
        widget.type == 'order_ready_for_pickup' ||
        widget.type == 'order_unready') {
      final order = (data['orders'] as List)
          .cast<Map<String, dynamic>>()
          .where((order) => '${order['id']}' == widget.id)
          .firstOrNull;
      return order == null
          ? message('Este pedido ya no está disponible.')
          : _OrderDetail(
              api: widget.api,
              updates: updates,
              initialOrder: order,
              staff: widget.staff,
              role: widget.role,
              modal: false,
            );
    }
    final waiter = widget.type == 'waiter_called';
    final visit = (data['visits'] as List)
        .cast<Map<String, dynamic>>()
        .where((visit) => '${visit[waiter ? 'callId' : 'id']}' == widget.id)
        .firstOrNull;
    if (visit == null) {
      return message(
        waiter
            ? 'Esta llamada ya fue atendida o la mesa se cerró.'
            : 'Esta cuenta ya se cerró.',
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (!waiter)
          _ConsumptionDetails(
            initiallyExpanded: true,
            orders: (data['orders'] as List).cast<Map<String, dynamic>>().where(
              (order) => order['visitId'] == visit['id'],
            ),
          ),
        VisitCheckout(
          api: widget.api,
          visit: visit,
          staff: true,
          role: widget.role,
          alertsOnly: waiter,
        ),
      ],
    );
  }

  Widget buildPayment(
    BuildContext context,
    AsyncSnapshot<Map<String, dynamic>> snapshot,
  ) {
    if (snapshot.hasError) return message(apiMessage(snapshot.error));
    final result = snapshot.data?['payment'] as Map<String, dynamic>?;
    if (result == null) return const Center(child: CircularProgressIndicator());
    final orders = (snapshot.data?['orders'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    final subtotal = orders.fold(
      0,
      (total, order) => total + (order['total'] as num).toInt(),
    );
    final total = (result['total'] as num).toInt();
    final theme = Theme.of(context);
    final date = DateTime.parse(result['paidAt'] as String).toLocal();
    final local = MaterialLocalizations.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeading(
                  result['label'] as String,
                  description: 'Total pagado',
                ),
                Text(
                  clp(total),
                  style: theme.textTheme.displaySmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  paymentMethods[result['method']] ?? 'Método sin registrar',
                ),
                Text(
                  '${local.formatShortDate(date)} · ${local.formatTimeOfDay(TimeOfDay.fromDateTime(date), alwaysUse24HourFormat: true)}',
                ),
                if (result['paidBy'] != null)
                  Text('Confirmado por ${result['paidBy']}'),
                if (subtotal > total) ...[
                  const SizedBox(height: 12),
                  Text('Subtotal ${clp(subtotal)}'),
                  Text(
                    'Descuento ${result['code'] ?? ''} (${result['percent']} %) · −${clp(subtotal - total)}',
                  ),
                ],
              ],
            ),
          ),
        ),
        if (orders.isNotEmpty)
          _ConsumptionDetails(orders: orders, initiallyExpanded: true),
      ],
    );
  }

  Widget buildKitchenHelp(
    BuildContext context,
    AsyncSnapshot<Map<String, dynamic>> snapshot,
  ) {
    if (snapshot.hasError) return message(apiMessage(snapshot.error));
    final call = snapshot.data?['call'] as Map<String, dynamic>?;
    if (call == null) return const Center(child: CircularProgressIndicator());
    final reason = switch (call['reason']) {
      'ingredient' => 'Falta un ingrediente',
      'clarification' => 'Hay que aclarar un pedido',
      'dish_issue' => 'Problema con un plato',
      _ => 'Apoyo solicitado por cocina',
    };
    final done = call['resolvedAt'] != null;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(reason, style: Theme.of(context).textTheme.headlineSmall),
                if (call['table'] != null) ...[
                  const SizedBox(height: 8),
                  Text('Mesa ${call['table']}'),
                ],
                if (call['orderId'] != null) Text('Pedido #${call['orderId']}'),
                if ((call['details'] as String? ?? '').isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(call['details'] as String),
                ],
                const SizedBox(height: 18),
                if (done)
                  const StatusLabel('Resuelto por cocina', color: Colors.green)
                else if (attendedCall || call['attendedAt'] != null)
                  StatusLabel(
                    widget.role == 'kitchen'
                        ? 'El garzón ya va a cocina.'
                        : 'Ya avisaste que vas a cocina.',
                    color: Colors.green,
                  )
                else
                  FilledButton.icon(
                    onPressed: attendingCall
                        ? null
                        : () async {
                            setState(() => attendingCall = true);
                            try {
                              await widget.api.request(
                                '/staff/kitchen/help/${widget.id}/attend',
                                body: {},
                              );
                              if (context.mounted) {
                                setState(() => attendedCall = true);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('La cocina ya sabe que vas.'),
                                  ),
                                );
                              }
                            } catch (error) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(apiMessage(error))),
                                );
                              }
                            } finally {
                              if (mounted) {
                                setState(() => attendingCall = false);
                              }
                            }
                          },
                    icon: const Icon(Icons.directions_run),
                    label: const Text('Voy a cocina'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget message(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

class _OrderDetail extends StatefulWidget {
  const _OrderDetail({
    required this.api,
    required this.updates,
    required this.initialOrder,
    required this.staff,
    this.role,
    this.modal = true,
  });

  final Api api;
  final Stream<Map<String, dynamic>> updates;
  final Map<String, dynamic> initialOrder;
  final bool staff;
  final String? role;
  final bool modal;

  @override
  State<_OrderDetail> createState() => _OrderDetailState();
}

class _OrderDetailState extends State<_OrderDetail> {
  bool updating = false;
  String? error;

  Future<void> advance(int id, String status) async {
    setState(() {
      updating = true;
      error = null;
    });
    try {
      await widget.api.request(
        '/staff/orders/$id/advance',
        body: {'status': status},
      );
    } catch (failure) {
      if (mounted) setState(() => error = apiMessage(failure));
    } finally {
      if (mounted) setState(() => updating = false);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: widget.updates,
    initialData: {
      'orders': [widget.initialOrder],
    },
    builder: (context, snapshot) {
      final id = widget.initialOrder['id'] as int;
      final orders = snapshot.data?['orders'] as List?;
      final ordersById = {
        for (final item in orders ?? const []) item['id']: item,
      };
      final order = ordersById[id] as Map<String, dynamic>?;
      if (order == null) {
        return Center(
          child: Text(
            snapshot.hasError
                ? apiMessage(snapshot.error)
                : 'Este pedido ya no está disponible.',
          ),
        );
      }
      final status = order['status'] as String;
      final step = _orderStep(status);
      final action = [
        'Empezar preparación',
        'Marcar listo',
        'Marcar entregado',
        null,
      ][step];
      final canAdvance =
          widget.role == null ||
          widget.role == 'admin' ||
          (widget.role == 'kitchen' && step < 2) ||
          (widget.role == 'waiter' && step == 2);
      final theme = Theme.of(context);
      return SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Pedido #$id',
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
                if (widget.modal)
                  IconButton(
                    tooltip: 'Cerrar detalle',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            Text("${order['table']} · ${_orderTime(context, order)}"),
            if (widget.staff && order['createdBy'] != null)
              Text('Ingresado por ${order['createdBy']}'),
            const SizedBox(height: 16),
            _OrderProgress(step: step),
            const Divider(height: 28),
            Text('Productos', style: theme.textTheme.titleLarge),
            for (final line in order['lines'] as List)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text("${line['quantity']} × ${line['name']}"),
                subtitle: Text('${clp((line['price'] as num).toInt())} c/u'),
                trailing: Text(
                  clp(
                    (line['price'] as num).toInt() * (line['quantity'] as int),
                  ),
                ),
              ),
            if (widget.role != 'kitchen') ...[
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text('Total', style: theme.textTheme.titleLarge),
                  ),
                  Text(
                    clp((order['total'] as num).toInt()),
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: theme.colorScheme.price,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ],
            if (error != null)
              Text(error!, style: TextStyle(color: theme.colorScheme.error)),
            if (widget.staff && canAdvance && action != null) ...[
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                onPressed: updating ? null : () => advance(id, status),
                child: Text(updating ? 'Actualizando…' : action),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _OrderProgress extends StatelessWidget {
  const _OrderProgress({required this.step});

  final int step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final accent = _stepColor(colors, step);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedContainer(
          duration: duration,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              accent.withValues(alpha: .12),
              colors.surface,
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: accent.withValues(alpha: .55)),
          ),
          child: Semantics(
            liveRegion: true,
            child: Row(
              children: [
                Icon(_stepIcons[step], color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _steps[step],
                    style: theme.textTheme.titleLarge?.copyWith(color: accent),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        ExcludeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < _steps.length; index++)
                Expanded(
                  child: Column(
                    children: [
                      AnimatedContainer(
                        duration: duration,
                        height: 4,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: index <= step ? accent : colors.outlineVariant,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        _steps[index],
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: index == step
                              ? accent
                              : colors.onSurfaceVariant,
                          fontWeight: index == step ? FontWeight.bold : null,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
