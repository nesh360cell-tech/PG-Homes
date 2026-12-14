import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:fl_chart/fl_chart.dart' as fl;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/theme/app_colors.dart';
import '../../core/network/dio_provider.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'api_records_section.dart';
import 'owner_admin_api.dart';

class ReportsSection extends ConsumerStatefulWidget {
  const ReportsSection({
    required this.propertyId,
    required this.dashboard,
    required this.totalProperties,
    super.key,
  });

  final String? propertyId;
  final bool dashboard;
  final int totalProperties;

  @override
  ConsumerState<ReportsSection> createState() => _ReportsSectionState();
}

class _ReportsSectionState extends ConsumerState<ReportsSection> {
  late DateTimeRange _dateRange;
  Future<_ReportData>? _future;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _dateRange = DateTimeRange(
      start: DateTime(today.year, today.month),
      end: DateTime(today.year, today.month, today.day),
    );
    if (widget.dashboard) _future = _load();
  }

  @override
  void didUpdateWidget(covariant ReportsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId && widget.dashboard) {
      _future = _load();
    }
  }

  Future<_ReportData> _load() async {
    final api = OwnerAdminApi(ref.read(dioProvider));
    final query = <String, Object?>{'propertyId': widget.propertyId};
    if (widget.dashboard) {
      query['from'] = _apiDate(_dateRange.start);
      query['to'] = _apiDate(_dateRange.end);
    }
    final results = await Future.wait([
      api.getData('/reports/occupancy', query: query),
      api.getData('/reports/collections', query: query),
    ]);
    return _ReportData(occupancy: results[0], collections: results[1]);
  }

  Future<void> _selectDateRange() async {
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDateRange: _dateRange,
    );
    if (!mounted || selected == null) return;
    setState(() {
      _dateRange = selected;
      _future = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.dashboard) {
      return ReportsWorkspaceSection(propertyId: widget.propertyId);
    }
    return FutureBuilder<_ReportData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LoadingState(message: 'Loading reports…');
        }
        if (snapshot.hasError) {
          return ErrorState(
            message: friendlyErrorMessage(snapshot.error!),
            onRetry: () {
              setState(() {
                _future = _load();
              });
            },
          );
        }
        final result = snapshot.requireData;
        if (widget.dashboard) {
          return _DashboardOverview(
            data: result,
            totalProperties: widget.totalProperties,
            dateRangeLabel: _dateRangeLabel(_dateRange),
            onSelectDateRange: _selectDateRange,
          );
        }
        return _reportTables(context, result);
      },
    );
  }

  Widget _reportTables(BuildContext context, _ReportData data) {
    if (data.occupancy.isEmpty && data.collections.isEmpty) {
      return const EmptyState(message: 'No report data is available yet.');
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Reports', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        _ReportTables(data: data),
      ],
    );
  }
}

String _apiDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String _dateRangeLabel(DateTimeRange range) =>
    '${_shortDate(range.start)} – ${_shortDate(range.end)}';

String _shortDate(DateTime date) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[date.month - 1]} ${date.day.toString().padLeft(2, '0')}, ${date.year}';
}

class OccupancyReportSection extends StatelessWidget {
  const OccupancyReportSection({required this.propertyId, super.key});

  final String propertyId;

  @override
  Widget build(BuildContext context) => ApiRecordsSection(
    title: 'Occupancy',
    path: '/reports/occupancy',
    paginated: false,
    query: {'propertyId': propertyId},
    columns: const [
      (key: 'propertyName', label: 'Property'),
      (key: 'totalBeds', label: 'Total beds'),
      (key: 'occupiedBeds', label: 'Occupied'),
      (key: 'vacantBeds', label: 'Vacant'),
      (key: 'occupancyPercent', label: 'Occupancy %'),
    ],
  );
}

class CollectionsReportSection extends StatelessWidget {
  const CollectionsReportSection({required this.propertyId, super.key});

  final String propertyId;

  @override
  Widget build(BuildContext context) => ApiRecordsSection(
    title: 'Collections',
    path: '/reports/collections',
    paginated: false,
    query: {'propertyId': propertyId},
    columns: const [
      (key: 'propertyName', label: 'Property'),
      (key: 'paidPaise', label: 'Collected'),
      (key: 'pendingPaise', label: 'Pending'),
      (key: 'overduePaise', label: 'Overdue'),
      (key: 'paidInvoiceCount', label: 'Paid invoices'),
    ],
  );
}

class _ReportData {
  const _ReportData({required this.occupancy, required this.collections});

  final List<ApiRecord> occupancy;
  final List<ApiRecord> collections;
}

class _DashboardOverview extends StatelessWidget {
  const _DashboardOverview({
    required this.data,
    required this.totalProperties,
    required this.dateRangeLabel,
    required this.onSelectDateRange,
  });

  final _ReportData data;
  final int totalProperties;
  final String dateRangeLabel;
  final VoidCallback onSelectDateRange;

