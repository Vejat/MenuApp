import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'night_theme.dart';
import 'products.dart';
import 'push_notifications.dart';

String productText(Product product, String field) =>
    (product[field] as String? ?? '').trim();

/// Carta completa por secciones, con las categorías fijas arriba.
class GuestMenu extends StatefulWidget {
  const GuestMenu({
    super.key,
    required this.products,
    required this.header,
    required this.onOpen,
    required this.controls,
  });

  final List<Product> products;
  final List<Widget> header;
  final void Function(Product) onOpen;
  final Widget Function(Product) controls;

  @override
  State<GuestMenu> createState() => _GuestMenuState();
}

class _GuestMenuState extends State<GuestMenu> {
  final scroll = ScrollController();
  final barKey = GlobalKey();
  final sectionKeys = <String, GlobalKey>{};
  final chipKeys = <String, GlobalKey>{};
  String? active;
  int jumps = 0;
  bool jumping = false;

  List<String> get categories {
    final used = {
      for (final product in widget.products) product['category'] as String,
    };
    return {...productCategories.where(used.contains), ...used}.toList();
  }

  @override
  void initState() {
    super.initState();
    scroll.addListener(track);
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Duration get duration => MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 300);

  void track() {
    final bar = barKey.currentContext?.findRenderObject() as RenderBox?;
    final shown = categories;
    if (jumping || bar == null || shown.isEmpty) return;
    var current = shown.first;
    if (scroll.position.pixels > 0 &&
        scroll.position.pixels >= scroll.position.maxScrollExtent - 1) {
      current = shown.last;
    } else {
      final limit = bar.localToGlobal(Offset(0, bar.size.height)).dy + 24;
      for (final category in shown) {
        final section =
            sectionKeys[category]?.currentContext?.findRenderObject()
                as RenderBox?;
        if (section != null && section.localToGlobal(Offset.zero).dy <= limit) {
          current = category;
        }
      }
    }
    if (current != active) select(current);
  }

  void select(String category) {
    setState(() => active = category);
    final chip = chipKeys[category]?.currentContext;
    if (chip == null) return;
    // Move only the category bar, not the menu that contains it.
    unawaited(
      Scrollable.of(chip).position.ensureVisible(
        chip.findRenderObject()!,
        alignment: .5,
        duration: duration,
      ),
    );
  }

