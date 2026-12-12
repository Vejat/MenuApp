import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'checkout.dart';
import 'night_theme.dart';
import 'orders.dart';
import 'products.dart';

enum _Kind { call, ready, bill }

/// Una tarea del garzón: algo que una mesa está esperando.
class _Task {
  const _Task(this.kind, this.table, this.since, this.data);

  final _Kind kind;
  final String table;
  final DateTime since;
  final Map<String, dynamic> data;
}

/// Lista compacta de lo que hay que atender, de lo más antiguo a lo más nuevo.
class WaiterQueue extends StatefulWidget {
  const WaiterQueue({
    super.key,
    required this.api,
    required this.kitchenAlerts,
    required this.onKitchen,
  });

  final Api api;
  final int kitchenAlerts;
  final VoidCallback onKitchen;

  @override
  State<WaiterQueue> createState() => _WaiterQueueState();
}

class _WaiterQueueState extends State<WaiterQueue> {
  late final updates = widget.api
      .watchOrders('/staff/orders')
      .asBroadcastStream(onCancel: (subscription) => subscription.cancel());
  // Keeps the waiting minutes current between server updates.
  late final clock = Timer.periodic(
    const Duration(seconds: 30),
    (_) => setState(() {}),
  );
  final busy = <String>{};
  _Kind? filter;

  @override
  void initState() {
    super.initState();
    clock;
  }

  @override
  void dispose() {
    clock.cancel();
    super.dispose();
  }

  static const _late = Duration(minutes: 5);

  List<_Task> tasks(Map<String, dynamic> data) {
    DateTime time(Object? value, Object? fallback) =>
        DateTime.parse((value ?? fallback ?? '') as String).toLocal();
    final now = DateTime.now().toIso8601String();
    return [
      for (final order
          in (data['orders'] as List? ?? const []).cast<Map<String, dynamic>>())
        if (order['status'] == 'ready')
          _Task(
            _Kind.ready,
            order['table'] as String,
            time(order['readyAt'], order['createdAt']),
            order,
          ),
      for (final visit
          in (data['visits'] as List? ?? const [])
              .cast<Map<String, dynamic>>()) ...[
        if (visit['callId'] != null)
          _Task(
            _Kind.call,
            visit['label'] as String,
            time(visit['callAt'], now),
            visit,
          ),
        if (visit['status'] == 'bill_requested')
          _Task(
            _Kind.bill,
            visit['label'] as String,
            time(visit['billAt'], now),
            visit,
          ),
      ],
    ]..sort((a, b) => a.since.compareTo(b.since));
  }

