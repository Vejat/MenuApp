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

  Future<Map<String, dynamic>> load() => widget.api.request('/staff/shift');

  void reload() => setState(() => data = load());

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
              if (form.currentState?.validate() == true)
                Navigator.pop(context, controller.text.trim());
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
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Turno y registro')),
    floatingActionButton: widget.role == 'kitchen' || widget.role == 'waiter'
        ? FloatingActionButton.extended(
            onPressed: () => addNote('task'),
            icon: const Icon(Icons.add),
            label: const Text('Registrar tarea'),
          )
        : null,
    body: FutureBuilder<Map<String, dynamic>>(
      future: data,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return Center(
            child: TextButton(
              onPressed: reload,
              child: Text(apiMessage(snapshot.error)),
            ),
          );
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final tables = (snapshot.data!['tables'] as List)
            .cast<Map<String, dynamic>>();
        final notes = (snapshot.data!['notes'] as List)
            .cast<Map<String, dynamic>>();
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Mesas en servicio',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const Padding(
              padding: EdgeInsets.only(top: 4, bottom: 8),
              child: Text(
                'Las mesas nuevas se asignan automáticamente según los pedidos y la carga acumulada de hoy.',
              ),
            ),
            if (tables.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Aún no hay mesas en servicio.'),
              ),
            ...tables
                .where(
                  (table) =>
                      widget.role == 'admin' ||
                      table['username'] == snapshot.data!['username'],
                )
                .map(
                  (table) => ListTile(
                    leading: const Icon(Icons.table_restaurant),
                    title: Text(table['label'] as String),
                    subtitle: Text(
                      '${table['username'] == null
                          ? 'Sin garzón asignado'
                          : table['username'] == snapshot.data!['username']
                          ? 'Asignada a ti'
                          : 'Garzón: ${table['username']}'} · ${table['orderCount']} pedidos',
                    ),
                  ),
                ),
            const SizedBox(height: 20),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Tareas e incidencias',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  tooltip: 'Registrar incidencia',
                  onPressed: () => addNote('incident'),
                  icon: const Icon(Icons.report_problem_outlined),
                ),
                IconButton(
                  tooltip: 'Registrar tarea',
                  onPressed: () => addNote('task'),
                  icon: const Icon(Icons.add_task),
                ),
              ],
            ),
            if (notes.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Aún no hay registros para este turno.'),
              ),
            ...notes.map(
              (note) => Card(
                child: ListTile(
                  leading: Icon(
                    note['kind'] == 'incident'
                        ? Icons.report_problem_outlined
                        : Icons.task_alt,
                  ),
                  title: Text(note['details'] as String),
                  subtitle: Text(
                    '${note['username']} · ${note['kind'] == 'incident' ? 'Incidencia' : 'Tarea'} · ${note['createdAt']}',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 90),
          ],
        );
      },
    ),
  );
}