  Future<void> jump(String category) async {
    final section = sectionKeys[category]?.currentContext;
    if (section == null) return;
    final id = ++jumps;
    jumping = true;
    select(category);
    await Scrollable.ensureVisible(
      section,
      duration: duration,
      curve: Curves.easeOut,
    );
    if (id == jumps) jumping = false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = categories;
    final selected = shown.contains(active) ? active : shown.firstOrNull;
    return CustomScrollView(
      key: const PageStorageKey('guest-menu'),
      controller: scroll,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: widget.header,
            ),
          ),
        ),
        if (shown.length > 1)
          PinnedHeaderSliver(
            child: ColoredBox(
              key: barKey,
              color: theme.scaffoldBackgroundColor,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Row(
                  children: [
                    for (final category in shown)
                      Padding(
                        key: chipKeys.putIfAbsent(category, GlobalKey.new),
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(category),
                          selected: category == selected,
                          showCheckmark: false,
                          shape: const StadiumBorder(),
                          selectedColor: theme.colorScheme.primary,
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: category == selected
                                ? theme.colorScheme.onPrimary
                                : theme.colorScheme.onSurface,
                          ),
                          onSelected: (_) => jump(category),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          // Every row is laid out so the category jumps are exact. Photos are
          // the heavy part and load only when they get close to the screen.
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final category in shown) ...[
                  Padding(
                    key: sectionKeys.putIfAbsent(category, GlobalKey.new),
                    padding: const EdgeInsets.only(top: 12, bottom: 10),
                    child: Semantics(
                      header: true,
                      child: Text(category, style: theme.textTheme.titleLarge),
                    ),
                  ),
                  for (final product in widget.products)
                    if (product['category'] == category)
                      _DishCard(
                        key: ValueKey(product['id']),
                        product: product,
                        onOpen: () => widget.onOpen(product),
                        controls: widget.controls(product),
                      ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DishCard extends StatelessWidget {
  const _DishCard({
    super.key,
    required this.product,
    required this.onOpen,
    required this.controls,
  });

  final Product product;
  final VoidCallback onOpen;
  final Widget controls;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final description = productText(product, 'description');
    final allergens = productText(product, 'allergens');
    final photo = product['photo'] as String?;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              if (photo != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox.square(
                    dimension: 104,
                    child: _NearbyPhoto(key: ValueKey(photo), path: photo),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product['name'] as String,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: muted,
                        ),
                      ),
                    ],
                    if (allergens.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Alérgenos informados: $allergens',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            clp(product['price'] as int),
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: theme.colorScheme.price,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        controls,
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NearbyPhoto extends StatefulWidget {
  const _NearbyPhoto({super.key, required this.path});

  final String path;

  @override
  State<_NearbyPhoto> createState() => _NearbyPhotoState();
}

class _NearbyPhotoState extends State<_NearbyPhoto> {
  ScrollPosition? position;
  bool near = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (near) return;
    position?.removeListener(check);
    position = Scrollable.of(context).position..addListener(check);
    WidgetsBinding.instance.addPostFrameCallback((_) => check());
  }

  @override
  void dispose() {
    position?.removeListener(check);
    super.dispose();
  }

  void check() {
    if (near || !mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    if (top < -400 || top > MediaQuery.sizeOf(context).height + 400) return;
    position?.removeListener(check);
    setState(() => near = true);
  }

  @override
  Widget build(BuildContext context) =>
      near ? ProductPhoto(widget.path) : const _PhotoPlaceholder();
}

class ProductPhoto extends StatelessWidget {
  const ProductPhoto(this.path, {super.key});

  final String path;

  @override
  Widget build(BuildContext context) => Image.network(
    Api.url(path).toString(),
    fit: BoxFit.cover,
    excludeFromSemantics: true,
    frameBuilder: (_, child, frame, _) =>
        frame == null ? const _PhotoPlaceholder() : child,
    errorBuilder: (_, _, _) => const _PhotoPlaceholder(),
  );
}

class _PhotoPlaceholder extends StatelessWidget {
  const _PhotoPlaceholder();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.secondaryContainer,
      child: Center(
        child: Icon(Icons.restaurant_menu, color: colors.secondary),
      ),
    );
  }
}

typedef DishChoice = ({int quantity, String note});

/// Ficha del plato. Devuelve cantidad 0 cuando se quita del carrito.
class DishSheet extends StatefulWidget {
  const DishSheet({
    super.key,
    required this.product,
    required this.quantity,
    required this.note,
  });

  final Product product;
  final int quantity;
  final String note;

  @override
  State<DishSheet> createState() => _DishSheetState();
}

class _DishSheetState extends State<DishSheet> {
  late final note = TextEditingController(text: widget.note);
  late int quantity = widget.quantity == 0 ? 1 : widget.quantity;
  bool get inCart => widget.quantity > 0;

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final product = widget.product;
    final price = product['price'] as int;
    final description = productText(product, 'description');
    final allergens = productText(product, 'allergens');
    final photo = product['photo'] as String?;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (photo != null) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: AspectRatio(
                          aspectRatio: 4 / 3,
                          child: ProductPhoto(photo),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    Text(
                      product['name'] as String,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      clp(price),
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: theme.colorScheme.price,
                      ),
                    ),
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        description,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: muted,
                        ),
                      ),
                    ],
                    if (allergens.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text('Alérgenos informados: $allergens'),
                    ],
                    const SizedBox(height: 18),
                    TextField(
                      controller: note,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 500,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Indicaciones para cocina (opcional)',
                        hintText: 'Alergias o ingredientes que quieras quitar',
                        counterText: '',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: 'Quitar uno',
                    onPressed: quantity > (inCart ? 0 : 1)
                        ? () => setState(() => quantity--)
                        : null,
                    icon: const Icon(Icons.remove),
                  ),
                  SizedBox(
                    width: 36,
                    child: Text(
                      '$quantity',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Agregar uno',
                    onPressed: quantity < 99
                        ? () => setState(() => quantity++)
                        : null,
                    icon: const Icon(Icons.add),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      onPressed: () => Navigator.pop<DishChoice>(context, (
                        quantity: quantity,
                        note: note.text.trim(),
                      )),
                      child: Text(
                        quantity == 0
                            ? 'Quitar del carrito'
                            : '${inCart ? 'Guardar' : 'Agregar'} · ${clp(price * quantity)}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ofrece el aviso cuando ya hay un pedido en camino.
class GuestReadyNotice extends StatefulWidget {
  const GuestReadyNotice({super.key, required this.api});

  final Api api;

  @override
  State<GuestReadyNotice> createState() => _GuestReadyNoticeState();
}

class _GuestReadyNoticeState extends State<GuestReadyNotice> {
  String? permission;
  bool busy = false;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    final value = await getNotificationPermission();
    if (mounted) setState(() => permission = value);
  }

  Future<void> enable() async {
    setState(() => busy = true);
    final ok = await setPushSubscription(widget.api, true);
    if (!mounted) return;
    setState(() {
      busy = false;
      failed = !ok;
    });
    await load();
  }

  @override
  Widget build(BuildContext context) {
    if (permission == null) return const SizedBox.shrink();
    final canAsk = permission == 'default' && !failed;
    final enabled = permission == 'granted' && !failed;
    return Card(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: ListTile(
        leading: Icon(
          enabled
              ? Icons.notifications_active_outlined
              : Icons.notifications_outlined,
        ),
        title: Text(
          canAsk
              ? '¿Te avisamos cuando esté listo?'
              : enabled
              ? 'Te avisaremos en este celular'
              : 'Deja esta página abierta',
        ),
        subtitle: canAsk
            ? const Text('Puedes usar otras apps mientras esperas.')
            : enabled
            ? null
            : const Text('Aquí verás cuando tu pedido esté listo.'),
        trailing: canAsk
            ? FilledButton(
                onPressed: busy ? null : enable,
                child: Text(busy ? 'Activando…' : 'Avisarme'),
              )
            : null,
      ),
    );
  }
}
