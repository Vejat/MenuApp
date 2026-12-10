import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_app/api.dart';
import 'package:menu_app/guest_cart_storage.dart';
import 'package:menu_app/main.dart';

const _summary = {'id': 'visita-1', 'status': 'open', 'subtotal': 0};

List<Map<String, dynamic>> _products() => [
  {
    'id': 1,
    'name': 'Agua mineral',
    'category': 'Bebidas sin alcohol',
    'price': 1800,
  },
  {
    'id': 2,
    'name': 'Pastel de choclo',
    'category': 'Platos principales',
    'price': 8500,
    'description': 'Gratinado al horno.',
  },
  for (var id = 10; id < 22; id++)
    {'id': id, 'name': 'Postre $id', 'category': 'Postres', 'price': 3000},
];

class _GuestApi extends Api {
  final orders = <Map<String, dynamic>>[];
  bool offline = false;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (path == '/guest/orders') {
      orders.add(body!);
      if (offline) throw TimeoutException('sin conexión');
      return {};
    }
    return {'products': _products(), 'summary': _summary};
  }

  @override
  Stream<Map<String, dynamic>> watchOrders(String path) =>
      Stream.value({'orders': <dynamic>[], 'summary': _summary});
}

Future<void> _open(
  WidgetTester tester,
  Api api, {
  Map<String, dynamic> summary = _summary,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: GuestCatalog(
        key: UniqueKey(),
        label: 'Mesa 1',
        initialProducts: _products(),
        initialSummary: summary,
        api: api,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => writeGuestCart(null));

  testWidgets('La carta sigue el orden de las secciones y salta a ellas', (
    tester,
  ) async {
    await _open(tester, _GuestApi());
    expect(
      tester.getTopLeft(find.text('Pastel de choclo')).dy,
      lessThan(tester.getTopLeft(find.text('Agua mineral')).dy),
    );
    expect(find.text('Gratinado al horno.'), findsOneWidget);
    await tester.drag(find.byType(ChoiceChip).first, const Offset(-400, 0));
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(find.text('Postre 10')).dy;
    await tester.tap(find.widgetWithText(ChoiceChip, 'Postres'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Postre 10')).dy, lessThan(before));
    final chip = find.widgetWithText(ChoiceChip, 'Postres');
    expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
    expect(
      tester.getTopLeft(find.text('Postre 10')).dy,
      greaterThan(tester.getBottomLeft(chip).dy),
    );
  });

  testWidgets('La ficha agrega cantidad e indicaciones y se conservan', (
    tester,
  ) async {
    final api = _GuestApi();
    await _open(tester, api);
    await tester.tap(find.text('Pastel de choclo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Agregar uno'));
    await tester.enterText(find.byType(TextField), 'Sin cebolla');
    await tester.pumpAndSettle();
    await tester.tap(find.text(r'Agregar · $17.000'));
    await tester.pumpAndSettle();
    expect(find.text('Ver carrito · 2'), findsOneWidget);

    await _open(tester, api);
    await tester.tap(find.text('Ver carrito · 2'));
    await tester.pumpAndSettle();
    expect(find.text('Indicación: Sin cebolla'), findsOneWidget);
    await tester.tap(find.text('Enviar pedido'));
    await tester.pumpAndSettle();
    expect(api.orders.single['lines'], [
      {'id': 2, 'quantity': 2, 'price': 8500, 'customerNotes': 'Sin cebolla'},
    ]);
    expect(readGuestCart(), isNull);
  });

  testWidgets('Un envío incierto se reintenta igual tras recargar', (
    tester,
  ) async {
    final api = _GuestApi()..offline = true;
    await _open(tester, api);
    await tester.tap(find.byTooltip('Agregar Pastel de choclo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ver carrito · 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar pedido'));
    await tester.pumpAndSettle();

    api.offline = false;
    await _open(tester, api);
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(api.orders, hasLength(2));
    expect(api.orders.last, api.orders.first);
    expect(readGuestCart(), isNull);
  });

  testWidgets('El carrito de otra visita no se recupera', (tester) async {
    final api = _GuestApi();
    await _open(tester, api);
    await tester.tap(find.byTooltip('Agregar Pastel de choclo'));
    await tester.pumpAndSettle();
    await _open(tester, api, summary: {..._summary, 'id': 'visita-2'});
    expect(find.textContaining('Ver carrito'), findsNothing);
    expect(readGuestCart(), isNull);
  });
}
