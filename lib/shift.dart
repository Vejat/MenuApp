import 'package:flutter/material.dart';

import 'api.dart';
import 'orders.dart';

class ShiftPage extends StatefulWidget {
  const ShiftPage({super.key, required this.api});
  final Api api;

  @override
  State<ShiftPage> createState() => _ShiftPageState();
}

class _ShiftPageState extends State<ShiftPage> {
  late Future<Map<String, dynamic>> data = widget.api.request('/staff/shift');

  void reload() => setState(() => data = widget.api.request('/staff/shift'));

  String time(BuildContext context, Object? value) {
    if (value is! String) return '—';
    final local = DateTime.parse(value).toLocal();
    return MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: true,
    );
  }

  String duration(Object? value) {
    if (value is! num) return 'Sin datos';
    final minutes = (value / 60).round();
    if (minutes < 1) return 'Menos de 1 min';
    if (minutes < 60) return '$minutes min';
    final hours = minutes ~/ 60;
    final remainder = minutes % 60;
    return remainder == 0 ? '${hours} h' : '${hours} h ${remainder} min';
  }

  Widget sectionTitle(BuildContext context, String title, String hint) =>
      Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 2),
            Text(
              hint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );

  Widget metric(
    BuildContext context, {
    required String label,
    required String value,
    required String hint,
    required IconData icon,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: colors.primary, size: 20),
            const SizedBox(height: 12),
            Text(value, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 3),
            Text(label, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 2),
            Text(
              hint,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  String roleLabel(Object? role) => switch (role) {
    'kitchen' => 'Cocina',
    'waiter' => 'Garzón',
    'cashier' => 'Caja',
    _ => 'Personal',
  };

  Widget summaryTab(BuildContext context, Map<String, dynamic> data) {
    final summary = data['summary'] as Map<String, dynamic>;
    final tables = (summary['tablesServed'] as num? ?? 0).toInt();
    final delivered = (summary['deliveredOrders'] as num? ?? 0).toInt();
    final preparedOrders = (summary['preparedOrders'] as num? ?? 0).toInt();
    final preparedItems = (summary['preparedItems'] as num? ?? 0).toInt();
    final start = summary['rangeStart'];
    final end = summary['rangeEnd'];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: ListTile(
            leading: Icon(
              Icons.today_outlined,
              color: Theme.of(context).colorScheme.primary,
              size: 28,
            ),
            title: const Text('Actividad de hoy'),
            subtitle: Text(
              'Desde ${time(context, start)} hasta ${time(context, end)} · Hora local',
            ),
            trailing: IconButton(
              tooltip: 'Actualizar actividad',
              onPressed: reload,
              icon: const Icon(Icons.refresh),
            ),
          ),
        ),
        sectionTitle(
          context,
          'Servicio',
          'Las mesas se atribuyen al garzón responsable. La entrega se mide desde que ingresa el pedido hasta que llega a la mesa.',
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = (constraints.maxWidth - 10) / 2;
            return Wrap(
              spacing: 10,
              children: [
                SizedBox(
                  width: width,
                  child: metric(
                    context,
                    label: 'Mesas atendidas',
                    value: '$tables',
                    hint: 'Visitas asignadas hoy',
                    icon: Icons.table_restaurant_outlined,
                  ),
                ),
                SizedBox(
                  width: width,
                  child: metric(
                    context,
                    label: 'Pedidos entregados',
                    value: '$delivered',
                    hint: 'Entregas registradas hoy',
                    icon: Icons.room_service_outlined,
                  ),
                ),
                SizedBox(
                  width: width,
                  child: metric(
                    context,
                    label: 'Tiempo hasta entrega',
                    value: duration(summary['averageDeliverySeconds']),
                    hint: 'Ingreso del pedido → entrega',
                    icon: Icons.timer_outlined,
                  ),
                ),
              ],
            );
          },
        ),
        sectionTitle(
          context,
          'Cocina',
          'El tiempo empieza cuando se ingresa el pedido y termina cuando cocina lo marca listo.',
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = (constraints.maxWidth - 10) / 2;
            return Wrap(
              spacing: 10,
              children: [
                SizedBox(
                  width: width,
                  child: metric(
                    context,
                    label: 'Platos preparados',
                    value: '$preparedItems',
                    hint: 'Unidades marcadas listas hoy',
                    icon: Icons.restaurant_outlined,
                  ),
                ),
                SizedBox(
                  width: width,
                  child: metric(
                    context,
                    label: 'Comandas listas',
                    value: '$preparedOrders',
                    hint: 'Pedidos completados por cocina',
                    icon: Icons.soup_kitchen_outlined,
                  ),
                ),
                SizedBox(
                  width: width,
                  child: metric(
                    context,
                    label: 'Demora hasta listo',
                    value: duration(summary['averagePreparationSeconds']),
                    hint: 'Ingreso del pedido → listo',
                    icon: Icons.hourglass_bottom,
                  ),
                ),
              ],
            );
          },
        ),
        if ((summary['staffWithActivity'] as num? ?? 0) == 0)
          const Card(
            child: ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Todavía no hay actividad registrada hoy.'),
              subtitle: Text(
                'Los indicadores se actualizan al marcar pedidos como listos y entregados.',
              ),
            ),
          ),
      ],
    );
  }

  Widget memberCard(BuildContext context, Map<String, dynamic> member) {
    final role = member['role'] as String?;
    final kitchen = role == 'kitchen';
    final waiter = role == 'waiter';
    final cashier = role == 'cashier';
    final username = member['username'] as String;
    final tables = (member['tablesServed'] as num? ?? 0).toInt();
    final delivered = (member['deliveredOrders'] as num? ?? 0).toInt();
    final preparedOrders = (member['preparedOrders'] as num? ?? 0).toInt();
    final preparedItems = (member['preparedItems'] as num? ?? 0).toInt();
    final activeTables = (member['activeTables'] as List? ?? const [])
        .cast<String>();
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                  child: Icon(switch (role) {
                    'kitchen' => Icons.soup_kitchen,
                    'cashier' => Icons.point_of_sale,
                    _ => Icons.room_service_outlined,
                  }),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    username,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(roleLabel(role)),
                ),
              ],
            ),
            const Divider(height: 22),
            if (cashier)
              const Text('Perfil habilitado para tareas de caja.')
            else if ((kitchen ? preparedOrders : tables + delivered) == 0)
              const Text('Sin actividad registrada hoy.')
            else
              Text(
                kitchen
                    ? '$preparedItems platos · $preparedOrders comandas listas · demora ${duration(member['averagePreparationSeconds'])}'
                    : '$tables mesas atendidas · $delivered pedidos entregados · ${duration(member['averageDeliverySeconds'])} hasta entrega',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            if (waiter && activeTables.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'Mesas activas',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final table in activeTables) Chip(label: Text(table)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget teamTab(BuildContext context, Map<String, dynamic> data) {
    final members = (data['team'] as List).cast<Map<String, dynamic>>();
    final waiters = members.where((member) => member['role'] == 'waiter');
    final kitchen = members.where((member) => member['role'] == 'kitchen');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        sectionTitle(
          context,
          'Garzones',
          'Mesas activas, entregas y demora promedio de hoy.',
        ),
        if (waiters.isEmpty)
          const Card(
            child: ListTile(title: Text('No hay garzones habilitados.')),
          ),
        for (final member in waiters) memberCard(context, member),
        sectionTitle(
          context,
          'Cocina',
          'Platos preparados y demora desde que entra la comanda hasta que queda lista.',
        ),
        if (kitchen.isEmpty)
          const Card(
            child: ListTile(
              title: Text('No hay personal de cocina habilitado.'),
            ),
          ),
        for (final member in kitchen) memberCard(context, member),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Actividad del equipo'),
        bottom: const TabBar(
          tabs: [
            Tab(text: 'Resumen'),
            Tab(text: 'Rendimiento'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Actualizar datos',
            onPressed: reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: data,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: TextButton.icon(
                onPressed: reload,
                icon: const Icon(Icons.refresh),
                label: Text(apiMessage(snapshot.error)),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final result = snapshot.data!;
          return TabBarView(
            children: [summaryTab(context, result), teamTab(context, result)],
          );
        },
      ),
    ),
  );
}

class ShiftRosterPage extends StatefulWidget {
  const ShiftRosterPage({super.key, required this.api});

  final Api api;

  @override
  State<ShiftRosterPage> createState() => _ShiftRosterPageState();
}

class _ShiftRosterPageState extends State<ShiftRosterPage> {
  late Future<List<Map<String, dynamic>>> roster = load();
  final Set<String> saving = {};

  Future<List<Map<String, dynamic>>> load() async =>
      ((await widget.api.request('/staff/shift'))['team'] as List)
          .cast<Map<String, dynamic>>();

  void reload() => setState(() => roster = load());

  String roleLabel(Object? role) => switch (role) {
    'waiter' => 'Garzón',
    'kitchen' => 'Cocina',
    'cashier' => 'Caja',
    _ => 'Personal',
  };

  IconData roleIcon(Object? role) => switch (role) {
    'waiter' => Icons.room_service_outlined,
    'kitchen' => Icons.soup_kitchen,
    'cashier' => Icons.point_of_sale,
    _ => Icons.person_outline,
  };

  Future<void> setWorking(String username, bool working) async {
    setState(() => saving.add(username));
    try {
      await widget.api.request(
        '/admin/shift-roster/$username',
        body: {'working': working},
      );
      if (mounted) reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    } finally {
      if (mounted) setState(() => saving.remove(username));
    }
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 1,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Equipo de la jornada'),
        bottom: const TabBar(tabs: [Tab(text: 'Equipo')]),
        actions: [
          IconButton(
            tooltip: 'Actualizar equipo',
            onPressed: reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: roster,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: TextButton.icon(
                onPressed: reload,
                icon: const Icon(Icons.refresh),
                label: Text(apiMessage(snapshot.error)),
              ),
            );
          }
          final members = snapshot.data;
          if (members == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return TabBarView(
            children: [
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (members.isEmpty)
                    const Card(
                      child: ListTile(
                        title: Text('No hay perfiles habilitados.'),
                      ),
                    ),
                  for (final member in members)
                    Builder(
                      builder: (context) {
                        final username = member['username'] as String;
                        final working = member['onShift'] as bool? ?? true;
                        final isSaving = saving.contains(username);
                        return Card(
                          child: SwitchListTile(
                            secondary: Icon(roleIcon(member['role'])),
                            title: Text(username),
                            subtitle: Text(
                              '${roleLabel(member['role'])} · ${working ? 'Trabaja hoy' : 'No trabaja hoy'}',
                            ),
                            value: working,
                            onChanged: isSaving
                                ? null
                                : (value) => setWorking(username, value),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ],
          );
        },
      ),
    ),
  );
}

class IncidentsPage extends StatefulWidget {
  const IncidentsPage({super.key, required this.api});

  final Api api;

  @override
  State<IncidentsPage> createState() => _IncidentsPageState();
}

class _IncidentsPageState extends State<IncidentsPage> {
  late Future<List<Map<String, dynamic>>> incidents = load();
  final Set<int> resolving = {};

  Future<List<Map<String, dynamic>>> load() async =>
      ((await widget.api.request('/staff/incidents'))['incidents'] as List)
          .cast<Map<String, dynamic>>();

  void reload() => setState(() => incidents = load());

  String roleLabel(Object? role) => switch (role) {
    'admin' => 'Administración',
    'waiter' => 'Garzón',
    'kitchen' => 'Cocina',
    'cashier' => 'Caja',
    _ => 'Personal',
  };

  String time(BuildContext context, Object? value) {
    if (value is! String) return '—';
    final parsed = DateTime.tryParse(value);
    if (parsed == null) return '—';
    return MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(parsed.toLocal()),
      alwaysUse24HourFormat: true,
    );
  }

  Future<void> resolve(int id) async {
    if (!resolving.add(id)) return;
    setState(() {});
    try {
      await widget.api.request('/staff/incidents/$id/resolve', body: {});
      if (mounted) reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    } finally {
      if (mounted) setState(() => resolving.remove(id));
    }
  }

  Future<void> openIncident(int id) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AlertDetailPage(
          api: widget.api,
          type: 'staff_incident',
          id: '$id',
          role: 'admin',
        ),
      ),
    );
    if (mounted) reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Incidencias'),
      actions: [
        IconButton(
          tooltip: 'Actualizar incidencias',
          onPressed: reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: incidents,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton.icon(
              onPressed: reload,
              icon: const Icon(Icons.refresh),
              label: Text(apiMessage(snapshot.error)),
            ),
          );
        }
        final notes = snapshot.data;
        if (notes == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (notes.isEmpty)
              const Card(
                child: ListTile(
                  leading: Icon(Icons.check_circle_outline),
                  title: Text('No hay incidencias por mostrar.'),
                  subtitle: Text(
                    'Los reportes nuevos aparecerán en esta lista.',
                  ),
                ),
              ),
            for (final note in notes)
              Builder(
                builder: (context) {
                  final id = (note['id'] as num).toInt();
                  final resolved = note['resolvedAt'] != null;
                  final isResolving = resolving.contains(id);
                  return Card(
                    child: ListTile(
                      onTap: () => openIncident(id),
                      leading: Icon(
                        resolved
                            ? Icons.check_circle_outline
                            : Icons.error_outline,
                        color: resolved
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.error,
                      ),
                      title: Text(note['details'] as String),
                      subtitle: Text(
                        '${resolved ? 'RESUELTA · ${note['resolvedBy']}' : 'PENDIENTE'} · ${time(context, note['createdAt'])} · ${note['username']} · ${roleLabel(note['role'])}',
                      ),
                      trailing: isResolving
                          ? const SizedBox.square(
                              dimension: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Checkbox(
                              value: resolved,
                              semanticLabel: resolved
                                  ? 'Incidencia resuelta'
                                  : 'Marcar incidencia como resuelta',
                              onChanged: resolved
                                  ? null
                                  : (value) {
                                      if (value == true) resolve(id);
                                    },
                            ),
                    ),
                  );
                },
              ),
          ],
        );
      },
    ),
  );
}

