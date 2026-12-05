import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'night_theme.dart';
import 'products.dart';

enum CashierReport { sales, tables, kitchen, service, catalog, usage }

const _periodLabels = {
  'today': 'Hoy',
  'week': 'Esta semana',
  'month': 'Este mes',
  '30d': 'Últimos 30 días',
  '90d': 'Últimos 3 meses',
  '180d': 'Últimos 6 meses',
  '365d': 'Últimos 12 meses',
};

class CashierStatisticsMenu extends StatelessWidget {
  const CashierStatisticsMenu({super.key, required this.api});
  final Api api;

  static const _reports = [
    (
      CashierReport.sales,
      'Ventas',
      'Totales, comparaciones y evolución diaria',
      Icons.show_chart,
    ),
    (
      CashierReport.tables,
      'Mesas',
      'Venta total, visitas y promedio por mesa',
      Icons.table_restaurant_outlined,
    ),
    (
      CashierReport.kitchen,
      'Cocina y tiempos',
      'Preparación, pedidos listos y entrega',
      Icons.soup_kitchen_outlined,
    ),
    (
      CashierReport.service,
      'Servicio',
      'Llamados atendidos y tiempos de respuesta',
      Icons.support_agent,
    ),
    (
      CashierReport.catalog,
      'Productos',
      'Los platos más pedidos y sus ventas',
      Icons.restaurant_menu,
    ),
    (
      CashierReport.usage,
      'Uso de la aplicación',
      'Pedidos ingresados por clientes y personal',
      Icons.phone_iphone,
    ),
  ];

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SectionHeading('Estadísticas'),
      _CashierPeriodSnapshot(api: api),
      for (final report in _reports)
        Card(
          child: ListTile(
            leading: Icon(report.$4),
            title: Text(report.$2),
            subtitle: Text(report.$3),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) =>
                    CashierAnalyticsPage(api: api, report: report.$1),
              ),
            ),
          ),
        ),
    ],
  );
}

class _CashierPeriodSnapshot extends StatefulWidget {
  const _CashierPeriodSnapshot({required this.api});
  final Api api;

  @override
  State<_CashierPeriodSnapshot> createState() => _CashierPeriodSnapshotState();
}

class _CashierPeriodSnapshotState extends State<_CashierPeriodSnapshot> {
  Map<String, dynamic>? summary;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) setState(() => loading = true);
    try {
      final result = await widget.api.request(
        '/staff/cashier/analytics?period=month',
      );
      if (mounted)
        setState(() {
          summary = result['summary'] as Map<String, dynamic>;
          loading = false;
        });
    } catch (_) {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const LinearProgressIndicator();
    if (summary == null) {
      return const Card(
        child: ListTile(title: Text('No se pudieron cargar las ventas.')),
      );
    }
    return Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh),
            label: const Text('Actualizar'),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            SizedBox(
              width: 175,
              child: _SummaryTile(
                title: 'Hoy',
                amount: (summary!['todayTotal'] as num).toInt(),
                count: (summary!['todayCount'] as num).toInt(),
              ),
            ),
            SizedBox(
              width: 175,
              child: _SummaryTile(
                title: 'Esta semana',
                amount: (summary!['weekTotal'] as num).toInt(),
                count: (summary!['weekCount'] as num).toInt(),
              ),
            ),
            SizedBox(
              width: 175,
              child: _SummaryTile(
                title: 'Este mes',
                amount: (summary!['monthTotal'] as num).toInt(),
                count: (summary!['monthCount'] as num).toInt(),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.title,
    required this.amount,
    required this.count,
  });
  final String title;
  final int amount;
  final int count;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Text(clp(amount), style: Theme.of(context).textTheme.titleLarge),
          Text(
            '$count cuentas pagadas',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );
}

class CashierAnalyticsPage extends StatefulWidget {
  const CashierAnalyticsPage({
    super.key,
    required this.api,
    required this.report,
  });
  final Api api;
  final CashierReport report;

  @override
  State<CashierAnalyticsPage> createState() => _CashierAnalyticsPageState();
}

class _CashierAnalyticsPageState extends State<CashierAnalyticsPage> {
  String period = 'month';
  Map<String, dynamic>? data;
  String? error;
  bool loading = true;