  Future<void> act(_Task task) async {
    if (task.kind == _Kind.bill) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => OrdersPage(
            api: widget.api,
            staff: true,
            account: true,
            role: 'waiter',
            table: task.table,
          ),
        ),
      );
      return;
    }
    final key = '${task.kind.name}-${task.data['id']}';
    setState(() => busy.add(key));
    try {
      if (task.kind == _Kind.call) {
        await widget.api.request(
          '/staff/visits/${task.data['id']}/attend',
          body: {'callId': task.data['callId']},
        );
      } else {
        await widget.api.request(
          '/staff/orders/${task.data['id']}/advance',
          body: {'status': 'ready'},
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    } finally {
      if (mounted) setState(() => busy.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<Map<String, dynamic>>(
    stream: updates,
    builder: (context, snapshot) {
      final data = snapshot.data;
      if (data == null) {
        return Center(
          child: snapshot.hasError
              ? Text(apiMessage(snapshot.error))
              : const CircularProgressIndicator(),
        );
      }
      final all = tasks(data);
      final shown = [
        for (final task in all)
          if (filter == null || task.kind == filter) task,
      ];
      final theme = Theme.of(context);
      return CustomScrollView(
        slivers: [
          PinnedHeaderSliver(
            child: ColoredBox(
              color: theme.scaffoldBackgroundColor,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: _Counters(
                  tasks: all,
                  filter: filter,
                  onFilter: (kind) =>
                      setState(() => filter = filter == kind ? null : kind),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            sliver: SliverList.list(
              children: [
                if (widget.kitchenAlerts > 0)
                  _KitchenBanner(
                    count: widget.kitchenAlerts,
                    onTap: widget.onKitchen,
                  ),
                if (shown.isEmpty)
                  _AllClear(filtered: filter != null)
                else
                  for (final task in shown)
                    _TaskRow(
                      key: ValueKey('${task.kind.name}-${task.data['id']}'),
                      task: task,
                      late: DateTime.now().difference(task.since) >= _late,
                      busy: busy.contains(
                        '${task.kind.name}-${task.data['id']}',
                      ),
                      onAction: () => act(task),
                    ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

({String label, String action, IconData icon, Color color}) _style(
  ColorScheme colors,
  _Kind kind,
) => switch (kind) {
  _Kind.call => (
    label: 'Llamados',
    action: 'Atendido',
    icon: Icons.notifications_active_outlined,
    color: colors.warning,
  ),
  _Kind.ready => (
    label: 'Listos',
    action: 'Entregado',
    icon: Icons.room_service_outlined,
    color: colors.success,
  ),
  _Kind.bill => (
    label: 'Cuentas',
    action: 'Cobrar',
    icon: Icons.receipt_long_outlined,
    color: colors.occupied,
  ),
};

class _Counters extends StatelessWidget {
  const _Counters({
    required this.tasks,
    required this.filter,
    required this.onFilter,
  });

  final List<_Task> tasks;
  final _Kind? filter;
  final ValueChanged<_Kind> onFilter;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (final kind in _Kind.values) ...[
          if (kind != _Kind.call) const SizedBox(width: 8),
          Expanded(
            child: Builder(
              builder: (context) {
                final style = _style(colors, kind);
                final count = tasks.where((task) => task.kind == kind).length;
                final selected = filter == kind;
                final active = count > 0 || selected;
                return Material(
                  color: selected
                      ? style.color
                      : Color.alphaBlend(
                          style.color.withValues(alpha: active ? .12 : .04),
                          colors.surface,
                        ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: style.color.withValues(alpha: active ? .45 : .15),
                    ),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => onFilter(kind),
                    child: Semantics(
                      selected: selected,
                      button: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          children: [
                            Text(
                              '$count',
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: selected
                                        ? colors.surface
                                        : active
                                        ? style.color
                                        : colors.onSurfaceVariant,
                                  ),
                            ),
                            Text(
                              style.label,
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(
                                    color: selected
                                        ? colors.surface
                                        : colors.onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    super.key,
    required this.task,
    required this.late,
    required this.busy,
    required this.onAction,
  });

  final _Task task;
  final bool late;
  final bool busy;
  final VoidCallback onAction;

  String get detail => switch (task.kind) {
    _Kind.call => 'Llama al garzón',
    _Kind.ready => [
      for (final line
          in (task.data['lines'] as List).cast<Map<String, dynamic>>())
        '${line['quantity']}× ${line['name']}',
    ].join(', '),
    _Kind.bill => [
      'Pide la cuenta',
      ?paymentMethods[task.data['method']],
      clp((task.data['total'] as num).toInt()),
    ].join(' · '),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = _style(colors, task.kind);
    final minutes = DateTime.now().difference(task.since).inMinutes;
    final wait = minutes < 1 ? 'Ahora' : '$minutes min';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: late
              ? colors.error.withValues(alpha: .6)
              : colors.outlineVariant,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: style.color.withValues(alpha: .14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(style.icon, color: style.color, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          task.table,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        wait,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: late ? colors.error : colors.onSurfaceVariant,
                          fontWeight: late ? FontWeight.w800 : null,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                backgroundColor: task.kind == _Kind.bill
                    ? colors.secondaryContainer
                    : null,
                foregroundColor: task.kind == _Kind.bill
                    ? colors.onSecondaryContainer
                    : null,
              ),
              onPressed: busy ? null : onAction,
              child: Text(style.action),
            ),
          ],
        ),
      ),
    );
  }
}

class _KitchenBanner extends StatelessWidget {
  const _KitchenBanner({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: Color.alphaBlend(
        colors.error.withValues(alpha: .10),
        colors.surface,
      ),
      child: ListTile(
        onTap: onTap,
        leading: Icon(Icons.soup_kitchen_outlined, color: colors.error),
        title: Text(
          count == 1 ? 'Cocina necesita apoyo' : 'Cocina tiene $count avisos',
        ),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }
}

class _AllClear extends StatelessWidget {
  const _AllClear({required this.filtered});

  final bool filtered;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Column(
        children: [
          Icon(Icons.task_alt, size: 48, color: colors.success),
          const SizedBox(height: 12),
          Text(
            filtered ? 'Nada de este tipo' : 'Todo al día',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            'Los llamados, pedidos listos y cuentas aparecen aquí solos.',
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
