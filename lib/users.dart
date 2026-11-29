import 'package:flutter/material.dart';

import 'api.dart';

const _roles = {
  'admin': 'Administrador',
  'kitchen': 'Cocina',
  'waiter': 'Garzón',
  'cashier': 'Caja',
};
const _icons = {
  'admin': Icons.admin_panel_settings,
  'kitchen': Icons.soup_kitchen,
  'waiter': Icons.room_service,
  'cashier': Icons.point_of_sale,
};

class UsersPage extends StatefulWidget {
  const UsersPage({super.key, required this.api});
  final Api api;
  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  late Future<List<Map<String, dynamic>>> users = load();
  Future<List<Map<String, dynamic>>> load() async =>
      ((await widget.api.request('/admin/users'))['users'] as List)
          .cast<Map<String, dynamic>>();
  void reload() => setState(() => users = load());
  Future<void> add() async {
    final name = TextEditingController();
    var role = 'waiter';
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('Agregar usuario'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'Nombre de usuario',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: role,
                decoration: const InputDecoration(labelText: 'Perfil'),
                items: [
                  for (final entry in _roles.entries)
                    DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) setDialog(() => role = v);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, {
                'username': name.text.trim(),
                'role': role,
              }),
              child: const Text('Crear'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
    if (result == null || result['username']!.isEmpty) return;
    try {
      final created = await widget.api.request('/admin/users', body: result);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Cuenta creada'),
          content: SelectableText(
            'Usuario: ${created['username']}\nContraseña temporal: ${created['password']}\n\nEntrégala directamente a su titular.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Listo'),
            ),
          ],
        ),
      );
      reload();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(e))));
    }
  }

  Future<void> reset(String username) async {
    try {
      final r = await widget.api.request(
        '/admin/users/$username/reset',
        body: {},
      );
      if (mounted)
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Nueva contraseña'),
            content: SelectableText('${r['password']}'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Listo'),
              ),
            ],
          ),
        );
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(e))));
    }
  }

  Future<void> disable(String username) async {
    await widget.api.request('/admin/users/$username/disable', body: {});
    reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Usuarios y perfiles')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: add,
      icon: const Icon(Icons.person_add_alt_1),
      label: const Text('Agregar usuario'),
    ),
    body: FutureBuilder(
      future: users,
      builder: (context, s) {
        if (s.hasError)
          return Center(
            child: TextButton(
              onPressed: reload,
              child: Text(apiMessage(s.error)),
            ),
          );
        if (s.data == null)
          return const Center(child: CircularProgressIndicator());
        return ListView(
          padding: const EdgeInsets.only(bottom: 88),
          children: [
            for (final u in s.data!)
              Card(
                child: ListTile(
                  leading: Icon(_icons[u['role']] ?? Icons.person),
                  title: Text(u['username'] as String),
                  subtitle: Text(
                    '${_roles[u['role']]} · ${u['enabled'] ? 'Activo' : 'Desactivado'}',
                  ),
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) => v == 'reset'
                        ? reset(u['username'])
                        : disable(u['username']),
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'reset',
                        child: Text('Restablecer contraseña'),
                      ),
                      if (u['username'] != 'admin' && u['enabled'] == true)
                        const PopupMenuItem(
                          value: 'disable',
                          child: Text('Desactivar'),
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
