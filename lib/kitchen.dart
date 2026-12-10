import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'kitchen_display.dart';
import 'night_theme.dart';
import 'settings.dart';

class KitchenPage extends StatefulWidget {
  const KitchenPage({super.key, required this.api});
  final Api api;

  @override
  State<KitchenPage> createState() => _KitchenPageState();
}

class KitchenRequestsPage extends StatefulWidget {
  const KitchenRequestsPage({super.key, required this.api});
  final Api api;

  @override
  State<KitchenRequestsPage> createState() => _KitchenRequestsPageState();
}

class _KitchenRequestsPageState extends State<KitchenRequestsPage> {
  late final calls = widget.api
      .watchOrders('/staff/kitchen/help')
      .asBroadcastStream(onCancel: (subscription) => subscription.cancel());
  late final stockouts = widget.api
      .watchOrders('/staff/kitchen/stockouts')
      .asBroadcastStream(onCancel: (subscription) => subscription.cancel());

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Solicitudes de cocina'),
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
      stream: calls,
      builder: (context, callSnapshot) {
        if (callSnapshot.hasError) {
          return Center(child: Text(apiMessage(callSnapshot.error)));
        }
        final callRows = (callSnapshot.data?['calls'] as List?)
            ?.cast<Map<String, dynamic>>();
        if (callRows == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return StreamBuilder<Map<String, dynamic>>(
          stream: stockouts,
          builder: (context, stockoutSnapshot) {
            if (stockoutSnapshot.hasError) {
              return Center(child: Text(apiMessage(stockoutSnapshot.error)));
            }
            final stockoutRows = (stockoutSnapshot.data?['stockouts'] as List?)
                ?.cast<Map<String, dynamic>>();
            if (stockoutRows == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final callsToAttend = callRows
                .where((call) => call['attendedAt'] == null)
                .toList();
            final callsInProgress = callRows
                .where((call) => call['attendedAt'] != null)
                .toList();
            final stockoutsToInform = stockoutRows
                .where((item) => item['acknowledgedAt'] == null)
                .toList();
            final stockoutsAwaitingRestock = stockoutRows
                .where((item) => item['acknowledgedAt'] != null)
                .toList();
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SectionHeading(
                  'Por atender · ${callsToAttend.length}',
                  description: 'Solicitudes nuevas de cocina que requieren respuesta del salón.',
                ),
                if (callsToAttend.isEmpty && callsInProgress.isEmpty)
                  const Card(
                    child: ListTile(
                      title: Text('No hay solicitudes pendientes.'),
                    ),
                  ),
                for (final call in callsToAttend) _callCard(context, call),
                if (callsInProgress.isNotEmpty) ...[
                  SectionHeading(
                    'En coordinación · ${callsInProgress.length}',
                    description: 'Ya se avisó al salón. Cocina quitará cada solicitud cuando la resuelva.',
                  ),
                  for (final call in callsInProgress) _callCard(context, call),
                ],
                SectionHeading(
                  'Avisar a las mesas · ${stockoutsToInform.length}',
                  description: 'Informa que el producto está agotado y ofrece una alternativa.',
                ),
                if (stockoutsToInform.isEmpty &&
                    stockoutsAwaitingRestock.isEmpty)
                  const Card(
                    child: ListTile(
                      title: Text(
                        'No hay productos agotados reportados por cocina.',
                      ),
                    ),
                  ),
                for (final item in stockoutsToInform)
                  _stockoutCard(context, item),
                if (stockoutsAwaitingRestock.isNotEmpty) ...[
                  SectionHeading(
                    'En espera de reposición · ${stockoutsAwaitingRestock.length}',
                    description: 'Se quitarán de esta lista cuando administración vuelva a habilitar el producto.',
                  ),
                  for (final item in stockoutsAwaitingRestock)
                    _stockoutCard(context, item),
                ],
              ],
            );
          },
        );
      },
    ),
  );
  Widget _callCard(BuildContext context, Map<String, dynamic> call) {
    final pending = call['attendedAt'] == null;
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: pending ? colors.primaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _helpReason(call['reason'] as String),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (pending)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: StatusLabel(
                    'REQUIERE ATENCIÓN',
                    color: colors.primary,
                  ),
                ),
              ),
            if (call['table'] != null) Text('Mesa ${call['table']}'),
            if (call['orderId'] != null) Text('Pedido #${call['orderId']}'),
            if ((call['details'] as String? ?? '').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(call['details'] as String),
              ),
            const SizedBox(height: 10),
            if (call['attendedAt'] != null)
              const Text(
                'El salón ya avisó a cocina; la solicitud sigue en curso.',
              )
            else
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: () async {
                    try {
                      await widget.api.request(
                        '/staff/kitchen/help/${call['id']}/attend',
                        body: {},
                      );
                    } catch (error) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(apiMessage(error))),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.directions_run),
                  label: const Text('Voy a cocina'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _stockoutCard(BuildContext context, Map<String, dynamic> item) {
    final pending = item['acknowledgedAt'] == null;
    return Card(
      color: pending ? Theme.of(context).colorScheme.primaryContainer : null,
      child: ListTile(
        leading: Icon(
          Icons.inventory_2_outlined,
          color: Theme.of(context).colorScheme.warning,
        ),
        title: Text(item['name'] as String),
        subtitle: Text(
          '${item['category']} · Reportado por cocina${item['acknowledgedBy'] == null ? ' · Aún falta informar a las mesas' : ' · Informado a las mesas por ${item['acknowledgedBy']} · En espera de reposición'}',
        ),
        trailing: item['acknowledgedAt'] != null
            ? const Icon(Icons.check_circle_outline)
            : IconButton(
                tooltip: 'Marcar aviso como informado',
                onPressed: () async {
                  try {
                    await widget.api.request(
                      '/staff/kitchen/stockouts/${item['id']}/acknowledge',
                      body: {},
                    );
                  } catch (error) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(apiMessage(error))),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.check),
              ),
      ),
    );
  }

  String _helpReason(String reason) => switch (reason) {
    'ingredient' => 'Falta un ingrediente',
    'clarification' => 'Aclarar un pedido',
    'dish_issue' => 'Problema con un plato',
    _ => 'Apoyo general solicitado por cocina',
  };
}

