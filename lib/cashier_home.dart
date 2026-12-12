import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'cashier_analytics.dart';
import 'checkout.dart';
import 'night_theme.dart';
import 'orders.dart';
import 'payment_history.dart';
import 'products.dart';
import 'settings.dart';
import 'shift.dart';

const _methodIcons = {
  'cash': Icons.payments_outlined,
  'card': Icons.credit_card,
  'transfer': Icons.account_balance_outlined,
};

/// Inicio de caja: cobrar mesas, boletas del día y resumen del turno.
class CashierHome extends StatefulWidget {
  const CashierHome({super.key, required this.api, this.onLogout});
  final Api api;
  final VoidCallback? onLogout;

  @override
  State<CashierHome> createState() => _CashierHomeState();
}

class _CashierHomeState extends State<CashierHome> {
  late final feed = widget.api
      .watchOrders('/staff/orders')
      .asBroadcastStream(onCancel: (subscription) => subscription.cancel());
  int tab = 0;
  String? filter;
  Timer? clock;
  List<Map<String, dynamic>> payments = [];
  bool loadingPayments = true;
  String? paymentsError;
  String search = '';

  @override
  void initState() {
    super.initState();
    clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    loadPayments();
  }

  @override
  void dispose() {
    clock?.cancel();
    super.dispose();
  }

  /// Boletas desde las 00:00 de hoy (hora local).
  Future<void> loadPayments() async {
    setState(() {
      loadingPayments = true;
      paymentsError = null;
    });
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final collected = <Map<String, dynamic>>[];
    try {
      String? next;
      for (var page = 0; page < 20; page++) {
        final suffix = next == null ? '' : '?before=$next';
        final result = await widget.api.request(
          '/admin/payment-history$suffix',
        );
        final rows = (result['payments'] as List).cast<Map<String, dynamic>>();
        var reachedYesterday = false;
        for (final row in rows) {
          if (paidAt(row).isBefore(today)) {
            reachedYesterday = true;
            break;
          }
          collected.add(row);
        }
        next = result['next'] as String?;
        if (reachedYesterday || next == null) break;
      }
      if (mounted) setState(() => payments = collected);
    } catch (error) {
      if (mounted) setState(() => paymentsError = apiMessage(error));
    } finally {
      if (mounted) setState(() => loadingPayments = false);
    }
  }

  DateTime paidAt(Map<String, dynamic> payment) =>
      DateTime.parse(payment['paidAt'] as String).toLocal();

  int amount(Map<String, dynamic> row) => (row['total'] as num).toInt();

  String hour(DateTime value) =>
      '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

