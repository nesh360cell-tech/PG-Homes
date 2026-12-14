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
import 'support_tickets_section.dart';

const _complaintCategories = [
  'Maintenance',
  'Housekeeping',
  'Billing',
  'Facility',
  'Other',
];
const _categoryColors = [
  Color(0xFF955DFB),
  Color(0xFF01CD68),
  Color(0xFFFEB525),
  Color(0xFF2F80ED),
  Color(0xFFFD6490),
];

class ComplaintTicketsSection extends ConsumerStatefulWidget {
  const ComplaintTicketsSection({
    required this.properties,
    this.propertyId,
    this.isLoading = false,
    this.errorMessage,
    this.onRetry,
    this.allowPlatformSupport = true,
    super.key,
  });

  final List<ApiRecord> properties;
  final String? propertyId;
  final bool isLoading;
  final String? errorMessage;
  final VoidCallback? onRetry;
  final bool allowPlatformSupport;

  @override
  ConsumerState<ComplaintTicketsSection> createState() =>
      _ComplaintTicketsSectionState();
}

class _ComplaintTicketsSectionState
    extends ConsumerState<ComplaintTicketsSection> {
  static const _pageSize = 5;

  final _searchController = TextEditingController();
  late Future<_ComplaintWorkspaceData> _future;
  late String? _propertyFilter;
  String? _categoryFilter;
  String? _priorityFilter;
  String? _statusFilter;
  String _selectedTab = 'ALL';
  int _page = 1;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  List<ApiRecord> get _authorizedProperties => widget.properties
      .where((property) {
        final id = property['id']?.toString();
        return id != null &&
            (ref
                    .read(authControllerProvider)
                    .session
                    ?.can('complaint.manage', propertyId: id) ??
                false);
      })
      .toList(growable: false);

  List<ApiRecord> get _visibleProperties {
    final properties = _authorizedProperties;
    if (_propertyFilter == null) return properties;
    return properties
        .where((property) => property['id']?.toString() == _propertyFilter)
        .toList(growable: false);
  }

  bool _canCreateForProperty(String? propertyId) {
    final session = ref.read(authControllerProvider).session;
    return session?.can('complaint.create', propertyId: propertyId) == true ||
        (session?.roleKey != 'ops' &&
            session?.can('complaint.manage', propertyId: propertyId) == true);
  }

  @override
  void initState() {
    super.initState();
    _propertyFilter = widget.propertyId;
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant ComplaintTicketsSection oldWidget) {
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

  String? get _effectiveStatus => switch (_selectedTab) {
    'OPEN' => 'OPEN',
    'IN_PROGRESS' => 'IN_PROGRESS',
    'RESOLVED' => 'RESOLVED',
    _ => _statusFilter,
  };

  Map<String, Object?> get _query => {
    'search': _searchController.text.trim().isEmpty
        ? null
        : _searchController.text.trim(),
    'category': _categoryFilter,
    'priority': _priorityFilter,
    'status': _effectiveStatus,
    'overdue': _selectedTab == 'OVERDUE' ? true : null,
  };

  Future<_ComplaintWorkspaceData> _load() async {
    final properties = _visibleProperties;
    if (properties.isEmpty) return _ComplaintWorkspaceData.empty;
    final query = _query;
    final values = await Future.wait(
      properties.map((property) async {
        final id = property['id']?.toString();
        if (id == null || id.isEmpty) {
          throw const FormatException('A property record is missing its ID.');
        }
        final path = '/properties/$id/complaints';
        final responses = await Future.wait<Object>([
          _api.getRecord('$path/summary'),
          _api.getAllPages(path, limit: 100, query: query),
        ]);
        return (
          summary: responses[0] as ApiRecord,
          records: responses[1] as List<ApiRecord>,
        );
      }),
    );
    final summary = _aggregate(values.map((value) => value.summary).toList());
    final records =
        values.expand((value) => value.records).toList(growable: false)
          ..sort(_compareComplaints);
    final offset = (_page - 1) * _pageSize;
    return _ComplaintWorkspaceData(
      summary: summary,
      records: records,
      pageRecords: records.skip(offset).take(_pageSize).toList(),
      page: _page,
      pageSize: _pageSize,
    );
  }

  static ApiRecord _aggregate(List<ApiRecord> summaries) {
    int total(String key) =>
        summaries.fold<int>(0, (sum, item) => sum + _int(item[key]));
    final categories = <String, int>{};
    final months = <String, int>{};
    var resolvedCount = 0;
    var onTimeCount = 0;
    var hoursTotal = 0.0;
    var breaches = 0;
    for (final summary in summaries) {
      for (final item in _records(summary['categories'])) {
        final name = item['category']?.toString() ?? 'Other';
        categories[name] = (categories[name] ?? 0) + _int(item['count']);
      }
      for (final item in _records(summary['trend'])) {
        final month = item['month']?.toString() ?? '';
        months[month] = (months[month] ?? 0) + _int(item['count']);
      }
      final resolution = _map(summary['resolution']);
      resolvedCount += _int(resolution['resolvedCount']);
      onTimeCount += _int(resolution['onTimeCount']);
      hoursTotal += _number(resolution['resolutionHoursTotal']);
      breaches += _int(resolution['breaches']);
    }
    final monthLabels = summaries.isEmpty
        ? <String>[]
        : _records(summaries.first['trend'])
              .map((item) => item['month']?.toString() ?? '')
              .toList(growable: false);
    final totalResolved = resolvedCount;
    return {
      'total': total('total'),
      'open': total('open'),
      'inProgress': total('inProgress'),
      'resolved': total('resolved'),
      'overdue': total('overdue'),
      'slaHours': summaries.isEmpty ? 48 : _int(summaries.first['slaHours']),
      'categories': [
        for (final entry
            in categories.entries.toList()
              ..sort((first, second) => second.value.compareTo(first.value)))
          {'category': entry.key, 'count': entry.value},
      ],
      'trend': [
        for (final month in monthLabels)
          {'month': month, 'count': months[month] ?? 0},
      ],
      'resolution': {
        'resolvedCount': totalResolved,
        'onTimeCount': onTimeCount,
        'onTimePercent': totalResolved == 0
            ? null
            : (onTimeCount * 100 / totalResolved).round(),
        'resolutionHoursTotal': hoursTotal,
        'averageResolutionHours': totalResolved == 0
            ? null
            : hoursTotal / totalResolved,
        'breaches': breaches,
      },
    };
  }

  static int _compareComplaints(ApiRecord first, ApiRecord second) {
    final firstDate = DateTime.tryParse(first['createdAt']?.toString() ?? '');
    final secondDate = DateTime.tryParse(second['createdAt']?.toString() ?? '');
    return secondDate?.compareTo(firstDate ?? DateTime(0)) ?? 0;
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _page = 1;
      _future = _load();
    });
  }

  void _applyFilters() {
    setState(() {
      _page = 1;
      _future = _load();
    });
  }

  void _clearFilters() {
    setState(() {
      _searchController.clear();
      _propertyFilter = widget.propertyId;
      _categoryFilter = null;
      _priorityFilter = null;
      _statusFilter = null;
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

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading) {
      return const LoadingState(message: 'Loading complaint tickets…');
    }
    if (widget.errorMessage != null) {
      return ErrorState(message: widget.errorMessage!, onRetry: widget.onRetry);
    }
    return FutureBuilder<_ComplaintWorkspaceData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LoadingState(message: 'Loading complaint tickets…');
        }
        if (snapshot.hasError) {
          return ErrorState(
            message: _errorMessage(snapshot.error!),
            onRetry: _reload,
          );
        }
        final data = snapshot.requireData;
        return LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 700;
            return ListView(
              padding: EdgeInsets.all(compact ? 16 : 24),
              children: [
                PageHeader(
                  title: 'Support Tickets',
                  subtitle:
                      'Manage resident complaints, assignments and resolution.',
                  trailing: _headerActions(),
                ),
                const SizedBox(height: 16),
                _kpis(data.summary),
                const SizedBox(height: 16),
                _tabs(data.summary),
                const SizedBox(height: 12),
                _filters(compact, data.summary),
                const SizedBox(height: 16),
                _charts(data.summary, compact),
                const SizedBox(height: 18),
                _ticketList(data, compact),
              ],
            );
          },
        );
      },
    );
  }

  Widget _headerActions() {
    final session = ref.read(authControllerProvider).session;
    final canCreate = _authorizedProperties.any(
      (property) => _canCreateForProperty(property['id']?.toString()),
    );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.end,
      children: [
        if (widget.allowPlatformSupport &&
            session?.can('support.ticket.read') == true)
          OutlinedButton.icon(
            onPressed: _openPlatformSupport,
            icon: const Icon(Icons.support_agent_outlined),
            label: const Text('Contact platform support'),
          ),
        if (session?.can('organization.update') == true)
          IconButton(
            tooltip: 'Configure complaint SLA',
            onPressed: _editSla,
            icon: const Icon(Icons.timer_outlined),
          ),
        IconButton(
          tooltip: 'Refresh tickets',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
        if (session?.can('export.create') == true)
          OutlinedButton.icon(
            onPressed: _export,
            icon: const Icon(Icons.download_outlined),
            label: const Text('Export'),
          ),
        if (canCreate)
          FilledButton.icon(
            onPressed: _createTicket,
            icon: const Icon(Icons.add),
            label: const Text('Create Ticket'),
          ),
      ],
    );
  }

  Widget _kpis(ApiRecord summary) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth < 560 ? 2 : 5;
      const gap = 9.0;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      final entries = [
        (
          label: 'Total Tickets',
          key: 'total',
          icon: Icons.forum_outlined,
          tint: AppColors.kpiPurple,
          color: AppColors.kpiPurpleIcon,
        ),
        (
          label: 'Open',
          key: 'open',
          icon: Icons.folder_open_outlined,
          tint: AppColors.kpiBlue,
          color: AppColors.kpiBlueIcon,
        ),
        (
          label: 'In Progress',
          key: 'inProgress',
          icon: Icons.sync,
          tint: AppColors.kpiOrange,
          color: AppColors.kpiOrangeIcon,
        ),
        (
          label: 'Resolved',
          key: 'resolved',
          icon: Icons.check_circle_outline,
          tint: AppColors.kpiGreen,
          color: AppColors.kpiGreenIcon,
        ),
        (
          label: 'Overdue',
          key: 'overdue',
          icon: Icons.error_outline,
          tint: AppColors.kpiPink,
          color: AppColors.kpiPinkIcon,
        ),
      ];
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final item in entries)
            SizedBox(
              width: width,
              child: KpiCard(
                width: width,
                label: item.label,
                value: _int(summary[item.key]).toString(),
                icon: item.icon,
                tint: item.tint,
                iconColor: item.color,
              ),
            ),
        ],
      );
    },
  );

  Widget _tabs(ApiRecord summary) {
    final tabs = [
      ('ALL', 'All', _int(summary['total'])),
      ('OPEN', 'Open', _int(summary['open'])),
      ('IN_PROGRESS', 'In Progress', _int(summary['inProgress'])),
      ('RESOLVED', 'Resolved', _int(summary['resolved'])),
      ('OVERDUE', 'Overdue', _int(summary['overdue'])),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final tab in tabs)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text('${tab.$2} (${tab.$3})'),
                selected: _selectedTab == tab.$1,
                selectedColor: AppColors.primary,
                labelStyle: TextStyle(
                  color: _selectedTab == tab.$1 ? Colors.white : AppColors.text,
                  fontWeight: FontWeight.w700,
                ),
                onSelected: (_) {
                  setState(() {
                    _selectedTab = tab.$1;
                    _page = 1;
                    _future = _load();
                  });
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _filters(bool compact, ApiRecord summary) {
    final categories =
        _records(summary['categories'])
            .map((item) => item['category']?.toString() ?? 'Other')
            .toSet()
            .toList()
          ..sort();
    return Wrap(
      spacing: 9,
      runSpacing: 9,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: compact ? double.infinity : 270,
          child: TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _applyFilters(),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search ticket ID, subject or tenant…',
              isDense: true,
            ),
          ),
        ),
        _filterDropdown(
          label: 'All Properties',
          value: _propertyFilter,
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
        _filterDropdown(
          label: 'All Categories',
          value: _categoryFilter,
          options: [for (final item in categories) (id: item, label: item)],
          onChanged: (value) => _categoryFilter = value,
          compact: compact,
        ),
        _filterDropdown(
          label: 'All Priority',
          value: _priorityFilter,
          options: const [
            (id: 'HIGH', label: 'High'),
            (id: 'MEDIUM', label: 'Medium'),
            (id: 'LOW', label: 'Low'),
          ],
          onChanged: (value) => _priorityFilter = value,
          compact: compact,
        ),
        _filterDropdown(
          label: 'All Status',
          value: _statusFilter,
          options: const [
            (id: 'OPEN', label: 'Open'),
            (id: 'IN_PROGRESS', label: 'In Progress'),
            (id: 'RESOLVED', label: 'Resolved'),
            (id: 'CLOSED', label: 'Closed'),
          ],
          onChanged: (value) => _statusFilter = value,
          compact: compact,
        ),
        FilledButton(onPressed: _applyFilters, child: const Text('Apply')),
        OutlinedButton(onPressed: _clearFilters, child: const Text('Clear')),
      ],
    );
  }

  Widget _filterDropdown({
    required String label,
    required String? value,
    required List<({String id, String label})> options,
    required ValueChanged<String?> onChanged,
    required bool compact,
  }) => SizedBox(
    width: compact ? double.infinity : 160,
    child: DropdownButtonFormField<String?>(
      key: ValueKey('$label:$value:${options.length}'),
      initialValue: value,
      isExpanded: true,
      decoration: const InputDecoration(isDense: true),
      hint: Text(label, overflow: TextOverflow.ellipsis),
      items: [
        DropdownMenuItem<String?>(value: null, child: Text(label)),
        for (final option in options)
          DropdownMenuItem<String?>(
            value: option.id,
            child: Text(option.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: onChanged,
    ),
  );

  Widget _charts(ApiRecord summary, bool compact) {
    final cards = [
      _chartCard('Tickets by Category', _categoryChart(summary)),
      _chartCard('Ticket Trend (Last 6 Months)', _trendChart(summary)),
      _chartCard('SLA / Resolution', _resolutionChart(summary)),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        if (compact || constraints.maxWidth < 1000) {
          return Column(
            children: [
              for (final card in cards) ...[card, const SizedBox(height: 10)],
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
      },
    );
  }

  Widget _chartCard(String title, Widget child) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          child,
        ],
      ),
    ),
  );

  Widget _categoryChart(ApiRecord summary) {
    final categories = _records(summary['categories']);
    final total = categories.fold<int>(
      0,
      (sum, item) => sum + _int(item['count']),
    );
    if (categories.isEmpty) {
      return const SizedBox(
        height: 170,
        child: EmptyState(message: 'No tickets'),
      );
    }
    return SizedBox(
      height: 175,
      child: Row(
        children: [
          SizedBox(
            width: 140,
            child: Stack(
              alignment: Alignment.center,
              children: [
                fl.PieChart(
                  fl.PieChartData(
                    centerSpaceRadius: 38,
                    sectionsSpace: 2,
                    startDegreeOffset: -90,
                    pieTouchData: fl.PieTouchData(enabled: false),
                    sections: [
                      for (var index = 0; index < categories.length; index++)
                        fl.PieChartSectionData(
                          value: _int(categories[index]['count']).toDouble(),
                          color:
                              _categoryColors[index % _categoryColors.length],
                          radius: 22,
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
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 20,
                      ),
                    ),
                    const Text('Tickets', style: TextStyle(fontSize: 10)),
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
                for (var index = 0; index < categories.length; index++)
                  _categoryLegend(categories[index], index, total),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _categoryLegend(ApiRecord category, int index, int total) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: _categoryColors[index % _categoryColors.length],
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            category['category']?.toString() ?? 'Other',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10),
          ),
        ),
        Text(
          '${total == 0 ? 0 : (_int(category['count']) * 100 / total).round()}%',
          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );

  Widget _trendChart(ApiRecord summary) {
    final points = _records(summary['trend']);
    final values = points.map((point) => _int(point['count'])).toList();
    final maximum = values.fold<int>(0, math.max);
    return SizedBox(
      height: 175,
      child: fl.LineChart(
        fl.LineChartData(
          minY: 0,
          maxY: maximum == 0 ? 1 : maximum.toDouble() * 1.2,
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
              sideTitles: fl.SideTitles(showTitles: true, reservedSize: 28),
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
              color: AppColors.chartPurpleStart,
              barWidth: 3,
              dotData: const fl.FlDotData(show: true),
              belowBarData: fl.BarAreaData(
                show: true,
                color: AppColors.chartPink.withValues(alpha: 0.15),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _resolutionChart(ApiRecord summary) {
    final resolution = _map(summary['resolution']);
    final percent = resolution['onTimePercent'];
    final onTime = percent is num ? percent.round().clamp(0, 100) : 0;
    final average = resolution['averageResolutionHours'];
    return SizedBox(
      height: 175,
      child: Row(
        children: [
          SizedBox(
            width: 130,
            height: 130,
            child: Stack(
              alignment: Alignment.center,
              children: [
                fl.PieChart(
                  fl.PieChartData(
                    centerSpaceRadius: 42,
                    sectionsSpace: 0,
                    startDegreeOffset: -90,
                    pieTouchData: fl.PieTouchData(enabled: false),
                    sections: [
                      fl.PieChartSectionData(
                        value: onTime == 0 ? 0.01 : onTime.toDouble(),
                        color: AppColors.collected,
                        radius: 14,
                        showTitle: false,
                      ),
                      fl.PieChartSectionData(
                        value: (100 - onTime).toDouble().clamp(0.01, 100),
                        color: AppColors.border,
                        radius: 14,
                        showTitle: false,
                      ),
                    ],
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      percent is num ? '${percent.round()}%' : '—',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 19,
                      ),
                    ),
                    const Text('On-time', style: TextStyle(fontSize: 10)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Avg. Resolution',
                  style: TextStyle(
                    fontSize: 10,
                    color: AppColors.secondaryText,
                  ),
                ),
                Text(
                  average is num ? '${average.toStringAsFixed(1)} hrs' : '—',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                const Text(
                  'SLA Breaches',
                  style: TextStyle(
                    fontSize: 10,
                    color: AppColors.secondaryText,
                  ),
                ),
                Text(
                  '${_int(resolution['breaches'])} Tickets',
                  style: const TextStyle(
                    color: AppColors.errorText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  'SLA ${_int(summary['slaHours'])} hrs',
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppColors.secondaryText,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _ticketList(_ComplaintWorkspaceData data, bool compact) {
    final total = data.records.length;
    final pages = math.max(1, (total + _pageSize - 1) ~/ _pageSize);
    final first = total == 0 ? 0 : (_page - 1) * _pageSize + 1;
    final last = math.min(_page * _pageSize, total);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Ticket List',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Text('SLA ${_int(data.summary['slaHours'])}h'),
          ],
        ),
        const SizedBox(height: 10),
        if (total == 0)
          const EmptyState(
            message: 'No resident complaints match these filters.',
          )
        else if (compact)
          ...data.pageRecords.map(_ticketCard)
        else
          _ticketTable(data.pageRecords),
        const SizedBox(height: 10),
        _pagination(first, last, total, _page, pages),
      ],
    );
  }

  Widget _ticketTable(List<ApiRecord> records) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(14),
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowColor: const WidgetStatePropertyAll(AppColors.tableHeader),
        columns: const [
          DataColumn(label: Text('Ticket ID')),
          DataColumn(label: Text('Subject')),
          DataColumn(label: Text('Tenant / Raised By')),
          DataColumn(label: Text('Property')),
          DataColumn(label: Text('Category')),
          DataColumn(label: Text('Priority')),
          DataColumn(label: Text('Status')),
          DataColumn(label: Text('Created On')),
          DataColumn(label: Text('Assignee')),
          DataColumn(label: Text('Actions')),
        ],
        rows: [
          for (final record in records)
            DataRow(
              cells: [
                DataCell(Text(_ticketNumber(record))),
                DataCell(
                  SizedBox(
                    width: 180,
                    child: Text(
                      _text(record['subject'], 'Ticket'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                DataCell(_tenantCell(record)),
                DataCell(Text(_propertyName(record))),
                DataCell(_categoryChip(_text(record['category'], 'Other'))),
                DataCell(_priorityChip(_text(record['priority'], 'MEDIUM'))),
                DataCell(_statusChip(_text(record['status'], 'OPEN'))),
                DataCell(Text(_date(record['createdAt']))),
                DataCell(_assignee(record)),
                DataCell(
                  IconButton(
                    tooltip: 'View ticket details',
                    onPressed: () => _viewTicket(record),
                    icon: const Icon(Icons.visibility_outlined),
                  ),
                ),
              ],
            ),
        ],
      ),
    ),
  );

  Widget _ticketCard(ApiRecord record) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => _viewTicket(record),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 21,
              backgroundColor: AppColors.kpiPurple,
              child: Icon(
                _categoryIcon(_text(record['category'], '')),
                color: AppColors.kpiPurpleIcon,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _ticketNumber(record),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      _statusChip(_text(record['status'], 'OPEN')),
                    ],
                  ),
                  Text(
                    _text(record['subject'], 'Ticket'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    '${_tenantName(record)} · ${_propertyName(record)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.secondaryText,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    children: [
                      _categoryChip(_text(record['category'], 'Other')),
                      _priorityChip(_text(record['priority'], 'MEDIUM')),
                      Text(
                        _date(record['createdAt']),
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.secondaryText,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: AppColors.secondaryText),
          ],
        ),
      ),
    ),
  );

  Widget _tenantCell(ApiRecord record) => SizedBox(
    width: 150,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _tenantName(record),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        if (_room(record).isNotEmpty)
          Text(
            _room(record),
            style: const TextStyle(
              fontSize: 10,
              color: AppColors.secondaryText,
            ),
          ),
      ],
    ),
  );

  Widget _assignee(ApiRecord record) {
    final assignee = _map(record['assignee']);
    final name = assignee['name']?.toString();
    if (name == null || name.isEmpty) {
      return const Text('Unassigned', style: TextStyle(fontSize: 11));
    }
    return Tooltip(
      message: name,
      child: CircleAvatar(
        radius: 15,
        backgroundColor: AppColors.kpiBlue,
        child: Text(
          _initials(name),
          style: const TextStyle(
            color: AppColors.kpiBlueIcon,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _categoryChip(String category) =>
      _chip(category, AppColors.kpiPurple, AppColors.kpiPurpleIcon);

  Widget _priorityChip(String priority) {
    final values = switch (priority) {
      'HIGH' => (AppColors.errorContainer, AppColors.errorText, 'High'),
      'LOW' => (AppColors.successContainer, AppColors.successText, 'Low'),
      _ => (AppColors.warningContainer, AppColors.warningText, 'Medium'),
    };
    return _chip(values.$3, values.$1, values.$2);
  }

  Widget _statusChip(String status) {
    final values = switch (status) {
      'OPEN' => (AppColors.kpiPink, AppColors.errorText, 'Open'),
      'IN_PROGRESS' => (
        AppColors.secondaryContainer,
        AppColors.secondary,
        'In Progress',
      ),
      'RESOLVED' || 'CLOSED' => (
        AppColors.successContainer,
        AppColors.successText,
        'Resolved',
      ),
      _ => (AppColors.neutralContainer, AppColors.secondaryText, status),
    };
    return _chip(values.$3, values.$1, values.$2);
  }

  Widget _chip(String label, Color background, Color foreground) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: foreground,
        fontSize: 10,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _pagination(int first, int last, int total, int page, int pages) =>
      LayoutBuilder(
        builder: (context, constraints) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: constraints.maxWidth < 440
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('Showing $first-$last of $total tickets'),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: _pageButtons(page, pages),
                    ),
                  ],
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text('Showing $first-$last of $total tickets'),
                    ..._pageButtons(page, pages),
                  ],
                ),
        ),
      );

  List<Widget> _pageButtons(int page, int pages) => [
    IconButton(
      tooltip: 'Previous page',
      onPressed: page > 1 ? () => setState(() => _page--) : null,
      icon: const Icon(Icons.chevron_left),
    ),
    for (var index = 1; index <= pages; index++)
      if (pages <= 5 ||
          (index == 1 || index == pages || (index - page).abs() <= 1))
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: TextButton(
            onPressed: () => setState(() => _page = index),
            style: TextButton.styleFrom(
              backgroundColor: index == page ? AppColors.primary : null,
              foregroundColor: index == page ? Colors.white : AppColors.text,
              minimumSize: const Size(36, 36),
              padding: EdgeInsets.zero,
            ),
            child: Text('$index'),
          ),
        ),
    IconButton(
      tooltip: 'Next page',
      onPressed: page < pages ? () => setState(() => _page++) : null,
      icon: const Icon(Icons.chevron_right),
    ),
  ];

  Future<void> _createTicket() async {
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (context) => _CreateComplaintDialog(
        properties: _authorizedProperties
            .where(
              (property) => _canCreateForProperty(property['id']?.toString()),
            )
            .toList(growable: false),
        initialPropertyId: _propertyFilter ?? widget.propertyId,
      ),
    );
    if (result == null || !mounted) return;
    final propertyId = result.remove('propertyId')?.toString();
    if (propertyId == null) return;
    try {
      await _api.post('/properties/$propertyId/complaints', result);
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Ticket created.')));
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _viewTicket(ApiRecord record) async {
    final propertyId = record['propertyId']?.toString();
    final ticketId = record['id']?.toString();
    if (propertyId == null || ticketId == null) return;
    final session = ref.read(authControllerProvider).session;
    final canManage =
        session?.can('complaint.manage', propertyId: propertyId) ?? false;
    final canReply =
        canManage ||
        (session?.can('complaint.create', propertyId: propertyId) ?? false);
    final updated = await showDialog<bool>(
      context: context,
      builder: (context) => _ComplaintDetailDialog(
        api: _api,
        propertyId: propertyId,
        complaintId: ticketId,
        canManage: canManage,
        canAssign: canManage && session?.roleKey != 'ops',
        canReply: canReply,
      ),
    );
    if (updated == true && mounted) _reload();
  }

  Future<void> _editSla() async {
    final properties = _authorizedProperties;
    if (properties.isEmpty) return;
    final propertyId =
        _propertyFilter ??
        widget.propertyId ??
        properties.first['id']?.toString();
    if (propertyId == null) return;
    final currentSla = await _future.then(
      (data) => _int(data.summary['slaHours']),
    );
    if (!mounted) return;
    final controller = TextEditingController(text: '$currentSla');
    final value = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Complaint SLA'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Hours before a ticket is overdue',
            helperText: 'Choose between 1 and 720 hours.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final hours = int.tryParse(controller.text.trim());
              if (hours != null && hours >= 1 && hours <= 720) {
                Navigator.pop(context, hours);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    try {
      await _api.patch('/properties/$propertyId/complaints/sla', {
        'complaintSlaHours': value,
      });
      _reload();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _export() async {
    final data = await _future;
    final rows = <List<String>>[
      [
        'Ticket ID',
        'Subject',
        'Tenant',
        'Property',
        'Category',
        'Priority',
        'Status',
        'Created On',
      ],
      for (final record in data.records)
        [
          _ticketNumber(record),
          _text(record['subject'], ''),
          _tenantName(record),
          _propertyName(record),
          _text(record['category'], 'Other'),
          _text(record['priority'], 'MEDIUM'),
          _text(record['status'], ''),
          _date(record['createdAt']),
        ],
    ];
    final csv = rows.map((row) => row.map(_csv).join(',')).join('\n');
    await Clipboard.setData(ClipboardData(text: csv));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Ticket CSV copied to clipboard.')),
    );
  }

  void _openPlatformSupport() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Contact platform support')),
          body: const SafeArea(child: OrganizationSupportTicketsSection()),
        ),
      ),
    );
  }

  String _propertyName(ApiRecord record) =>
      _map(record['property'])['name']?.toString() ??
      widget.properties
          .where(
            (property) => property['id']?.toString() == record['propertyId'],
          )
          .map((property) => property['name']?.toString() ?? '')
          .firstWhere((name) => name.isNotEmpty, orElse: () => 'Property');

  static String _tenantName(ApiRecord record) {
    final tenant = _map(record['tenant']);
    if (tenant.isEmpty) {
      final messages = _records(record['messages']);
      final creator = messages.isEmpty
          ? <String, Object?>{}
          : _map(messages.first['creator']);
      return creator['name']?.toString() ?? 'Raised by staff';
    }
    final name = '${tenant['firstName'] ?? ''} ${tenant['lastName'] ?? ''}'
        .trim();
    return name.isEmpty ? 'Tenant' : name;
  }

  static String _room(ApiRecord record) {
    final tenant = _map(record['tenant']);
    final allocations = _records(tenant['allocations']);
    if (allocations.isEmpty) return '';
    final bed = _map(allocations.first['bed']);
    final roomName = _map(bed['room'])['name']?.toString() ?? '';
    final bedName = bed['name']?.toString() ?? '';
    return [roomName, bedName].where((value) => value.isNotEmpty).join(' · ');
  }

  static String _ticketNumber(ApiRecord record) =>
      'TKT-${_int(record['ticketNumber']).toString().padLeft(5, '0')}';

  static String _date(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return '—';
    return '${date.day.toString().padLeft(2, '0')} ${_month(date.month)} ${date.year}';
  }

  static String _month(int month) => const [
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
  ][month - 1];

  static String _initials(String name) => name
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .take(2)
      .map((part) => part.characters.first.toUpperCase())
      .join();

  static IconData _categoryIcon(String category) {
    final value = category.toLowerCase();
    if (value.contains('maintenance')) return Icons.build_outlined;
    if (value.contains('house')) return Icons.cleaning_services_outlined;
    if (value.contains('bill')) return Icons.receipt_long_outlined;
    if (value.contains('facil')) return Icons.apartment_outlined;
    return Icons.support_agent_outlined;
  }

  static String _text(Object? value, String fallback) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  static String _csv(String value) => '"${value.replaceAll('"', '""')}"';

  static int _int(Object? value) =>
      value is num ? value.toInt() : int.tryParse(value?.toString() ?? '') ?? 0;

  static double _number(Object? value) => value is num
      ? value.toDouble()
      : double.tryParse(value?.toString() ?? '') ?? 0;

  static ApiRecord _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  static List<ApiRecord> _records(Object? value) => value is List
      ? value
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList(growable: false)
      : const [];

  static String _errorMessage(Object error) => error is DioException
      ? _apiErrorMessage(error)
      : friendlyErrorMessage(error);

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
}

class ResidentComplaintsSection extends ConsumerStatefulWidget {
  const ResidentComplaintsSection({required this.propertyId, super.key});

  final String propertyId;

  @override
  ConsumerState<ResidentComplaintsSection> createState() =>
      _ResidentComplaintsSectionState();
}

class _ResidentComplaintsSectionState
    extends ConsumerState<ResidentComplaintsSection> {
  late Future<List<ApiRecord>> _future;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<ApiRecord>> _load() => _api.getAllPages(
    '/properties/${widget.propertyId}/complaints',
    limit: 100,
  );

  void _reload() {
    if (!mounted) return;
    setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<ApiRecord>>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LoadingState(message: 'Loading your complaints…');
      }
      if (snapshot.hasError) {
        return ErrorState(
          message: _ComplaintTicketsSectionState._errorMessage(snapshot.error!),
          onRetry: _reload,
        );
      }
      final records = snapshot.requireData;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          PageHeader(
            title: 'My complaints',
            subtitle: 'Track your tickets and reply to the property team.',
            trailing: FilledButton.icon(
              onPressed: _createTicket,
              icon: const Icon(Icons.add),
              label: const Text('Create Ticket'),
            ),
          ),
          const SizedBox(height: 14),
          if (records.isEmpty)
            const EmptyState(message: 'You have not submitted any complaints.')
          else
            for (final record in records) _residentTicketCard(record),
        ],
      );
    },
  );

  Widget _residentTicketCard(ApiRecord record) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    child: ListTile(
      leading: CircleAvatar(
        backgroundColor: AppColors.kpiPurple,
        child: Icon(
          _ComplaintTicketsSectionState._categoryIcon(
            record['category']?.toString() ?? '',
          ),
          color: AppColors.kpiPurpleIcon,
        ),
      ),
      title: Text(record['subject']?.toString() ?? 'Complaint'),
      subtitle: Text(
        '${_ComplaintTicketsSectionState._ticketNumber(record)} · ${record['category'] ?? 'Other'}',
      ),
      trailing: AppStatusChip(status: record['status']?.toString() ?? 'OPEN'),
      onTap: () => _viewTicket(record),
    ),
  );

  Future<void> _createTicket() async {
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (context) => _CreateComplaintDialog(
        properties: [
          {'id': widget.propertyId, 'name': 'Current property'},
        ],
        initialPropertyId: widget.propertyId,
      ),
    );
    if (result == null || !mounted) return;
    result.remove('propertyId');
    try {
      await _api.post('/properties/${widget.propertyId}/complaints', result);
      if (!mounted) return;
      _reload();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyErrorMessage(error))));
    }
  }

  Future<void> _viewTicket(ApiRecord record) async {
    final id = record['id']?.toString();
    if (id == null) return;
    final updated = await showDialog<bool>(
      context: context,
      builder: (context) => _ComplaintDetailDialog(
        api: _api,
        propertyId: widget.propertyId,
        complaintId: id,
        canManage: false,
        canAssign: false,
        canReply: true,
      ),
    );
    if (updated == true && mounted) _reload();
  }
}

class _ComplaintWorkspaceData {
  const _ComplaintWorkspaceData({
    required this.summary,
    required this.records,
    required this.pageRecords,
    required this.page,
    required this.pageSize,
  });

  static const empty = _ComplaintWorkspaceData(
    summary: {
      'total': 0,
      'open': 0,
      'inProgress': 0,
      'resolved': 0,
      'overdue': 0,
      'slaHours': 48,
      'categories': <Object?>[],
      'trend': <Object?>[],
      'resolution': <String, Object?>{},
    },
    records: [],
    pageRecords: [],
    page: 1,
    pageSize: 5,
  );

  final ApiRecord summary;
  final List<ApiRecord> records;
  final List<ApiRecord> pageRecords;
  final int page;
  final int pageSize;
}

class _CreateComplaintDialog extends StatefulWidget {
  const _CreateComplaintDialog({
    required this.properties,
    required this.initialPropertyId,
  });

  final List<ApiRecord> properties;
  final String? initialPropertyId;

  @override
  State<_CreateComplaintDialog> createState() => _CreateComplaintDialogState();
}

class _CreateComplaintDialogState extends State<_CreateComplaintDialog> {
  final _formKey = GlobalKey<FormState>();
  final _subject = TextEditingController();
  final _description = TextEditingController();
  late String? _propertyId;
  String _category = _complaintCategories.first;
  String _priority = 'MEDIUM';

  @override
  void initState() {
    super.initState();
    _propertyId = widget.initialPropertyId;
  }

  @override
  void dispose() {
    _subject.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Create Ticket'),
    content: SizedBox(
      width: 500,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.properties.length > 1)
                DropdownButtonFormField<String>(
                  initialValue: _propertyId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Property'),
                  items: [
                    for (final property in widget.properties)
                      DropdownMenuItem(
                        value: property['id']?.toString(),
                        child: Text(
                          property['name']?.toString() ?? 'Property',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  validator: (value) =>
                      value == null ? 'Choose a property' : null,
                  onChanged: (value) => setState(() => _propertyId = value),
                ),
              TextFormField(
                controller: _subject,
                maxLength: 160,
                decoration: const InputDecoration(labelText: 'Subject'),
                validator: (value) => value == null || value.trim().length < 3
                    ? 'Enter a subject'
                    : null,
              ),
              DropdownButtonFormField<String>(
                initialValue: _category,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  for (final category in _complaintCategories)
                    DropdownMenuItem(value: category, child: Text(category)),
                ],
                onChanged: (value) => setState(
                  () => _category = value ?? _complaintCategories.first,
                ),
              ),
              DropdownButtonFormField<String>(
                initialValue: _priority,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Priority'),
                items: const [
                  DropdownMenuItem(value: 'HIGH', child: Text('High')),
                  DropdownMenuItem(value: 'MEDIUM', child: Text('Medium')),
                  DropdownMenuItem(value: 'LOW', child: Text('Low')),
                ],
                onChanged: (value) =>
                    setState(() => _priority = value ?? 'MEDIUM'),
              ),
              TextFormField(
                controller: _description,
                maxLength: 5000,
                minLines: 3,
                maxLines: 6,
                decoration: const InputDecoration(
                  labelText: 'Describe the issue',
                  alignLabelWithHint: true,
                ),
                validator: (value) => value == null || value.trim().length < 3
                    ? 'Enter at least 3 characters'
                    : null,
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
        onPressed: () {
          if (!_formKey.currentState!.validate()) return;
          Navigator.pop(context, <String, Object?>{
            'propertyId': _propertyId,
            'subject': _subject.text.trim(),
            'description': _description.text.trim(),
            'category': _category,
            'priority': _priority,
          });
        },
        child: const Text('Create Ticket'),
      ),
    ],
  );
}

class _ComplaintDetailDialog extends StatefulWidget {
  const _ComplaintDetailDialog({
    required this.api,
    required this.propertyId,
    required this.complaintId,
    required this.canManage,
    required this.canAssign,
    required this.canReply,
  });

  final OwnerAdminApi api;
  final String propertyId;
  final String complaintId;
  final bool canManage;
  final bool canAssign;
  final bool canReply;

  @override
  State<_ComplaintDetailDialog> createState() => _ComplaintDetailDialogState();
}

class _ComplaintDetailDialogState extends State<_ComplaintDetailDialog> {
  final _replyController = TextEditingController();
  late Future<ApiRecord> _future;
  late Future<List<ApiRecord>> _assigneesFuture;
  ApiRecord? _ticket;
  bool _saving = false;
  bool _changed = false;

  String get _path =>
      '/properties/${widget.propertyId}/complaints/${widget.complaintId}';

  @override
  void initState() {
    super.initState();
    _future = _loadTicket();
    _assigneesFuture = widget.canAssign
        ? widget.api.getData(
            '/properties/${widget.propertyId}/complaints/assignees',
          )
        : Future.value(const []);
  }

  @override
  void dispose() {
    _replyController.dispose();
    super.dispose();
  }

  Future<ApiRecord> _loadTicket() async {
    final ticket = await widget.api.getRecord(_path);
    _ticket = ticket;
    return ticket;
  }

  Future<void> _update(Map<String, Object?> changes) async {
    setState(() => _saving = true);
    try {
      final updated = await widget.api.patch(_path, changes);
      if (!mounted) return;
      setState(() {
        _ticket = updated;
        _saving = false;
        _changed = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showError(error);
    }
  }

  Future<void> _reply() async {
    final body = _replyController.text.trim();
    if (body.isEmpty) return;
    setState(() => _saving = true);
    try {
      final updated = await widget.api.post('$_path/messages', {'body': body});
      if (!mounted) return;
      _replyController.clear();
      setState(() {
        _ticket = updated;
        _saving = false;
        _changed = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showError(error);
    }
  }

  void _showError(Object error) {
    final message =
        error is DioException &&
            error.response?.data is Map &&
            (error.response!.data as Map)['message'] is String
        ? (error.response!.data as Map)['message'] as String
        : friendlyErrorMessage(error);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ApiRecord>(
    future: _future,
    builder: (context, snapshot) {
      final ticket = _ticket ?? (snapshot.data ?? <String, dynamic>{});
      if (snapshot.connectionState != ConnectionState.done && _ticket == null) {
        return const AlertDialog(
          content: SizedBox(
            height: 120,
            child: Center(child: CircularProgressIndicator()),
          ),
        );
      }
      if (snapshot.hasError && _ticket == null) {
        return AlertDialog(
          title: const Text('Ticket details'),
          content: Text(friendlyErrorMessage(snapshot.error!)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, _changed),
              child: const Text('Close'),
            ),
          ],
        );
      }
      final messages = _records(ticket['messages']);
      final currentStatus = ticket['status']?.toString() ?? 'OPEN';
      final currentPriority = ticket['priority']?.toString() ?? 'MEDIUM';
      final currentAssignee = _map(ticket['assignee']);
      return AlertDialog(
        title: Text(
          '${_ComplaintTicketsSectionState._ticketNumber(ticket)} · ${ticket['subject'] ?? 'Ticket'}',
        ),
        content: SizedBox(
          width: 680,
          height: 540,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _smallChip(ticket['category']?.toString() ?? 'Other'),
                  _smallChip(currentPriority),
                  _smallChip(currentStatus),
                  if (_map(ticket['property']).isNotEmpty)
                    _smallChip(
                      _map(ticket['property'])['name']?.toString() ?? '',
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${_ComplaintTicketsSectionState._tenantName(ticket)} · ${_ComplaintTicketsSectionState._room(ticket)}',
                style: const TextStyle(color: AppColors.secondaryText),
              ),
              if (widget.canManage) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: 160,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('status:$currentStatus'),
                        initialValue: currentStatus,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Status',
                          isDense: true,
                        ),
                        items: const [
                          DropdownMenuItem(value: 'OPEN', child: Text('Open')),
                          DropdownMenuItem(
                            value: 'IN_PROGRESS',
                            child: Text('In Progress'),
                          ),
                          DropdownMenuItem(
                            value: 'RESOLVED',
                            child: Text('Resolved'),
                          ),
                          DropdownMenuItem(
                            value: 'CLOSED',
                            child: Text('Closed'),
                          ),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) {
                                if (value != null && value != currentStatus) {
                                  _update({'status': value});
                                }
                              },
                      ),
                    ),
                    SizedBox(
                      width: 150,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('priority:$currentPriority'),
                        initialValue: currentPriority,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Priority',
                          isDense: true,
                        ),
                        items: const [
                          DropdownMenuItem(value: 'HIGH', child: Text('High')),
                          DropdownMenuItem(
                            value: 'MEDIUM',
                            child: Text('Medium'),
                          ),
                          DropdownMenuItem(value: 'LOW', child: Text('Low')),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) {
                                if (value != null && value != currentPriority) {
                                  _update({'priority': value});
                                }
                              },
                      ),
                    ),
                    if (widget.canAssign)
                      FutureBuilder<List<ApiRecord>>(
                        future: _assigneesFuture,
                        builder: (context, assigneesSnapshot) {
                          final assignees = assigneesSnapshot.data ?? const [];
                          final assigneeId = currentAssignee['id']?.toString();
                          final options = [
                            if (assigneeId != null &&
                                !assignees.any(
                                  (person) => person['id'] == assigneeId,
                                ))
                              DropdownMenuItem<String?>(
                                value: assigneeId,
                                child: Text(
                                  currentAssignee['name']?.toString() ??
                                      'Assigned',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            for (final person in assignees)
                              DropdownMenuItem<String?>(
                                value: person['id']?.toString(),
                                child: Text(
                                  person['name']?.toString() ?? 'Staff',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ];
                          return SizedBox(
                            width: 190,
                            child: DropdownButtonFormField<String?>(
                              key: ValueKey('assignee:$assigneeId'),
                              initialValue: assigneeId,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Assignee',
                                isDense: true,
                              ),
                              items: [
                                const DropdownMenuItem<String?>(
                                  value: null,
                                  child: Text('Unassigned'),
                                ),
                                ...options,
                              ],
                              onChanged: _saving
                                  ? null
                                  : (value) {
                                      if (value != assigneeId) {
                                        _update({'assigneeUserId': value});
                                      }
                                    },
                            ),
                          );
                        },
                      ),
                    OutlinedButton.icon(
                      onPressed: _saving
                          ? null
                          : () => _update({
                              'status':
                                  currentStatus == 'RESOLVED' ||
                                      currentStatus == 'CLOSED'
                                  ? 'OPEN'
                                  : 'RESOLVED',
                            }),
                      icon: Icon(
                        currentStatus == 'RESOLVED' || currentStatus == 'CLOSED'
                            ? Icons.refresh
                            : Icons.check_circle_outline,
                      ),
                      label: Text(
                        currentStatus == 'RESOLVED' || currentStatus == 'CLOSED'
                            ? 'Reopen'
                            : 'Resolve',
                      ),
                    ),
                  ],
                ),
              ],
              const Divider(height: 22),
              const Text(
                'Reply thread',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: messages.isEmpty
                    ? SingleChildScrollView(
                        child: Text(ticket['description']?.toString() ?? ''),
                      )
                    : ListView.separated(
                        itemCount: messages.length,
                        separatorBuilder: (_, _) => const Divider(height: 12),
                        itemBuilder: (context, index) {
                          final message = messages[index];
                          final creator = _map(message['creator']);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      creator['name']?.toString() ?? 'Resident',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    _ComplaintTicketsSectionState._date(
                                      message['createdAt'],
                                    ),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppColors.secondaryText,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(message['body']?.toString() ?? ''),
                            ],
                          );
                        },
                      ),
              ),
              if (widget.canReply) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _replyController,
                  maxLength: 5000,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: 'Write a reply…',
                    isDense: true,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, _changed),
            child: const Text('Close'),
          ),
          if (widget.canReply)
            FilledButton(
              onPressed: _saving ? null : _reply,
              child: const Text('Send reply'),
            ),
        ],
      );
    },
  );

  Widget _smallChip(String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      color: AppColors.kpiPurple,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Text(label, style: const TextStyle(fontSize: 11)),
  );

  static ApiRecord _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  static List<ApiRecord> _records(Object? value) => value is List
      ? value
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList(growable: false)
      : const [];
}