class _KitchenPageState extends State<KitchenPage> {
  late final queue = widget.api
      .watchOrders('/staff/kitchen/queue')
      .asBroadcastStream(onCancel: (subscription) => subscription.cancel());
  StreamSubscription<Map<String, dynamic>>? queueAlerts;
  final Set<int> knownOrderIds = {};
  final Set<int> newOrderIds = {};
  bool receivedInitialQueue = false;
  Timer? clock;
  DateTime now = DateTime.now();
  int lateAfterMinutes = 12;
  bool batching = false;
  final Set<int> busyOrders = {};
  final Set<int> busyCalls = {};
  bool sendingHelp = false;
  bool loadingProducts = false;
  String? actionError;

  @override
  void initState() {
    super.initState();
    unawaited(setKitchenDisplayAwake(true));
    queueAlerts = queue.listen((data) {
      final orders = (data['orders'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      var changed = false;
      for (final order in orders) {
        final id = order['id'] as int;
        if (!receivedInitialQueue) {
          knownOrderIds.add(id);
        } else if (knownOrderIds.add(id)) {
          if (order['status'] == 'received') {
            newOrderIds.add(id);
            changed = true;
          }
        }
        if (order['status'] != 'received' && newOrderIds.remove(id)) {
          changed = true;
        }
      }
      receivedInitialQueue = true;
      if (changed && mounted) setState(() {});
    }, onError: (Object _) {});
    clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => now = DateTime.now());
    });
  }

  @override
  void dispose() {
    unawaited(queueAlerts?.cancel());
    clock?.cancel();
    unawaited(setKitchenDisplayAwake(false));
    super.dispose();
  }

  Future<void> advance(Map<String, dynamic> order) async {
    final id = order['id'] as int;
    final status = order['status'] as String;
    setState(() => busyOrders.add(id));
    try {
      await widget.api.request(
        '/staff/orders/$id/advance',
        body: {'status': status},
      );
    } catch (error) {
      if (mounted) {
        setState(() => actionError = apiMessage(error));
      }
    } finally {
      if (mounted) setState(() => busyOrders.remove(id));
    }
  }

  Future<void> undoReady(int id) async {
    setState(() => busyOrders.add(id));
    try {
      await widget.api.request(
        '/staff/kitchen/orders/$id/undo-ready',
        body: {},
      );
    } catch (error) {
      if (mounted) setState(() => actionError = apiMessage(error));
    } finally {
      if (mounted) setState(() => busyOrders.remove(id));
    }
  }

  Future<void> resolveCall(int id) async {
    setState(() => busyCalls.add(id));
    try {
      await widget.api.request('/staff/kitchen/help/$id/resolve', body: {});
    } catch (error) {
      if (mounted) setState(() => actionError = apiMessage(error));
    } finally {
      if (mounted) setState(() => busyCalls.remove(id));
    }
  }

  Future<void> callStaff({int? orderId}) async {
    if (sendingHelp) return;
    final details = TextEditingController();
    var reason = 'ingredient';
    final chosen = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('Llamar al personal'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: reason,
                decoration: const InputDecoration(labelText: 'Motivo'),
                items: const [
                  DropdownMenuItem(
                    value: 'ingredient',
                    child: Text('Falta un ingrediente'),
                  ),
                  DropdownMenuItem(
                    value: 'clarification',
                    child: Text('Aclarar un pedido'),
                  ),
                  DropdownMenuItem(
                    value: 'dish_issue',
                    child: Text('Problema con un plato'),
                  ),
                  DropdownMenuItem(value: 'other', child: Text('Otro motivo')),
                ],
                onChanged: (value) {
                  if (value != null) setDialog(() => reason = value);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: details,
                maxLength: 180,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Detalle breve',
                  hintText: '¿Qué necesita saber el garzón?',
                ),
              ),
              if (orderId case final associatedOrderId?)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Asociado al pedido #$associatedOrderId'),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, {
                'reason': reason,
                'details': details.text.trim(),
                ...?(orderId == null ? null : {'orderId': orderId}),
              }),
              icon: const Icon(Icons.notifications_active_outlined),
              label: const Text('Enviar aviso'),
            ),
          ],
        ),
      ),
    );
    final message = details.text;
    details.dispose();
    if (chosen == null) return;
    setState(() => sendingHelp = true);
    try {
      await widget.api.request('/staff/kitchen/help', body: chosen);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              message.trim().isEmpty
                  ? 'Aviso enviado al personal.'
                  : 'Aviso enviado: ${message.trim()}',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) setState(() => actionError = apiMessage(error));
    } finally {
      if (mounted) setState(() => sendingHelp = false);
    }
  }

  Future<void> showAvailability() async {
    setState(() => loadingProducts = true);
    try {
      final result = await widget.api.request('/staff/kitchen/products');
      if (!mounted) return;
      final products = (result['products'] as List)
          .cast<Map<String, dynamic>>();
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Disponibilidad de la carta'),
          content: SizedBox(
            width: 480,
            child: products.isEmpty
                ? const Text('No hay productos cargados.')
                : ListView(
                    shrinkWrap: true,
                    children: [
                      const Text(
                        'Si algo se agota, ocúltalo para dejar de recibir pedidos. Administración puede volver a habilitarlo.',
                      ),
                      const SizedBox(height: 12),
                      for (final product in products)
                        Card(
                          child: ListTile(
                            title: Text(product['name'] as String),
                            subtitle: Text(product['category'] as String),
                            trailing: product['available'] == true
                                ? FilledButton.tonal(
                                    onPressed: () async {
                                      try {
                                        await widget.api.request(
                                          '/staff/kitchen/products/${product['id']}/unavailable',
                                          body: {},
                                        );
                                        if (mounted && dialogContext.mounted) {
                                          Navigator.pop(dialogContext);
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                '${product['name']} ya no aparece en la carta.',
                                              ),
                                            ),
                                          );
                                        }
                                      } catch (error) {
                                        if (mounted) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(apiMessage(error)),
                                            ),
                                          );
                                        }
                                      }
                                    },
                                    child: const Text('Agotado'),
                                  )
                                : const Chip(label: Text('Agotado')),
                          ),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) setState(() => actionError = apiMessage(error));
    } finally {
      if (mounted) setState(() => loadingProducts = false);
    }
  }

  DateTime timeValue(Object? value) =>
      DateTime.parse(value as String).toLocal();

  Duration elapsed(Object? value) => now.difference(timeValue(value));

  String elapsedLabel(Duration value) {
    final minutes = value.inMinutes;
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return minutes == 0 ? '${value.inSeconds}s' : '${minutes}m $seconds';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.soup_kitchen),
            SizedBox(width: 12),
            Text(
              'COCINA',
              style: TextStyle(letterSpacing: 1.6, fontWeight: FontWeight.w900),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Disponibilidad de productos',
            onPressed: loadingProducts ? null : showAvailability,
            icon: loadingProducts
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.inventory_2_outlined),
          ),
          IconButton(
            tooltip: 'Llamar al personal',
            onPressed: sendingHelp ? null : () => callStaff(),
            icon: const Icon(Icons.support_agent, size: 28),
          ),
          IconButton(
            tooltip: 'Configuración de avisos',
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => AlertSettingsPage(api: widget.api),
              ),
            ),
            icon: const Icon(Icons.settings_outlined),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: StreamBuilder<Map<String, dynamic>>(
        stream: queue,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: FilledButton.tonalIcon(
                onPressed: () => setState(() {}),
                icon: const Icon(Icons.refresh),
                label: Text(apiMessage(snapshot.error)),
              ),
            );
          }
          final data = snapshot.data;
          if (data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final orders = (data['orders'] as List).cast<Map<String, dynamic>>();
          final calls = (data['calls'] as List).cast<Map<String, dynamic>>();
          final cooking = orders
              .where((order) => order['status'] != 'ready')
              .toList();
          final ready = orders
              .where((order) => order['status'] == 'ready')
              .toList();
          return LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1000;
              final readyLane = _lane(
                title: 'LISTOS · RETIRO',
                count: ready.length,
                empty: 'Los platos listos aparecerán aquí.',
                children: [for (final order in ready) _readyTicket(order)],
              );
              final mainLane = batching
                  ? _batchLane(cooking)
                  : _lane(
                      title: 'EN COLA · ORDEN DE LLEGADA',
                      count: cooking.length,
                      empty: 'Sin pedidos por preparar.',
                      children: [for (final order in cooking) _ticket(order)],
                    );
              return ListView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
                children: [
                  _statusBar(cooking.length, ready.length),
                  if (actionError != null)
                    Card(
                      color: colors.errorContainer,
                      child: ListTile(
                        leading: const Icon(Icons.error_outline),
                        title: Text(actionError!),
                        trailing: IconButton(
                          onPressed: () => setState(() => actionError = null),
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    ),
                  if (calls.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _helpLane(calls),
                  ],
                  const SizedBox(height: 14),
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 6, child: mainLane),
                        const SizedBox(width: 16),
                        Expanded(flex: 4, child: readyLane),
                      ],
                    )
                  else ...[
                    mainLane,
                    const SizedBox(height: 18),
                    readyLane,
                  ],
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _statusBar(int cooking, int ready) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'EN VIVO',
                style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1),
              ),
              const SizedBox(width: 16),
              Text('$cooking por preparar', style: TextStyle(fontSize: 16)),
              const SizedBox(width: 14),
              Text('$ready por retirar', style: TextStyle(fontSize: 16)),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Avisar después de', style: TextStyle(fontSize: 14)),
              const SizedBox(width: 8),
              DropdownButton<int>(
                value: lateAfterMinutes,
                underline: const SizedBox.shrink(),
                items: const [8, 12, 15, 20]
                    .map(
                      (value) => DropdownMenuItem(
                        value: value,
                        child: Text('$value min'),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) setState(() => lateAfterMinutes = value);
                },
              ),
              const SizedBox(width: 12),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    label: Text('Tickets'),
                    icon: Icon(Icons.receipt_long),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text('Agrupar'),
                    icon: Icon(Icons.layers_outlined),
                  ),
                ],
                selected: {batching},
                onSelectionChanged: (selection) =>
                    setState(() => batching = selection.first),
                showSelectedIcon: false,
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _lane({
    required String title,
    required int count,
    required String empty,
    required List<Widget> children,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 18,
                  letterSpacing: .8,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            _countBadge(count),
          ],
        ),
      ),
      if (children.isEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              empty,
              style: TextStyle(
                fontSize: 16,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        )
      else
        ...children,
    ],
  );

  Widget _countBadge(int count) => DecoratedBox(
    decoration: BoxDecoration(
      color: count > 0
          ? Theme.of(context).colorScheme.primary
          : Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Text(
        '$count',
        style: TextStyle(
          color: count > 0
              ? Theme.of(context).colorScheme.onPrimary
              : Theme.of(context).colorScheme.onSurface,
          fontWeight: FontWeight.w900,
          fontSize: 16,
        ),
      ),
    ),
  );

  Widget _ticket(Map<String, dynamic> order) {
    final id = order['id'] as int;
    final received = order['status'] == 'received';
    final age = elapsed(order['createdAt']);
    final overdue = age >= Duration(minutes: lateAfterMinutes);
    final preparingSince = order['startedAt'] == null
        ? null
        : elapsed(order['startedAt']);
    final lines = (order['lines'] as List).cast<Map<String, dynamic>>();
    final isNew = newOrderIds.contains(id);
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isNew
              ? colors.primary
              : overdue
              ? colors.warning
              : colors.outlineVariant,
          width: isNew || overdue ? 2.5 : 1,
        ),
      ),
      color: isNew ? colors.primaryContainer.withValues(alpha: .38) : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '#$id',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w900,
                          height: 1,
                        ),
                      ),
                      if (isNew) ...[
                        const SizedBox(height: 7),
                        StatusLabel('NUEVO PEDIDO', color: colors.primary),
                      ],
                      const SizedBox(height: 6),
                      Text(
                        '${received ? 'EN COLA' : 'PREPARANDO'} · ${elapsedLabel(age)}',
                        style: TextStyle(
                          color: overdue
                              ? Theme.of(context).colorScheme.warning
                              : Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      order['table'] as String,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (order['assignedWaiter'] is String)
                      Text(
                        'Garzón · ${order['assignedWaiter']}',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    Text(
                      MaterialLocalizations.of(context).formatTimeOfDay(
                        TimeOfDay.fromDateTime(timeValue(order['createdAt'])),
                        alwaysUse24HourFormat: true,
                      ),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (preparingSince != null)
                      Text(
                        'En fuego ${elapsedLabel(preparingSince)}',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ],
            ),
            const Divider(height: 22),
            for (final line in lines) _line(line),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(64),
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Theme.of(context).colorScheme.onPrimary,
                textStyle: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              onPressed: busyOrders.contains(id) ? null : () => advance(order),
              icon: Icon(
                received ? Icons.play_arrow : Icons.check_circle_outline,
                size: 28,
              ),
              label: Text(
                busyOrders.contains(id)
                    ? 'ACTUALIZANDO…'
                    : received
                    ? 'EMPEZAR PREPARACIÓN'
                    : 'MARCAR LISTO',
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: sendingHelp ? null : () => callStaff(orderId: id),
                icon: const Icon(Icons.support_agent),
                label: const Text('Pedir apoyo con este pedido'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _line(Map<String, dynamic> line) {
    final notes = (line['kitchenNotes'] as String? ?? '').trim();
    final allergens = (line['allergens'] as String? ?? '').trim();
    final customerNotes = (line['customerNotes'] as String? ?? '').trim();
    final attention =
        notes.isNotEmpty || allergens.isNotEmpty || customerNotes.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: attention
            ? Theme.of(context).colorScheme.secondaryContainer
            : Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
        border: attention
            ? Border.all(
                color: Theme.of(context).colorScheme.warning,
                width: 1.5,
              )
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${line['quantity']} × ${line['name']}',
            style: TextStyle(
              fontSize: 21,
              height: 1.15,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'PREPARACIÓN · $notes',
              style: TextStyle(
                color: Theme.of(context).colorScheme.warning,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          if (allergens.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              'ALÉRGENOS INFORMADOS · $allergens',
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
          if (customerNotes.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'INDICACIÓN DEL CLIENTE · $customerNotes',
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 15,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _readyTicket(Map<String, dynamic> order) {
    final id = order['id'] as int;
    final since = elapsed(order['readyAt']);
    final waiting = since >= const Duration(minutes: 4);
    final canUndo = since <= const Duration(seconds: 30);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: waiting
              ? Theme.of(context).colorScheme.warning
              : Theme.of(context).colorScheme.primary,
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
                Icon(
                  Icons.room_service_outlined,
                  color: Theme.of(context).colorScheme.primary,
                  size: 28,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '#$id · ${order['table']}',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
                  ),
                ),
                Text(
                  waiting ? 'RETIRO ATRASADO' : 'LISTO',
                  style: TextStyle(
                    color: waiting
                        ? Theme.of(context).colorScheme.warning
                        : Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              'Esperando retiro ${elapsedLabel(since)}',
              style: TextStyle(
                color: waiting
                    ? Theme.of(context).colorScheme.warning
                    : Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 15,
                fontWeight: waiting ? FontWeight.w800 : FontWeight.normal,
              ),
            ),
            if (order['assignedWaiter'] is String &&
                (order['assignedWaiter'] as String).isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.delivery_dining_outlined,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'GARZÓN QUE ENTREGA · ${order['assignedWaiter']}',
                        style: TextStyle(
                          color: Theme.of(context)
                              .colorScheme
                              .onPrimaryContainer,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 7),
            for (final line
                in (order['lines'] as List).cast<Map<String, dynamic>>())
              Text(
                '${line['quantity']} × ${line['name']}',
                style: TextStyle(fontSize: 16),
              ),
            if (canUndo)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: busyOrders.contains(id)
                      ? null
                      : () => undoReady(id),
                  icon: const Icon(Icons.undo),
                  label: Text('Deshacer “Listo” · ${30 - since.inSeconds}s'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _batchLane(List<Map<String, dynamic>> orders) {
    final grouped = <String, Map<String, dynamic>>{};
    for (var orderIndex = 0; orderIndex < orders.length; orderIndex++) {
      final order = orders[orderIndex];
      for (final raw in order['lines'] as List) {
        final line = raw as Map<String, dynamic>;
        final name = line['name'] as String;
        final customerNotes = (line['customerNotes'] as String? ?? '').trim();
        final key = '${line['id']}:$name:$customerNotes';
        final entry = grouped.putIfAbsent(
          key,
          () => {
            'quantity': 0,
            'orders': <int>{},
            'firstIndex': orderIndex,
            'kitchenNotes': line['kitchenNotes'] ?? '',
            'allergens': line['allergens'] ?? '',
            'customerNotes': customerNotes,
          },
        );
        if (orderIndex < (entry['firstIndex'] as int)) {
          entry['firstIndex'] = orderIndex;
        }
        entry['quantity'] =
            (entry['quantity'] as int) + (line['quantity'] as int);
        (entry['orders'] as Set<int>).add(order['id'] as int);
      }
    }
    final items = grouped.entries.toList()
      ..sort(
        (a, b) => (a.value['firstIndex'] as int).compareTo(
          b.value['firstIndex'] as int,
        ),
      );
    return _lane(
      title: 'AGRUPAR PREPARACIONES',
      count: items.length,
      empty: 'No hay platos pendientes.',
      children: [
        for (final item in items)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      '×${item.value['quantity']}',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onPrimary,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.key.substring(item.key.indexOf(':') + 1),
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Pedidos ${((item.value['orders'] as Set<int>).toList()..sort()).map((id) => '#$id').join(', ')}',
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                        if ((item.value['kitchenNotes'] as String).isNotEmpty)
                          Text(
                            'PREPARACIÓN · ${item.value['kitchenNotes']}',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.warning,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        if ((item.value['allergens'] as String).isNotEmpty)
                          Text(
                            'ALÉRGENOS INFORMADOS · ${item.value['allergens']}',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (items.isNotEmpty)
          const Padding(
            padding: EdgeInsets.all(10),
            child: Text(
              'Vista de apoyo: actualiza el avance desde Tickets para conservar el orden y el estado de cada comanda.',
            ),
          ),
      ],
    );
  }

  Widget _helpLane(List<Map<String, dynamic>> calls) => Card(
    color: Theme.of(context).colorScheme.warning.withValues(alpha: .18),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'AVISOS DE APOYO · ${calls.length}',
            style: TextStyle(
              color: Theme.of(context).colorScheme.warning,
              fontWeight: FontWeight.w900,
              letterSpacing: .7,
            ),
          ),
          const SizedBox(height: 8),
          for (final call in calls)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                _reason(call['reason'] as String),
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: Text(
                [
                  if (call['orderId'] != null) 'Pedido #${call['orderId']}',
                  if ((call['table'] as String? ?? '').isNotEmpty)
                    'Mesa ${call['table']}',
                  if ((call['details'] as String? ?? '').isNotEmpty)
                    call['details'],
                  call['attendedAt'] == null
                      ? 'Esperando al personal'
                      : 'El personal recibió el aviso',
                ].join(' · '),
              ),
              trailing: FilledButton.tonal(
                onPressed: busyCalls.contains(call['id'])
                    ? null
                    : () => resolveCall(call['id'] as int),
                child: const Text('Resuelto'),
              ),
            ),
        ],
      ),
    ),
  );

  String _reason(String reason) => switch (reason) {
    'ingredient' => 'Falta un ingrediente',
    'clarification' => 'Aclarar un pedido',
    'dish_issue' => 'Problema con un plato',
    _ => 'Apoyo general',
  };
}
