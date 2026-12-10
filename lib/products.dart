import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'api.dart';
import 'guest_menu.dart';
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
    await showDialog<bool>(
      context: context,
      builder: (_) => ProductEditor(api: widget.api, product: product),
    );
    // The dish can be saved even if its photo failed and the editor was closed.
    if (mounted) reload();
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
  late final description = TextEditingController(
    text: widget.product?['description'] as String? ?? '',
  );
  late int? id = widget.product?['id'] as int?;
  late String? savedPhoto = widget.product?['photo'] as String?;
  Uint8List? newPhoto;
  bool photoChanged = false;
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
    description.dispose();
    super.dispose();
  }

  Future<void> pickPhoto() async {
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1000,
        maxHeight: 1000,
        imageQuality: 80,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        if (bytes.length > 2 * 1024 * 1024) {
          error = 'La foto es demasiado pesada. Elige otra de hasta 2 MB.';
        } else {
          newPhoto = bytes;
          photoChanged = true;
          error = null;
        }
      });
    } catch (_) {
      if (mounted) setState(() => error = 'No se pudo abrir la foto.');
    }
  }

  void removePhoto() => setState(() {
    newPhoto = null;
    savedPhoto = null;
    photoChanged = true;
  });

  Widget photoField(BuildContext context) {
    final hasPhoto = newPhoto != null || savedPhoto != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasPhoto)
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: 160,
              child: newPhoto == null
                  ? ProductPhoto(savedPhoto!)
                  : Image.memory(
                      newPhoto!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const Center(child: Text('Sin vista previa')),
                    ),
            ),
          ),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              onPressed: saving ? null : pickPhoto,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: Text(hasPhoto ? 'Cambiar foto' : 'Agregar foto'),
            ),
            if (hasPhoto)
              TextButton(
                onPressed: saving ? null : removePhoto,
                child: const Text('Quitar foto'),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> save() async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final saved = await widget.api.request(
        id == null ? '/admin/products' : '/admin/products/$id',
        body: {
          'name': name.text,
          'category': category,
          'price': int.tryParse(price.text.trim()),
          'available': available,
          'kitchenNotes': kitchenNotes.text.trim(),
          'allergens': allergens.text.trim(),
          'description': description.text.trim(),
        },
      );
      // If the photo fails, retrying updates this dish instead of adding another.
      id = saved['id'] as int;
      if (photoChanged) {
        await widget.api.request(
          '/admin/products/$id/photo',
          body: {'photo': newPhoto == null ? null : base64Encode(newPhoto!)},
          timeout: const Duration(seconds: 60),
        );
      }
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
      spacing: 12,
      children: [
        photoField(context),
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: 'Nombre'),
          enabled: !saving,
        ),
        TextField(
          controller: description,
          decoration: const InputDecoration(
            labelText: 'Descripción para el cliente',
            hintText: 'Ingredientes y preparación, en una o dos frases',
          ),
          minLines: 1,
          maxLines: 4,
          maxLength: 300,
          textCapitalization: TextCapitalization.sentences,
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
