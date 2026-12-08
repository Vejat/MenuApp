import 'package:flutter/material.dart';

import 'api.dart';

class ShiftPage extends StatefulWidget {
  const ShiftPage({super.key, required this.api, required this.role});
  final Api api;
  final String role;

  @override
  State<ShiftPage> createState() => _ShiftPageState();
}

class _ShiftPageState extends State<ShiftPage> {
  late Future<Map<String, dynamic>> data = load();
  bool shiftBusy = false;
  String noteFilter = 'all';

  Future<Map<String, dynamic>> load() => widget.api.request('/staff/shift');

  void reload() {
    if (mounted) setState(() => data = load());
  }

  Future<void> changeShift(bool start) async {
    setState(() => shiftBusy = true);
    try {
      await widget.api.request(
        '/staff/shift/${start ? 'start' : 'end'}',
        body: {},
      );
      reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    } finally {
      if (mounted) setState(() => shiftBusy = false);
    }
  }

  Future<void> addNote(String kind) async {
    final controller = TextEditingController();
    final form = GlobalKey<FormState>();
    final details = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          kind == 'task' ? 'Registrar tarea' : 'Registrar incidencia',
        ),
        content: Form(
          key: form,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            maxLines: 4,
            maxLength: 2000,
            decoration: const InputDecoration(
              labelText: '¿Qué ocurrió o qué hiciste?',
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Escribe un detalle.'
                : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState?.validate() == true) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (details == null) return;
    try {
      await widget.api.request(
        '/staff/shift',
        body: {'kind': kind, 'details': details},
      );
      reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    }
  }

  String clock(BuildContext context, Object? value) {
    if (value is! String) return '—';
    final date = DateTime.parse(value).toLocal();
    return MaterialLocalizations.of(context)
        .formatTimeOfDay(TimeOfDay.fromDateTime(date));
  }

  String dateTime(BuildContext context, Object? value) {
    if (value is! String) return '—';
    final date = DateTime.parse(value).toLocal();
    final localizations = MaterialLocalizations.of(context);
    return '${localizations.formatMediumDate(date)} · ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
  }