class IncidentReportPage extends StatefulWidget {
  const IncidentReportPage({
    super.key,
    required this.api,
    this.isAdmin = false,
  });
  final Api api;
  final bool isAdmin;

  @override
  State<IncidentReportPage> createState() => _IncidentReportPageState();
}

class _IncidentReportPageState extends State<IncidentReportPage> {
  final form = GlobalKey<FormState>();
  final details = TextEditingController();
  bool saving = false;

  @override
  void dispose() {
    details.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (form.currentState?.validate() != true) return;
    setState(() => saving = true);
    try {
      await widget.api.request(
        '/staff/incidents',
        body: {'details': details.text.trim()},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.isAdmin ? 'Incidencia registrada.' : 'Incidencia enviada. Administración recibió un aviso prioritario.',
          ),
        ),
      );
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        setState(() => saving = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Reportar incidencia')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: Theme.of(context).colorScheme.errorContainer,
          child: ListTile(
            leading: Icon(
              Icons.notification_important_outlined,
              color: Theme.of(context).colorScheme.onErrorContainer,
            ),
            title: Text(
              widget.isAdmin
                  ? 'La incidencia aparecerá en la lista de seguimiento'
                  : 'Administración recibirá una notificación',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
            subtitle: Text(
              'Describe qué pasó, dónde y si requiere atención inmediata.',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onErrorContainer
                    .withValues(alpha: .82),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Form(
          key: form,
          child: TextFormField(
            controller: details,
            autofocus: true,
            minLines: 5,
            maxLines: 9,
            maxLength: 2000,
            decoration: const InputDecoration(
              labelText: '¿Qué ocurrió?',
              hintText: 'Incluye la mesa o el área y los detalles importantes.',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Describe la incidencia para poder enviarla.'
                : null,
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: saving ? null : submit,
          icon: const Icon(Icons.send_outlined),
          label: Text(saving ? 'Enviando…' : 'Enviar incidencia'),
        ),
      ],
    ),
  );
}