  String get title => switch (widget.report) {
    CashierReport.sales => 'Ventas',
    CashierReport.tables => 'Estadísticas por mesa',
    CashierReport.kitchen => 'Cocina y tiempos',
    CashierReport.service => 'Servicio',
    CashierReport.catalog => 'Productos',
    CashierReport.usage => 'Uso de la aplicación',
  };

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await widget.api.request(
        '/staff/cashier/analytics?period=$period',
      );
      if (mounted)
        setState(() {
          data = result;
          loading = false;
        });
    } catch (failure) {
      if (mounted)
        setState(() {
          error = apiMessage(failure);
          loading = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: ScreenColumn(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            value: period,
            decoration: const InputDecoration(labelText: 'Periodo'),
            items: [
              for (final entry in _periodLabels.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: loading
                ? null
                : (value) {
                    if (value != null) {
                      period = value;
                      load();
                    }
                  },
          ),
          const SizedBox(height: 16),
          if (loading)
            const Center(child: CircularProgressIndicator())
          else if (error != null) ...[
            Text(error!),
            OutlinedButton(onPressed: load, child: const Text('Reintentar')),
          ] else if (data != null)
            ..._content(context),
        ],
      ),
    ),
  );

  List<Widget> _content(BuildContext context) => switch (widget.report) {
    CashierReport.sales => _sales(context),
    CashierReport.tables => _tables(),
    CashierReport.kitchen => _kitchen(),
    CashierReport.service => _service(),
    CashierReport.catalog => _catalog(),
    CashierReport.usage => _usage(),
  };

  Map<String, dynamic> get _summary => data!['summary'] as Map<String, dynamic>;
  int get _periodTotal =>
      ((data!['selectedSales'] as Map<String, dynamic>)['total'] as num)
          .toInt();
  int get _periodCount =>
      ((data!['selectedSales'] as Map<String, dynamic>)['count'] as num)
          .toInt();

  List<Widget> _sales(BuildContext context) => [
    _SummaryTile(
      title: _periodLabels[period]!,
      amount: _periodTotal,
      count: _periodCount,
    ),
    if (_periodCount > 0)
      _MetricCard(
        label: 'Promedio por cuenta',
        value: clp(_periodTotal ~/ _periodCount),
      ),
    if (period == 'week' || period == 'month')
      _ComparisonCard(
        title: period == 'week'
            ? 'Comparado con el mismo tramo de la semana anterior'
            : 'Comparado con el mismo tramo del mes anterior',
        current: _periodTotal,
        previous:
            (_summary[period == 'week'
                        ? 'previousWeekTotal'
                        : 'previousMonthTotal']
                    as num)
                .round(),
      ),
    SectionHeading(
      data!['trendUnit'] == 'month'
          ? 'Ventas por mes · ${_periodLabels[period]}'
          : 'Ventas diarias · últimos 30 días',
    ),
    _SalesChart(
      points: (data!['trend'] as List).cast<Map<String, dynamic>>(),
      monthly: data!['trendUnit'] == 'month',
    ),
    const SectionHeading('Medios de pago'),
    for (final method
        in (data!['methods'] as List).cast<Map<String, dynamic>>())
      _MetricCard(
        label: switch (method['method']) {
          'cash' => 'Efectivo',
          'card' => 'Tarjeta',
          'transfer' => 'Transferencia',
          _ => 'Otro',
        },
        value:
            '${clp((method['total'] as num).round())} · ${method['count']} cuentas',
      ),
    const Card(
      child: Padding(
        padding: EdgeInsets.all(14),
        child: Text(
          'Las ventas se contabilizan cuando la cuenta queda pagada. Las cuentas abiertas no se incluyen. En los filtros largos, el primer mes del gráfico puede ser parcial.',
        ),
      ),
    ),
  ];

  List<Widget> _tables() {
    final tables = (data!['tables'] as List).cast<Map<String, dynamic>>();
    return [
      if (tables.isEmpty)
        const Text('Todavía no hay ventas pagadas en este periodo.'),
      for (var i = 0; i < tables.length; i++)
        Card(
          child: ListTile(
            leading: CircleAvatar(child: Text('${i + 1}')),
            title: Text(tables[i]['label'] as String),
            subtitle: Text(
              '${tables[i]['visits']} visitas pagadas · promedio ${clp((tables[i]['average'] as num).round())}',
            ),
            trailing: Text(
              clp((tables[i]['total'] as num).round()),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        ),
    ];
  }

  List<Widget> _kitchen() {
    final kitchen = data!['kitchen'] as Map<String, dynamic>;
    final stockouts = data!['stockouts'] as Map<String, dynamic>;
    return [
      _MetricCard(
        label: 'Pedidos que llegaron a listo',
        value: '${kitchen['completed']}',
      ),
      _MetricCard(
        label: 'Promedio desde ingreso hasta listo',
        value: _duration((kitchen['avgTotalSeconds'] as num).toDouble()),
      ),
      _MetricCard(
        label: 'Desde que entra hasta que cocina inicia',
        value: _duration((kitchen['avgWaitSeconds'] as num).toDouble()),
      ),
      _MetricCard(
        label: 'Desde preparación hasta listo',
        value: _duration((kitchen['avgPreparationSeconds'] as num).toDouble()),
      ),
      _MetricCard(
        label: 'Desde listo hasta entrega en mesa',
        value: _duration((kitchen['avgDeliverySeconds'] as num).toDouble()),
      ),
      _MetricCard(
        label: 'Avisos de productos agotados',
        value: '${stockouts['reported']} · ${stockouts['pending']} pendientes',
      ),
      _MetricCard(
        label: 'Promedio para resolver agotados',
        value: _duration((stockouts['avgResolveSeconds'] as num).toDouble()),
      ),
      const Card(
        child: Padding(
          padding: EdgeInsets.all(14),
          child: Text(
            'Se cuentan pedidos del periodo con sus marcas de tiempo registradas; los registros antiguos sin hora real de cambio se excluyen. La entrega termina cuando el garzón marca el pedido como entregado.',
          ),
        ),
      ),
    ];
  }

  List<Widget> _service() {
    final service = data!['service'] as Map<String, dynamic>;
    final billTiming = data!['billTiming'] as Map<String, dynamic>;
    return [
      _MetricCard(label: 'Llamados atendidos', value: '${service['attended']}'),
      _MetricCard(
        label: 'Tiempo promedio para atender',
        value: _duration((service['avgResponseSeconds'] as num).toDouble()),
      ),
      _MetricCard(
        label: 'Llamados todavía pendientes',
        value: '${service['pending']}',
      ),
      _MetricCard(
        label: 'Desde que piden la cuenta hasta que pagan',
        value: _duration(
          (billTiming['avgBillToPaymentSeconds'] as num).toDouble(),
        ),
      ),
      _MetricCard(
        label: 'Desde que se abre la mesa hasta el pago',
        value: _duration((billTiming['avgVisitSeconds'] as num).toDouble()),
      ),
      const Card(
        child: Padding(
          padding: EdgeInsets.all(14),
          child: Text(
            'Los tiempos de cuenta empiezan a registrarse desde esta actualización. El tiempo de entrega termina cuando el garzón marca el pedido como entregado en mesa.',
          ),
        ),
      ),
    ];
  }

  List<Widget> _catalog() {
    final products = (data!['products'] as List).cast<Map<String, dynamic>>();
    return [
      if (products.isEmpty)
        const Text('Todavía no hay pedidos en este periodo.'),
      for (var i = 0; i < products.length; i++)
        Card(
          child: ListTile(
            leading: CircleAvatar(child: Text('${i + 1}')),
            title: Text(products[i]['name'] as String),
            subtitle: Text('${products[i]['quantity']} unidades pedidas'),
            trailing: Text(
              clp((products[i]['revenue'] as num).round()),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        ),
      const Card(
        child: Padding(
          padding: EdgeInsets.all(14),
          child: Text(
            'El monto por producto suma cantidad por precio guardado en cada pedido; no descuenta costos de ingredientes ni descuentos globales de la cuenta.',
          ),
        ),
      ),
    ];
  }

  List<Widget> _usage() {
    final usage = data!['usage'] as Map<String, dynamic>;
    final guests = (usage['guestOrders'] as num).toInt();
    final staff = (usage['staffOrders'] as num).toInt();
    final total = (usage['totalOrders'] as num).toInt();
    final guestPercent = total == 0 ? 0 : (guests * 100 / total).round();
    return [
      _MetricCard(
        label: 'Pedidos enviados desde teléfonos de clientes',
        value: '$guests ($guestPercent%)',
      ),
      _MetricCard(label: 'Pedidos ingresados por personal', value: '$staff'),
      _MetricCard(label: 'Pedidos totales', value: '$total'),
      const Card(
        child: Padding(
          padding: EdgeInsets.all(14),
          child: Text(
            'Esta vista mide el origen de los pedidos. El sistema todavía no registra fallos de la app ni tiempos de carga.',
          ),
        ),
      ),
    ];
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      title: Text(label),
      trailing: Text(value, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

class _ComparisonCard extends StatelessWidget {
  const _ComparisonCard({
    required this.title,
    required this.current,
    required this.previous,
  });
  final String title;
  final int current;
  final int previous;

  @override
  Widget build(BuildContext context) {
    final difference = current - previous;
    final percentage = previous == 0
        ? null
        : (difference * 100 / previous).round();
    final text = percentage == null
        ? 'Periodo anterior: ${clp(previous)}'
        : '${difference >= 0 ? '+' : '−'}${clp(difference.abs())} (${percentage >= 0 ? '+' : ''}$percentage%)';
    return _MetricCard(label: title, value: text);
  }
}

String _duration(double seconds) {
  if (seconds <= 0) return 'Sin datos';
  final minutes = seconds.round() ~/ 60;
  if (minutes < 1) return '${seconds.round()} s';
  return '${minutes} min ${seconds.round() % 60} s';
}

class _SalesChart extends StatelessWidget {
  const _SalesChart({required this.points, required this.monthly});
  final List<Map<String, dynamic>> points;
  final bool monthly;

  @override
  Widget build(BuildContext context) {
    final maximum = points.fold<double>(
      1,
      (value, point) =>
          math.max(value, (point['total'] as num).toDouble()).toDouble(),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 20, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 170,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final point in points)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1.2),
                        child: Tooltip(
                          message:
                              '${point['day']}: ${clp((point['total'] as num).round())}',
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.primary,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(3),
                              ),
                            ),
                            child: SizedBox(
                              height: math
                                  .max(
                                    3,
                                    145 *
                                        (point['total'] as num).toDouble() /
                                        maximum,
                                  )
                                  .toDouble(),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(monthly ? 'Mes más antiguo' : 'Hace 30 días'),
                Text(monthly ? 'Mes actual' : 'Hoy'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
