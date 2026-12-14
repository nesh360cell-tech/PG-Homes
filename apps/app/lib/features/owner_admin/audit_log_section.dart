import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/dio_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';

class AuditLogSection extends ConsumerStatefulWidget {
  const AuditLogSection({required this.propertyId, super.key});

  final String? propertyId;

  @override
  ConsumerState<AuditLogSection> createState() => _AuditLogSectionState();
}

class _AuditLogSectionState extends ConsumerState<AuditLogSection> {
  static const _pageSize = 10;

  final _searchController = TextEditingController();
  DateTimeRange? _dateRange;
  String? _actorUserId;
  String? _action;
  String? _entityType;
  String? _propertyFilter;
  String _status = 'ALL';
  int _page = 1;
  late Future<_AuditLogData> _future;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _propertyFilter = widget.propertyId;
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant AuditLogSection oldWidget) {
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

  Map<String, Object?> get _query => {
    'propertyId': _propertyFilter,
    'actorUserId': _actorUserId,
    'action': _action,
    'entityType': _entityType,
    'from': _dateRange == null ? null : _apiDate(_dateRange!.start),
    'to': _dateRange == null ? null : _apiDate(_dateRange!.end),
    'search': _searchController.text.trim().isEmpty
        ? null
        : _searchController.text.trim(),
    'status': _status,
  };

  Future<_AuditLogData> _load() async {
    final results = await Future.wait<Object>([
      _api.getPage(
        '/audit-events',
        page: _page,
        limit: _pageSize,
        query: _query,
      ),
      _api.getRecord('/audit-events/summary', query: _query),
    ]);
    return _AuditLogData(
      page: results[0] as ApiPage,
      summary: results[1] as ApiRecord,
    );
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _future = _load();
    });
  }

  void _clearFilters() {
    setState(() {
      _searchController.clear();
      _dateRange = null;
      _actorUserId = null;
      _action = null;
      _entityType = null;
      _propertyFilter = widget.propertyId;
      _status = 'ALL';
      _page = 1;
      _future = _load();
    });
  }

  Future<void> _selectDateRange() async {
    final today = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(today.year + 1, 12, 31),
      initialDateRange:
          _dateRange ??
          DateTimeRange(
            start: DateTime(today.year, today.month, 1),
            end: DateTime(today.year, today.month, today.day),
          ),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _dateRange = picked;
    });
  }

  void _applyFilters() {
    setState(() {
      _page = 1;
      _future = _load();
    });
  }

  void _changePage(int page) {
    if (page < 1) return;
    setState(() {
      _page = page;
      _future = _load();
    });
  }

  Future<void> _export() async {
    try {
      final records = await _api.getAllPages(
        '/audit-events',
        limit: 100,
        query: _query,
      );
      final rows = <List<String>>[
        [
          'Date & Time',
          'User',
          'Action',
          'Module',
          'Details',
          'Property',
          'Status',
          'IP Address',
        ],
        for (final record in records)
          [
            _dateTime(record['createdAt']),
            _actorName(record),
            record['action']?.toString() ?? '',
            record['entityType']?.toString() ?? '',
            _detail(record),
            _propertyName(record),
            record['status']?.toString() ?? 'SUCCESS',
            _requestIp(record),
          ],
      ];
      final csv = rows.map((row) => row.map(_csv).join(',')).join('\r\n');
      await Clipboard.setData(ClipboardData(text: csv));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Exported ${records.length} audit activities to clipboard.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  String _csv(String value) => '"${value.replaceAll('"', '""')}"';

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
    if (error.response == null) {
      return 'Could not reach the server. Check your connection.';
    }
    return 'Request failed (${error.response?.statusCode ?? 'unknown status'}).';
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_AuditLogData>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LoadingState(message: 'Loading audit activities…');
      }
      if (snapshot.hasError) {
        return ErrorState(
          message: friendlyErrorMessage(snapshot.error!),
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
                title: 'Audit Log',
                subtitle: 'Track and review all system activities, changes and user actions.',
                trailing: _headerActions(compact, data),
              ),
              const SizedBox(height: 20),
              _kpis(data.summary),
              const SizedBox(height: 18),
              _filters(data, compact),
              const SizedBox(height: 14),
              _statusTabs(data.summary),
              const SizedBox(height: 14),
              if (data.page.total == 0)
                const EmptyState(
                  message: 'No audit activities match these filters.',
                )
              else if (compact)
                ...data.page.data.map(_mobileCard)
              else
                _desktopTable(data.page.data),
              const SizedBox(height: 12),
              _pagination(data.page),
            ],
          );
        },
      );
    },
  );

  Widget _headerActions(bool compact, _AuditLogData data) {
    final export = OutlinedButton.icon(
      onPressed: _export,
      icon: const Icon(Icons.download_outlined, size: 18),
      label: const Text('Export'),
    );
    final refresh = FilledButton.icon(
      onPressed: _reload,
      icon: const Icon(Icons.refresh, size: 18),
      label: const Text('Refresh'),
    );
    if (compact) {
      return Row(
        children: [
          Expanded(child: export),
          const SizedBox(width: 10),
          Expanded(child: refresh),
        ],
      );
    }
    return Wrap(spacing: 10, children: [export, refresh]);
  }

  Widget _kpis(ApiRecord summary) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 1000 ? 4 : 2;
      final gap = 12.0;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      final cards = [
        (
          label: 'Total Activities',
          value: _count(summary['totalActivities']),
          icon: Icons.storage_outlined,
          tint: AppColors.kpiPurple,
          color: AppColors.kpiPurpleIcon,
        ),
        (
          label: 'Unique Users',
          value: _count(summary['uniqueUsers']),
          icon: Icons.people_outline,
          tint: AppColors.kpiBlue,
          color: AppColors.kpiBlueIcon,
        ),
        (
          label: 'Successful',
          value: _count(summary['successful']),
          icon: Icons.check_circle_outline,
          tint: AppColors.kpiGreen,
          color: AppColors.kpiGreenIcon,
        ),
        (
          label: 'Failed',
          value: _count(summary['failed']),
          icon: Icons.cancel_outlined,
          tint: AppColors.kpiPink,
          color: AppColors.kpiPinkIcon,
        ),
      ];
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final card in cards)
            KpiCard(
              width: width,
              label: card.label,
              value: card.value,
              icon: card.icon,
              tint: card.tint,
              iconColor: card.color,
            ),
        ],
      );
    },
  );

  Widget _filters(_AuditLogData data, bool compact) {
    final filters = _mapValue(data.summary['filters']);
    final search = SizedBox(
      width: compact ? double.infinity : 270,
      child: TextField(
        controller: _searchController,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _applyFilters(),
        decoration: const InputDecoration(
          hintText: 'Search user, action, module or record…',
          prefixIcon: Icon(Icons.search),
          isDense: true,
        ),
      ),
    );
    final date = OutlinedButton.icon(
      onPressed: _selectDateRange,
      icon: const Icon(Icons.calendar_today_outlined, size: 17),
      label: Text(
        _dateRange == null ? 'Date range' : _rangeLabel(_dateRange!),
        overflow: TextOverflow.ellipsis,
      ),
    );
    final filterWidgets = [
      search,
      date,
      _dropdown(
        label: 'All Modules',
        selected: _entityType,
        values: _stringValues(filters['modules']),
        onChanged: (value) => _entityType = value,
      ),
      _dropdown(
        label: 'All Actions',
        selected: _action,
        values: _stringValues(filters['actions']),
        onChanged: (value) => _action = value,
      ),
      _dropdown(
        label: 'All Users',
        selected: _actorUserId,
        values: _recordOptions(filters['users']),
        onChanged: (value) => _actorUserId = value,
      ),
      _dropdown(
        label: 'All Properties',
        selected: _propertyFilter,
        values: _recordOptions(filters['properties']),
        onChanged: (value) => _propertyFilter = value,
      ),
      SizedBox(
        width: compact ? double.infinity : 155,
        child: DropdownButtonFormField<String>(
          initialValue: _status,
          isExpanded: true,
          decoration: const InputDecoration(isDense: true, labelText: 'Status'),
          items: const [
            DropdownMenuItem(value: 'ALL', child: Text('All Status')),
            DropdownMenuItem(value: 'SUCCESS', child: Text('Successful')),
            DropdownMenuItem(value: 'FAILED', child: Text('Failed')),
          ],
          onChanged: (value) => _status = value ?? 'ALL',
        ),
      ),
      FilledButton(onPressed: _applyFilters, child: const Text('Apply')),
      OutlinedButton.icon(
        onPressed: _clearFilters,
        icon: const Icon(Icons.refresh, size: 17),
        label: const Text('Clear'),
      ),
    ];
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: filterWidgets,
    );
  }

  Widget _dropdown({
    required String label,
    required String? selected,
    required List<({String id, String label})> values,
    required ValueChanged<String?> onChanged,
  }) => SizedBox(
    width: 155,
    child: DropdownButtonFormField<String?>(
      key: ValueKey('$label:$selected:${values.length}'),
      initialValue: selected,
      isExpanded: true,
      decoration: const InputDecoration(isDense: true),
      hint: Text(label, overflow: TextOverflow.ellipsis),
      items: [
        DropdownMenuItem<String?>(value: null, child: Text(label)),
        for (final option in values)
          DropdownMenuItem<String?>(
            value: option.id,
            child: Text(option.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: onChanged,
    ),
  );

  Widget _statusTabs(ApiRecord summary) {
    final selected = _status;
    final total = _count(summary['totalActivities']);
    final successful = _count(summary['successful']);
    final failed = _count(summary['failed']);
    final tabs = [
      ('ALL', 'All', total),
      ('SUCCESS', 'Success', successful),
      ('FAILED', 'Failed', failed),
    ];
    return Wrap(
      spacing: 8,
      children: [
        for (final tab in tabs)
          ChoiceChip(
            label: Text('${tab.$2} (${tab.$3})'),
            selected: selected == tab.$1,
            onSelected: (_) {
              setState(() {
                _status = tab.$1;
                _page = 1;
                _future = _load();
              });
            },
            selectedColor: AppColors.primary,
            labelStyle: TextStyle(
              color: selected == tab.$1 ? Colors.white : AppColors.text,
              fontWeight: FontWeight.w700,
            ),
          ),
      ],
    );
  }

  Widget _desktopTable(List<ApiRecord> records) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: AppColors.border),
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowColor: const WidgetStatePropertyAll(AppColors.tableHeader),
        columns: const [
          DataColumn(label: Text('#')),
          DataColumn(label: Text('Date & Time')),
          DataColumn(label: Text('User')),
          DataColumn(label: Text('Action')),
          DataColumn(label: Text('Module')),
          DataColumn(label: Text('Details')),
          DataColumn(label: Text('Property')),
          DataColumn(label: Text('Status')),
          DataColumn(label: Text('IP Address')),
          DataColumn(label: Text('')),
        ],
        rows: [
          for (var index = 0; index < records.length; index++)
            DataRow(
              cells: [
                DataCell(Text('${(_page - 1) * _pageSize + index + 1}')),
                DataCell(Text(_dateTime(records[index]['createdAt']))),
                DataCell(_userCell(records[index])),
                DataCell(
                  _actionChip(records[index]['action']?.toString() ?? ''),
                ),
                DataCell(Text(records[index]['entityType']?.toString() ?? '—')),
                DataCell(
                  SizedBox(
                    width: 190,
                    child: Text(
                      _detail(records[index]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                DataCell(Text(_propertyName(records[index]))),
                DataCell(_statusChip(records[index])),
                DataCell(Text(_requestIp(records[index]))),
                DataCell(
                  IconButton(
                    tooltip: 'View details',
                    onPressed: () => _showDetails(records[index]),
                    icon: const Icon(Icons.more_horiz),
                  ),
                ),
              ],
            ),
        ],
      ),
    ),
  );

  Widget _mobileCard(ApiRecord record) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => _showDetails(record),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _userAvatar(_actorName(record)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _actorName(record),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        _dateTime(record['createdAt']),
                        style: const TextStyle(
                          color: AppColors.secondaryText,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                _statusChip(record),
                const Icon(Icons.chevron_right, color: AppColors.secondaryText),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _actionChip(record['action']?.toString() ?? ''),
                Text(
                  record['entityType']?.toString() ?? '—',
                  style: const TextStyle(
                    color: AppColors.secondaryText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(_detail(record)),
            const SizedBox(height: 6),
            Text(
              '${_propertyName(record)}  ·  ${_requestIp(record)}',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.secondaryText,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _userCell(ApiRecord record) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _userAvatar(_actorName(record)),
      const SizedBox(width: 8),
      Text(_actorName(record)),
    ],
  );

  Widget _userAvatar(String name) => CircleAvatar(
    radius: 15,
    backgroundColor: AppColors.kpiBlue,
    child: Text(
      _initials(name),
      style: const TextStyle(
        color: AppColors.kpiBlueIcon,
        fontWeight: FontWeight.w700,
        fontSize: 11,
      ),
    ),
  );

  Widget _actionChip(String value) {
    final label = _actionLabel(value);
    final color = switch (label) {
      'Create' => AppColors.successContainer,
      'Update' => AppColors.secondaryContainer,
      'Approve' => const Color(0xFFF3E8FF),
      'Payment' => const Color(0xFFDDF8E6),
      'Delete' => AppColors.errorContainer,
      'Login' => const Color(0xFFF3E8FF),
      _ => AppColors.neutralContainer,
    };
    final foreground = switch (label) {
      'Create' => AppColors.successText,
      'Update' => AppColors.secondary,
      'Approve' || 'Login' => const Color(0xFF7E22CE),
      'Payment' => AppColors.successText,
      'Delete' => AppColors.errorText,
      _ => AppColors.secondaryText,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: foreground,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _statusChip(ApiRecord record) {
    final status = record['status']?.toString() ?? 'SUCCESS';
    return AppStatusChip(
      status: status == 'SUCCESS' ? 'active' : status,
      label: status == 'SUCCESS' ? 'Success' : status,
    );
  }

  Widget _pagination(ApiPage page) {
    final pageCount = (page.total + page.pageSize - 1) ~/ page.pageSize;
    if (pageCount <= 1) {
      return Text(
        'Showing ${page.total == 0 ? 0 : (page.page - 1) * page.pageSize + 1}-'
        '${(page.page * page.pageSize).clamp(0, page.total)} of ${page.total} activities',
        style: const TextStyle(color: AppColors.secondaryText),
      );
    }
    final visible = <int>{1, page.page, page.page - 1, page.page + 1, pageCount}
      ..removeWhere((value) => value < 1 || value > pageCount);
    final pages = visible.toList()..sort();
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 10,
      children: [
        Text(
          'Showing ${(page.page - 1) * page.pageSize + 1}-'
          '${(page.page * page.pageSize).clamp(0, page.total)} of ${page.total} activities',
          style: const TextStyle(color: AppColors.secondaryText),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Previous page',
              onPressed: page.page > 1
                  ? () => _changePage(page.page - 1)
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            for (final number in pages)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: number == page.page
                    ? FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(38, 38),
                          padding: EdgeInsets.zero,
                        ),
                        onPressed: null,
                        child: Text('$number'),
                      )
                    : OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(38, 38),
                          padding: EdgeInsets.zero,
                        ),
                        onPressed: () => _changePage(number),
                        child: Text('$number'),
                      ),
              ),
            IconButton(
              tooltip: 'Next page',
              onPressed: page.page < pageCount
                  ? () => _changePage(page.page + 1)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _showDetails(ApiRecord record) async {
    final metadata = _mapValue(record['metadata']);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Activity details',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _detailLine('Date & Time', _dateTime(record['createdAt'])),
                _detailLine('User', _actorName(record)),
                _detailLine('Action', record['action']?.toString() ?? '—'),
                _detailLine('Module', record['entityType']?.toString() ?? '—'),
                _detailLine('Record', record['entityId']?.toString() ?? '—'),
                _detailLine('Property', _propertyName(record)),
                _detailLine(
                  'Status',
                  record['status']?.toString() ?? 'SUCCESS',
                ),
                _detailLine('IP Address', _requestIp(record)),
                if (record['reason'] != null)
                  _detailLine('Reason', record['reason'].toString()),
                if (metadata.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Details',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  SelectableText(
                    const JsonEncoder.withIndent('  ').convert(metadata),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _detailLine(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 115,
          child: Text(
            label,
            style: const TextStyle(color: AppColors.secondaryText),
          ),
        ),
        Expanded(child: SelectableText(value)),
      ],
    ),
  );

  String _requestIp(ApiRecord record) {
    final ip = _mapValue(record['metadata'])['ip'];
    return ip is String && ip.trim().isNotEmpty ? ip : '—';
  }

  String _actorName(ApiRecord record) {
    final actor = _mapValue(record['actor']);
    final name = actor['name']?.toString();
    return name == null || name.trim().isEmpty ? 'System' : name;
  }

  String _propertyName(ApiRecord record) {
    final property = _mapValue(record['property']);
    return property['name']?.toString() ?? '—';
  }

  String _detail(ApiRecord record) {
    final reason = record['reason']?.toString();
    if (reason != null && reason.trim().isNotEmpty) return reason;
    final entityId = record['entityId']?.toString();
    final entityType = record['entityType']?.toString();
    if (entityType != null && entityId != null) {
      return '$entityType ($entityId)';
    }
    return entityType ?? entityId ?? '—';
  }

  String _actionLabel(String raw) {
    final value = raw.toLowerCase();
    if (value.contains('login')) return 'Login';
    if (value.contains('payment') || value.contains('refund')) return 'Payment';
    if (value.contains('approve')) return 'Approve';
    if (value.contains('delete') || value.contains('deleted')) return 'Delete';
    if (value.contains('create') ||
        value.contains('created') ||
        value.contains('invited') ||
        value.contains('imported')) {
      return 'Create';
    }
    if (value.contains('update') ||
        value.contains('updated') ||
        value.contains('changed')) {
      return 'Update';
    }
    return raw.isEmpty ? '—' : raw;
  }

  List<({String id, String label})> _stringValues(Object? value) {
    if (value is! List) return const [];
    return value
        .whereType<String>()
        .map((item) => (id: item, label: item))
        .toList(growable: false);
  }

  List<({String id, String label})> _recordOptions(Object? value) {
    if (value is! List) return const [];
    return value
        .whereType<Map>()
        .map((item) {
          final record = Map<String, dynamic>.from(item);
          return (
            id: record['id']?.toString() ?? '',
            label: record['name']?.toString() ?? record['id']?.toString() ?? '',
          );
        })
        .where((item) => item.id.isNotEmpty)
        .toList(growable: false);
  }

  static Map<String, dynamic> _mapValue(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  static String _count(Object? value) => value is num
      ? value.toInt().toString()
      : int.tryParse('$value')?.toString() ?? '0';

  static String _initials(String value) {
    final parts = value
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty);
    final initials = parts.take(2).map((part) => part[0].toUpperCase()).join();
    return initials.isEmpty ? '?' : initials;
  }

  static String _dateTime(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (date == null) return '—';
    final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
    final minute = date.minute.toString().padLeft(2, '0');
    final amPm = date.hour < 12 ? 'AM' : 'PM';
    return '${date.day.toString().padLeft(2, '0')} '
        '${_month(date.month)} ${date.year}, '
        '${hour.toString().padLeft(2, '0')}:$minute $amPm';
  }

  static String _apiDate(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  static String _rangeLabel(DateTimeRange value) =>
      '${_apiDate(value.start)} – ${_apiDate(value.end)}';

  static String _month(int value) => const [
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
  ][value - 1];
}

class _AuditLogData {
  const _AuditLogData({required this.page, required this.summary});

  final ApiPage page;
  final ApiRecord summary;
}