  String timeRange(
    BuildContext context,
    Object? start,
    Object? end, {
    bool adminRange = false,
  }) {
    if (start is! String) return 'Sin turnos registrados hoy';
    if (adminRange) {
      return '${dateTime(context, start)} – ${end is String ? dateTime(context, end) : 'ahora'}';
    }
    return 'Inicio ${clock(context, start)} · ${end is String ? 'salida ${clock(context, end)}' : 'en curso'}';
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

  Widget sectionHeading(BuildContext context, String title, String hint) =>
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

  Widget summaryTab(BuildContext context, Map<String, dynamic> data) {
    final summary = data['summary'] as Map<String, dynamic>? ?? {};
    final current = data['currentShift'] as Map<String, dynamic>?;
    final admin = widget.role == 'admin';
    final start = admin ? summary['rangeStart'] : summary['startedAt'];
    final end = admin ? summary['rangeEnd'] : summary['endedAt'];
    final hasRange = start is String;
    final tables = (summary['tablesServed'] as num? ?? 0).toInt();
    final delivered = (summary['deliveredOrders'] as num? ?? 0).toInt();
    final prepared = (summary['preparedOrders'] as num? ?? 0).toInt();
    final workers = (summary['activeWorkers'] as num? ?? 0).toInt();
    final isWorking = current != null;
    final colors = Theme.of(context).colorScheme;
    final statusTitle = admin
        ? (workers == 0
              ? 'No hay turnos activos'
              : '$workers personas trabajando')
        : isWorking
        ? 'Turno en curso'
        : hasRange
        ? 'Último turno de hoy'
        : 'Aún no has iniciado tu turno';
    final statusHint = admin
        ? timeRange(context, start, end, adminRange: true)
        : hasRange
        ? timeRange(context, start, end)
        : 'Inicia el turno para medir tus mesas, pedidos y tiempos.';

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: isWorking ? colors.primaryContainer : null,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(
                  admin
                      ? Icons.groups_outlined
                      : isWorking
                      ? Icons.play_circle_outline
                      : Icons.schedule_outlined,
                  color: colors.primary,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        statusTitle,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 3),
                      Text(statusHint),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!admin)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: SizedBox(
              width: double.infinity,
              child: isWorking
                  ? OutlinedButton.icon(
                      onPressed: shiftBusy ? null : () => changeShift(false),
                      icon: const Icon(Icons.stop_circle_outlined),
                      label: Text(shiftBusy ? 'Cerrando…' : 'Terminar turno'),
                    )
                  : FilledButton.icon(
                      onPressed: shiftBusy ? null : () => changeShift(true),
                      icon: const Icon(Icons.play_circle_outline),
                      label: Text(shiftBusy ? 'Iniciando…' : 'Iniciar turno'),
                    ),
            ),
          ),
        sectionHeading(
          context,
          admin ? 'Resultado del equipo' : 'Tu actividad',
          admin
              ? 'Actividad registrada en el rango de turnos que aparece arriba.'
              : 'Los tiempos se calculan con los cambios de estado de cada pedido.',
        ),
        if (hasRange &&
            (admin || widget.role == 'waiter' || widget.role == 'kitchen'))
          LayoutBuilder(
            builder: (context, constraints) {
              final width = (constraints.maxWidth - 10) / 2;
              return Wrap(
                spacing: 10,
                runSpacing: 2,
                children: [
                  if (admin || widget.role == 'waiter') ...[
                    SizedBox(
                      width: width,
                      child: metric(
                        context,
                        label: 'Mesas atendidas',
                        value: '$tables',
                        hint: 'Visitas asignadas en el turno',
                        icon: Icons.table_restaurant_outlined,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: metric(
                        context,
                        label: 'Pedidos entregados',
                        value: '$delivered',
                        hint: 'Marcados como entregados',
                        icon: Icons.room_service_outlined,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: metric(
                        context,
                        label: 'Tiempo hasta entrega',
                        value: duration(summary['averageDeliverySeconds']),
                        hint: 'Desde que llega hasta que se entrega',
                        icon: Icons.timer_outlined,
                      ),
                    ),
                  ],
                  if (admin || widget.role == 'kitchen') ...[
                    SizedBox(
                      width: width,
                      child: metric(
                        context,
                        label: 'Comandas preparadas',
                        value: '$prepared',
                        hint: 'Pedidos marcados listos por cocina',
                        icon: Icons.soup_kitchen_outlined,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: metric(
                        context,
                        label: 'Tiempo de preparación',
                        value: duration(summary['averagePreparationSeconds']),
                        hint: 'Desde inicio de preparación hasta listo',
                        icon: Icons.hourglass_bottom,
                      ),
                    ),
                  ],
                  if (admin)
                    SizedBox(
                      width: width,
                      child: metric(
                        context,
                        label: 'Equipo en turno',
                        value: '$workers',
                        hint: 'Turnos que siguen abiertos',
                        icon: Icons.groups_outlined,
                      ),
                    ),
                ],
              );
            },
          ),
        if (!hasRange)
          Card(
            child: ListTile(
              leading: Icon(Icons.info_outline),
              title: Text(
                admin
                    ? 'Aún no hay turnos registrados hoy.'
                    : 'Los indicadores empiezan al iniciar el turno.',
              ),
              subtitle: Text(
                admin
                    ? 'Cuando el equipo registre su entrada, aquí aparecerán mesas, entregas y tiempos.'
                    : 'Los pedidos anteriores seguirán visibles en sus pantallas, pero no se atribuyen a este turno.',
              ),
            ),
          ),
        if (hasRange &&
            !admin &&
            widget.role != 'waiter' &&
            widget.role != 'kitchen')
          const Card(
            child: ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Este resumen está pensado para servicio y cocina.'),
              subtitle: Text(
                'Tu horario de turno y tus registros siguen disponibles en esta pantalla.',
              ),
            ),
          ),
      ],
    );
  }

  Widget teamShiftCard(BuildContext context, Map<String, dynamic> shift) {
    final role = shift['role'] as String;
    final kitchen = role == 'kitchen';
    final active = shift['endedAt'] == null;
    final tables = (shift['tablesServed'] as num? ?? 0).toInt();
    final delivered = (shift['deliveredOrders'] as num? ?? 0).toInt();
    final prepared = (shift['preparedOrders'] as num? ?? 0).toInt();
    final labels = (shift['activeTables'] as List? ?? const []).cast<String>();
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
                  child: Icon(
                    kitchen ? Icons.soup_kitchen : Icons.room_service_outlined,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shift['username'] as String,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        '${kitchen
                            ? 'Cocina'
                            : role == 'waiter'
                            ? 'Garzón'
                            : role} · ${timeRange(context, shift['startedAt'], shift['endedAt'])}',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(active ? 'En turno' : 'Cerrado'),
                  avatar: Icon(
                    active ? Icons.circle : Icons.check_circle_outline,
                    size: 14,
                  ),
                ),
              ],
            ),
            const Divider(height: 22),
            Text(
              kitchen
                  ? '$prepared comandas preparadas · promedio ${duration(shift['averagePreparationSeconds'])}'
                  : '$tables mesas atendidas · $delivered pedidos entregados · promedio ${duration(shift['averageDeliverySeconds'])} hasta entrega',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (!kitchen && labels.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'Mesas que sigue atendiendo',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final label in labels) Chip(label: Text(label)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget teamTab(BuildContext context, Map<String, dynamic> data) {
    if (widget.role != 'admin') {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          Card(
            child: ListTile(
              leading: Icon(Icons.admin_panel_settings_outlined),
              title: Text('Vista del equipo'),
              subtitle: Text(
                'La administración puede revisar los turnos de todo el equipo aquí.',
              ),
            ),
          ),
        ],
      );
    }
    final shifts = (data['team'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    final waiters = shifts.where((shift) => shift['role'] == 'waiter').toList();
    final kitchen = shifts
        .where((shift) => shift['role'] == 'kitchen')
        .toList();
    final others = shifts
        .where((shift) => !['waiter', 'kitchen'].contains(shift['role']))
        .toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        sectionHeading(
          context,
          'Garzones',
          'Mesas activas, entregas y tiempo promedio por persona.',
        ),
        if (waiters.isEmpty)
          const Card(
            child: ListTile(
              title: Text('Aún no hay turnos de garzón registrados hoy.'),
            ),
          ),
        for (final shift in waiters) teamShiftCard(context, shift),
        sectionHeading(
          context,
          'Cocina',
          'Comandas listas y duración promedio de preparación.',
        ),
        if (kitchen.isEmpty)
          const Card(
            child: ListTile(
              title: Text('Aún no hay turnos de cocina registrados hoy.'),
            ),
          ),
        for (final shift in kitchen) teamShiftCard(context, shift),
        if (others.isNotEmpty) ...[
          sectionHeading(context, 'Otros perfiles', 'Turnos registrados hoy.'),
          for (final shift in others) teamShiftCard(context, shift),
        ],
      ],
    );
  }

  Widget recordTab(BuildContext context, Map<String, dynamic> data) {
    final allNotes = (data['notes'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    final notes = allNotes
        .where((note) => noteFilter == 'all' || note['kind'] == noteFilter)
        .toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        sectionHeading(
          context,
          'Tareas e incidencias',
          'Registro de hoy, ordenado por hora y trabajador.',
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final item in const [
              ('all', 'Todo'),
              ('task', 'Tareas'),
              ('incident', 'Incidencias'),
            ])
              FilterChip(
                label: Text(item.$2),
                selected: noteFilter == item.$1,
                onSelected: (_) => setState(() => noteFilter = item.$1),
              ),
          ],
        ),
        if (widget.role == 'waiter' || widget.role == 'kitchen') ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton.icon(
                onPressed: () => addNote('task'),
                icon: const Icon(Icons.add_task),
                label: const Text('Registrar tarea'),
              ),
              OutlinedButton.icon(
                onPressed: () => addNote('incident'),
                icon: const Icon(Icons.report_problem_outlined),
                label: const Text('Registrar incidencia'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        if (notes.isEmpty)
          Card(
            child: ListTile(
              leading: const Icon(Icons.event_note_outlined),
              title: Text(
                noteFilter == 'all'
                    ? 'Todavía no hay registros.'
                    : 'No hay registros de este tipo.',
              ),
              subtitle: const Text(
                'Las tareas e incidencias aparecerán aquí con su hora y responsable.',
              ),
            ),
          ),
        for (final note in notes)
          Card(
            child: ListTile(
              leading: Icon(
                note['kind'] == 'incident'
                    ? Icons.report_problem_outlined
                    : Icons.task_alt,
              ),
              title: Text(note['details'] as String),
              subtitle: Text(
                '${clock(context, note['createdAt'])} · ${note['username']} · ${note['kind'] == 'incident' ? 'Incidencia' : 'Tarea'}',
              ),
              isThreeLine: false,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Turno y equipo'),
        bottom: const TabBar(
          tabs: [
            Tab(text: 'Resumen'),
            Tab(text: 'Equipo'),
            Tab(text: 'Registro'),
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
            children: [
              summaryTab(context, result),
              teamTab(context, result),
              recordTab(context, result),
            ],
          );
        },
      ),
    ),
  );
}
