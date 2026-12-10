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
    final password = TextEditingController();
    final form = GlobalKey<FormState>();
    var role = 'waiter';
    var obscurePassword = true;
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('Agregar usuario'),
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: name,
                  decoration: const InputDecoration(
                    labelText: 'Nombre de usuario',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Escribe un nombre de usuario.'
                      : null,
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
                  onChanged: (value) {
                    if (value != null) setDialog(() => role = value);
                  },
                ),
                const SizedBox(height: 12),
                _passwordField(
                  password,
                  obscure: obscurePassword,
                  setObscure: (value) =>
                      setDialog(() => obscurePassword = value),
                  validator: _passwordError,
                  label: 'Contraseña elegida por ti',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState?.validate() != true) return;
                Navigator.pop(context, {
                  'username': name.text.trim(),
                  'role': role,
                  'password': password.text.trim(),
                });
              },
              child: const Text('Crear'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
    if (result == null) {
      password.dispose();
      return;
    }
    try {
      final created = await widget.api.request('/admin/users', body: result);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Cuenta creada'),
          content: SelectableText(
            'Usuario: ${created['username']}\nContraseña: ${password.text.trim()}\n\nEntrégala directamente a su titular.',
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
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    } finally {
      password.dispose();
    }
  }

  Future<void> reset(String username) async {
    final password = TextEditingController();
    final form = GlobalKey<FormState>();
    var obscurePassword = true;
    final chosenPassword = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: Text('Cambiar contraseña · $username'),
          content: Form(
            key: form,
            child: _passwordField(
              password,
              obscure: obscurePassword,
              setObscure: (value) => setDialog(() => obscurePassword = value),
              validator: _passwordError,
              label: 'Nueva contraseña',
              autofocus: true,
              onSubmitted: () {
                if (form.currentState?.validate() == true) {
                  Navigator.pop(context, password.text.trim());
                }
              },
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
                  Navigator.pop(context, password.text.trim());
                }
              },
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
    if (chosenPassword == null) {
      password.dispose();
      return;
    }
    try {
      await widget.api.request(
        '/admin/users/$username/reset',
        body: {'password': chosenPassword},
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Contraseña actualizada'),
          content: SelectableText(
            'Usuario: $username\nContraseña: $chosenPassword\n\nEntrégala directamente a su titular.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Listo'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    } finally {
      password.dispose();
    }
  }

  Widget _passwordField(
    TextEditingController controller, {
    required bool obscure,
    required ValueChanged<bool> setObscure,
    required FormFieldValidator<String> validator,
    required String label,
    bool autofocus = false,
    VoidCallback? onSubmitted,
  }) => TextFormField(
    controller: controller,
    obscureText: obscure,
    autocorrect: false,
    enableSuggestions: false,
    autofocus: autofocus,
    onFieldSubmitted: (_) => onSubmitted?.call(),
    decoration: InputDecoration(
      labelText: label,
      helperText: 'Mínimo 8 caracteres; puedes usar una frase.',
      suffixIcon: IconButton(
        tooltip: obscure ? 'Mostrar contraseña' : 'Ocultar contraseña',
        onPressed: () => setObscure(!obscure),
        icon: Icon(
          obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        ),
      ),
    ),
    validator: validator,
  );

  String? _passwordError(String? value) {
    final length = value?.trim().length ?? 0;
    if (length < 8) return 'Usa al menos 8 caracteres.';
    if (length > 128) return 'Usa como máximo 128 caracteres.';
    return null;
  }

  Future<void> setAccountEnabled(String username, bool enabled) async {
    try {
      await widget.api.request(
        '/admin/users/$username/${enabled ? 'enable' : 'disable'}',
        body: {},
      );
      if (mounted) reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiMessage(error))));
      }
    }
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
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: reload,
              child: Text(apiMessage(snapshot.error)),
            ),
          );
        }
        if (snapshot.data == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsets.only(bottom: 88),
          children: [
            for (final user in snapshot.data!)
              Card(
                child: ListTile(
                  leading: Icon(_icons[user['role']] ?? Icons.person),
                  title: Text(user['username'] as String),
                  subtitle: Text(
                    '${_roles[user['role']]} · ${user['enabled'] ? 'Cuenta habilitada' : 'Cuenta desactivada'}',
                  ),
                  trailing: PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'reset') reset(user['username']);
                      if (value == 'enable') {
                        setAccountEnabled(user['username'], true);
                      }
                      if (value == 'disable') {
                        setAccountEnabled(user['username'], false);
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'reset',
                        child: Text('Cambiar contraseña'),
                      ),
                      if (user['username'] != 'admin' &&
                          user['enabled'] == true)
                        const PopupMenuItem(
                          value: 'disable',
                          child: Text('Desactivar cuenta'),
                        ),
                      if (user['username'] != 'admin' &&
                          user['enabled'] == false)
                        const PopupMenuItem(
                          value: 'enable',
                          child: Text('Activar cuenta'),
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
