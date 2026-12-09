import 'package:flutter/material.dart';

import 'api.dart';
import 'night_theme.dart';

typedef Product = Map<String, dynamic>;
const productCategories = [
  'Entradas',
  'Platos principales',
  'Acompañamientos',
  'Bebidas sin alcohol',
  'Cervezas',
  'Vinos y cócteles',
  'Postres',
];

String clp(int amount) {
  final digits = amount.toString();
  return '\$${digits.replaceAllMapped(RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => '.')}';
}

class ProductsPage extends StatefulWidget {
  const ProductsPage({
    super.key,
    required this.api,
    this.onlyUnavailable = false,
  });

  final Api api;
  final bool onlyUnavailable;

  @override
  State<ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends State<ProductsPage> {
  late Future<List<Product>> products = load();

  Future<List<Product>> load() async {
    final result = await widget.api.request('/admin/products');
    final rows = (result['products'] as List).cast<Product>();
    return widget.onlyUnavailable
        ? rows.where((product) => product['available'] != true).toList()
        : rows;
  }

  void reload() => setState(() => products = load());

  Future<void> edit([Product? product]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => ProductEditor(api: widget.api, product: product),
    );
    if (saved == true && mounted) reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.onlyUnavailable ? 'Productos sin disponibilidad' : 'Platos',
      ),
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: () => edit(),
      label: const Text('Agregar plato'),
      icon: const Icon(Icons.add),
    ),
    body: ScreenColumn(
      child: FutureBuilder(
        future: products,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: reload,
                child: Text('${apiMessage(snapshot.error)} Reintentar'),
              ),
            );
          }
          final list = snapshot.data;
          if (list == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (list.isEmpty) {
            return Center(
              child: Text(
                widget.onlyUnavailable
                    ? 'No hay productos sin disponibilidad.'
                    : 'Aún no hay platos. Toca «Agregar plato» para crear el primero.',
                textAlign: TextAlign.center,
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
            children: [
              for (final product in list)
                Card(
                  child: ListTile(
                    leading: Icon(
                      product['available'] == true
                          ? Icons.restaurant_menu
                          : Icons.visibility_off_outlined,
                    ),
                    title: Text(product['name'] as String),
                    subtitle: Text(
                      '${product['category']} · ${clp(product['price'] as int)} · ${product['available'] == true ? 'Disponible' : 'No disponible'}',
                    ),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () => edit(product),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

class ProductEditor extends StatefulWidget {
  const ProductEditor({super.key, required this.api, required this.product});

  final Api api;
  final Product? product;

  @override
  State<ProductEditor> createState() => _ProductEditorState();
}

class _ProductEditorState extends State<ProductEditor> {
  late final name = TextEditingController(
    text: widget.product?['name'] as String?,
  );
  late final price = TextEditingController(
    text: widget.product?['price']?.toString(),
  );
  late final kitchenNotes = TextEditingController(
    text: widget.product?['kitchen_notes'] as String? ?? '',
  );
  late final allergens = TextEditingController(
    text: widget.product?['allergens'] as String? ?? '',
  );
  late String category =
      widget.product?['category'] as String? ?? productCategories[1];
  late bool available = widget.product?['available'] as bool? ?? true;
  bool saving = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    price.dispose();
    kitchenNotes.dispose();
    allergens.dispose();
    super.dispose();
  }

  Future<void> save() async {
    setState(() {
      saving = true;
      error = null;
    });
    final id = widget.product?['id'];
    try {
      await widget.api.request(
        id == null ? '/admin/products' : '/admin/products/$id',
        body: {
          'name': name.text,
          'category': category,
          'price': int.tryParse(price.text.trim()),
          'available': available,
          'kitchenNotes': kitchenNotes.text.trim(),
          'allergens': allergens.text.trim(),
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (failure) {
      if (mounted) {
        setState(() {
          error = apiMessage(failure);
          saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.product == null ? 'Agregar plato' : 'Editar plato'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: 'Nombre'),
          enabled: !saving,
        ),
        TextField(
          controller: price,
          decoration: const InputDecoration(labelText: 'Precio en pesos'),
          keyboardType: TextInputType.number,
          enabled: !saving,
        ),
        TextField(
          controller: kitchenNotes,
          decoration: const InputDecoration(
            labelText: 'Instrucciones para cocina',
            helperText:
                'Se guardan con cada pedido para conservar la receta indicada.',
          ),
          minLines: 1,
          maxLines: 3,
          enabled: !saving,
        ),
        TextField(
          controller: allergens,
          decoration: const InputDecoration(
            labelText: 'Alérgenos informados',
            helperText: 'Separados por coma. Verifícalos con el restaurante.',
          ),
          enabled: !saving,
        ),
        DropdownButtonFormField<String>(
          initialValue: category,
          decoration: const InputDecoration(labelText: 'Categoría'),
          items: [
            for (final item in productCategories)
              DropdownMenuItem(value: item, child: Text(item)),
          ],
          onChanged: saving
              ? null
              : (value) {
                  if (value != null) setState(() => category = value);
                },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Disponible'),
          value: available,
          onChanged: saving
              ? null
              : (value) => setState(() => available = value),
        ),
        if (error != null) Text(error!),
      ],
    ),
    scrollable: true,
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: saving ? null : save,
        child: Text(saving ? 'Guardando…' : 'Guardar'),
      ),
    ],
  );
}