  @override
  Widget build(BuildContext context) {
    final totalBeds = data.occupancy.fold<int>(
      0,
      (total, row) => total + _intValue(row['totalBeds']),
    );
    final occupiedBeds = data.occupancy.fold<int>(
      0,
      (total, row) => total + _intValue(row['occupiedBeds']),
    );
    final activeTenants = data.occupancy.fold<int>(
      0,
      (total, row) => total + _intValue(row['activeTenants']),
    );
    final vacantBeds = data.occupancy.fold<int>(
      0,
      (total, row) => total + _intValue(row['vacantBeds']),
    );
    final collected = data.collections.fold<BigInt>(
      BigInt.zero,
      (total, row) => total + _bigIntValue(row['paidPaise']),
    );
    final pending = data.collections.fold<BigInt>(
      BigInt.zero,
      (total, row) => total + _bigIntValue(row['pendingPaise']),
    );
    final overdue = data.collections.fold<BigInt>(
      BigInt.zero,
      (total, row) => total + _bigIntValue(row['overduePaise']),
    );
    if (data.occupancy.isEmpty && data.collections.isEmpty) {
      return const EmptyState(message: 'No report data is available yet.');
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 980 ? 4 : 2;
        final metricWidth = (width - (columns - 1) * 12) / columns;
        final sideBySide = width >= 760;
        final panelWidth = sideBySide ? (width - 16) / 2 : width;
        final breakdownSideBySide = width >= 920;
        final breakdownWidth = breakdownSideBySide
            ? (width - 16) * 0.62
            : width;
        final trendWidth = breakdownSideBySide
            ? width - breakdownWidth - 16
            : width;
        return ListView(
          padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
          children: [
            PageHeader(
              title: 'Portfolio overview',
              subtitle: 'Live occupancy and collection totals for the selected scope.',
              trailing: OutlinedButton.icon(
                onPressed: onSelectDateRange,
                icon: const Icon(Icons.calendar_today_outlined, size: 18),
                label: Text(dateRangeLabel),
              ),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                KpiCard(
                  width: metricWidth,
                  label: 'Properties',
                  value: '$totalProperties',
                  icon: Icons.apartment_rounded,
                  tint: AppColors.kpiPurple,
                  iconColor: AppColors.kpiPurpleIcon,
                ),
                KpiCard(
                  width: metricWidth,
                  label: 'Active tenants',
                  value: '$activeTenants',
                  icon: Icons.people_alt_rounded,
                  tint: AppColors.kpiBlue,
                  iconColor: AppColors.kpiBlueIcon,
                ),
                KpiCard(
                  width: metricWidth,
                  label: 'Rent collected',
                  value: _formatRupees(collected),
                  icon: Icons.trending_up_rounded,
                  tint: AppColors.kpiGreen,
                  iconColor: AppColors.kpiGreenIcon,
                ),
                KpiCard(
                  width: metricWidth,
                  label: 'Vacant beds',
                  value: '$vacantBeds',
                  icon: Icons.bed_outlined,
                  tint: AppColors.kpiOrange,
                  iconColor: AppColors.kpiOrangeIcon,
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (sideBySide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: panelWidth,
                    child: DashboardPanel(
                      title: 'Collections snapshot',
                      subtitle: 'For the selected date range',
                      child: _CollectionsSnapshot(
                        collected: collected,
                        pending: pending,
                        overdue: overdue,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(
                    width: panelWidth,
                    child: DashboardPanel(
                      title: 'Occupancy status',
                      subtitle: 'Beds in the selected property scope',
                      child: _OccupancySnapshot(
                        occupied: occupiedBeds,
                        vacant: vacantBeds,
                        total: totalBeds,
                      ),
                    ),
                  ),
                ],
              )
            else ...[
              DashboardPanel(
                title: 'Collections snapshot',
                subtitle: 'For the selected date range',
                child: _CollectionsSnapshot(
                  collected: collected,
                  pending: pending,
                  overdue: overdue,
                ),
              ),
              const SizedBox(height: 16),
              DashboardPanel(
                title: 'Occupancy status',
                subtitle: 'Beds in the selected property scope',
                child: _OccupancySnapshot(
                  occupied: occupiedBeds,
                  vacant: vacantBeds,
                  total: totalBeds,
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (breakdownSideBySide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: breakdownWidth,
                    child: _PropertyBreakdown(data: data),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(
                    width: trendWidth,
                    child: _MonthlyCollectionTrend(
                      entries: _monthlyTrendEntries(data.collections),
                    ),
                  ),
                ],
              )
            else ...[
              _PropertyBreakdown(data: data),
              const SizedBox(height: 16),
              _MonthlyCollectionTrend(
                entries: _monthlyTrendEntries(data.collections),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _ReportTables extends StatelessWidget {
  const _ReportTables({required this.data});

  final _ReportData data;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Occupancy', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      if (data.occupancy.isEmpty)
        const Text('No occupancy data.')
      else
        _ReportTable(
          rows: data.occupancy,
          columns: const [
            (key: 'propertyName', label: 'Property'),
            (key: 'totalBeds', label: 'Total beds'),
            (key: 'occupiedBeds', label: 'Occupied'),
            (key: 'vacantBeds', label: 'Vacant'),
            (key: 'occupancyPercent', label: 'Occupancy %'),
          ],
        ),
      const SizedBox(height: 24),
      Text('Collections', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      if (data.collections.isEmpty)
        const Text('No collections data.')
      else
        _ReportTable(
          rows: data.collections,
          columns: const [
            (key: 'propertyName', label: 'Property'),
            (key: 'paidPaise', label: 'Collected'),
            (key: 'pendingPaise', label: 'Pending'),
            (key: 'overduePaise', label: 'Overdue'),
            (key: 'paidInvoiceCount', label: 'Paid invoices'),
          ],
        ),
    ],
  );
}

class _ReportTable extends StatelessWidget {
  const _ReportTable({required this.rows, required this.columns});

  final List<ApiRecord> rows;
  final List<({String key, String label})> columns;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: DataTable(
      columns: [
        for (final column in columns) DataColumn(label: Text(column.label)),
      ],
      rows: [
        for (final row in rows)
          DataRow(
            cells: [
              for (final column in columns)
                DataCell(Text(_reportCell(column.key, row[column.key]))),
            ],
          ),
      ],
    ),
  );
}

class _CollectionsSnapshot extends StatelessWidget {
  const _CollectionsSnapshot({
    required this.collected,
    required this.pending,
    required this.overdue,
  });

  final BigInt collected;
  final BigInt pending;
  final BigInt overdue;

  @override
  Widget build(BuildContext context) {
    final total = collected + pending + overdue;
    return Column(
      children: [
        ProgressBar(
          label: 'Collected',
          amount: _formatRupees(collected),
          fraction: _share(collected, total),
          percent: _sharePercent(collected, total),
          color: AppColors.collected,
        ),
        const SizedBox(height: 17),
        ProgressBar(
          label: 'Pending',
          amount: _formatRupees(pending),
          fraction: _share(pending, total),
          percent: _sharePercent(pending, total),
          color: AppColors.pending,
        ),
        const SizedBox(height: 17),
        ProgressBar(
          label: 'Overdue',
          amount: _formatRupees(overdue),
          fraction: _share(overdue, total),
          percent: _sharePercent(overdue, total),
          color: AppColors.overdue,
        ),
      ],
    );
  }
}

class _OccupancySnapshot extends StatelessWidget {
  const _OccupancySnapshot({
    required this.occupied,
    required this.vacant,
    required this.total,
  });

  final int occupied;
  final int vacant;
  final int total;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final chartSize = constraints.maxWidth < 340 ? 126.0 : 144.0;
      return Row(
        children: [
          SizedBox(
            width: chartSize,
            height: chartSize,
            child: DonutChart(
              occupied: occupied,
              vacant: vacant,
              total: total,
              size: chartSize,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _OccupancyLegend(
                  label: 'Occupied',
                  count: occupied,
                  color: AppColors.error,
                ),
                const SizedBox(height: 12),
                _OccupancyLegend(
                  label: 'Vacant',
                  count: vacant,
                  color: AppColors.chartPurpleStart,
                ),
                const SizedBox(height: 12),
                Text(
                  '$total beds total',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: AppColors.secondaryText),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

class _MonthlyCollectionTrend extends StatelessWidget {
  const _MonthlyCollectionTrend({required this.entries});

  final List<DashboardBarEntry> entries;

  @override
  Widget build(BuildContext context) => DashboardPanel(
    title: 'Monthly collection trend',
    subtitle: 'Last six months',
    child: entries.isEmpty
        ? const EmptyState(message: 'No monthly collection data is available.')
        : BarChart(entries: entries),
  );
}

enum _BreakdownMode {
  occupancy('Occupancy'),
  collections('Collections'),
  beds('Beds');

  const _BreakdownMode(this.label);

  final String label;
}

class _PropertyBreakdown extends StatefulWidget {
  const _PropertyBreakdown({required this.data});

  final _ReportData data;

  @override
  State<_PropertyBreakdown> createState() => _PropertyBreakdownState();
}

class _PropertyBreakdownState extends State<_PropertyBreakdown> {
  _BreakdownMode _mode = _BreakdownMode.occupancy;

  @override
  Widget build(BuildContext context) => DashboardPanel(
    title: 'Property breakdown',
    subtitle: 'Figures returned by the reports API',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mode in _BreakdownMode.values)
              ChoiceChip(
                label: Text(mode.label),
                selected: mode == _mode,
                selectedColor: AppColors.primary,
                labelStyle: TextStyle(
                  color: mode == _mode ? Colors.white : AppColors.text,
                  fontWeight: FontWeight.w600,
                ),
                onSelected: (_) => setState(() => _mode = mode),
              ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final table = _tableData();
            if (table.rows.isEmpty) {
              return const EmptyState(
                message: 'No property data is available for this view.',
              );
            }
            if (constraints.maxWidth < 620) {
              return Column(
                children: [
                  for (final row in table.rows)
                    _CompactPropertyRow(
                      name: row.first,
                      labels: table.headers.skip(1).toList(growable: false),
                      values: row.skip(1).toList(growable: false),
                    ),
                ],
              );
            }
            return LavenderDataTable(headers: table.headers, rows: table.rows);
          },
        ),
      ],
    ),
  );

  ({List<String> headers, List<List<String>> rows}) _tableData() {
    switch (_mode) {
      case _BreakdownMode.occupancy:
        return (
          headers: const [
            'Property',
            'Total beds',
            'Occupied',
            'Vacant',
            'Occupancy %',
          ],
          rows: [
            for (final row in widget.data.occupancy)
              [
                row['propertyName']?.toString() ?? '—',
                _reportCell('totalBeds', row['totalBeds']),
                _reportCell('occupiedBeds', row['occupiedBeds']),
                _reportCell('vacantBeds', row['vacantBeds']),
                _reportCell('occupancyPercent', row['occupancyPercent']),
              ],
          ],
        );
      case _BreakdownMode.collections:
        return (
          headers: const ['Property', 'Collected', 'Pending', 'Overdue'],
          rows: [
            for (final row in widget.data.collections)
              [
                row['propertyName']?.toString() ?? '—',
                _reportCell('paidPaise', row['paidPaise']),
                _reportCell('pendingPaise', row['pendingPaise']),
                _reportCell('overduePaise', row['overduePaise']),
              ],
          ],
        );
      case _BreakdownMode.beds:
        return (
          headers: const [
            'Property',
            'Total beds',
            'Occupied beds',
            'Vacant beds',
          ],
          rows: [
            for (final row in widget.data.occupancy)
              [
                row['propertyName']?.toString() ?? '—',
                _reportCell('totalBeds', row['totalBeds']),
                _reportCell('occupiedBeds', row['occupiedBeds']),
                _reportCell('vacantBeds', row['vacantBeds']),
              ],
          ],
        );
    }
  }
}

class _CompactPropertyRow extends StatelessWidget {
  const _CompactPropertyRow({
    required this.name,
    required this.labels,
    required this.values,
  });

  final String name;
  final List<String> labels;
  final List<String> values;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: AppColors.text, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [
            for (var index = 0; index < labels.length; index++)
              SizedBox(
                width: 110,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      labels[index],
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: AppColors.secondaryText),
                    ),
                    Text(
                      values[index],
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

List<DashboardBarEntry> _monthlyTrendEntries(List<ApiRecord> collections) {
  final totals = <String, BigInt>{};
  for (final collection in collections) {
    final monthlyCollections = collection['monthlyCollections'];
    if (monthlyCollections is! List) continue;
    for (final monthRecord in monthlyCollections) {
      if (monthRecord is! Map) continue;
      final month = monthRecord['month']?.toString();
      if (month == null || !RegExp(r'^\d{4}-\d{2}$').hasMatch(month)) continue;
      totals.update(
        month,
        (value) => value + _bigIntValue(monthRecord['paidPaise']),
        ifAbsent: () => _bigIntValue(monthRecord['paidPaise']),
      );
    }
  }
  final months = totals.keys.toList()..sort();
  return [
    for (final month in months)
      DashboardBarEntry(
        label: _monthLabel(month),
        value: totals[month]!.toDouble() / 100,
      ),
  ];
}

String _monthLabel(String value) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final month = int.tryParse(value.substring(5));
  if (month == null || month < 1 || month > 12) return value;
  return months[month - 1];
}

class _OccupancyLegend extends StatelessWidget {
  const _OccupancyLegend({
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          label,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: AppColors.secondaryText),
        ),
      ),
      Text(
        '$count',
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
    ],
  );
}

double _share(BigInt value, BigInt total) {
  if (total <= BigInt.zero) return 0;
  return (value.toDouble() / total.toDouble()).clamp(0.0, 1.0);
}

int _sharePercent(BigInt value, BigInt total) {
  if (total <= BigInt.zero) return 0;
  final rounded = (value * BigInt.from(100) + total ~/ BigInt.from(2)) ~/ total;
  return rounded.toInt().clamp(0, 100);
}

class ReportsWorkspaceSection extends ConsumerStatefulWidget {
  const ReportsWorkspaceSection({required this.propertyId, super.key});

  final String? propertyId;

  @override
  ConsumerState<ReportsWorkspaceSection> createState() =>
      _ReportsWorkspaceSectionState();
}

class _ReportsWorkspaceSectionState
    extends ConsumerState<ReportsWorkspaceSection> {
  late DateTimeRange _dateRange;
  late Future<_ReportsWorkspaceData> _future;
  late String? _propertyId;
  String _propertyType = 'ALL';
  int _tab = 0;
  bool _showAllRuns = false;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _dateRange = DateTimeRange(
      start: DateTime(today.year, today.month),
      end: DateTime(today.year, today.month, today.day),
    );
    _propertyId = widget.propertyId;
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant ReportsWorkspaceSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId) {
      _propertyId = widget.propertyId;
      _future = _load();
    }
  }

  Map<String, Object?> get _query => {
    'from': _apiDate(_dateRange.start),
    'to': _apiDate(_dateRange.end),
    'propertyId': _propertyId,
    'propertyType': _propertyType == 'ALL' ? null : _propertyType,
  };

  Future<_ReportsWorkspaceData> _load() async {
    final api = OwnerAdminApi(ref.read(dioProvider));
    final query = _query;
    final runQuery = <String, Object?>{
      'propertyId': _propertyId,
      'page': 1,
      'limit': _showAllRuns ? 100 : 5,
    };
    final results = await Future.wait<Object>([
      api.getData('/reports/occupancy', query: query),
      api.getData('/reports/collections', query: query),
      api.getPage('/reports/runs', query: runQuery),
      api.getAllPages('/properties', limit: 100),
    ]);
    return _ReportsWorkspaceData(
      occupancy: results[0] as List<ApiRecord>,
      collections: results[1] as List<ApiRecord>,
      runs: (results[2] as ApiPage).data,
      totalRuns: (results[2] as ApiPage).total,
      properties: results[3] as List<ApiRecord>,
    );
  }

  void _applyFilters() {
    setState(() {
      _future = _load();
    });
  }

  Future<void> _selectDateRange() async {
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDateRange: _dateRange,
    );
    if (!mounted || selected == null) return;
    setState(() {
      _dateRange = selected;
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_ReportsWorkspaceData>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LoadingState(message: 'Loading reports…');
      }
      if (snapshot.hasError) {
        return ErrorState(
          message: friendlyErrorMessage(snapshot.error!),
          onRetry: _applyFilters,
        );
      }
      return _buildWorkspace(snapshot.requireData);
    },
  );

  Widget _buildWorkspace(_ReportsWorkspaceData data) {
    final canExport = _canExportCurrentScope();
    final totalBeds = _sumInt(data.occupancy, 'totalBeds');
    final occupiedBeds = _sumInt(data.occupancy, 'occupiedBeds');
    final activeTenants = _sumInt(data.occupancy, 'activeTenants');
    final previousTenants = _sumInt(data.occupancy, 'previousActiveTenants');
    final collected = _sumBigInt(data.collections, 'paidPaise');
    final previousCollected = _sumBigInt(data.collections, 'previousPaidPaise');
    final dues =
        _sumBigInt(data.collections, 'pendingPaise') +
        _sumBigInt(data.collections, 'overduePaise');
    final previousDues =
        _sumBigInt(data.collections, 'previousPendingPaise') +
        _sumBigInt(data.collections, 'previousOverduePaise');
    final occupancyPercent = totalBeds == 0
        ? 0.0
        : occupiedBeds * 100 / totalBeds;
    final previousOccupied = data.occupancy.fold<double>(
      0,
      (total, row) =>
          total +
          _doubleValue(row['previousOccupancyPercent']) *
              _intValue(row['totalBeds']) /
              100,
    );
    final previousOccupancy = totalBeds == 0
        ? 0.0
        : previousOccupied * 100 / totalBeds;
    final invoiced = _sumBigInt(data.collections, 'invoicedPaise');
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 980 ? 4 : 2;
        final metricWidth = (width - (columns - 1) * 12) / columns;
        final tabs = _ReportWorkspaceTab.values;
        final chartWidth = width >= 1080
            ? (width - 24) / 3
            : width >= 700
            ? (width - 12) / 2
            : width;
        return ListView(
          padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
          children: [
            PageHeader(
              title: 'Reports',
              subtitle: 'View insights, generate reports and export data.',
              trailing: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  if (canExport)
                    FilledButton.icon(
                      onPressed: () => _showGenerateDialog(),
                      icon: const Icon(Icons.description_outlined, size: 18),
                      label: const Text('Generate Report'),
                    ),
                  if (canExport)
                    OutlinedButton.icon(
                      onPressed: () => _exportCurrent(),
                      icon: const Icon(Icons.download_outlined, size: 18),
                      label: const Text('Export'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _ReportMetricCard(
                  width: metricWidth,
                  label: 'Occupancy Rate',
                  value: '${occupancyPercent.toStringAsFixed(0)}%',
                  previousValue: previousOccupancy,
                  icon: Icons.bed_outlined,
                  tint: AppColors.kpiPurple,
                  iconColor: AppColors.kpiPurpleIcon,
                ),
                _ReportMetricCard(
                  width: metricWidth,
                  label: 'Total Tenants',
                  value: '$activeTenants',
                  previousValue: previousTenants.toDouble(),
                  icon: Icons.people_alt_outlined,
                  tint: AppColors.kpiBlue,
                  iconColor: AppColors.kpiBlueIcon,
                ),
                _ReportMetricCard(
                  width: metricWidth,
                  label: 'Total Collections',
                  value: _formatRupees(collected),
                  previousValue: previousCollected.toDouble() / 100,
                  currentNumericValue: collected.toDouble() / 100,
                  icon: Icons.currency_rupee,
                  tint: AppColors.kpiGreen,
                  iconColor: AppColors.kpiGreenIcon,
                ),
                _ReportMetricCard(
                  width: metricWidth,
                  label: 'Pending Dues',
                  value: _formatRupees(dues),
                  previousValue: previousDues.toDouble() / 100,
                  currentNumericValue: dues.toDouble() / 100,
                  isLowerBetter: true,
                  icon: Icons.receipt_long_outlined,
                  tint: AppColors.kpiOrange,
                  iconColor: AppColors.kpiOrangeIcon,
                ),
              ],
            ),
            const SizedBox(height: 16),
            _buildTabs(tabs),
            const SizedBox(height: 12),
            _buildFilters(data.properties),
            const SizedBox(height: 14),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: _buildTabPanels(
                data,
                chartWidth,
                totalBeds,
                occupiedBeds,
                invoiced,
              ),
            ),
            if (_tab == 0 || _tab == 5) ...[
              const SizedBox(height: 16),
              _recentReports(data),
            ],
          ],
        );
      },
    );
  }

  Widget _buildTabs(List<_ReportWorkspaceTab> tabs) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (var index = 0; index < tabs.length; index++) ...[
          if (index > 0) const SizedBox(width: 8),
          ChoiceChip(
            label: Text(tabs[index].label),
            selected: _tab == index,
            selectedColor: AppColors.primary,
            labelStyle: TextStyle(
              color: _tab == index ? Colors.white : AppColors.text,
              fontWeight: FontWeight.w600,
            ),
            onSelected: (_) => setState(() => _tab = index),
          ),
        ],
      ],
    ),
  );

  Widget _buildFilters(List<ApiRecord> properties) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 600;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            onPressed: _selectDateRange,
            icon: const Icon(Icons.calendar_today_outlined, size: 17),
            label: Text(
              _dateRangeLabel(_dateRange),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(
            width: compact ? (constraints.maxWidth - 8) / 2 : 180,
            child: DropdownButtonFormField<String>(
              initialValue: _propertyId ?? 'ALL',
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Property',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: [
                const DropdownMenuItem(
                  value: 'ALL',
                  child: Text('All Properties'),
                ),
                for (final property in properties)
                  DropdownMenuItem(
                    value: property['id']?.toString() ?? '',
                    child: Text(
                      property['name']?.toString() ?? 'Property',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => setState(() {
                _propertyId = value == 'ALL' ? null : value;
              }),
            ),
          ),
          SizedBox(
            width: compact ? (constraints.maxWidth - 8) / 2 : 180,
            child: DropdownButtonFormField<String>(
              initialValue: _propertyType,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Property Type',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(
                  value: 'ALL',
                  child: Text('All Property Types'),
                ),
                DropdownMenuItem(value: 'WOMENS_PG', child: Text('Women’s PG')),
                DropdownMenuItem(value: 'MENS_PG', child: Text('Men’s PG')),
                DropdownMenuItem(value: 'FAMILY_PG', child: Text('Family PG')),
              ],
              onChanged: (value) => setState(() {
                _propertyType = value ?? 'ALL';
              }),
            ),
          ),
          FilledButton(onPressed: _applyFilters, child: const Text('Apply')),
        ],
      );
    },
  );

  List<Widget> _buildTabPanels(
    _ReportsWorkspaceData data,
    double chartWidth,
    int totalBeds,
    int occupiedBeds,
    BigInt invoiced,
  ) {
    final occupancyEntries = _occupancyEntries(data.occupancy);
    final revenueEntries = _revenueEntries(data.collections);
    final panels = <Widget>[];
    switch (_tab) {
      case 0:
        panels.addAll([
          SizedBox(
            width: chartWidth,
            child: _OccupancyTrendPanel(entries: occupancyEntries),
          ),
          SizedBox(
            width: chartWidth,
            child: _RevenueCollectionPanel(entries: revenueEntries),
          ),
          SizedBox(
            width: chartWidth,
            child: _BedOccupancyPanel(
              totalBeds: totalBeds,
              occupiedBeds: occupiedBeds,
            ),
          ),
        ]);
        break;
      case 1:
        panels.addAll([
          SizedBox(
            width: chartWidth,
            child: _OccupancyTrendPanel(entries: occupancyEntries),
          ),
          SizedBox(
            width: chartWidth,
            child: _BedOccupancyPanel(
              totalBeds: totalBeds,
              occupiedBeds: occupiedBeds,
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: _propertyDataTable(data.occupancy, 'tenants'),
          ),
        ]);
        break;
      case 2:
        panels.addAll([
          SizedBox(
            width: chartWidth,
            child: _RevenueCollectionPanel(entries: revenueEntries),
          ),
          SizedBox(
            width: chartWidth,
            child: _FinancialSummaryPanel(
              invoiced: invoiced,
              collected: _sumBigInt(data.collections, 'paidPaise'),
              pending: _sumBigInt(data.collections, 'pendingPaise'),
              overdue: _sumBigInt(data.collections, 'overduePaise'),
            ),
          ),
        ]);
        break;
      case 3:
        panels.add(
          SizedBox(
            width: double.infinity,
            child: _propertyDataTable(data.occupancy, 'tenants'),
          ),
        );
        break;
      case 4:
        panels.add(
          SizedBox(
            width: double.infinity,
            child: _propertyPerformanceTable(data),
          ),
        );
        break;
      case 5:
        panels.add(
          SizedBox(
            width: double.infinity,
            child: _propertyPerformanceTable(data),
          ),
        );
        break;
    }
    return panels;
  }

  Widget _propertyDataTable(List<ApiRecord> rows, String metric) =>
      DashboardPanel(
        title: metric == 'tenants'
            ? 'Active tenants by property'
            : 'Property report',
        subtitle: 'Values reflect the selected date and property scope.',
        child: rows.isEmpty
            ? const EmptyState(message: 'No tenant data is available.')
            : _responsiveReportTable(
                context,
                headers: const ['Property', 'Property Type', 'Active Tenants'],
                rows: [
                  for (final row in rows)
                    [
                      row['propertyName']?.toString() ?? '—',
                      _propertyTypeLabel(row['propertyType']),
                      '${_intValue(row['activeTenants'])}',
                    ],
                ],
              ),
      );

  Widget _propertyPerformanceTable(_ReportsWorkspaceData data) {
    final financial = {
      for (final row in data.collections) row['propertyId']?.toString(): row,
    };
    return DashboardPanel(
      title: 'Property Performance',
      subtitle: 'Occupancy and financial totals from the selected records.',
      child: data.occupancy.isEmpty
          ? const EmptyState(
              message: 'No property performance data is available.',
            )
          : _responsiveReportTable(
              context,
              headers: const [
                'Property',
                'Occupancy',
                'Tenants',
                'Invoiced',
                'Collected',
                'Pending',
              ],
              rows: [
                for (final row in data.occupancy)
                  [
                    row['propertyName']?.toString() ?? '—',
                    '${_intValue(row['occupancyPercent'])}%',
                    '${_intValue(row['activeTenants'])}',
                    _formatRupees(
                      _bigIntValue(
                        financial[row['propertyId']
                            ?.toString()]?['invoicedPaise'],
                      ),
                    ),
                    _formatRupees(
                      _bigIntValue(
                        financial[row['propertyId']?.toString()]?['paidPaise'],
                      ),
                    ),
                    _formatRupees(
                      _bigIntValue(
                        financial[row['propertyId']
                            ?.toString()]?['pendingPaise'],
                      ),
                    ),
                  ],
              ],
            ),
    );
  }

  Widget _recentReports(_ReportsWorkspaceData data) => DashboardPanel(
    title: 'Recent Reports',
    subtitle: 'Reports generated for your authorized property scope.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (data.runs.isEmpty)
          const EmptyState(message: 'No reports have been generated yet.')
        else
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 700) {
                return Column(
                  children: [
                    for (final run in data.runs)
                      _ReportRunCard(
                        run: run,
                        downloadPropertyId:
                            _mapValue(run['property'])['id']?.toString() ??
                            _propertyId,
                        onView: () => _viewRun(run),
                        onDownload: () => _downloadRun(run),
                      ),
                  ],
                );
              }
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowColor: const WidgetStatePropertyAll(
                    AppColors.tableHeader,
                  ),
                  columns: const [
                    DataColumn(label: Text('Report Name')),
                    DataColumn(label: Text('Type')),
                    DataColumn(label: Text('Property')),
                    DataColumn(label: Text('Period')),
                    DataColumn(label: Text('Generated On')),
                    DataColumn(label: Text('Generated By')),
                    DataColumn(label: Text('Actions')),
                  ],
                  rows: [
                    for (final run in data.runs)
                      DataRow(
                        cells: [
                          DataCell(_ReportNameCell(run: run)),
                          DataCell(_ReportTypeChip(type: _runType(run))),
                          DataCell(
                            Text(
                              _mapValue(run['property'])['name']?.toString() ??
                                  'All Properties',
                            ),
                          ),
                          DataCell(Text(_runPeriod(run))),
                          DataCell(Text(_formatDate(run['generatedAt']))),
                          DataCell(
                            Text(
                              _mapValue(
                                    run['generatedBy'],
                                  )['name']?.toString() ??
                                  '—',
                            ),
                          ),
                          DataCell(
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'View report',
                                  onPressed: () => _viewRun(run),
                                  icon: const Icon(Icons.visibility_outlined),
                                ),
                                PermissionGate(
                                  permission: 'export.create',
                                  propertyId:
                                      _mapValue(
                                        run['property'],
                                      )['id']?.toString() ??
                                      _propertyId,
                                  child: IconButton(
                                    tooltip: 'Download CSV',
                                    onPressed: () => _downloadRun(run),
                                    icon: const Icon(Icons.download_outlined),
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  tooltip: 'More report actions',
                                  onSelected: (action) {
                                    if (action == 'view') _viewRun(run);
                                    if (action == 'download') _downloadRun(run);
                                    if (action == 'copy') _copyRunName(run);
                                  },
                                  itemBuilder: (context) => [
                                    const PopupMenuItem(
                                      value: 'view',
                                      child: Text('View details'),
                                    ),
                                    const PopupMenuItem(
                                      value: 'copy',
                                      child: Text('Copy report name'),
                                    ),
                                    if (_canExportRun(run))
                                      const PopupMenuItem(
                                        value: 'download',
                                        child: Text('Download CSV'),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              );
            },
          ),
        if (data.totalRuns > data.runs.length)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () {
                setState(() {
                  _showAllRuns = !_showAllRuns;
                  _future = _load();
                });
              },
              icon: Icon(
                _showAllRuns ? Icons.expand_less : Icons.arrow_forward,
                size: 17,
              ),
              label: Text(_showAllRuns ? 'Show Recent' : 'View All Reports'),
            ),
          ),
      ],
    ),
  );

  Future<void> _showGenerateDialog() async {
    final name = TextEditingController(
      text: '${_ReportWorkspaceTab.values[_tab].label} Report',
    );
    final type = _ReportWorkspaceTab.values[_tab].type;
    final selected = await showDialog<({String name, String type})>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Generate Report'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: name,
            decoration: const InputDecoration(
              labelText: 'Report name',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = name.text.trim();
              if (value.isEmpty) return;
              Navigator.pop(dialogContext, (name: value, type: type));
            },
            child: const Text('Generate'),
          ),
        ],
      ),
    );
    name.dispose();
    if (!mounted || selected == null) return;
    await _createRun(selected.name, selected.type);
  }

  Future<void> _createRun(String name, String type) async {
    try {
      final api = OwnerAdminApi(ref.read(dioProvider));
      final request = <String, Object?>{
        'name': name,
        'type': type,
        'from': _apiDate(_dateRange.start),
        'to': _apiDate(_dateRange.end),
        if (_propertyId != null) 'propertyId': _propertyId,
        if (_propertyType != 'ALL') 'propertyType': _propertyType,
      };
      await api.post('/reports/runs', request);
      if (!mounted) return;
      setState(() {
        _future = _load();
      });
      _showMessage('Report generated.');
    } catch (error) {
      if (mounted) _showMessage(_apiError(error));
    }
  }

  Future<void> _exportCurrent() async {
    try {
      final type = _ReportWorkspaceTab.values[_tab].type;
      final run = await OwnerAdminApi(ref.read(dioProvider))
          .post('/reports/runs', {
            'name': '${_ReportWorkspaceTab.values[_tab].label} Report',
            'type': type,
            'from': _apiDate(_dateRange.start),
            'to': _apiDate(_dateRange.end),
            if (_propertyId != null) 'propertyId': _propertyId,
            if (_propertyType != 'ALL') 'propertyType': _propertyType,
          });
      if (!mounted) return;
      setState(() {
        _future = _load();
      });
      await _downloadRun(run);
    } catch (error) {
      if (mounted) _showMessage(_apiError(error));
    }
  }

  Future<void> _downloadRun(ApiRecord run) async {
    final id = run['id']?.toString();
    if (id == null || id.isEmpty) {
      _showMessage('This report has no downloadable record ID.');
      return;
    }
    try {
      final response = await ref
          .read(dioProvider)
          .get<String>(
            '/reports/runs/$id/download',
            options: Options(responseType: ResponseType.plain),
          );
      final csv = response.data;
      if (csv == null || csv.isEmpty) {
        throw const FormatException('The report CSV was empty.');
      }
      await Clipboard.setData(ClipboardData(text: csv));
      if (mounted) _showMessage('Report CSV copied to clipboard.');
    } catch (error) {
      if (mounted) _showMessage(_apiError(error));
    }
  }

  bool _canExportRun(ApiRecord run) {
    final propertyId =
        _mapValue(run['property'])['id']?.toString() ?? _propertyId;
    final session = ref.read(authControllerProvider).session;
    if (session == null) return false;
    if (propertyId != null) {
      return session.can('export.create', propertyId: propertyId);
    }
    return session.can('export.create') ||
        session.propertyIds.any(
          (assignedPropertyId) =>
              session.can('export.create', propertyId: assignedPropertyId),
        );
  }

  bool _canExportCurrentScope() {
    final session = ref.read(authControllerProvider).session;
    if (session == null) return false;
    if (_propertyId != null) {
      return session.can('export.create', propertyId: _propertyId);
    }
    return session.can('export.create') ||
        session.propertyIds.any(
          (assignedPropertyId) =>
              session.can('export.create', propertyId: assignedPropertyId),
        );
  }

  Future<void> _copyRunName(ApiRecord run) async {
    final name = run['name']?.toString();
    if (name == null || name.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: name));
      if (mounted) _showMessage('Report name copied.');
    } catch (error) {
      if (mounted) _showMessage(_apiError(error));
    }
  }

  Future<void> _viewRun(ApiRecord run) async {
    final id = run['id']?.toString();
    if (id == null || id.isEmpty) {
      _showMessage('This report has no record ID.');
      return;
    }
    try {
      final result = await OwnerAdminApi(ref.read(dioProvider))
          .getRecord('/reports/runs/$id');
      if (!mounted) return;
      final report = _mapValue(result['report']);
      final occupancy = _recordList(report['occupancy']);
      final collections = _recordList(report['collections']);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(result['name']?.toString() ?? 'Report details'),
          content: SizedBox(
            width: 520,
            child: ListView(
              shrinkWrap: true,
              children: [
                Text('Type: ${_typeLabel(_runType(result))}'),
                Text(
                  'Property: ${_mapValue(result['property'])['name'] ?? 'All Properties'}',
                ),
                Text('Period: ${_runPeriod(result)}'),
                Text('Generated: ${_formatDate(result['generatedAt'])}'),
                const SizedBox(height: 12),
                if (occupancy.isNotEmpty)
                  Text(
                    'Occupancy: ${_sumInt(occupancy, 'occupiedBeds')} of '
                    '${_sumInt(occupancy, 'totalBeds')} beds · '
                    '${_sumInt(occupancy, 'activeTenants')} active tenants',
                  ),
                if (collections.isNotEmpty)
                  Text(
                    'Invoiced: ${_formatRupees(_sumBigInt(collections, 'invoicedPaise'))} · '
                    'Collected: ${_formatRupees(_sumBigInt(collections, 'paidPaise'))}',
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            if (_canExportRun(result))
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  _downloadRun(result);
                },
                icon: const Icon(Icons.download_outlined),
                label: const Text('Download CSV'),
              ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) _showMessage(_apiError(error));
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _apiError(Object error) {
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map && data['message'] != null) {
        return data['message'].toString();
      }
    }
    return friendlyErrorMessage(error);
  }
}

class _ReportsWorkspaceData {
  const _ReportsWorkspaceData({
    required this.occupancy,
    required this.collections,
    required this.runs,
    required this.totalRuns,
    required this.properties,
  });

  final List<ApiRecord> occupancy;
  final List<ApiRecord> collections;
  final List<ApiRecord> runs;
  final int totalRuns;
  final List<ApiRecord> properties;
}

enum _ReportWorkspaceTab {
  overview('Overview', 'CUSTOM'),
  occupancy('Occupancy', 'OCCUPANCY'),
  financial('Financial', 'FINANCIAL'),
  tenants('Tenants', 'TENANTS'),
  propertyPerformance('Property Performance', 'PROPERTY_PERFORMANCE'),
  customReports('Custom Reports', 'CUSTOM');

  const _ReportWorkspaceTab(this.label, this.type);

  final String label;
  final String type;
}

class _ReportMetricCard extends StatelessWidget {
  const _ReportMetricCard({
    required this.width,
    required this.label,
    required this.value,
    required this.previousValue,
    required this.icon,
    required this.tint,
    required this.iconColor,
    this.currentNumericValue,
    this.isLowerBetter = false,
  });

  final double width;
  final String label;
  final String value;
  final double previousValue;
  final IconData icon;
  final Color tint;
  final Color iconColor;
  final double? currentNumericValue;
  final bool isLowerBetter;

  @override
  Widget build(BuildContext context) {
    final current =
        currentNumericValue ?? double.tryParse(value.replaceAll('%', '')) ?? 0;
    final difference = current - previousValue;
    final previousIsZero = previousValue == 0;
    final percentChange = previousIsZero
        ? 0.0
        : difference.abs() * 100 / previousValue.abs();
    final isUp = difference >= 0;
    final favorable = difference == 0 || (isLowerBetter ? !isUp : isUp);
    final accent = favorable ? AppColors.collected : AppColors.overdue;
    final compact = width < 185;
    return Container(
      width: width,
      constraints: const BoxConstraints(minHeight: 116),
      padding: EdgeInsets.all(compact ? 11 : 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [tint, Colors.white],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x143C3278),
            blurRadius: 16,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(icon, color: iconColor, size: compact ? 26 : 30),
          SizedBox(width: compact ? 7 : 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: AppColors.secondaryText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: AppColors.text,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Icon(
                      isUp
                          ? Icons.trending_up_rounded
                          : Icons.trending_down_rounded,
                      size: 15,
                      color: accent,
                    ),
                    const SizedBox(width: 3),
                    Flexible(
                      child: Text(
                        previousIsZero
                            ? 'vs previous period'
                            : '${isUp ? '+' : '-'}${percentChange.toStringAsFixed(0)}% vs previous',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: accent,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OccupancyTrendPanel extends StatelessWidget {
  const _OccupancyTrendPanel({required this.entries});

  final List<({String month, double percent})> entries;

  @override
  Widget build(BuildContext context) => DashboardPanel(
    title: 'Occupancy Trend',
    subtitle: 'Monthly occupancy at period end',
    child: entries.isEmpty
        ? const EmptyState(message: 'No occupancy history is available.')
        : SizedBox(
            height: 210,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final lastPercent = entries.last.percent;
                final top = 14 + (100 - lastPercent) / 100 * 142;
                return Stack(
                  children: [
                    fl.LineChart(
                      fl.LineChartData(
                        minY: 0,
                        maxY: 100,
                        gridData: fl.FlGridData(
                          show: true,
                          drawVerticalLine: false,
                          horizontalInterval: 25,
                          getDrawingHorizontalLine: (_) => const fl.FlLine(
                            color: AppColors.border,
                            strokeWidth: 1,
                          ),
                        ),
                        borderData: fl.FlBorderData(show: false),
                        lineTouchData: fl.LineTouchData(enabled: false),
                        titlesData: fl.FlTitlesData(
                          topTitles: const fl.AxisTitles(
                            sideTitles: fl.SideTitles(showTitles: false),
                          ),
                          rightTitles: const fl.AxisTitles(
                            sideTitles: fl.SideTitles(showTitles: false),
                          ),
                          leftTitles: fl.AxisTitles(
                            sideTitles: fl.SideTitles(
                              showTitles: true,
                              reservedSize: 34,
                              interval: 25,
                              getTitlesWidget: (value, _) => Text(
                                '${value.toInt()}%',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(fontSize: 9),
                              ),
                            ),
                          ),
                          bottomTitles: fl.AxisTitles(
                            sideTitles: fl.SideTitles(
                              showTitles: true,
                              reservedSize: 22,
                              getTitlesWidget: (value, _) {
                                final index = value.toInt();
                                if (index < 0 || index >= entries.length) {
                                  return const SizedBox.shrink();
                                }
                                return Text(
                                  _monthLabel(entries[index].month),
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(fontSize: 9),
                                );
                              },
                            ),
                          ),
                        ),
                        lineBarsData: [
                          fl.LineChartBarData(
                            spots: [
                              for (var i = 0; i < entries.length; i++)
                                fl.FlSpot(i.toDouble(), entries[i].percent),
                            ],
                            isCurved: true,
                            color: AppColors.chartPurpleStart,
                            barWidth: 3,
                            dotData: const fl.FlDotData(show: true),
                            belowBarData: fl.BarAreaData(
                              show: true,
                              gradient: LinearGradient(
                                colors: [
                                  AppColors.chartPurpleStart.withValues(
                                    alpha: 0.22,
                                  ),
                                  AppColors.chartPurpleStart.withValues(
                                    alpha: 0.02,
                                  ),
                                ],
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      right: 12,
                      top: top.clamp(4.0, 150.0),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: AppColors.chartPurpleStart,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          child: Text(
                            '${lastPercent.toStringAsFixed(0)}%',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
  );
}

class _RevenueCollectionEntry {
  const _RevenueCollectionEntry({
    required this.month,
    required this.invoiced,
    required this.collected,
  });

  final String month;
  final double invoiced;
  final double collected;
}

class _RevenueCollectionPanel extends StatelessWidget {
  const _RevenueCollectionPanel({required this.entries});

  final List<_RevenueCollectionEntry> entries;

  @override
  Widget build(BuildContext context) => DashboardPanel(
    title: 'Revenue & Collections',
    subtitle: 'Last six months · amounts in rupees',
    child: Column(
      children: [
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _ChartLegend(color: AppColors.chartPurpleStart, label: 'Invoiced'),
            SizedBox(width: 16),
            _ChartLegend(color: AppColors.chartPink, label: 'Collected'),
          ],
        ),
        const SizedBox(height: 8),
        if (entries.isEmpty)
          const EmptyState(
            message: 'No invoice or collection history is available.',
          )
        else
          SizedBox(
            height: 185,
            child: fl.BarChart(
              fl.BarChartData(
                maxY: _maxRevenue(entries),
                alignment: fl.BarChartAlignment.spaceAround,
                gridData: fl.FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  getDrawingHorizontalLine: (_) =>
                      const fl.FlLine(color: AppColors.border, strokeWidth: 1),
                ),
                borderData: fl.FlBorderData(show: false),
                barTouchData: fl.BarTouchData(enabled: false),
                titlesData: fl.FlTitlesData(
                  topTitles: const fl.AxisTitles(
                    sideTitles: fl.SideTitles(showTitles: false),
                  ),
                  rightTitles: const fl.AxisTitles(
                    sideTitles: fl.SideTitles(showTitles: false),
                  ),
                  leftTitles: fl.AxisTitles(
                    sideTitles: fl.SideTitles(
                      showTitles: true,
                      reservedSize: 34,
                      getTitlesWidget: (value, _) => Text(
                        _compactRupees(value),
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(fontSize: 8),
                      ),
                    ),
                  ),
                  bottomTitles: fl.AxisTitles(
                    sideTitles: fl.SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      getTitlesWidget: (value, _) {
                        final index = value.toInt();
                        if (index < 0 || index >= entries.length) {
                          return const SizedBox.shrink();
                        }
                        return Text(
                          _monthLabel(entries[index].month),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(fontSize: 9),
                        );
                      },
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < entries.length; i++)
                    fl.BarChartGroupData(
                      x: i,
                      barsSpace: 3,
                      barRods: [
                        fl.BarChartRodData(
                          toY: entries[i].invoiced,
                          color: AppColors.chartPurpleStart,
                          width: 8,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                        ),
                        fl.BarChartRodData(
                          toY: entries[i].collected,
                          color: AppColors.chartPink,
                          width: 8,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

class _BedOccupancyPanel extends StatelessWidget {
  const _BedOccupancyPanel({
    required this.totalBeds,
    required this.occupiedBeds,
  });

  final int totalBeds;
  final int occupiedBeds;

  @override
  Widget build(BuildContext context) {
    final available = math.max(0, totalBeds - occupiedBeds);
    final rate = totalBeds == 0 ? 0 : (occupiedBeds * 100 / totalBeds).round();
    return DashboardPanel(
      title: 'Bed Occupancy',
      subtitle: 'Occupied and available beds for the selected period',
      child: Row(
        children: [
          SizedBox(
            width: 138,
            height: 138,
            child: Stack(
              alignment: Alignment.center,
              children: [
                fl.PieChart(
                  fl.PieChartData(
                    startDegreeOffset: -90,
                    sectionsSpace: 2,
                    centerSpaceRadius: 43,
                    pieTouchData: fl.PieTouchData(enabled: false),
                    sections: [
                      if (totalBeds == 0)
                        fl.PieChartSectionData(
                          value: 1,
                          color: AppColors.border,
                          radius: 15,
                          showTitle: false,
                        ),
                      if (occupiedBeds > 0)
                        fl.PieChartSectionData(
                          value: occupiedBeds.toDouble(),
                          color: AppColors.collected,
                          radius: 15,
                          showTitle: false,
                        ),
                      if (available > 0)
                        fl.PieChartSectionData(
                          value: available.toDouble(),
                          color: AppColors.overdue,
                          radius: 15,
                          showTitle: false,
                        ),
                    ],
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$rate%',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: AppColors.text,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'Occupied',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ChartLegend(
                  color: AppColors.collected,
                  label: 'Occupied  $occupiedBeds',
                ),
                const SizedBox(height: 12),
                _ChartLegend(
                  color: AppColors.overdue,
                  label: 'Available  $available',
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.kpiPurple,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    'Total Beds  $totalBeds',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FinancialSummaryPanel extends StatelessWidget {
  const _FinancialSummaryPanel({
    required this.invoiced,
    required this.collected,
    required this.pending,
    required this.overdue,
  });

  final BigInt invoiced;
  final BigInt collected;
  final BigInt pending;
  final BigInt overdue;

  @override
  Widget build(BuildContext context) => DashboardPanel(
    title: 'Financial Summary',
    subtitle: 'Sums from the selected invoice and ledger records.',
    child: Column(
      children: [
        _financialRow('Invoiced', invoiced, AppColors.chartPurpleStart),
        _financialRow('Collected', collected, AppColors.collected),
        _financialRow('Pending', pending, AppColors.pending),
        _financialRow('Overdue', overdue, AppColors.overdue),
      ],
    ),
  );

  Widget _financialRow(String label, BigInt amount, Color color) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 9),
        Expanded(child: Text(label)),
        Text(
          _formatRupees(amount),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}

class _ChartLegend extends StatelessWidget {
  const _ChartLegend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 5),
      Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: AppColors.secondaryText,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  );
}

class _ReportRunCard extends StatelessWidget {
  const _ReportRunCard({
    required this.run,
    required this.downloadPropertyId,
    required this.onView,
    required this.onDownload,
  });

  final ApiRecord run;
  final String? downloadPropertyId;
  final VoidCallback onView;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _ReportNameCell(run: run)),
            const Spacer(),
            _ReportTypeChip(type: _runType(run)),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '${_mapValue(run['property'])['name']?.toString() ?? 'All Properties'} · ${_runPeriod(run)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 3),
        Text(
          '${_formatDate(run['generatedAt'])} · ${_mapValue(run['generatedBy'])['name']?.toString() ?? '—'}',
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: AppColors.secondaryText),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton.icon(
              onPressed: onView,
              icon: const Icon(Icons.visibility_outlined, size: 17),
              label: const Text('View'),
            ),
            PermissionGate(
              permission: 'export.create',
              propertyId: downloadPropertyId,
              child: TextButton.icon(
                onPressed: onDownload,
                icon: const Icon(Icons.download_outlined, size: 17),
                label: const Text('Download'),
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _ReportNameCell extends StatelessWidget {
  const _ReportNameCell({required this.run});

  final ApiRecord run;

  @override
  Widget build(BuildContext context) {
    final type = _runType(run);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(_reportTypeIcon(type), size: 18, color: AppColors.primary),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            run['name']?.toString() ?? 'Report',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _ReportTypeChip extends StatelessWidget {
  const _ReportTypeChip({required this.type});

  final String type;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: _reportTypeColor(type).withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      _typeLabel(type),
      style: TextStyle(
        color: _reportTypeColor(type),
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

Widget _responsiveReportTable(
  BuildContext context, {
  required List<String> headers,
  required List<List<String>> rows,
}) {
  if (rows.isEmpty) return const Text('No records found for this selection.');
  return LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 620) {
        return Column(
          children: [
            for (final row in rows)
              _CompactPropertyRow(
                name: row.first,
                labels: headers.skip(1).toList(growable: false),
                values: row.skip(1).toList(growable: false),
              ),
          ],
        );
      }
      return LavenderDataTable(headers: headers, rows: rows);
    },
  );
}

List<({String month, double percent})> _occupancyEntries(
  List<ApiRecord> properties,
) {
  final months = <String, ({int total, int occupied})>{};
  for (final property in properties) {
    final values = property['monthlyOccupancy'];
    if (values is! List) continue;
    for (final value in values) {
      if (value is! Map) continue;
      final month = value['month']?.toString();
      if (month == null || !RegExp(r'^\d{4}-\d{2}$').hasMatch(month)) continue;
      final total = _intValue(value['totalBeds']);
      final occupied = _intValue(value['occupiedBeds']);
      final prior = months[month] ?? (total: 0, occupied: 0);
      months[month] = (
        total: prior.total + total,
        occupied: prior.occupied + occupied,
      );
    }
  }
  final keys = months.keys.toList()..sort();
  return [
    for (final month in keys)
      (
        month: month,
        percent: months[month]!.total == 0
            ? 0
            : months[month]!.occupied * 100 / months[month]!.total,
      ),
  ];
}

List<_RevenueCollectionEntry> _revenueEntries(List<ApiRecord> collections) {
  final totals = <String, ({BigInt invoiced, BigInt collected})>{};
  for (final collection in collections) {
    final values = collection['monthlyCollections'];
    if (values is! List) continue;
    for (final value in values) {
      if (value is! Map) continue;
      final month = value['month']?.toString();
      if (month == null || !RegExp(r'^\d{4}-\d{2}$').hasMatch(month)) continue;
      final prior =
          totals[month] ?? (invoiced: BigInt.zero, collected: BigInt.zero);
      totals[month] = (
        invoiced: prior.invoiced + _bigIntValue(value['invoicedPaise']),
        collected: prior.collected + _bigIntValue(value['paidPaise']),
      );
    }
  }
  final keys = totals.keys.toList()..sort();
  return [
    for (final month in keys)
      _RevenueCollectionEntry(
        month: month,
        invoiced: totals[month]!.invoiced.toDouble() / 100,
        collected: totals[month]!.collected.toDouble() / 100,
      ),
  ];
}

double _maxRevenue(List<_RevenueCollectionEntry> entries) {
  var maximum = 0.0;
  for (final entry in entries) {
    maximum = math.max(maximum, math.max(entry.invoiced, entry.collected));
  }
  return maximum == 0 ? 1 : maximum * 1.15;
}

String _compactRupees(double value) {
  if (value >= 10000000) return '${(value / 10000000).toStringAsFixed(0)}Cr';
  if (value >= 100000) return '${(value / 100000).toStringAsFixed(0)}L';
  if (value >= 1000) return '${(value / 1000).toStringAsFixed(0)}K';
  return value.toStringAsFixed(0);
}

String _propertyTypeLabel(Object? value) => switch (value?.toString()) {
  'WOMENS_PG' => 'Women’s PG',
  'MENS_PG' => 'Men’s PG',
  'FAMILY_PG' => 'Family PG',
  _ => '—',
};

int _sumInt(List<ApiRecord> rows, String key) =>
    rows.fold(0, (total, row) => total + _intValue(row[key]));

BigInt _sumBigInt(List<ApiRecord> rows, String key) =>
    rows.fold(BigInt.zero, (total, row) => total + _bigIntValue(row[key]));

double _doubleValue(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

Map<String, dynamic> _mapValue(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

List<ApiRecord> _recordList(Object? value) => value is List
    ? value
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList()
    : <ApiRecord>[];

String _runType(ApiRecord run) => run['type']?.toString() ?? 'CUSTOM';

String _typeLabel(String value) => switch (value) {
  'OCCUPANCY' => 'Occupancy',
  'FINANCIAL' => 'Financial',
  'TENANTS' => 'Tenants',
  'PROPERTY_PERFORMANCE' => 'Performance',
  _ => 'Custom',
};

IconData _reportTypeIcon(String value) => switch (value) {
  'OCCUPANCY' => Icons.bar_chart_rounded,
  'FINANCIAL' => Icons.receipt_long_outlined,
  'TENANTS' => Icons.groups_outlined,
  'PROPERTY_PERFORMANCE' => Icons.apartment_outlined,
  _ => Icons.tune_rounded,
};

Color _reportTypeColor(String value) => switch (value) {
  'OCCUPANCY' => AppColors.chartPurpleStart,
  'FINANCIAL' => AppColors.collected,
  'TENANTS' => AppColors.secondary,
  'PROPERTY_PERFORMANCE' => AppColors.pending,
  _ => AppColors.primary,
};

String _runPeriod(ApiRecord run) {
  final start = run['periodStart']?.toString();
  final end = run['periodEnd']?.toString();
  if (start == null || end == null) return '—';
  return '${_formatDate(start)} – ${_formatDate(end)}';
}

String _formatDate(Object? value) {
  if (value == null) return '—';
  final date = DateTime.tryParse(value.toString());
  if (date == null) return '—';
  return '${date.day.toString().padLeft(2, '0')} '
      '${_monthLabel('${date.year}-${date.month.toString().padLeft(2, '0')}')} '
      '${date.year}';
}

String _reportCell(String key, Object? value) {
  if (value == null) return '—';
  if (key.endsWith('Paise')) return _formatRupees(_bigIntValue(value));
  if (key == 'occupancyPercent') return '$value%';
  return value.toString();
}

int _intValue(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

BigInt _bigIntValue(Object? value) =>
    BigInt.tryParse(value?.toString() ?? '') ?? BigInt.zero;

String _formatRupees(BigInt paise) {
  final negative = paise.isNegative;
  final absolute = paise.abs();
  final rupees = (absolute ~/ BigInt.from(100)).toString();
  final grouped = StringBuffer();
  if (rupees.length > 3) {
    final firstGroupLength = (rupees.length - 3) % 2;
    var index = 0;
    if (firstGroupLength > 0) {
      grouped.write(rupees.substring(0, firstGroupLength));
      index = firstGroupLength;
    }
    while (index < rupees.length - 3) {
      if (grouped.length > 0) grouped.write(',');
      grouped.write(rupees.substring(index, index + 2));
      index += 2;
    }
    if (grouped.length > 0) grouped.write(',');
    grouped.write(rupees.substring(rupees.length - 3));
  } else {
    grouped.write(rupees);
  }
  final paiseRemainder = (absolute % BigInt.from(100)).toString().padLeft(
    2,
    '0',
  );
  return '${negative ? '-' : ''}₹$grouped.$paiseRemainder';
}
