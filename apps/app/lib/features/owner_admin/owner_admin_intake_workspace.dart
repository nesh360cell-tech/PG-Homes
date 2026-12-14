import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:fl_chart/fl_chart.dart' as fl;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/network/dio_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';
import 'owner_admin_intake_links.dart';

class IntakeWorkspaceSection extends ConsumerStatefulWidget {
  const IntakeWorkspaceSection({
    required this.properties,
    this.propertyId,
    this.isLoading = false,
    this.errorMessage,
    this.onRetry,
    super.key,
  });

  final List<ApiRecord> properties;
  final String? propertyId;
  final bool isLoading;
  final String? errorMessage;
  final VoidCallback? onRetry;

  @override
  ConsumerState<IntakeWorkspaceSection> createState() =>
      _IntakeWorkspaceSectionState();
}

class _IntakeWorkspaceSectionState
    extends ConsumerState<IntakeWorkspaceSection> {
  static const _pageSize = 10;

  final _searchController = TextEditingController();
  late Future<_IntakeWorkspaceData> _future;
  late String? _propertyFilter;
  String? _sourceFilter;
  String? _statusFilter;
  DateTimeRange? _dateRange;
  String _selectedTab = 'ENQUIRIES';
  int _page = 1;
  final Set<String> _selectedIds = {};

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _propertyFilter = widget.propertyId;
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant IntakeWorkspaceSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId) {
      _propertyFilter = widget.propertyId;
      _page = 1;
      _reload();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<ApiRecord> get _authorizedProperties => widget.properties
      .where((property) {
        final id = property['id']?.toString();
        final session = ref.read(authControllerProvider).session;
        return id != null &&
            (session?.can('lead.manage', propertyId: id) ?? false) &&
            (session?.can('intake.read', propertyId: id) ?? false);
      })
      .toList(growable: false);

  List<ApiRecord> get _visibleProperties {
    final properties = _authorizedProperties;
    if (_propertyFilter == null) return properties;
    return properties
        .where((property) => property['id']?.toString() == _propertyFilter)
        .toList(growable: false);
  }

  Map<String, Object?> get _query => {
    'tab': _selectedTab,
    'search': _searchController.text.trim().isEmpty
        ? null
        : _searchController.text.trim(),
    'source': _sourceFilter,
    'status': _statusFilter,
    'dateFrom': _dateRange == null ? null : _dateOnly(_dateRange!.start),
    'dateTo': _dateRange == null ? null : _dateOnly(_dateRange!.end),
  };

  Future<_IntakeWorkspaceData> _load() async {
    final properties = _visibleProperties;
    if (properties.isEmpty) return _IntakeWorkspaceData.empty;
    final query = _query;
    final allProperties = await Future.wait(
      properties.map((property) async {
        final propertyId = property['id']?.toString();
        if (propertyId == null || propertyId.isEmpty) {
          throw const FormatException('A property record is missing its ID.');
        }
        final result = await Future.wait<Object>([
          _api.getRecord('/properties/$propertyId/intake-workspace/summary'),
          _api.getAllPages(
            '/properties/$propertyId/intake-workspace/records',
            limit: 100,
            query: query,
          ),
        ]);
        return (
          summary: result[0] as ApiRecord,
          records: result[1] as List<ApiRecord>,
        );
      }),
    );
    final summaries = allProperties.map((value) => value.summary).toList();
    final summary = _aggregateSummaries(summaries);
    final allRecords =
        allProperties.expand((value) => value.records).toList(growable: false)
          ..sort(_compareRecords);
    final offset = (_page - 1) * _pageSize;
    return _IntakeWorkspaceData(
      summary: summary,
      allRecords: allRecords,
      records: allRecords.skip(offset).take(_pageSize).toList(growable: false),
      page: _page,
      pageSize: _pageSize,
    );
  }

  static ApiRecord _aggregateSummaries(List<ApiRecord> values) {
    int total(String key) =>
        values.fold<int>(0, (sum, value) => sum + _integer(value[key]));

    Map<String, Object?> aggregateTrend(String key) {
      var current = 0;
      var previous = 0;
      for (final value in values) {
        final trend = _map(_map(value['trends'])[key]);
        current += _integer(trend['current']);
        previous += _integer(trend['previous']);
      }
      final percentage = previous == 0
          ? (current == 0 ? 0 : null)
          : ((current - previous) / previous * 100).round();
      return {
        'current': current,
        'previous': previous,
        'percentage': percentage,
      };
    }

    final monthCounts = <String, int>{};
    final sourceCounts = <String, int>{};
    for (final summary in values) {
      for (final entry in _records(summary['trend'])) {
        final month = entry['month']?.toString();
        if (month != null) {
          monthCounts[month] =
              (monthCounts[month] ?? 0) + _integer(entry['count']);
        }
      }
      for (final entry in _records(summary['sources'])) {
        final source = entry['source']?.toString() ?? 'Other';
        sourceCounts[source] =
            (sourceCounts[source] ?? 0) + _integer(entry['count']);
      }
    }
    final months = values.isEmpty
        ? <String>[]
        : _records(values.first['trend'])
              .map((entry) => entry['month']?.toString() ?? '')
              .toList(growable: false);
    final enquiries = total('enquiries');
    final applications = total('applications');
    final shortlisted = total('shortlisted');
    final converted = total('converted');
    final followUps = total('followUps');
    return {
      'enquiries': enquiries,
      'applications': applications,
      'shortlisted': shortlisted,
      'converted': converted,
      'followUps': followUps,
      'trends': {
        'enquiries': aggregateTrend('enquiries'),
        'applications': aggregateTrend('applications'),
        'shortlisted': aggregateTrend('shortlisted'),
        'converted': aggregateTrend('converted'),
        'followUps': aggregateTrend('followUps'),
      },
      'pipeline': {
        'enquiries': enquiries,
        'applications': applications,
        'shortlisted': shortlisted,
        'converted': converted,
      },
      'trend': [
        for (final month in months)
          {'month': month, 'count': monthCounts[month] ?? 0},
      ],
      'sources': [
        for (final entry
            in sourceCounts.entries.toList()
              ..sort((first, second) => second.value.compareTo(first.value)))
          {'source': entry.key, 'count': entry.value},
      ],
    };
  }

  static int _compareRecords(ApiRecord first, ApiRecord second) {
    final firstDate = DateTime.tryParse(first['createdAt']?.toString() ?? '');
    final secondDate = DateTime.tryParse(second['createdAt']?.toString() ?? '');
    return (secondDate?.compareTo(firstDate ?? DateTime(0)) ?? 0);
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _selectedIds.clear();
      _future = _load();
    });
  }

  void _applyFilters() {
    setState(() {
      _selectedIds.clear();
      _page = 1;
      _future = _load();
    });
  }

  void _clearFilters() {
    setState(() {
      _searchController.clear();
      _propertyFilter = widget.propertyId;
      _sourceFilter = null;
      _statusFilter = null;
      _dateRange = null;
      _selectedIds.clear();
      _page = 1;
      _future = _load();
    });
  }

  void _showError(Object error) {
    final message = error is DioException
        ? _apiErrorMessage(error)
        : friendlyErrorMessage(error);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  static String _apiErrorMessage(DioException error) {
    final data = error.response?.data;
    if (data is Map && data['message'] is String) {
      return data['message'] as String;
    }
    if (data is Map && data['message'] is List) {
      return (data['message'] as List).join(', ');
    }
    if (error.response == null) {
      return 'Could not reach the server. Check your connection.';
    }
    return 'Request failed (${error.response?.statusCode ?? 'unknown status'}).';
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading) {
      return const LoadingState(message: 'Loading intake properties…');
    }
    if (widget.errorMessage != null) {
      return ErrorState(message: widget.errorMessage!, onRetry: widget.onRetry);
    }
    return FutureBuilder<_IntakeWorkspaceData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LoadingState(
            message: 'Loading enquiries and applications…',
          );
        }
        if (snapshot.hasError) {
          return ErrorState(
            message: _displayError(snapshot.error!),
            onRetry: _reload,
          );
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 700;
            final data = snapshot.requireData;
            return ListView(
              padding: EdgeInsets.all(compact ? 16 : 24),
              children: [
                PageHeader(
                  title: 'Intake',
                  subtitle: 'Manage enquiries, applications and convert prospects to tenants.',
                  trailing: _headerActions(compact),
                ),
                const SizedBox(height: 18),
                _kpis(data.summary),
                const SizedBox(height: 18),
                _tabs(data.summary),
                const SizedBox(height: 14),
                _filters(data, compact),
                const SizedBox(height: 18),
                _charts(data.summary, compact),
                const SizedBox(height: 18),
                _recordList(data, compact),
              ],
            );
          },
        );
      },
    );
  }

  Widget _headerActions(bool compact) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      PermissionGate(
        permission: 'lead.manage',
        propertyId: _propertyFilter,
        child: FilledButton.icon(
          onPressed: _addEnquiry,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add Enquiry'),
        ),
      ),
      OutlinedButton.icon(
        onPressed: _export,
        icon: const Icon(Icons.download_outlined, size: 18),
        label: const Text('Export'),
      ),
    ],
  );

  Widget _kpis(ApiRecord summary) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 10.0;
      final columns = constraints.maxWidth >= 1100
          ? 5
          : constraints.maxWidth >= 700
          ? 3
          : 2;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      final values = [
        (
          key: 'enquiries',
          title: 'Total Enquiries',
          icon: Icons.groups_2_outlined,
          tint: AppColors.kpiPurple,
          color: AppColors.kpiPurpleIcon,
        ),
        (
          key: 'applications',
          title: 'Applications',
          icon: Icons.description_outlined,
          tint: AppColors.kpiBlue,
          color: AppColors.kpiBlueIcon,
        ),
        (
          key: 'shortlisted',
          title: 'Shortlisted',
          icon: Icons.mark_email_read_outlined,
          tint: AppColors.kpiGreen,
          color: AppColors.kpiGreenIcon,
        ),
        (
          key: 'converted',
          title: 'Converted (Tenants)',
          icon: Icons.bed_outlined,
          tint: AppColors.kpiOrange,
          color: AppColors.kpiOrangeIcon,
        ),
        (
          key: 'followUps',
          title: 'Follow-ups',
          icon: Icons.schedule,
          tint: AppColors.kpiPink,
          color: AppColors.kpiPinkIcon,
        ),
      ];
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final item in values)
            SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  KpiCard(
                    width: width,
                    label: item.title,
                    value: _count(summary[item.key]),
                    icon: item.icon,
                    tint: item.tint,
                    iconColor: item.color,
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 8, top: 4),
                    child: _trendLabel(_map(_map(summary['trends'])[item.key])),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );

  Widget _trendLabel(ApiRecord trend) {
    final percentage = trend['percentage'];
    if (percentage is! num) {
      return const Text(
        'No previous-period baseline',
        style: TextStyle(fontSize: 11, color: AppColors.secondaryText),
      );
    }
    final value = percentage.toInt();
    final positive = value >= 0;
    return Wrap(
      spacing: 4,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(
          positive ? Icons.arrow_upward : Icons.arrow_downward,
          size: 14,
          color: positive ? AppColors.success : AppColors.error,
        ),
        Text(
          '${value.abs()}% vs prior 30 days',
          softWrap: true,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: positive ? AppColors.successText : AppColors.errorText,
          ),
        ),
      ],
    );
  }

  Widget _tabs(ApiRecord summary) {
    final tabs = [
      ('ENQUIRIES', 'Enquiries', summary['enquiries']),
      ('APPLICATIONS', 'Applications', summary['applications']),
      ('SHORTLISTED', 'Shortlisted', summary['shortlisted']),
      ('CONVERTED', 'Converted', summary['converted']),
      ('FOLLOW_UPS', 'Follow-ups', summary['followUps']),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final tab in tabs)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text('${tab.$2} (${_count(tab.$3)})'),
                selected: _selectedTab == tab.$1,
                selectedColor: AppColors.primary,
                labelStyle: TextStyle(
                  color: _selectedTab == tab.$1 ? Colors.white : AppColors.text,
                  fontWeight: FontWeight.w700,
                ),
                onSelected: (_) {
                  setState(() {
                    _selectedTab = tab.$1;
                    _sourceFilter = null;
                    _statusFilter = null;
                    _page = 1;
                    _selectedIds.clear();
                    _future = _load();
                  });
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _filters(_IntakeWorkspaceData data, bool compact) {
    final search = SizedBox(
      width: compact ? double.infinity : 230,
      child: TextField(
        controller: _searchController,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _applyFilters(),
        decoration: const InputDecoration(
          hintText: 'Search name, phone or email…',
          prefixIcon: Icon(Icons.search),
          isDense: true,
        ),
      ),
    );
    final sources = <String>{
      for (final item in _records(data.summary['sources']))
        if ((item['source']?.toString() ?? '').isNotEmpty)
          item['source'].toString(),
      'Google Form',
    }.toList()..sort();
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        search,
        _dropdown(
          label: 'All Properties',
          selected: _propertyFilter,
          options: [
            for (final property in _authorizedProperties)
              (
                id: property['id']?.toString() ?? '',
                label: property['name']?.toString() ?? 'Property',
              ),
          ],
          onChanged: (value) => _propertyFilter = value,
          compact: compact,
        ),
        _dropdown(
          label: 'All Sources',
          selected: _sourceFilter,
          options: [for (final source in sources) (id: source, label: source)],
          onChanged: (value) => _sourceFilter = value,
          compact: compact,
        ),
        _dropdown(
          label: 'All Status',
          selected: _statusFilter,
          options: _statuses
              .map((status) => (id: status, label: _statusLabel(status)))
              .toList(),
          onChanged: (value) => _statusFilter = value,
          compact: compact,
        ),
        OutlinedButton.icon(
          onPressed: _chooseDateRange,
          icon: const Icon(Icons.calendar_month_outlined, size: 17),
          label: Text(
            _dateRange == null
                ? 'Date Range'
                : '${_dateOnly(_dateRange!.start)} – ${_dateOnly(_dateRange!.end)}',
          ),
        ),
        FilledButton(onPressed: _applyFilters, child: const Text('Apply')),
        OutlinedButton(onPressed: _clearFilters, child: const Text('Clear')),
      ],
    );
  }

  List<String> get _statuses => switch (_selectedTab) {
    'APPLICATIONS' => const ['PENDING', 'APPROVED', 'REJECTED'],
    'CONVERTED' => const ['CONVERTED', 'APPROVED'],
    _ => const ['NEW', 'CONTACTED', 'QUALIFIED', 'CONVERTED', 'LOST'],
  };

  Widget _dropdown({
    required String label,
    required String? selected,
    required List<({String id, String label})> options,
    required ValueChanged<String?> onChanged,
    required bool compact,
  }) => SizedBox(
    width: compact ? double.infinity : 175,
    child: DropdownButtonFormField<String?>(
      key: ValueKey('$label:$selected:${options.length}'),
      initialValue: selected,
      isExpanded: true,
      decoration: const InputDecoration(isDense: true),
      hint: Text(label, overflow: TextOverflow.ellipsis),
      items: [
        DropdownMenuItem<String?>(value: null, child: Text(label)),
        for (final option in options.where((item) => item.id.isNotEmpty))
          DropdownMenuItem<String?>(
            value: option.id,
            child: Text(option.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: onChanged,
    ),
  );

  Future<void> _chooseDateRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 2),
      initialDateRange: _dateRange,
    );
    if (range == null || !mounted) return;
    setState(() {
      _dateRange = range;
      _page = 1;
    });
  }

  Widget _charts(ApiRecord summary, bool compact) {
    final cards = [
      _chartCard('Intake Pipeline', _pipelineChart(_map(summary['pipeline']))),
      _chartCard(
        'Enquiry Trend (Last 6 Months)',
        _enquiryTrendChart(_records(summary['trend'])),
      ),
      _chartCard(
        'Source Distribution',
        _sourceDistributionChart(_records(summary['sources'])),
      ),
    ];
    if (compact) {
      return Column(
        children: [
          for (final card in cards) ...[card, const SizedBox(height: 12)],
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < cards.length; index++)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                right: index == cards.length - 1 ? 0 : 12,
              ),
              child: cards[index],
            ),
          ),
      ],
    );
  }

  Widget _chartCard(String title, Widget child) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          child,
        ],
      ),
    ),
  );

  Widget _pipelineChart(ApiRecord pipeline) {
    final stages = [
      (
        'Enquiries',
        _integer(pipeline['enquiries']),
        AppColors.chartPurpleStart,
      ),
      ('Applications', _integer(pipeline['applications']), AppColors.secondary),
      ('Shortlisted', _integer(pipeline['shortlisted']), AppColors.warning),
      ('Converted', _integer(pipeline['converted']), AppColors.success),
    ];
    final maximum = stages.fold<int>(
      0,
      (value, item) => math.max(value, item.$2),
    );
    return SizedBox(
      height: 190,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (var index = 0; index < stages.length; index++)
            FractionallySizedBox(
              widthFactor: math.max(0.52, 0.96 - index * 0.12),
              child: ClipPath(
                clipper: _FunnelClipper(),
                child: Container(
                  height: 38,
                  color: stages[index].$3.withValues(alpha: 0.18),
                  alignment: Alignment.center,
                  child: Text(
                    '${stages[index].$1}  ${stages[index].$2}  (${maximum == 0 ? 0 : (stages[index].$2 / maximum * 100).round()}%)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.text,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _enquiryTrendChart(List<ApiRecord> points) {
    final values = points.map((point) => _integer(point['count'])).toList();
    final maximum = values.fold<int>(0, math.max);
    return SizedBox(
      height: 190,
      child: fl.LineChart(
        fl.LineChartData(
          minY: 0,
          maxY: maximum == 0 ? 1 : maximum * 1.2,
          gridData: fl.FlGridData(
            show: true,
            drawVerticalLine: false,
            getDrawingHorizontalLine: (_) =>
                const fl.FlLine(color: AppColors.border, strokeWidth: 1),
          ),
          borderData: fl.FlBorderData(show: false),
          lineTouchData: const fl.LineTouchData(enabled: false),
          titlesData: fl.FlTitlesData(
            topTitles: const fl.AxisTitles(
              sideTitles: fl.SideTitles(showTitles: false),
            ),
            rightTitles: const fl.AxisTitles(
              sideTitles: fl.SideTitles(showTitles: false),
            ),
            leftTitles: const fl.AxisTitles(
              sideTitles: fl.SideTitles(showTitles: true, reservedSize: 30),
            ),
            bottomTitles: fl.AxisTitles(
              sideTitles: fl.SideTitles(
                showTitles: true,
                reservedSize: 22,
                getTitlesWidget: (value, _) {
                  final index = value.toInt();
                  if (index < 0 || index >= points.length) {
                    return const SizedBox.shrink();
                  }
                  return Text(
                    points[index]['month']?.toString() ?? '',
                    style: const TextStyle(
                      fontSize: 9,
                      color: AppColors.secondaryText,
                    ),
                  );
                },
              ),
            ),
          ),
          lineBarsData: [
            fl.LineChartBarData(
              spots: [
                for (var index = 0; index < values.length; index++)
                  fl.FlSpot(index.toDouble(), values[index].toDouble()),
              ],
              isCurved: true,
              color: AppColors.chartPink,
              barWidth: 3,
              dotData: const fl.FlDotData(show: true),
              belowBarData: fl.BarAreaData(
                show: true,
                color: AppColors.chartPink.withValues(alpha: 0.14),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sourceDistributionChart(List<ApiRecord> sources) {
    final visible = sources
        .where((entry) => _integer(entry['count']) > 0)
        .toList();
    final total = visible.fold<int>(
      0,
      (sum, entry) => sum + _integer(entry['count']),
    );
    const colors = [
      AppColors.chartPurpleStart,
      AppColors.chartPink,
      AppColors.success,
      AppColors.warning,
      AppColors.secondary,
      AppColors.kpiOrangeIcon,
    ];
    return SizedBox(
      height: 190,
      child: Row(
        children: [
          SizedBox(
            width: 140,
            height: 140,
            child: Stack(
              alignment: Alignment.center,
              children: [
                fl.PieChart(
                  fl.PieChartData(
                    centerSpaceRadius: 42,
                    sectionsSpace: 2,
                    pieTouchData: fl.PieTouchData(enabled: false),
                    sections: visible.isEmpty
                        ? [
                            fl.PieChartSectionData(
                              value: 1,
                              color: AppColors.border,
                              radius: 18,
                              showTitle: false,
                            ),
                          ]
                        : [
                            for (var index = 0; index < visible.length; index++)
                              fl.PieChartSectionData(
                                value: _integer(visible[index]['count'])
                                    .toDouble(),
                                color: colors[index % colors.length],
                                radius: 18,
                                showTitle: false,
                              ),
                          ],
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$total',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const Text('Enquiries', style: TextStyle(fontSize: 10)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                for (var index = 0; index < visible.length; index++)
                  _sourceLegend(
                    visible[index],
                    colors[index % colors.length],
                    total,
                  ),
                if (visible.isEmpty)
                  const Text(
                    'No source data yet.',
                    style: TextStyle(color: AppColors.secondaryText),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sourceLegend(ApiRecord item, Color color, int total) {
    final count = _integer(item['count']);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              item['source']?.toString() ?? 'Other',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10),
            ),
          ),
          Text(
            '${total == 0 ? 0 : (count / total * 100).round()}%',
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _recordList(_IntakeWorkspaceData data, bool compact) {
    final hasManage = ref
        .read(authControllerProvider)
        .session
        ?.can('lead.manage', propertyId: _propertyFilter);
    final visibleLeads = data.records
        .where((record) => record['kind'] == 'LEAD')
        .toList(growable: false);
    final allSelected =
        visibleLeads.isNotEmpty &&
        visibleLeads.every((record) => _selectedIds.contains(_id(record)));
    final pages = data.totalPages;
    final start = data.total == 0 ? 0 : (data.page - 1) * data.pageSize + 1;
    final end = math.min(data.page * data.pageSize, data.total);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Enquiry List',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            if (hasManage == true && _selectedIds.isNotEmpty)
              _bulkActions(data),
          ],
        ),
        const SizedBox(height: 10),
        if (data.total == 0)
          const EmptyState(
            message: 'No enquiries or applications match these filters.',
          )
        else if (compact)
          ...data.records.map(_mobileRecordCard)
        else
          _desktopTable(data.records, allSelected, hasManage == true),
        const SizedBox(height: 10),
        _pagination(start, end, data.total, data.page, pages),
      ],
    );
  }

  Widget _bulkActions(_IntakeWorkspaceData data) => PopupMenuButton<String>(
    tooltip: 'Bulk Action',
    onSelected: (status) => _bulkSetStatus(data, status),
    itemBuilder: (context) => const [
      PopupMenuItem(value: 'CONTACTED', child: Text('Mark Contacted')),
      PopupMenuItem(value: 'QUALIFIED', child: Text('Shortlist')),
      PopupMenuItem(value: 'LOST', child: Text('Mark Lost')),
    ],
    child: OutlinedButton.icon(
      onPressed: null,
      icon: const Icon(Icons.arrow_drop_down),
      label: const Text('Bulk Action'),
    ),
  );

  Widget _desktopTable(
    List<ApiRecord> records,
    bool allSelected,
    bool hasManage,
  ) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(14),
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowColor: const WidgetStatePropertyAll(AppColors.tableHeader),
        columns: [
          DataColumn(
            label: hasManage
                ? Checkbox(
                    value: allSelected,
                    onChanged: (value) {
                      setState(() {
                        final leads = records.where(_canManageLead);
                        if (value == true) {
                          _selectedIds.addAll(leads.map(_id));
                        } else {
                          _selectedIds.removeAll(leads.map(_id));
                        }
                      });
                    },
                  )
                : const SizedBox.shrink(),
          ),
          const DataColumn(label: Text('#')),
          const DataColumn(label: Text('Name')),
          const DataColumn(label: Text('Phone')),
          const DataColumn(label: Text('Property')),
          const DataColumn(label: Text('Requirement')),
          const DataColumn(label: Text('Source')),
          const DataColumn(label: Text('Status')),
          const DataColumn(label: Text('Follow-up date')),
          const DataColumn(label: Text('Actions')),
        ],
        rows: [
          for (var index = 0; index < records.length; index++)
            DataRow(
              cells: [
                DataCell(
                  _canManageLead(records[index])
                      ? Checkbox(
                          value: _selectedIds.contains(_id(records[index])),
                          onChanged: (value) {
                            setState(() {
                              if (value == true) {
                                _selectedIds.add(_id(records[index]));
                              } else {
                                _selectedIds.remove(_id(records[index]));
                              }
                            });
                          },
                        )
                      : const SizedBox(width: 40),
                ),
                DataCell(Text('${(_page - 1) * _pageSize + index + 1}')),
                DataCell(_nameCell(records[index])),
                DataCell(Text(_text(records[index]['phone'], '—'))),
                DataCell(Text(_propertyName(records[index]))),
                DataCell(
                  SizedBox(
                    width: 130,
                    child: Text(
                      _text(records[index]['requirement'], '—'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                DataCell(_sourceChip(_text(records[index]['source'], 'Other'))),
                DataCell(
                  _statusChip(records[index]['status']?.toString() ?? ''),
                ),
                DataCell(Text(_date(records[index]['followUpAt']))),
                DataCell(_recordActions(records[index])),
              ],
            ),
        ],
      ),
    ),
  );

  Widget _mobileRecordCard(ApiRecord record) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_canManageLead(record))
            Checkbox(
              value: _selectedIds.contains(_id(record)),
              onChanged: (value) {
                setState(() {
                  if (value == true) {
                    _selectedIds.add(_id(record));
                  } else {
                    _selectedIds.remove(_id(record));
                  }
                });
              },
            )
          else
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Icon(
                Icons.description_outlined,
                color: AppColors.secondary,
              ),
            ),
          const SizedBox(width: 8),
          _avatar(_text(record['name'], '?')),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _text(record['name'], 'Enquiry'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  _text(record['phone'], 'No phone'),
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.secondaryText,
                  ),
                ),
                Text(
                  '${_propertyName(record)} · ${_text(record['requirement'], 'No requirement')}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _sourceChip(_text(record['source'], 'Other')),
                    _statusChip(record['status']?.toString() ?? ''),
                    if (record['followUpAt'] != null)
                      Text(
                        'Follow-up: ${_date(record['followUpAt'])}',
                        style: const TextStyle(fontSize: 11),
                      ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'View enquiry details',
            onPressed: () => _viewRecord(record),
            icon: const Icon(Icons.chevron_right),
          ),
          _mobileActions(record),
        ],
      ),
    ),
  );

  bool _canManageLead(ApiRecord record) {
    final propertyId = record['propertyId']?.toString();
    return record['kind'] == 'LEAD' &&
        propertyId != null &&
        (ref
                .read(authControllerProvider)
                .session
                ?.can('lead.manage', propertyId: propertyId) ??
            false);
  }

  Widget _mobileActions(ApiRecord record) {
    if (_canManageLead(record)) {
      return PopupMenuButton<String>(
        tooltip: 'Enquiry actions',
        onSelected: (value) {
          if (value == 'edit') _editEnquiry(record: record);
          if (value == 'followup') _editEnquiry(record: record);
          if (value == 'shortlist') _changeLeadStatus(record, 'QUALIFIED');
          if (value == 'contacted') _changeLeadStatus(record, 'CONTACTED');
          if (value == 'convert') _convertLead(record);
        },
        itemBuilder: (context) => [
          const PopupMenuItem(value: 'edit', child: Text('Edit')),
          const PopupMenuItem(value: 'followup', child: Text('Set Follow-up')),
          if (record['status'] != 'QUALIFIED')
            const PopupMenuItem(value: 'shortlist', child: Text('Shortlist')),
          if (record['status'] != 'CONTACTED')
            const PopupMenuItem(
              value: 'contacted',
              child: Text('Mark Contacted'),
            ),
          if (record['status'] != 'CONVERTED')
            const PopupMenuItem(
              value: 'convert',
              child: Text('Convert to Tenant'),
            ),
        ],
      );
    }
    final propertyId = record['propertyId']?.toString();
    if (record['kind'] != 'LEAD' &&
        record['status'] == 'PENDING' &&
        propertyId != null &&
        (ref
                .read(authControllerProvider)
                .session
                ?.can('intake.review', propertyId: propertyId) ??
            false)) {
      return IconButton(
        tooltip: 'Review application',
        onPressed: () => _reviewApplication(record),
        icon: const Icon(Icons.fact_check_outlined),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _nameCell(ApiRecord record) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _avatar(_text(record['name'], '?')),
      const SizedBox(width: 8),
      SizedBox(
        width: 150,
        child: Text(
          _text(record['name'], 'Enquiry'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    ],
  );

  Widget _avatar(String name) {
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part.characters.first.toUpperCase())
        .join();
    return CircleAvatar(
      radius: 16,
      backgroundColor: AppColors.kpiPurple,
      child: Text(
        initials.isEmpty ? '?' : initials,
        style: const TextStyle(
          color: AppColors.kpiPurpleIcon,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _sourceChip(String source) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: AppColors.kpiPurple,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Text(
      source,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: AppColors.kpiPurpleIcon,
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _statusChip(String status) {
    final color = switch (status) {
      'QUALIFIED' => AppColors.warningContainer,
      'CONVERTED' || 'APPROVED' => AppColors.successContainer,
      'REJECTED' || 'LOST' => AppColors.errorContainer,
      'PENDING' || 'NEW' => AppColors.kpiBlue,
      _ => AppColors.secondaryContainer,
    };
    return AppStatusChip(status: status, color: color);
  }

  Widget _recordActions(ApiRecord record) {
    final isLead = record['kind'] == 'LEAD';
    final propertyId = record['propertyId']?.toString();
    final session = ref.read(authControllerProvider).session;
    final canManage =
        isLead &&
        propertyId != null &&
        (session?.can('lead.manage', propertyId: propertyId) ?? false);
    final canReview =
        !isLead &&
        record['status'] == 'PENDING' &&
        propertyId != null &&
        (session?.can('intake.review', propertyId: propertyId) ?? false);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'View details',
          onPressed: () => _viewRecord(record),
          icon: const Icon(Icons.visibility_outlined),
        ),
        if (canManage)
          IconButton(
            tooltip: 'Edit enquiry',
            onPressed: () => _editEnquiry(record: record),
            icon: const Icon(Icons.edit_outlined),
          ),
        if (canManage && record['status'] != 'CONVERTED')
          IconButton(
            tooltip: 'Convert to Tenant',
            onPressed: () => _convertLead(record),
            icon: const Icon(Icons.person_add_alt_1_outlined),
          ),
        if (canReview)
          IconButton(
            tooltip: 'Review application',
            onPressed: () => _reviewApplication(record),
            icon: const Icon(Icons.fact_check_outlined),
          ),
        if (canManage && record['status'] != 'CONVERTED') _leadMenu(record),
      ],
    );
  }

  Widget _leadMenu(ApiRecord record) => PopupMenuButton<String>(
    tooltip: 'Enquiry actions',
    onSelected: (value) {
      if (value == 'contacted' || value == 'shortlisted' || value == 'lost') {
        _changeLeadStatus(record, switch (value) {
          'contacted' => 'CONTACTED',
          'shortlisted' => 'QUALIFIED',
          _ => 'LOST',
        });
      } else if (value == 'followup') {
        _editEnquiry(record: record);
      }
    },
    itemBuilder: (context) => const [
      PopupMenuItem(value: 'contacted', child: Text('Mark Contacted')),
      PopupMenuItem(value: 'shortlisted', child: Text('Shortlist')),
      PopupMenuItem(value: 'followup', child: Text('Set Follow-up')),
      PopupMenuItem(value: 'lost', child: Text('Mark Lost')),
    ],
  );

  Future<void> _reviewApplication(ApiRecord record) async {
    final propertyId = record['propertyId']?.toString();
    if (propertyId == null) return;
    final changed = await showIntakeReviewDialog(
      context: context,
      api: _api,
      propertyId: propertyId,
      request: record,
    );
    if (changed == true && mounted) _reload();
  }

  Future<void> _addEnquiry() => _editEnquiry();

  Future<void> _editEnquiry({ApiRecord? record}) async {
    final values = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (context) => _EnquiryEditDialog(
        properties: _authorizedProperties,
        initialPropertyId: record?['propertyId']?.toString() ?? _propertyFilter,
        record: record,
      ),
    );
    if (!mounted || values == null) return;
    final propertyId = values.remove('propertyId')?.toString();
    if (propertyId == null || propertyId.isEmpty) {
      _showError(const FormatException('Choose a property for this enquiry.'));
      return;
    }
    try {
      if (record == null) {
        await _api.post('/properties/$propertyId/leads', values);
      } else {
        await _api.patch(
          '/properties/$propertyId/leads/${_id(record)}',
          values,
        );
      }
      _reload();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _changeLeadStatus(ApiRecord record, String status) async {
    final propertyId = record['propertyId']?.toString();
    if (propertyId == null) return;
    try {
      await _api.patch('/properties/$propertyId/leads/${_id(record)}', {
        'status': status,
      });
      _reload();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _bulkSetStatus(_IntakeWorkspaceData data, String status) async {
    final records = data.allRecords
        .where((record) => _selectedIds.contains(_id(record)))
        .toList(growable: false);
    try {
      for (final record in records) {
        final propertyId = record['propertyId']?.toString();
        if (propertyId == null) continue;
        await _api.patch('/properties/$propertyId/leads/${_id(record)}', {
          'status': status,
        });
      }
      _reload();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Updated ${records.length} enquiries.')),
        );
      }
    } catch (error) {
      _showError(error);
      _reload();
    }
  }

  Future<void> _convertLead(ApiRecord record) async {
    final propertyId = record['propertyId']?.toString();
    if (propertyId == null) return;
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) =>
          _LeadConversionDialog(api: _api, propertyId: propertyId),
    );
    if (!mounted || result == null) return;
    try {
      final response = await _api.post(
        '/properties/$propertyId/intake-workspace/leads/${_id(record)}/convert',
        {'bedId': result['bedId']!, 'moveInDate': result['moveInDate']!},
      );
      _reload();
      if (mounted && response['alreadyConverted'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This enquiry is already converted.')),
        );
      }
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _viewRecord(ApiRecord record) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(_text(record['name'], 'Intake record')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _detail('Record type', record['kind']?.toString() ?? '—'),
              _detail('Phone', _text(record['phone'], 'Not provided')),
              _detail('Email', _text(record['email'], 'Not provided')),
              _detail('Property', _propertyName(record)),
              _detail('Requirement', _text(record['requirement'], '—')),
              _detail('Source', _text(record['source'], '—')),
              _detail(
                'Status',
                _statusLabel(record['status']?.toString() ?? '—'),
              ),
              _detail('Follow-up', _date(record['followUpAt'])),
              if (record['rejectionReason'] != null)
                _detail(
                  'Rejection reason',
                  record['rejectionReason'].toString(),
                ),
              if (_records(record['validationErrors']).isNotEmpty)
                _detail(
                  'Validation issues',
                  _records(record['validationErrors']).join(', '),
                ),
              if (record['tenantId'] != null)
                _detail('Tenant ID', record['tenantId'].toString()),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 125,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );

  Future<void> _export() async {
    try {
      final data = await _future;
      final csv = [
        [
          'Name',
          'Phone',
          'Email',
          'Property',
          'Requirement',
          'Source',
          'Status',
          'Follow-up',
          'Type',
        ],
        for (final record in data.allRecords)
          [
            _text(record['name'], ''),
            _text(record['phone'], ''),
            _text(record['email'], ''),
            _propertyName(record),
            _text(record['requirement'], ''),
            _text(record['source'], ''),
            _text(record['status'], ''),
            _date(record['followUpAt']),
            _text(record['kind'], ''),
          ],
      ].map((row) => row.map(_csv).join(',')).join('\r\n');
      await Clipboard.setData(ClipboardData(text: csv));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Copied ${data.total} intake records as CSV.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  String _csv(String value) => '"${value.replaceAll('"', '""')}"';

  Widget _pagination(int start, int end, int total, int page, int pages) =>
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Showing $start-$end of $total enquiries',
            style: const TextStyle(color: AppColors.secondaryText),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Previous page',
                onPressed: page > 1 ? () => _changePage(page - 1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              if (pages > 0) _pageButton(1, page),
              if (page > 3) const Text('…'),
              for (var number = page - 1; number <= page + 1; number++)
                if (number > 1 && number < pages) _pageButton(number, page),
              if (page < pages - 2) const Text('…'),
              if (pages > 1) _pageButton(pages, page),
              IconButton(
                tooltip: 'Next page',
                onPressed: page < pages ? () => _changePage(page + 1) : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ],
      );

  Widget _pageButton(int number, int selected) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 2),
    child: number == selected
        ? FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(36, 36),
              padding: EdgeInsets.zero,
            ),
            onPressed: null,
            child: Text('$number'),
          )
        : OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(36, 36),
              padding: EdgeInsets.zero,
            ),
            onPressed: () => _changePage(number),
            child: Text('$number'),
          ),
  );

  void _changePage(int page) {
    if (page < 1) return;
    setState(() {
      _page = page;
      _future = _load();
    });
  }

  String _propertyName(ApiRecord record) =>
      _map(record['property'])['name']?.toString() ??
      widget.properties
          .where(
            (property) => property['id']?.toString() == record['propertyId'],
          )
          .map((property) => property['name']?.toString() ?? '')
          .firstOrNull ??
      'All Properties';

  static ApiRecord _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  static List<ApiRecord> _records(Object? value) => value is List
      ? value
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
      : <ApiRecord>[];

  static int _integer(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

  static String _count(Object? value) => _integer(value).toString();

  String _id(ApiRecord record) => record['id']?.toString() ?? '';

  static String _text(Object? value, String fallback) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  static String _date(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (date == null) return '—';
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

  static String _dateOnly(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  static String _statusLabel(String status) => switch (status) {
    'NEW' => 'Enquiry',
    'QUALIFIED' => 'Shortlisted',
    'CONVERTED' => 'Converted',
    'PENDING' => 'Application',
    'APPROVED' => 'Approved',
    'REJECTED' => 'Rejected',
    'FOLLOW_UP' => 'Follow-up',
    _ =>
      status
          .replaceAll('_', ' ')
          .toLowerCase()
          .splitMapJoin(
            RegExp(r'\b\w'),
            onMatch: (match) => match[0]!.toUpperCase(),
          ),
  };

  static String _displayError(Object error) => error is DioException
      ? _apiErrorMessage(error)
      : friendlyErrorMessage(error);
}

class _IntakeWorkspaceData {
  const _IntakeWorkspaceData({
    required this.summary,
    required this.allRecords,
    required this.records,
    required this.page,
    required this.pageSize,
  });

  static const empty = _IntakeWorkspaceData(
    summary: {
      'enquiries': 0,
      'applications': 0,
      'shortlisted': 0,
      'converted': 0,
      'followUps': 0,
      'trends': {},
      'pipeline': {},
      'trend': [],
      'sources': [],
    },
    allRecords: [],
    records: [],
    page: 1,
    pageSize: 10,
  );

  final ApiRecord summary;
  final List<ApiRecord> allRecords;
  final List<ApiRecord> records;
  final int page;
  final int pageSize;

  int get total => allRecords.length;
  int get totalPages => total == 0 ? 0 : (total + pageSize - 1) ~/ pageSize;
}

class _FunnelClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width * 0.06, 0)
    ..lineTo(size.width * 0.94, 0)
    ..lineTo(size.width * 0.84, size.height)
    ..lineTo(size.width * 0.16, size.height)
    ..close();

  @override
  bool shouldReclip(covariant _FunnelClipper oldClipper) => false;
}

class _EnquiryEditDialog extends StatefulWidget {
  const _EnquiryEditDialog({
    required this.properties,
    required this.initialPropertyId,
    this.record,
  });

  final List<ApiRecord> properties;
  final String? initialPropertyId;
  final ApiRecord? record;

  @override
  State<_EnquiryEditDialog> createState() => _EnquiryEditDialogState();
}

class _EnquiryEditDialogState extends State<_EnquiryEditDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  late final TextEditingController _emailController;
  late final TextEditingController _requirementController;
  late String? _propertyId;
  late String _source;
  DateTime? _followUpAt;
  bool _contactRequired = false;

  static const _sources = [
    'Website',
    'Referral',
    'Walk-in',
    'Social Media',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    final record = widget.record ?? const <String, dynamic>{};
    _nameController = TextEditingController(
      text: record['name']?.toString() ?? '',
    );
    _phoneController = TextEditingController(
      text: record['phone']?.toString() ?? '',
    );
    _emailController = TextEditingController(
      text: record['email']?.toString() ?? '',
    );
    _requirementController = TextEditingController(
      text: record['requirement']?.toString() ?? '',
    );
    _propertyId = widget.record == null
        ? widget.initialPropertyId
        : record['propertyId']?.toString();
    _source = record['source']?.toString() ?? 'Website';
    _followUpAt = DateTime.tryParse(record['followUpAt']?.toString() ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _requirementController.dispose();
    super.dispose();
  }

  void _save() {
    final hasContact =
        _phoneController.text.trim().isNotEmpty ||
        _emailController.text.trim().isNotEmpty;
    setState(() => _contactRequired = !hasContact);
    if (!hasContact) return;
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(context, <String, Object?>{
      'name': _nameController.text.trim(),
      'phone': _phoneController.text.trim().isEmpty
          ? null
          : _phoneController.text.trim(),
      'email': _emailController.text.trim().isEmpty
          ? null
          : _emailController.text.trim(),
      'requirement': _requirementController.text.trim().isEmpty
          ? null
          : _requirementController.text.trim(),
      'source': _source,
      'followUpAt': _followUpAt == null
          ? null
          : _EnquiryEditDialogState._dateOnly(_followUpAt!),
      'propertyId': _propertyId,
    });
  }

  static String _dateOnly(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  Future<void> _chooseFollowUp() async {
    final now = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _followUpAt ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
    );
    if (selected == null || !mounted) return;
    setState(() => _followUpAt = selected);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.record == null ? 'Add Enquiry' : 'Edit Enquiry'),
    content: SizedBox(
      width: 500,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameController,
                maxLength: 160,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (value) => value == null || value.trim().length < 2
                    ? 'Enter a name'
                    : null,
              ),
              TextFormField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Phone'),
                onChanged: (_) {
                  if (_contactRequired) {
                    setState(() => _contactRequired = false);
                  }
                },
              ),
              TextFormField(
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email'),
                onChanged: (_) {
                  if (_contactRequired) {
                    setState(() => _contactRequired = false);
                  }
                },
                validator: (value) {
                  if (value == null || value.trim().isEmpty) return null;
                  return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                          .hasMatch(value.trim())
                      ? null
                      : 'Enter a valid email address';
                },
              ),
              if (_contactRequired)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'At least a phone number or email is required.',
                    style: TextStyle(color: AppColors.error),
                  ),
                ),
              TextFormField(
                controller: _requirementController,
                maxLength: 240,
                decoration: const InputDecoration(
                  labelText: 'Requirement (e.g. Single Bed)',
                ),
              ),
              DropdownButtonFormField<String>(
                initialValue: _sources.contains(_source) ? _source : 'Other',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Source'),
                items: [
                  for (final source in _sources)
                    DropdownMenuItem(value: source, child: Text(source)),
                ],
                onChanged: (value) =>
                    setState(() => _source = value ?? 'Other'),
              ),
              if (widget.record == null)
                DropdownButtonFormField<String>(
                  initialValue: _propertyId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Property'),
                  items: [
                    for (final property in widget.properties)
                      DropdownMenuItem(
                        value: property['id']?.toString(),
                        child: Text(property['name']?.toString() ?? 'Property'),
                      ),
                  ],
                  validator: (value) =>
                      value == null ? 'Choose a property' : null,
                  onChanged: (value) => setState(() => _propertyId = value),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _followUpAt == null
                          ? 'No follow-up scheduled'
                          : 'Follow-up: ${_formatDate(_followUpAt)}',
                    ),
                  ),
                  TextButton(
                    onPressed: _chooseFollowUp,
                    child: Text(_followUpAt == null ? 'Set date' : 'Change'),
                  ),
                  if (_followUpAt != null)
                    IconButton(
                      tooltip: 'Clear follow-up date',
                      onPressed: () => setState(() => _followUpAt = null),
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _save,
        child: Text(widget.record == null ? 'Add Enquiry' : 'Save'),
      ),
    ],
  );
}

class _LeadConversionDialog extends StatefulWidget {
  const _LeadConversionDialog({required this.api, required this.propertyId});

  final OwnerAdminApi api;
  final String propertyId;

  @override
  State<_LeadConversionDialog> createState() => _LeadConversionDialogState();
}

class _LeadConversionDialogState extends State<_LeadConversionDialog> {
  late Future<List<({String id, String label})>> _beds;
  String? _bedId;
  DateTime _moveInDate = DateTime.now();

  @override
  void initState() {
    super.initState();
    _beds = _loadBeds();
  }

  Future<List<({String id, String label})>> _loadBeds() async {
    final floors = await widget.api.getData(
      '/properties/${widget.propertyId}/empty-beds',
    );
    final beds = <({String id, String label})>[];
    for (final floor in floors) {
      final floorName = floor['name']?.toString() ?? 'Floor';
      for (final room in _asRecords(floor['rooms'])) {
        final roomName = room['name']?.toString() ?? 'Room';
        for (final bed in _asRecords(room['vacantBeds'])) {
          final id = bed['id']?.toString();
          if (id == null) continue;
          beds.add((
            id: id,
            label:
                '$floorName · $roomName · ${bed['name']?.toString() ?? 'Bed'}',
          ));
        }
      }
    }
    return beds;
  }

  Future<void> _chooseMoveInDate() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _moveInDate,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (date == null || !mounted) return;
    setState(() => _moveInDate = date);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Convert Enquiry to Tenant'),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Choose a vacant bed and move-in date. No bed is assigned automatically.',
          ),
          const SizedBox(height: 14),
          FutureBuilder<List<({String id, String label})>>(
            future: _beds,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              if (snapshot.hasError) {
                return Text('Unable to load beds: ${snapshot.error}');
              }
              final beds = snapshot.requireData;
              if (beds.isEmpty) {
                return const EmptyState(
                  message: 'There are no vacant beds at this property.',
                );
              }
              return DropdownButtonFormField<String>(
                initialValue: _bedId,
                decoration: const InputDecoration(labelText: 'Vacant bed'),
                items: [
                  for (final bed in beds)
                    DropdownMenuItem(value: bed.id, child: Text(bed.label)),
                ],
                onChanged: (value) => setState(() => _bedId = value),
              );
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Expanded(child: Text('Move-in date')),
              TextButton(
                onPressed: _chooseMoveInDate,
                child: Text(_formatDate(_moveInDate)),
              ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _bedId == null
            ? null
            : () => Navigator.pop(context, {
                'bedId': _bedId!,
                'moveInDate': _dateOnly(_moveInDate),
              }),
        child: const Text('Create Tenant & Allocation'),
      ),
    ],
  );
}

List<ApiRecord> _asRecords(Object? value) => value is List
    ? value
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList()
    : <ApiRecord>[];

String _dateOnly(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

String _formatDate(DateTime? value) {
  if (value == null) return '—';
  return '${value.month.toString().padLeft(2, '0')}/${value.day.toString().padLeft(2, '0')}/${value.year}';
}
