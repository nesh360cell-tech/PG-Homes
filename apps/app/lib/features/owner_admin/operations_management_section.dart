import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/dio_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'api_records_section.dart';
import 'owner_admin_api.dart';

class OperationsManagementSection extends ConsumerStatefulWidget {
  const OperationsManagementSection({
    required this.propertyId,
    this.includeExpenses = true,
    super.key,
  });

  final String? propertyId;
  final bool includeExpenses;

  @override
  ConsumerState<OperationsManagementSection> createState() =>
      _OperationsManagementSectionState();
}

class _OperationsManagementSectionState
    extends ConsumerState<OperationsManagementSection> {
  static const _pageSize = 10;

  int _tab = 0;
  int _page = 0;
  String _search = '';
  String _statusFilter = 'ALL';
  late Future<List<ApiRecord>> _recordsFuture;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  List<String> get _tabs => widget.includeExpenses
      ? const ['Complaints', 'Visitors', 'Notices', 'Expenses']
      : const ['Complaints', 'Visitors', 'Notices'];

  String get _propertyPath => '/properties/${widget.propertyId}';

  String get _path => switch (_tab) {
    0 => '$_propertyPath/complaints',
    1 => '$_propertyPath/visitors',
    2 => '$_propertyPath/notices',
    _ => '$_propertyPath/expenses',
  };

  @override
  void initState() {
    super.initState();
    _recordsFuture = _loadRecords();
  }

  @override
  void didUpdateWidget(covariant OperationsManagementSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId ||
        oldWidget.includeExpenses != widget.includeExpenses) {
      if (_tab >= _tabs.length) _tab = 0;
      _page = 0;
      _search = '';
      _statusFilter = 'ALL';
      _recordsFuture = _loadRecords();
    }
  }

  Future<List<ApiRecord>> _loadRecords() {
    if (widget.propertyId == null) return Future.value(const []);
    return _api.getAllPages(_path, limit: 100);
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _page = 0;
      _recordsFuture = _loadRecords();
    });
  }

  void _selectTab(int index) {
    setState(() {
      _tab = index;
      _page = 0;
      _search = '';
      _statusFilter = 'ALL';
      _recordsFuture = _loadRecords();
    });
  }

  String get _createPermission => switch (_tab) {
    0 => 'complaint.create',
    1 => 'visitor.manage',
    2 => 'property.manage',
    _ => 'expense.manage',
  };

  String? get _editPermission => switch (_tab) {
    0 => 'complaint.manage',
    2 => 'property.manage',
    _ => null,
  };

  String get _createLabel => switch (_tab) {
    0 => 'Add complaint',
    1 => 'Log visitor',
    2 => 'Create notice',
    _ => 'Add expense',
  };

  List<ApiField> get _createFields => switch (_tab) {
    0 => const [
      ApiField(name: 'subject', label: 'Subject'),
      ApiField(
        name: 'description',
        label: 'Description',
        type: ApiFieldType.multiline,
      ),
      ApiField(
        name: 'category',
        label: 'Category',
        type: ApiFieldType.choice,
        options: [
          AppDropdownOption(value: 'MAINTENANCE', label: 'Maintenance'),
          AppDropdownOption(value: 'CLEANLINESS', label: 'Cleanliness'),
          AppDropdownOption(value: 'NOISE', label: 'Noise'),
          AppDropdownOption(value: 'BILLING', label: 'Billing'),
          AppDropdownOption(value: 'SAFETY', label: 'Safety'),
          AppDropdownOption(value: 'OTHER', label: 'Other'),
        ],
        required: false,
      ),
      ApiField(
        name: 'priority',
        label: 'Priority',
        type: ApiFieldType.choice,
        options: [
          AppDropdownOption(value: 'LOW', label: 'Low'),
          AppDropdownOption(value: 'MEDIUM', label: 'Medium'),
          AppDropdownOption(value: 'HIGH', label: 'High'),
        ],
        required: false,
      ),
    ],
    1 => const [
      ApiField(name: 'name', label: 'Visitor name'),
      ApiField(
        name: 'phone',
        label: 'Phone',
        type: ApiFieldType.phone,
        required: false,
      ),
      ApiField(
        name: 'purpose',
        label: 'Purpose',
        type: ApiFieldType.multiline,
        required: false,
      ),
      ApiField(
        name: 'tenantId',
        label: 'Tenant ID (optional)',
        required: false,
      ),
      ApiField(
        name: 'expectedAt',
        label: 'Expected date/time (ISO 8601)',
        type: ApiFieldType.date,
        required: false,
      ),
    ],
    2 => const [
      ApiField(name: 'title', label: 'Title'),
      ApiField(name: 'body', label: 'Notice', type: ApiFieldType.multiline),
      ApiField(
        name: 'expiresAt',
        label: 'Expires on (YYYY-MM-DD)',
        type: ApiFieldType.date,
        required: false,
      ),
      ApiField(
        name: 'publishNow',
        label: 'Publish now',
        type: ApiFieldType.boolean,
        required: false,
      ),
    ],
    _ => const [
      ApiField(
        name: 'description',
        label: 'Description',
        type: ApiFieldType.multiline,
      ),
      ApiField(name: 'category', label: 'Category'),
      ApiField(
        name: 'amountPaise',
        label: 'Amount (rupees)',
        type: ApiFieldType.paise,
      ),
      ApiField(
        name: 'incurredAt',
        label: 'Incurred date (YYYY-MM-DD)',
        type: ApiFieldType.date,
      ),
      ApiField(name: 'reason', label: 'Reason', type: ApiFieldType.multiline),
    ],
  };

  List<ApiField> get _editFields => switch (_tab) {
    0 => const [
      ApiField(
        name: 'status',
        label: 'Status',
        type: ApiFieldType.choice,
        options: [
          AppDropdownOption(value: 'OPEN', label: 'Open'),
          AppDropdownOption(value: 'IN_PROGRESS', label: 'In progress'),
          AppDropdownOption(value: 'RESOLVED', label: 'Resolved'),
          AppDropdownOption(value: 'CLOSED', label: 'Closed'),
        ],
      ),
      ApiField(
        name: 'priority',
        label: 'Priority',
        type: ApiFieldType.choice,
        options: [
          AppDropdownOption(value: 'LOW', label: 'Low'),
          AppDropdownOption(value: 'MEDIUM', label: 'Medium'),
          AppDropdownOption(value: 'HIGH', label: 'High'),
        ],
        required: false,
      ),
    ],
    2 => const [
      ApiField(name: 'title', label: 'Title', required: false),
      ApiField(
        name: 'body',
        label: 'Notice',
        type: ApiFieldType.multiline,
        required: false,
      ),
      ApiField(
        name: 'expiresAt',
        label: 'Expires on (YYYY-MM-DD)',
        type: ApiFieldType.date,
        required: false,
      ),
    ],
    _ => const [],
  };

  List<({String value, String label, IconData icon, Color tint, Color color})>
  get _statusOptions => switch (_tab) {
    0 => const [
      (
        value: 'OPEN',
        label: 'Open',
        icon: Icons.error_outline,
        tint: Color(0xFFFFE3EC),
        color: Color(0xFFF43F5E),
      ),
      (
        value: 'IN_PROGRESS',
        label: 'In progress',
        icon: Icons.pending_outlined,
        tint: Color(0xFFE2EFFD),
        color: Color(0xFF2F80ED),
      ),
      (
        value: 'RESOLVED',
        label: 'Resolved',
        icon: Icons.check_circle_outline,
        tint: Color(0xFFE0FDEE),
        color: Color(0xFF16A34A),
      ),
      (
        value: 'CLOSED',
        label: 'Closed',
        icon: Icons.archive_outlined,
        tint: Color(0xFFF3E8FF),
        color: Color(0xFF7E22CE),
      ),
    ],
    1 => const [
      (
        value: 'EXPECTED',
        label: 'Expected',
        icon: Icons.event_available_outlined,
        tint: Color(0xFFFEF0D7),
        color: Color(0xFFF59E0B),
      ),
      (
        value: 'CHECKED_IN',
        label: 'Checked in',
        icon: Icons.login,
        tint: Color(0xFFE0FDEE),
        color: Color(0xFF16A34A),
      ),
      (
        value: 'CHECKED_OUT',
        label: 'Checked out',
        icon: Icons.logout,
        tint: Color(0xFFE2EFFD),
        color: Color(0xFF2F80ED),
      ),
      (
        value: 'CANCELLED',
        label: 'Cancelled',
        icon: Icons.cancel_outlined,
        tint: Color(0xFFFFE3EC),
        color: Color(0xFFF43F5E),
      ),
    ],
    2 => const [
      (
        value: 'DRAFT',
        label: 'Draft',
        icon: Icons.edit_note,
        tint: Color(0xFFFEF0D7),
        color: Color(0xFFF59E0B),
      ),
      (
        value: 'SCHEDULED',
        label: 'Scheduled',
        icon: Icons.schedule,
        tint: Color(0xFFE2EFFD),
        color: Color(0xFF2F80ED),
      ),
      (
        value: 'PUBLISHED',
        label: 'Published',
        icon: Icons.campaign_outlined,
        tint: Color(0xFFE0FDEE),
        color: Color(0xFF16A34A),
      ),
      (
        value: 'EXPIRED',
        label: 'Expired',
        icon: Icons.event_busy_outlined,
        tint: Color(0xFFFFE3EC),
        color: Color(0xFFF43F5E),
      ),
    ],
    _ => const [
      (
        value: 'DRAFT',
        label: 'Draft',
        icon: Icons.edit_note,
        tint: Color(0xFFFEF0D7),
        color: Color(0xFFF59E0B),
      ),
      (
        value: 'APPROVED',
        label: 'Approved',
        icon: Icons.verified_outlined,
        tint: Color(0xFFE2EFFD),
        color: Color(0xFF2F80ED),
      ),
      (
        value: 'PAID',
        label: 'Paid',
        icon: Icons.check_circle_outline,
        tint: Color(0xFFE0FDEE),
        color: Color(0xFF16A34A),
      ),
      (
        value: 'CANCELLED',
        label: 'Cancelled',
        icon: Icons.cancel_outlined,
        tint: Color(0xFFFFE3EC),
        color: Color(0xFFF43F5E),
      ),
    ],
  };

  @override
  Widget build(BuildContext context) {
    if (widget.propertyId == null) {
      return const EmptyState(
        message: 'Select a property to manage its operations.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: PageHeader(
            title: 'Operations',
            subtitle:
                'Manage day-to-day activities, issues, visitors and services.',
            trailing: Wrap(
              spacing: 8,
              children: [
                IconButton(
                  tooltip: 'Refresh operations',
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh),
                ),
                PermissionGate(
                  permission: _createPermission,
                  propertyId: widget.propertyId,
                  child: FilledButton.icon(
                    onPressed: _createRecord,
                    icon: const Icon(Icons.add),
                    label: Text(_createLabel),
                  ),
                ),
              ],
            ),
          ),
        ),
        _buildTabs(),
        Expanded(
          child: FutureBuilder<List<ApiRecord>>(
            future: _recordsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LoadingState(message: 'Loading operations…');
              }
              if (snapshot.hasError) {
                return ErrorState(
                  message: _errorMessage(snapshot.error!),
                  onRetry: _reload,
                );
              }
              return _buildRecords(snapshot.requireData);
            },
          ),
        ),
      ],
    );
  }

  Widget _buildTabs() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
    child: Row(
      children: [
        for (var index = 0; index < _tabs.length; index++) ...[
          if (index > 0) const SizedBox(width: 8),
          ChoiceChip(
            label: Text(_tabs[index]),
            selected: _tab == index,
            onSelected: (_) => _selectTab(index),
          ),
        ],
      ],
    ),
  );

  Widget _buildRecords(List<ApiRecord> records) {
    final visible = records.where(_matchesFilters).toList(growable: false);
    final pageCount = math.max(
      1,
      (visible.length + _pageSize - 1) ~/ _pageSize,
    );
    final currentPage = _page.clamp(0, pageCount - 1);
    final start = currentPage * _pageSize;
    final pageRecords = visible.skip(start).take(_pageSize).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildKpis(records),
        _buildFilters(),
        Expanded(
          child: visible.isEmpty
              ? SingleChildScrollView(
                  child: EmptyState(
                    message: records.isEmpty
                        ? 'No ${_tabs[_tab].toLowerCase()} found.'
                        : 'No records match these filters.',
                    action: records.isEmpty
                        ? PermissionGate(
                            permission: _createPermission,
                            propertyId: widget.propertyId,
                            child: FilledButton.icon(
                              onPressed: _createRecord,
                              icon: const Icon(Icons.add),
                              label: Text(_createLabel),
                            ),
                          )
                        : null,
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth < 720) {
                      return ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                        itemCount: pageRecords.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) =>
                            _buildRecordCard(pageRecords[index]),
                      );
                    }
                    return _buildTable(pageRecords);
                  },
                ),
        ),
        if (visible.isNotEmpty)
          _buildPagination(visible.length, currentPage, pageRecords.length),
      ],
    );
  }

  Widget _buildKpis(List<ApiRecord> records) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 560;
      final width = compact
          ? (constraints.maxWidth - 8) / 2
          : (constraints.maxWidth - 24) / 4;
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in _statusOptions)
              KpiCard(
                width: width,
                label: option.label,
                value: records
                    .where((record) => _statusValue(record) == option.value)
                    .length
                    .toString(),
                icon: option.icon,
                tint: option.tint,
                iconColor: option.color,
              ),
          ],
        ),
      );
    },
  );

  Widget _buildFilters() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final search = SizedBox(
          width: constraints.maxWidth < 540 ? constraints.maxWidth : 340,
          child: TextField(
            key: const ValueKey('operations-search'),
            onChanged: (value) => setState(() {
              _search = value.trim().toLowerCase();
              _page = 0;
            }),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search operations...',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
        );
        final status = SizedBox(
          width: constraints.maxWidth < 540 ? constraints.maxWidth : 200,
          child: DropdownButtonFormField<String>(
            initialValue: _statusFilter,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Status',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: [
              const DropdownMenuItem(value: 'ALL', child: Text('All statuses')),
              for (final option in _statusOptions)
                DropdownMenuItem(
                  value: option.value,
                  child: Text(option.label),
                ),
            ],
            onChanged: (value) => setState(() {
              _statusFilter = value ?? 'ALL';
              _page = 0;
            }),
          ),
        );
        return Wrap(spacing: 10, runSpacing: 10, children: [search, status]);
      },
    ),
  );

  Widget _buildTable(List<ApiRecord> records) {
    final columns = _columns;
    return Card(
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SingleChildScrollView(
          child: DataTable(
            headingRowColor: const WidgetStatePropertyAll(
              AppColors.tableHeader,
            ),
            columns: [
              const DataColumn(label: Text('#')),
              for (final column in columns)
                DataColumn(label: Text(column.label)),
              const DataColumn(label: Text('Status')),
              const DataColumn(label: Text('Actions')),
            ],
            rows: [
              for (var index = 0; index < records.length; index++)
                _dataRow(records[index], index + _page * _pageSize + 1),
            ],
          ),
        ),
      ),
    );
  }

  List<({String key, String label})> get _columns => switch (_tab) {
    0 => const [
      (key: 'subject', label: 'Subject'),
      (key: 'description', label: 'Description'),
      (key: 'createdAt', label: 'Reported'),
    ],
    1 => const [
      (key: 'name', label: 'Visitor'),
      (key: 'phone', label: 'Phone'),
      (key: 'purpose', label: 'Purpose'),
      (key: 'expectedAt', label: 'Expected'),
    ],
    2 => const [
      (key: 'title', label: 'Title'),
      (key: 'publishedAt', label: 'Published'),
      (key: 'expiresAt', label: 'Expires'),
    ],
    _ => const [
      (key: 'description', label: 'Description'),
      (key: 'category', label: 'Category'),
      (key: 'amountPaise', label: 'Amount'),
      (key: 'incurredAt', label: 'Incurred'),
    ],
  };

  DataRow _dataRow(ApiRecord record, int number) => DataRow(
    cells: [
      DataCell(Text('$number')),
      for (final column in _columns)
        DataCell(
          column.key == 'description' && _tab == 0
              ? SizedBox(
                  width: 220,
                  child: Text(
                    record[column.key]?.toString() ?? '—',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              : Text(_displayValue(column.key, record[column.key])),
        ),
      DataCell(
        AppStatusChip(
          status: _statusValue(record),
          label: _statusLabel(_statusValue(record)),
        ),
      ),
      DataCell(
        Row(mainAxisSize: MainAxisSize.min, children: _recordActions(record)),
      ),
    ],
  );

  Widget _buildRecordCard(ApiRecord record) => Card(
    child: InkWell(
      onTap: () => _showRecordDetails(record),
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    _recordTitle(record),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),
                ),
                AppStatusChip(
                  status: _statusValue(record),
                  label: _statusLabel(_statusValue(record)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _recordSubtitle(record),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: AppColors.secondaryText),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final column in _columns.skip(2))
                  Text(
                    '${column.label}: ${_displayValue(column.key, record[column.key])}',
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: AppColors.secondaryText),
                  ),
              ],
            ),
            if (_recordActions(record).isNotEmpty) ...[
              const Divider(height: 20),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(spacing: 2, children: _recordActions(record)),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _buildPagination(int total, int page, int pageLength) {
    final first = total == 0 ? 0 : page * _pageSize + 1;
    final last = page * _pageSize + pageLength;
    final pageCount = math.max(1, (total + _pageSize - 1) ~/ _pageSize);
    return LayoutBuilder(
      builder: (context, constraints) {
        final pageControls = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Previous page',
              onPressed: page > 0 ? () => setState(() => _page--) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text('Page ${page + 1} of $pageCount'),
            IconButton(
              tooltip: 'Next page',
              onPressed: page + 1 < pageCount
                  ? () => setState(() => _page++)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        );
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: constraints.maxWidth < 420
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('Showing $first-$last of $total'),
                    pageControls,
                  ],
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text('Showing $first-$last of $total'),
                    pageControls,
                  ],
                ),
        );
      },
    );
  }

  List<Widget> _recordActions(ApiRecord record) {
    final actions = <Widget>[];
    final id = record['id']?.toString();
    if (id == null) return actions;
    if (_editFields.isNotEmpty) {
      actions.add(
        PermissionGate(
          permission: _editPermission!,
          propertyId: widget.propertyId,
          child: IconButton(
            tooltip: 'Edit',
            onPressed: () => _editRecord(record),
            icon: const Icon(Icons.edit_outlined),
          ),
        ),
      );
    }
    if (_tab == 1) {
      final status = record['status'];
      if (status == 'EXPECTED') {
        actions.addAll([
          _permissionAction(
            'visitor.manage',
            IconButton(
              tooltip: 'Check in visitor',
              onPressed: () =>
                  _visitorTransition(record, 'check-in', 'Check in visitor'),
              icon: const Icon(Icons.login),
            ),
          ),
          _permissionAction(
            'visitor.manage',
            IconButton(
              tooltip: 'Cancel visitor',
              onPressed: () =>
                  _visitorTransition(record, 'cancel', 'Cancel visitor'),
              icon: const Icon(Icons.cancel_outlined),
            ),
          ),
        ]);
      } else if (status == 'CHECKED_IN') {
        actions.add(
          _permissionAction(
            'visitor.manage',
            IconButton(
              tooltip: 'Check out visitor',
              onPressed: () =>
                  _visitorTransition(record, 'check-out', 'Check out visitor'),
              icon: const Icon(Icons.logout),
            ),
          ),
        );
      }
    } else if (_tab == 2) {
      actions.add(
        PermissionGate(
          permission: 'property.manage',
          propertyId: widget.propertyId,
          child: IconButton(
            tooltip: record['publishedAt'] == null
                ? 'Publish notice'
                : 'Unpublish notice',
            onPressed: () => _toggleNotice(record),
            icon: Icon(
              record['publishedAt'] == null
                  ? Icons.publish
                  : Icons.unpublished_outlined,
            ),
          ),
        ),
      );
    } else if (_tab == 3) {
      final statuses = switch (record['status']) {
        'DRAFT' => const ['APPROVED', 'CANCELLED'],
        'APPROVED' => const ['PAID', 'CANCELLED'],
        _ => const <String>[],
      };
      for (final status in statuses) {
        actions.add(
          _permissionAction(
            'expense.manage',
            IconButton(
              tooltip: 'Mark ${status.toLowerCase()}',
              onPressed: () => _transitionExpense(record, status),
              icon: Icon(
                status == 'CANCELLED'
                    ? Icons.cancel_outlined
                    : Icons.check_circle_outline,
              ),
            ),
          ),
        );
      }
    }
    return actions;
  }

  Widget _permissionAction(String permission, Widget child) => PermissionGate(
    permission: permission,
    propertyId: widget.propertyId,
    child: child,
  );

  bool _matchesFilters(ApiRecord record) {
    if (_statusFilter != 'ALL' && _statusValue(record) != _statusFilter) {
      return false;
    }
    if (_search.isEmpty) return true;
    return record.values.any(
      (value) =>
          value != null && value.toString().toLowerCase().contains(_search),
    );
  }

  String _statusValue(ApiRecord record) {
    if (_tab != 2) return record['status']?.toString() ?? 'UNKNOWN';
    final published = _date(record['publishedAt']);
    final expires = _date(record['expiresAt']);
    final now = DateTime.now();
    if (published == null) return 'DRAFT';
    if (published.isAfter(now)) return 'SCHEDULED';
    if (expires != null && !expires.isAfter(now)) return 'EXPIRED';
    return 'PUBLISHED';
  }

  String _statusLabel(String status) => switch (status) {
    'IN_PROGRESS' => 'In progress',
    'CHECKED_IN' => 'Checked in',
    'CHECKED_OUT' => 'Checked out',
    'DRAFT' => 'Draft',
    'SCHEDULED' => 'Scheduled',
    'PUBLISHED' => 'Published',
    'EXPIRED' => 'Expired',
    'APPROVED' => 'Approved',
    'PAID' => 'Paid',
    'CANCELLED' => 'Cancelled',
    _ => status[0] + status.substring(1).toLowerCase(),
  };

  String _recordTitle(ApiRecord record) => switch (_tab) {
    0 => record['subject']?.toString() ?? 'Complaint',
    1 => record['name']?.toString() ?? 'Visitor',
    2 => record['title']?.toString() ?? 'Notice',
    _ => record['description']?.toString() ?? 'Expense',
  };

  String _recordSubtitle(ApiRecord record) => switch (_tab) {
    0 => record['description']?.toString() ?? 'No description',
    1 => [
      if (record['phone'] != null) record['phone'],
      if (record['purpose'] != null) record['purpose'],
    ].join(' · '),
    2 => record['body']?.toString() ?? 'No notice content',
    _ =>
      '${record['category'] ?? 'Expense'} · ${_formatDate(record['incurredAt'])}',
  };

  String _displayValue(String key, Object? value) {
    if (value == null || value.toString().isEmpty) return '—';
    if (key.toLowerCase().endsWith('at')) return _formatDate(value);
    if (key == 'amountPaise') return _money(_asInt(value));
    return value.toString();
  }

  String _formatDate(Object? value) {
    final date = _date(value);
    if (date == null) return '—';
    final local = date.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
  }

  DateTime? _date(Object? value) =>
      value == null ? null : DateTime.tryParse(value.toString());

  String _money(int paise) {
    final amount = (paise / 100).toStringAsFixed(2);
    return '₹$amount';
  }

  int _asInt(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

  Future<void> _createRecord() async {
    final values = await showApiRecordForm(
      context,
      title: _createLabel,
      fields: _createFields,
      confirmLabel: 'Create',
    );
    if (values == null || !mounted) return;
    try {
      await _api.post(_path, values);
      if (mounted) _reload();
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _editRecord(ApiRecord record) async {
    final id = record['id']?.toString();
    if (id == null) return;
    final fields = _editFields
        .map(
          (field) => ApiField(
            name: field.name,
            label: field.label,
            type: field.type,
            required: field.required,
            options: field.options,
            initialValue: record[field.name],
          ),
        )
        .toList(growable: false);
    final values = await showApiRecordForm(
      context,
      title: 'Edit ${_tabs[_tab].toLowerCase()}',
      fields: fields,
      confirmLabel: 'Save',
    );
    if (values == null || !mounted) return;
    try {
      await _api.patch('$_path/$id', values);
      if (mounted) _reload();
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _visitorTransition(
    ApiRecord visitor,
    String endpoint,
    String title,
  ) async {
    final reason = await showConfirmWithReasonDialog(
      context: context,
      title: title,
      message: 'Confirm this visitor status change.',
    );
    if (reason == null || !mounted) return;
    try {
      await _api.post('$_path/${visitor['id']}/$endpoint', {'reason': reason});
      if (mounted) _reload();
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _toggleNotice(ApiRecord notice) async {
    try {
      await _api.patch('$_path/${notice['id']}', {
        'publishNow': notice['publishedAt'] == null,
      });
      if (mounted) _reload();
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _transitionExpense(ApiRecord expense, String status) async {
    final reason = await showConfirmWithReasonDialog(
      context: context,
      title: 'Update expense',
      message: 'Change this expense to ${status.toLowerCase()}?',
      confirmLabel: 'Continue',
    );
    if (reason == null || !mounted) return;
    try {
      await _api.patch('$_path/${expense['id']}/status', {
        'status': status,
        'reason': reason,
      });
      if (mounted) _reload();
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  void _showRecordDetails(ApiRecord record) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_recordTitle(record)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final column in _columns)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '${column.label}: ${_displayValue(column.key, record[column.key])}',
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('Status: ${_statusLabel(_statusValue(record))}'),
              ),
            ],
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
  }

  String _errorMessage(Object error) {
    if (error is DioException) return _apiErrorMessage(error);
    return friendlyErrorMessage(error);
  }

  void _showError(Object error) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_errorMessage(error))));
  }

  String _apiErrorMessage(DioException error) {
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