  void open(Widget page) =>
      Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));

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
            'Opciones de caja',
            style: Theme.of(sheetContext).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.query_stats),
            title: const Text('Estadísticas completas'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => go(CashierStatisticsPage(api: widget.api)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.history),
            title: const Text('Historial de días anteriores'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => go(PaymentHistoryPage(api: widget.api)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.volume_up_outlined),
            title: const Text('Sonidos y avisos'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => go(AlertSettingsPage(api: widget.api)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.notification_important_outlined),
            title: const Text('Informar incidencia'),
            subtitle: const Text('Un problema para administración'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => go(IncidentReportPage(api: widget.api)),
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

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: false,
      title: Text(switch (tab) {
        0 => 'Por cobrar',
        1 => 'Boletas de hoy',
        _ => 'Resumen del día',
      }),
      actions: [
        if (tab != 0)
          IconButton(
            tooltip: 'Actualizar',
            onPressed: loadingPayments ? null : loadPayments,
            icon: const Icon(Icons.refresh),
          ),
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
      onDestinationSelected: (index) {
        setState(() => tab = index);
        if (index != 0) loadPayments();
      },
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.point_of_sale_outlined),
          selectedIcon: Icon(Icons.point_of_sale),
          label: 'Por cobrar',
        ),
        NavigationDestination(
          icon: Icon(Icons.receipt_long_outlined),
          selectedIcon: Icon(Icons.receipt_long),
          label: 'Boletas',
        ),
        NavigationDestination(
          icon: Icon(Icons.insights_outlined),
          selectedIcon: Icon(Icons.insights),
          label: 'Resumen',
        ),
      ],
    ),
    body: SafeArea(
      child: ScreenColumn(
        width: 640,
        child: IndexedStack(
          index: tab,
          children: [_toCharge(), _receipts(), _summary()],
        ),
      ),
    ),
  );

  // ---------------------------------------------------------------- Cobrar

  Widget _toCharge() => StreamBuilder<Map<String, dynamic>>(
    stream: feed,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(child: Text(apiMessage(snapshot.error)));
      }
      final data = snapshot.data;
      if (data == null) return const Center(child: CircularProgressIndicator());
      final orders = (data['orders'] as List).cast<Map<String, dynamic>>();
      final visits = (data['visits'] as List)
          .cast<Map<String, dynamic>>()
          .where((visit) => (visit['orderCount'] as num) > 0)
          .toList();
      final requested = visits
          .where((visit) => visit['status'] == 'bill_requested')
          .toList();
      final open = visits.where((visit) => visit['status'] == 'open').toList();
      DateTime? billAt(Map<String, dynamic> visit) => visit['billAt'] == null
          ? null
          : DateTime.parse(visit['billAt'] as String).toLocal();
      requested.sort((a, b) => billAt(a)!.compareTo(billAt(b)!));
      open.sort(
        (a, b) => (a['label'] as String).compareTo(b['label'] as String),
      );
      final shown = switch (filter) {
        'bill' => requested,
        'open' => open,
        _ => [...requested, ...open],
      };
      final todayTotal = payments.fold<int>(0, (sum, p) => sum + amount(p));
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Row(
            children: [
              _counter(
                label: 'Piden cuenta',
                value: '${requested.length}',
                detail: clp(requested.fold(0, (sum, v) => sum + amount(v))),
                color: Theme.of(context).colorScheme.warning,
                selected: filter == 'bill',
                onTap: () =>
                    setState(() => filter = filter == 'bill' ? null : 'bill'),
              ),
              const SizedBox(width: 8),
              _counter(
                label: 'Abiertas',
                value: '${open.length}',
                detail: clp(open.fold(0, (sum, v) => sum + amount(v))),
                color: Theme.of(context).colorScheme.occupied,
                selected: filter == 'open',
                onTap: () =>
                    setState(() => filter = filter == 'open' ? null : 'open'),
              ),
              const SizedBox(width: 8),
              _counter(
                label: 'Cobrado hoy',
                value: '${payments.length}',
                detail: clp(todayTotal),
                color: Theme.of(context).colorScheme.success,
                selected: false,
                onTap: () {
                  setState(() => tab = 1);
                  loadPayments();
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (shown.isEmpty)
            _emptyState(
              Icons.check_circle_outline,
              filter == null
                  ? 'No hay mesas con consumo. Las cuentas aparecerán aquí.'
                  : 'No hay mesas en este filtro.',
            ),
          for (final visit in shown)
            _visitRow(
              visit,
              orders.where((order) => order['visitId'] == visit['id']).toList(),
              billAt(visit),
            ),
        ],
      );
    },
  );

  Widget _counter({
    required String label,
    required String value,
    required String detail,
    required Color color,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Expanded(
      child: Material(
        color: selected
            ? Color.alphaBlend(color.withValues(alpha: .16), colors.surface)
            : colors.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: selected ? color : Colors.transparent,
            width: 2,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 26,
                    height: 1.1,
                    fontWeight: FontWeight.w900,
                    color: color,
                  ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyState(IconData icon, String text) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        children: [
          Icon(icon, size: 40, color: colors.outline),
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _visitRow(
    Map<String, dynamic> visit,
    List<Map<String, dynamic>> orders,
    DateTime? billAt,
  ) {
    final colors = Theme.of(context).colorScheme;
    final requested = visit['status'] == 'bill_requested';
    final method = visit['method'] as String?;
    final pending = (visit['pendingDelivery'] as num? ?? 0).toInt();
    final waited = billAt == null
        ? null
        : DateTime.now().difference(billAt).inMinutes;
    final late = waited != null && waited >= 5;
    final accent = !requested
        ? colors.occupied
        : late
        ? colors.error
        : colors.warning;
    final status = requested
        ? [
            waited == 0
                ? 'Pide la cuenta ahora'
                : 'Pide la cuenta hace $waited min',
            if (method != null) paymentMethods[method] ?? method,
          ].join(' · ')
        : '${visit['orderCount']} pedido${visit['orderCount'] == 1 ? '' : 's'} · abierta';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: requested ? accent : colors.outlineVariant,
          width: requested ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => charge(visit, orders),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      visit['label'] as String,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      status,
                      style: TextStyle(
                        color: requested ? accent : colors.onSurfaceVariant,
                        fontWeight: requested ? FontWeight.w800 : null,
                      ),
                    ),
                    if (pending > 0)
                      Text(
                        '$pending sin entregar',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    clp(amount(visit)),
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: colors.price,
                    ),
                  ),
                  const SizedBox(height: 6),
                  requested
                      ? FilledButton(
                          onPressed: () => charge(visit, orders),
                          child: const Text('Cobrar'),
                        )
                      : OutlinedButton(
                          onPressed: () => charge(visit, orders),
                          child: const Text('Cobrar'),
                        ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> charge(
    Map<String, dynamic> visit,
    List<Map<String, dynamic>> orders,
  ) async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) =>
          _ChargeSheet(api: widget.api, visit: visit, orders: orders),
    );
    if (result == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
    loadPayments();
  }

  // ---------------------------------------------------------------- Boletas

  Widget _methodTotals() {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (final key in const ['cash', 'card', 'transfer']) ...[
          if (key != 'cash') const SizedBox(width: 8),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(_methodIcons[key], color: colors.onSurfaceVariant),
                  const SizedBox(height: 6),
                  Text(
                    clp(
                      payments
                          .where((p) => p['method'] == key)
                          .fold(0, (sum, p) => sum + amount(p)),
                    ),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    paymentMethods[key]!,
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _paymentsState() => loadingPayments && payments.isEmpty
      ? const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        )
      : paymentsError != null
      ? Padding(padding: const EdgeInsets.all(16), child: Text(paymentsError!))
      : const SizedBox.shrink();

  Widget _receipts() {
    final colors = Theme.of(context).colorScheme;
    final query = search.trim().toLowerCase();
    final shown = payments
        .where(
          (p) =>
              query.isEmpty ||
              (p['label'] as String).toLowerCase().contains(query),
        )
        .toList();
    return RefreshIndicator(
      onRefresh: loadPayments,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _methodTotals(),
          const SizedBox(height: 12),
          TextField(
            onChanged: (value) => setState(() => search = value),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Buscar mesa',
            ),
          ),
          const SizedBox(height: 12),
          _paymentsState(),
          if (!loadingPayments && paymentsError == null && shown.isEmpty)
            _emptyState(
              Icons.receipt_long_outlined,
              payments.isEmpty
                  ? 'Aún no hay cobros hoy.'
                  : 'Ninguna boleta coincide.',
            ),
          for (final payment in shown)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: colors.surfaceContainerHighest,
                  child: Icon(
                    _methodIcons[payment['method']] ?? Icons.receipt_long,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                title: Text(
                  payment['label'] as String,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  [
                    hour(paidAt(payment)),
                    paymentMethods[payment['method']] ?? 'Sin método',
                    if (payment['paidBy'] is String) payment['paidBy'],
                  ].join(' · '),
                ),
                trailing: Text(
                  clp(amount(payment)),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: colors.price,
                  ),
                ),
                onTap: () => open(
                  AlertDetailPage(
                    api: widget.api,
                    type: 'payment_confirmed',
                    id: payment['id'] as String,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- Resumen

  Widget _summary() {
    final colors = Theme.of(context).colorScheme;
    final total = payments.fold<int>(0, (sum, p) => sum + amount(p));
    final average = payments.isEmpty ? 0 : total ~/ payments.length;
    final first = payments.isEmpty ? null : paidAt(payments.last);
    return RefreshIndicator(
      onRefresh: loadPayments,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _paymentsState(),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Total cobrado hoy',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                  Text(
                    clp(total),
                    style: TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.w900,
                      color: colors.price,
                    ),
                  ),
                  if (first != null)
                    Text(
                      'Desde las ${hour(first)}',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _stat('Mesas cobradas', '${payments.length}')),
              const SizedBox(width: 8),
              Expanded(child: _stat('Ticket promedio', clp(average))),
            ],
          ),
          const SizedBox(height: 16),
          const SectionHeading('Por medio de pago'),
          for (final key in const ['cash', 'card', 'transfer'])
            _methodBar(key, total),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: () => open(CashierStatisticsPage(api: widget.api)),
            icon: const Icon(Icons.query_stats),
            label: const Text('Ver estadísticas completas'),
          ),
        ],
      ),
    );
  }

  Widget _stat(String label, String value) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
          ),
          Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _methodBar(String key, int total) {
    final colors = Theme.of(context).colorScheme;
    final rows = payments.where((p) => p['method'] == key).toList();
    final value = rows.fold<int>(0, (sum, p) => sum + amount(p));
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(_methodIcons[key], size: 20, color: colors.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${paymentMethods[key]} · ${rows.length}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                clp(value),
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              minHeight: 10,
              value: total == 0 ? 0 : value / total,
              backgroundColor: colors.surfaceContainerHighest,
            ),
          ),
        ],
      ),
    );
  }
}

