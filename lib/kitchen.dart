import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'kitchen_display.dart';
import 'night_theme.dart';
import 'settings.dart';
import 'shift.dart';

class KitchenPage extends StatefulWidget {
  const KitchenPage({
    super.key,
    required this.api,
    this.alerts = 0,
    this.onLogout,
  });
  final Api api;

  /// Pending help requests and stockouts, shown on the "Avisos" button.
  final int alerts;

  /// When set, the queue is the kitchen home and offers logging out.
  final VoidCallback? onLogout;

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
      title: const Text('Avisos de cocina'),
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
                  'Llamados · ${callsToAttend.length}',
                  description: 'Cocina necesita a alguien del salón.',
                ),
                if (callsToAttend.isEmpty && callsInProgress.isEmpty)
                  _empty(
                    context,
                    Icons.check_circle_outline,
                    'No hay llamados de cocina pendientes.',
                  ),
                for (final call in callsToAttend) _callCard(context, call),
                if (callsInProgress.isNotEmpty) ...[
                  SectionHeading(
                    'En camino · ${callsInProgress.length}',
                    description: 'Alguien del salón ya respondió.',
                  ),
                  for (final call in callsInProgress) _callCard(context, call),
                ],
                SectionHeading(
                  'Agotados · ${stockoutsToInform.length}',
                  description: 'Avisa a las mesas y ofrece una alternativa.',
                ),
                if (stockoutsToInform.isEmpty &&
                    stockoutsAwaitingRestock.isEmpty)
                  _empty(
                    context,
                    Icons.inventory_2_outlined,
                    'No hay productos agotados.',
                  ),
                for (final item in stockoutsToInform)
                  _stockoutCard(context, item),
                if (stockoutsAwaitingRestock.isNotEmpty) ...[
                  SectionHeading(
                    'Esperando reposición · ${stockoutsAwaitingRestock.length}',
                    description:
                        'Salen de la lista cuando administración los habilita.',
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
  Widget _empty(BuildContext context, IconData icon, String text) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(icon, color: colors.outline),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: TextStyle(color: colors.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }

  Widget _alertCard(
    BuildContext context, {
    required bool pending,
    required IconData icon,
    required Color accent,
    required String title,
    required List<String> facts,
    String? details,
    required String status,
    Widget? action,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: pending ? accent : colors.outlineVariant,
          width: pending ? 2 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 22,
              backgroundColor: accent.withValues(alpha: .18),
              child: Icon(icon, color: accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  if (facts.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final fact in facts)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                fact,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (details != null && details.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                      decoration: BoxDecoration(
                        border: Border(
                          left: BorderSide(color: accent, width: 3),
                        ),
                      ),
                      child: Text(
                        '“$details”',
                        style: const TextStyle(fontStyle: FontStyle.italic),
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    status,
                    style: TextStyle(
                      color: pending ? accent : colors.onSurfaceVariant,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (action != null) ...[const SizedBox(height: 10), action],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _send(BuildContext context, String path) async {
    try {
      await widget.api.request(path, body: {});
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    }
  }

  Widget _callCard(BuildContext context, Map<String, dynamic> call) {
    final pending = call['attendedAt'] == null;
    final colors = Theme.of(context).colorScheme;
    final reason = call['reason'] as String;
    return _alertCard(
      context,
      pending: pending,
      icon: switch (reason) {
        'ingredient' => Icons.egg_alt_outlined,
        'clarification' => Icons.help_outline,
        'dish_issue' => Icons.report_problem_outlined,
        _ => Icons.support_agent,
      },
      accent: pending ? colors.primary : colors.preparing,
      title: _helpReason(reason),
      facts: [
        if (call['table'] != null) 'Mesa ${call['table']}',
        if (call['orderId'] != null) 'Pedido #${call['orderId']}',
      ],
      details: (call['details'] as String?)?.trim(),
      status: pending
          ? 'Esperando a alguien del salón'
          : 'El salón ya va en camino',
      action: pending
          ? FilledButton.icon(
              onPressed: () =>
                  _send(context, '/staff/kitchen/help/${call['id']}/attend'),
              icon: const Icon(Icons.directions_run),
              label: const Text('Voy a cocina'),
            )
          : null,
    );
  }

  Widget _stockoutCard(BuildContext context, Map<String, dynamic> item) {
    final pending = item['acknowledgedAt'] == null;
    final colors = Theme.of(context).colorScheme;
    return _alertCard(
      context,
      pending: pending,
      icon: Icons.no_food_outlined,
      accent: pending ? colors.error : colors.warning,
      title: '${item['name']} agotado',
      facts: [item['category'] as String],
      status: pending
          ? 'Falta avisar a las mesas'
          : 'Mesas avisadas por ${item['acknowledgedBy']} · esperando reposición',
      action: pending
          ? OutlinedButton.icon(
              onPressed: () => _send(
                context,
                '/staff/kitchen/stockouts/${item['id']}/acknowledge',
              ),
              icon: const Icon(Icons.check),
              label: const Text('Ya avisé a las mesas'),
            )
          : null,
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

  static const _reasons = [
    ('ingredient', 'Falta un ingrediente', Icons.egg_alt_outlined),
    ('clarification', 'Aclarar un pedido', Icons.help_outline),
    ('dish_issue', 'Problema con un plato', Icons.report_problem_outlined),
    ('other', 'Otro motivo', Icons.more_horiz),
  ];

  Future<void> callStaff({int? orderId}) async {
    if (sendingHelp) return;
    final details = TextEditingController();
    var reason = 'ingredient';
    final chosen = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) {
          final colors = Theme.of(context).colorScheme;
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              20 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Llamar al garzón',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      orderId == null
                          ? 'Elige el motivo. El aviso llega al teléfono del personal.'
                          : 'Aviso sobre el pedido #$orderId. Elige el motivo.',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 16),
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 2.4,
                      children: [
                        for (final (value, label, icon) in _reasons)
                          _choiceTile(
                            selected: reason == value,
                            icon: icon,
                            label: label,
                            onTap: () => setSheet(() => reason = value),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: details,
                      maxLength: 180,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Detalle (opcional)',
                        hintText: 'Ej.: no queda palta, ¿cambiamos por tomate?',
                      ),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(56),
                        textStyle: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      onPressed: () => Navigator.pop(sheetContext, {
                        'reason': reason,
                        'details': details.text.trim(),
                        ...?(orderId == null ? null : {'orderId': orderId}),
                      }),
                      icon: const Icon(Icons.notifications_active),
                      label: const Text('ENVIAR AVISO'),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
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

  Widget _choiceTile({
    required bool selected,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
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
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(icon, color: selected ? colors.primary : colors.onSurface),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: selected
                        ? colors.onPrimaryContainer
                        : colors.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> showAvailability() async {
    setState(() => loadingProducts = true);
    List<Map<String, dynamic>> products;
    try {
      final result = await widget.api.request('/staff/kitchen/products');
      products = (result['products'] as List).cast<Map<String, dynamic>>();
    } catch (error) {
      if (mounted) setState(() => actionError = apiMessage(error));
      return;
    } finally {
      if (mounted) setState(() => loadingProducts = false);
    }
    if (!mounted) return;
    var search = '';
    final saving = <Object?>{};
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) {
          final colors = Theme.of(context).colorScheme;
          final query = search.trim().toLowerCase();
          final visible = products
              .where(
                (p) =>
                    query.isEmpty ||
                    (p['name'] as String).toLowerCase().contains(query),
              )
              .toList();
          final soldOut = products.where((p) => p['available'] != true).length;
          final categories = <String, List<Map<String, dynamic>>>{};
          for (final product in visible) {
            categories
                .putIfAbsent(product['category'] as String, () => [])
                .add(product);
          }
          Future<void> markSoldOut(Map<String, dynamic> product) async {
            setSheet(() => saving.add(product['id']));
            try {
              await widget.api.request(
                '/staff/kitchen/products/${product['id']}/unavailable',
                body: {},
              );
              product['available'] = false;
            } catch (error) {
              if (mounted) {
                ScaffoldMessenger.of(this.context)
                    .showSnackBar(SnackBar(content: Text(apiMessage(error))));
              }
            } finally {
              if (sheetContext.mounted) {
                setSheet(() => saving.remove(product['id']));
              }
            }
          }

          return SizedBox(
            height: MediaQuery.sizeOf(context).height * .85,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Productos de la carta',
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w900),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            soldOut == 0
                                ? 'Todo disponible. Si algo se acaba, márcalo como agotado y deja de aparecer en la carta.'
                                : '$soldOut agotado${soldOut == 1 ? '' : 's'}. Administración los vuelve a habilitar.',
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            onChanged: (value) =>
                                setSheet(() => search = value),
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.search),
                              hintText: 'Buscar plato',
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: visible.isEmpty
                          ? Center(
                              child: Text(
                                products.isEmpty
                                    ? 'No hay productos cargados.'
                                    : 'Sin resultados.',
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            )
                          : ListView(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                              children: [
                                for (final entry in categories.entries) ...[
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      4,
                                      12,
                                      4,
                                      6,
                                    ),
                                    child: Text(
                                      entry.key.toUpperCase(),
                                      style: TextStyle(
                                        color: colors.onSurfaceVariant,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 1,
                                      ),
                                    ),
                                  ),
                                  for (final product in entry.value)
                                    _productRow(
                                      product,
                                      busy: saving.contains(product['id']),
                                      onSoldOut: () => markSoldOut(product),
                                    ),
                                ],
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _productRow(
    Map<String, dynamic> product, {
    required bool busy,
    required VoidCallback onSoldOut,
  }) {
    final colors = Theme.of(context).colorScheme;
    final available = product['available'] == true;
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        child: Row(
          children: [
            Icon(
              available ? Icons.check_circle : Icons.block,
              color: available ? colors.success : colors.error,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                product['name'] as String,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: available ? null : colors.onSurfaceVariant,
                  decoration: available ? null : TextDecoration.lineThrough,
                ),
              ),
            ),
            if (available)
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.error,
                  side: BorderSide(color: colors.error.withValues(alpha: .6)),
                ),
                onPressed: busy ? null : onSoldOut,
                child: Text(busy ? 'Guardando…' : 'Se agotó'),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: StatusLabel('AGOTADO', color: colors.error),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> showOptions() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheet) {
        void update(VoidCallback change) {
          setState(change);
          setSheet(() {});
        }

        void go(Widget page) {
          Navigator.pop(sheetContext);
          open(page);
        }

        final colors = Theme.of(context).colorScheme;
        final label = TextStyle(
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w900,
          letterSpacing: 1,
        );
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              children: [
                Text(
                  'Opciones de cocina',
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 18),
                Text('VISTA DE PEDIDOS', style: label),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: false,
                      label: Text('Por pedido'),
                      icon: Icon(Icons.receipt_long),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text('Por plato'),
                      icon: Icon(Icons.layers_outlined),
                    ),
                  ],
                  selected: {batching},
                  showSelectedIcon: false,
                  onSelectionChanged: (value) =>
                      update(() => batching = value.first),
                ),
                const SizedBox(height: 18),
                Text('MARCAR ATRASADO DESPUÉS DE', style: label),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final minutes in const [8, 12, 15, 20])
                      ChoiceChip(
                        label: Text('$minutes min'),
                        selected: lateAfterMinutes == minutes,
                        onSelected: (_) =>
                            update(() => lateAfterMinutes = minutes),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(),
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
            ),
          ),
        );
      },
    ),
  );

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
    final roomy = MediaQuery.sizeOf(context).width >= 760;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: widget.onLogout == null,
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
          _barButton(
            roomy: roomy,
            icon: Badge(
              isLabelVisible: widget.alerts > 0,
              label: Text('${widget.alerts}'),
              child: const Icon(Icons.notifications_active_outlined),
            ),
            label: 'Avisos',
            onPressed: () => open(KitchenRequestsPage(api: widget.api)),
          ),
          _barButton(
            roomy: roomy,
            icon: const Icon(Icons.support_agent),
            label: 'Llamar garzón',
            onPressed: sendingHelp ? null : () => callStaff(),
          ),
          _barButton(
            roomy: roomy,
            icon: loadingProducts
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.inventory_2_outlined),
            label: 'Productos',
            onPressed: loadingProducts ? null : showAvailability,
          ),
          IconButton(
            tooltip: "Opciones",
            onPressed: showOptions,
            icon: const Icon(Icons.tune),
          ),
          const SizedBox(width: 8),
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
              final wide = constraints.maxWidth >= 900;
              final readyLane = _lane(
                title: 'LISTOS',
                count: ready.length,
                empty: 'Los platos listos aparecerán aquí.',
                children: [for (final order in ready) _readyTicket(order)],
              );
              final mainLane = batching
                  ? _batchLane(cooking)
                  : _lane(
                      title: 'POR PREPARAR',
                      count: cooking.length,
                      empty: 'Todo al día. Los pedidos nuevos aparecerán aquí.',
                      grid: true,
                      children: [for (final order in cooking) _ticket(order)],
                    );
              return ListView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
                children: [
                  _counters(cooking, ready.length),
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
                        Expanded(child: mainLane),
                        const SizedBox(width: 16),
                        SizedBox(width: 320, child: readyLane),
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

  void open(Widget page) =>
      Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));

  Widget _barButton({
    required bool roomy,
    required Widget icon,
    required String label,
    required VoidCallback? onPressed,
  }) => roomy
      ? Padding(
          padding: const EdgeInsets.only(left: 4),
          child: TextButton.icon(
            onPressed: onPressed,
            icon: icon,
            label: Text(label),
          ),
        )
      : IconButton(tooltip: label, onPressed: onPressed, icon: icon);

  Widget _counters(List<Map<String, dynamic>> cooking, int ready) {
    final colors = Theme.of(context).colorScheme;
    final queued = cooking.where((o) => o['status'] == 'received').length;
    final late = cooking
        .where(
          (o) => elapsed(o['createdAt']) >= Duration(minutes: lateAfterMinutes),
        )
        .length;
    Widget pill(String label, int count, Color color) => Container(
      padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 30),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: count > 0 ? color : colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '$count',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 16,
                color: count > 0 ? colors.surface : colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
      ),
    );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        pill('En cola', queued, colors.primary),
        pill('Preparando', cooking.length - queued, colors.preparing),
        pill('Por retirar', ready, colors.success),
        if (late > 0) pill('Atrasados', late, colors.error),
      ],
    );
  }

  Widget _lane({
    required String title,
    required int count,
    required String empty,
    required List<Widget> children,
    bool grid = false,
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
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: Column(
            children: [
              Icon(
                grid ? Icons.restaurant : Icons.room_service_outlined,
                size: 40,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(height: 10),
              Text(
                empty,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        )
      else if (grid)
        LayoutBuilder(
          builder: (context, box) {
            final columns = (box.maxWidth / 280).floor().clamp(1, 4);
            final width = (box.maxWidth - 12 * (columns - 1)) / columns;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final child in children)
                  SizedBox(width: width, child: child),
              ],
            );
          },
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

  // Comanda de papel: se lee igual de bien en modo noche y día.
  static const _paper = Color(0xfffbf6ea);
  static const _ink = Color(0xff1f1c17);
  static const _faded = Color(0xff6f6758);
  static const _rule = Color(0xffd8cfbc);
  static const _amber = Color(0xffc26a00);
  static const _red = Color(0xffc62828);
  static const _calm = Color(0xff4f7a3a);

  Widget _dashes() => LayoutBuilder(
    builder: (context, box) => Row(
      children: List.generate(
        (box.maxWidth / 9).floor(),
        (_) => Container(
          width: 5,
          height: 1.5,
          margin: const EdgeInsets.only(right: 4),
          color: _rule,
        ),
      ),
    ),
  );

  Widget _ticket(Map<String, dynamic> order) {
    final id = order['id'] as int;
    final received = order['status'] == 'received';
    final age = elapsed(order['createdAt']);
    final limit = Duration(minutes: lateAfterMinutes);
    final overdue = age >= limit;
    final nearLimit = !overdue && age.inSeconds >= limit.inSeconds * .7;
    final lines = (order['lines'] as List).cast<Map<String, dynamic>>();
    final isNew = newOrderIds.contains(id);
    final colors = Theme.of(context).colorScheme;
    final urgency = overdue
        ? _red
        : nearLimit
        ? _amber
        : _calm;
    final waiter = order['assignedWaiter'];
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(timeValue(order['createdAt'])),
      alwaysUse24HourFormat: true,
    );
    final busy = busyOrders.contains(id);
    final ticket = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _paper,
        borderRadius: BorderRadius.circular(14),
        border: isNew ? Border.all(color: colors.primary, width: 3) : null,
        boxShadow: const [
          BoxShadow(
            color: Color(0x55000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 7),
            child: Builder(
              builder: (context) => Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            order['table'] as String,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: _ink,
                              fontSize: 22,
                              height: 1.1,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: overdue || nearLimit
                                ? urgency
                                : urgency.withValues(alpha: .14),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.timer_outlined,
                                size: 16,
                                color: overdue || nearLimit
                                    ? Colors.white
                                    : urgency,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                elapsedLabel(age),
                                style: TextStyle(
                                  color: overdue || nearLimit
                                      ? Colors.white
                                      : urgency,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            [
                              '#$id',
                              time,
                              if (waiter is String && waiter.isNotEmpty) waiter,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: _faded),
                          ),
                        ),
                        if (isNew)
                          _tag('NUEVO', colors.primary, colors.onPrimary)
                        else if (!received)
                          _tag(
                            'EN PREPARACIÓN',
                            const Color(0xff5b3fa0),
                            Colors.white,
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _dashes(),
                    const SizedBox(height: 10),
                    for (final line in lines) _line(line),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(54),
                              backgroundColor: received
                                  ? _ink
                                  : const Color(0xff2e7d32),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              textStyle: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                letterSpacing: .5,
                              ),
                            ),
                            onPressed: busy ? null : () => advance(order),
                            icon: Icon(
                              received
                                  ? Icons.local_fire_department
                                  : Icons.check_circle,
                              size: 24,
                            ),
                            label: Text(
                              busy
                                  ? 'ACTUALIZANDO…'
                                  : received
                                  ? 'EMPEZAR'
                                  : 'LISTO',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.outlined(
                          tooltip: 'Pedir apoyo con este pedido',
                          style: IconButton.styleFrom(
                            minimumSize: const Size(54, 54),
                            foregroundColor: _ink,
                            side: const BorderSide(color: _rule, width: 1.5),
                          ),
                          onPressed: sendingHelp
                              ? null
                              : () => callStaff(orderId: id),
                          icon: const Icon(Icons.support_agent),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 7,
            child: ColoredBox(color: urgency),
          ),
        ],
      ),
    );
    return TweenAnimationBuilder<double>(
      key: ValueKey('ticket-$id'),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 24 * (1 - value)),
          child: child,
        ),
      ),
      child: ticket,
    );
  }

  Widget _tag(String text, Color background, Color foreground) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: foreground,
        fontSize: 11,
        fontWeight: FontWeight.w900,
        letterSpacing: .6,
      ),
    ),
  );

  Widget _line(Map<String, dynamic> line) {
    final notes = (line['kitchenNotes'] as String? ?? '').trim();
    final allergens = (line['allergens'] as String? ?? '').trim();
    final customerNotes = (line['customerNotes'] as String? ?? '').trim();
    Widget note(IconData icon, String text, Color color) => Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: color,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: _ink,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(
              '${line['quantity']}',
              style: const TextStyle(
                color: _paper,
                fontSize: 18,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    line['name'] as String,
                    style: const TextStyle(
                      color: _ink,
                      fontSize: 19,
                      height: 1.2,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (notes.isNotEmpty)
                  note(Icons.restaurant_menu, notes, _amber),
                if (customerNotes.isNotEmpty)
                  note(Icons.chat_bubble_outline, customerNotes, _red),
                if (allergens.isNotEmpty)
                  note(
                    Icons.warning_amber_rounded,
                    'Alérgenos: $allergens',
                    _red,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _readyTicket(Map<String, dynamic> order) {
    final id = order['id'] as int;
    final since = elapsed(order['readyAt']);
    final waiting = since >= const Duration(minutes: 4);
    final canUndo = since <= const Duration(seconds: 30);
    final colors = Theme.of(context).colorScheme;
    final accent = waiting ? colors.warning : colors.success;
    final waiter = order['assignedWaiter'];
    final lines = (order['lines'] as List).cast<Map<String, dynamic>>();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: accent.withValues(alpha: .6)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: accent.withValues(alpha: .18),
              child: Icon(Icons.check, color: accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    order['table'] as String,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    [
                      '#$id',
                      if (waiter is String && waiter.isNotEmpty) waiter,
                      lines
                          .map((l) => '${l['quantity']}× ${l['name']}')
                          .join(', '),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (canUndo)
              TextButton(
                onPressed: busyOrders.contains(id) ? null : () => undoReady(id),
                child: Text('Deshacer ${30 - since.inSeconds}s'),
              )
            else
              Text(
                elapsedLabel(since),
                style: TextStyle(
                  color: accent,
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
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