/// Panel para cobrar una mesa: detalle, método y vuelto en efectivo.
class _ChargeSheet extends StatefulWidget {
  const _ChargeSheet({
    required this.api,
    required this.visit,
    required this.orders,
  });
  final Api api;
  final Map<String, dynamic> visit;
  final List<Map<String, dynamic>> orders;

  @override
  State<_ChargeSheet> createState() => _ChargeSheetState();
}

class _ChargeSheetState extends State<_ChargeSheet> {
  late String? method = widget.visit['method'] as String?;
  final received = TextEditingController();
  bool busy = false;
  String? error;

  int get total => (widget.visit['total'] as num).toInt();
  int? get cash => int.tryParse(received.text.replaceAll(RegExp(r'\D'), ''));

  @override
  void dispose() {
    received.dispose();
    super.dispose();
  }

  Future<void> pay() async {
    final chosen = method;
    if (chosen == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.request(
        "/staff/visits/${widget.visit['id']}/pay",
        body: {'total': total, 'method': chosen},
      );
      if (!mounted) return;
      final change = chosen == 'cash' && (cash ?? 0) > total
          ? ' · Vuelto ${clp(cash! - total)}'
          : '';
      Navigator.pop(context, '${widget.visit['label']} cobrada$change');
    } catch (failure) {
      if (mounted) setState(() => error = apiMessage(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> reopen() async {
    setState(() => busy = true);
    try {
      await widget.api.request(
        "/staff/visits/${widget.visit['id']}/reopen",
        body: {},
      );
      if (mounted) {
        Navigator.pop(context, '${widget.visit['label']}: cuenta reabierta');
      }
    } catch (failure) {
      if (mounted) setState(() => error = apiMessage(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<int> get quickBills {
    final options = <int>{total};
    for (final step in const [1000, 5000, 10000, 20000]) {
      final rounded = ((total + step - 1) ~/ step) * step;
      if (rounded > total) options.add(rounded);
    }
    return options.toList()..sort();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final visit = widget.visit;
    final pending = (visit['pendingDelivery'] as num? ?? 0).toInt();
    final percent = (visit['percent'] as num? ?? 0).toInt();
    final lines = <String, (int, int)>{};
    for (final order in widget.orders) {
      for (final line
          in (order['lines'] as List).cast<Map<String, dynamic>>()) {
        final name = line['name'] as String;
        final quantity = (line['quantity'] as num).toInt();
        final price = (line['price'] as num? ?? 0).toInt();
        final previous = lines[name];
        lines[name] = (
          (previous?.$1 ?? 0) + quantity,
          (previous?.$2 ?? 0) + quantity * price,
        );
      }
    }
    final change = (cash ?? 0) - total;
    final canPay = method != null && pending == 0 && !busy;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Cobrar ${visit['label']}',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                  ),
                  if (visit['status'] == 'bill_requested')
                    TextButton(
                      onPressed: busy ? null : reopen,
                      child: const Text('Reabrir cuenta'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  children: [
                    for (final entry in lines.entries)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 34,
                              child: Text(
                                '${entry.value.$1}×',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            Expanded(child: Text(entry.key)),
                            Text(clp(entry.value.$2)),
                          ],
                        ),
                      ),
                    if (percent > 0) ...[
                      const Divider(),
                      _line(
                        'Subtotal',
                        clp((visit['subtotal'] as num).toInt()),
                      ),
                      _line(
                        'Descuento $percent %',
                        '− ${clp((visit['discount'] as num).toInt())}',
                      ),
                    ],
                    const Divider(),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Total',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Text(
                          clp(total),
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                            color: colors.price,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Medio de pago',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final key in const ['cash', 'card', 'transfer']) ...[
                    if (key != 'cash') const SizedBox(width: 8),
                    Expanded(child: _methodTile(key)),
                  ],
                ],
              ),
              if (method == 'cash') ...[
                const SizedBox(height: 16),
                TextField(
                  controller: received,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Recibido',
                    prefixText: r'$ ',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final bill in quickBills)
                      ActionChip(
                        label: Text(bill == total ? 'Exacto' : clp(bill)),
                        onPressed: () =>
                            setState(() => received.text = '$bill'),
                      ),
                  ],
                ),
                if (cash != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: change < 0
                          ? colors.errorContainer
                          : Color.alphaBlend(
                              colors.success.withValues(alpha: .16),
                              colors.surface,
                            ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            change < 0 ? 'Falta' : 'Vuelto',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Text(
                          clp(change.abs()),
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w900,
                            color: change < 0 ? colors.error : colors.success,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
              if (pending > 0) ...[
                const SizedBox(height: 12),
                Text(
                  '$pending pedido${pending == 1 ? '' : 's'} sin entregar. '
                  'El garzón debe marcarlo${pending == 1 ? '' : 's'} como entregado${pending == 1 ? '' : 's'} antes de cobrar.',
                  style: TextStyle(color: colors.error),
                ),
              ],
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: TextStyle(color: colors.error)),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  textStyle: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                onPressed:
                    canPay && (method != 'cash' || change >= 0 || cash == null)
                    ? pay
                    : null,
                icon: busy
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text(
                  method == null
                      ? 'Elige el medio de pago'
                      : 'Confirmar pago · ${clp(total)}',
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Al confirmar, la mesa queda libre para el próximo cliente.',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _line(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(value),
      ],
    ),
  );

  Widget _methodTile(String key) {
    final colors = Theme.of(context).colorScheme;
    final selected = method == key;
    final chosenByGuest = widget.visit['method'] == key;
    return Material(
      color: selected ? colors.primaryContainer : colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? colors.primary : Colors.transparent,
          width: 2,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: busy ? null : () => setState(() => method = key),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
          child: Column(
            children: [
              Icon(
                _methodIcons[key],
                color: selected ? colors.primary : colors.onSurface,
              ),
              const SizedBox(height: 6),
              Text(
                paymentMethods[key]!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: selected ? colors.onPrimaryContainer : null,
                ),
              ),
              if (chosenByGuest)
                Text(
                  'Eligió el cliente',
                  style: TextStyle(
                    fontSize: 11,
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
