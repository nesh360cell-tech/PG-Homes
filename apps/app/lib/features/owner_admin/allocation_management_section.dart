import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/dio_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';

enum _AllocationTab { active, transferred, movedOut, history }

class AllocationManagementSection extends ConsumerStatefulWidget {
  const AllocationManagementSection({
    required this.propertyId,
    this.allowCreate = true,
    this.allowMoveOut = true,
    super.key,
  });

  final String? propertyId;
  final bool allowCreate;
  final bool allowMoveOut;

  @override
  ConsumerState<AllocationManagementSection> createState() =>
      _AllocationManagementSectionState();
}

class _AllocationManagementSectionState
    extends ConsumerState<AllocationManagementSection> {
  final _search = TextEditingController();
  late Future<_AllocationData> _future;
  _AllocationTab _tab = _AllocationTab.active;
  String? _selectedPropertyId;
  String? _room;
  String? _status;
  DateTimeRange? _dateRange;
  int _page = 0;
  static const _pageSize = 6;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _selectedPropertyId = widget.propertyId;
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant AllocationManagementSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId) {
      _selectedPropertyId = widget.propertyId;
      _page = 0;
      _reload();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    final future = _load();
    setState(() {
      _future = future;
    });
  }

  Future<_AllocationData> _load() async {
    final allocations = await _api.getAllPages(
      '/allocations',
      query: {
        if (_selectedPropertyId != null) 'propertyId': _selectedPropertyId,
      },
    );
    final properties = await _api.getAllPages('/properties');
    final names = {
      for (final property in properties)
        property['id'].toString(): property['name']?.toString() ?? 'Property',
    };
    for (final allocation in allocations) {
      final bed = _map(allocation['bed']);
      final room = _map(bed?['room']);
      final floor = _map(room?['floor']);
      final building = _map(floor?['building']);
      final propertyId = building?['propertyId']?.toString();
      allocation['_propertyName'] = propertyId == null
          ? 'Property'
          : names[propertyId] ?? 'Property';
    }
    final tenants = <ApiRecord>[];
    for (final property in properties) {
      final id = property['id']?.toString();
      if (id == null) continue;
      if (_selectedPropertyId != null && id != _selectedPropertyId) continue;
      tenants.addAll(
        await _api.getAllPages('/tenants', query: {'propertyId': id}),
      );
    }
    return _AllocationData(
      allocations: allocations,
      properties: properties,
      tenants: tenants,
    );
  }

  List<ApiRecord> _tabRecords(List<ApiRecord> input) => input
      .where((record) {
        final status = record['status']?.toString();
        return switch (_tab) {
          _AllocationTab.active => status == 'ACTIVE',
          _AllocationTab.transferred => status == 'ENDED',
          _AllocationTab.movedOut => status == 'SETTLEMENT_PENDING',
          _AllocationTab.history => true,
        };
      })
      .toList(growable: false);

  List<ApiRecord> _filtered(List<ApiRecord> input) {
    final query = _search.text.trim().toLowerCase();
    return input
        .where((record) {
          final bed = _map(record['bed']);
          final room = _map(bed?['room']);
          final roomName = room?['name']?.toString() ?? '';
          final bedName = bed?['name']?.toString() ?? '';
          final tenantName = _tenantName(record).toLowerCase();
          if (query.isNotEmpty &&
              !tenantName.contains(query) &&
              !roomName.toLowerCase().contains(query) &&
              !bedName.toLowerCase().contains(query)) {
            return false;
          }
          if (_room != null && roomName != _room) return false;
          if (_status != null && record['status']?.toString() != _status) {
            return false;
          }
          if (_dateRange != null) {
            final date = DateTime.tryParse(
              record['startedAt']?.toString() ?? '',
            );
            if (date == null) return false;
            final day = DateTime(date.year, date.month, date.day);
            final start = DateTime(
              _dateRange!.start.year,
              _dateRange!.start.month,
              _dateRange!.start.day,
            );
            final end = DateTime(
              _dateRange!.end.year,
              _dateRange!.end.month,
              _dateRange!.end.day,
            );
            if (day.isBefore(start) || day.isAfter(end)) return false;
          }
          return true;
        })
        .toList(growable: false);
  }

  Future<void> _pickDate() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(DateTime.now().year - 10),
      lastDate: DateTime(DateTime.now().year + 2),
      initialDateRange: _dateRange,
    );
    if (range == null || !mounted) return;
    setState(() {
      _dateRange = range;
      _page = 0;
    });
  }

  void _showError(Object error) {
    String message = friendlyErrorMessage(error);
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map && data['message'] is String) {
        message = data['message'] as String;
      } else if (data is Map && data['message'] is List) {
        message = (data['message'] as List).join(', ');
      }
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _create(_AllocationData data) async {
    if (!widget.allowCreate) return;
    final result = await showDialog<_CreateResult>(
      context: context,
      builder: (context) => _CreateDialog(
        api: _api,
        properties: data.properties,
        tenants: data.tenants,
        initialPropertyId: _selectedPropertyId,
      ),
    );
    if (result == null || !mounted) return;
    try {
      await _api.post('/allocations', {
        'tenantId': result.tenantId,
        'bedId': result.bedId,
        if (result.depositPaise != null)
          'depositAmountPaise': result.depositPaise,
        if (result.depositReason != null)
          'depositOverrideReason': result.depositReason,
        if (result.expectedMoveOutDate != null)
          'expectedMoveOutDate': result.expectedMoveOutDate,
      });
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Allocation created successfully.')),
      );
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _transfer(ApiRecord allocation) async {
    final id = allocation['id']?.toString();
    if (id == null) return;
    final result = await showDialog<_TransferResult>(
      context: context,
      builder: (context) => _TransferDialog(api: _api, allocation: allocation),
    );
    if (result == null || !mounted) return;
    try {
      await _api.post('/allocations/$id/transfer', {
        'bedId': result.bedId,
        'reason': result.reason,
        if (result.expectedMoveOutDate != null)
          'expectedMoveOutDate': result.expectedMoveOutDate,
      });
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Allocation transferred successfully.')),
      );
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _moveOut(ApiRecord allocation) async {
    final tenant = _map(allocation['tenant']);
    final tenantId = tenant?['id']?.toString();
    if (tenantId == null) return;
    final reason = await showConfirmWithReasonDialog(
      context: context,
      title: 'Move out tenant',
      message: 'End this allocation and start deposit settlement today?',
      confirmLabel: 'Move out',
      reasonLabel: 'Move-out reason',
    );
    if (reason == null || !mounted) return;
    try {
      await _api.post('/move-outs', {'tenantId': tenantId, 'reason': reason});
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Move-out settlement started successfully.'),
        ),
      );
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _details(ApiRecord record) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Allocation details'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _detail('Tenant', _tenantName(record)),
              _detail('Tenant code', _tenantCode(record)),
              _detail('Property', _propertyName(record)),
              _detail('Room', _roomName(record)),
              _detail('Bed', _bedName(record)),
              _detail('Allocated on', _date(record['startedAt'])),
              _detail(
                'Expected move-out',
                _date(record['expectedMoveOutDate']),
              ),
              _detail(
                'Ended',
                record['endedAt'] == null ? '—' : _date(record['endedAt']),
              ),
              _detail('Rent', _money(record['rentAmountPaise'])),
              _detail('Deposit', _money(record['depositAmountPaise'])),
              _detail('Status', _statusLabel(record['status'])),
              if (record['reason']?.toString().isNotEmpty == true)
                _detail('Reason', record['reason'].toString()),
            ],
          ),
        ),
        actions: [
          PermissionGate(
            permission: 'allocation.manage',
            propertyId: _propertyIdOf(record),
            child: OutlinedButton(
              onPressed: () {
                Navigator.pop(context);
                _updateExpectedMoveOut(record);
              },
              child: const Text('Change expected move-out'),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _updateExpectedMoveOut(ApiRecord record) async {
    final id = record['id']?.toString();
    if (id == null) return;
    final result = await showDialog<_ExpectedMoveOutResult>(
      context: context,
      builder: (context) => _ExpectedMoveOutDialog(
        initialDate: record['expectedMoveOutDate']?.toString(),
      ),
    );
    if (result == null || !mounted) return;
    try {
      await _api.patch('/allocations/$id/expected-move-out', {
        'expectedMoveOutDate': result.date,
        'reason': result.reason,
      });
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Expected move-out date updated.')),
      );
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _export(List<ApiRecord> records) async {
    final csv = [
      'Tenant,Tenant ID,Property,Room,Bed,Allocated On,Rent,Status',
      for (final record in records)
        [
          _tenantName(record),
          _tenantCode(record),
          _propertyName(record),
          _roomName(record),
          _bedName(record),
          _date(record['startedAt']),
          _money(record['rentAmountPaise']),
          _statusLabel(record['status']),
        ].map((value) => '"${value.replaceAll('"', '""')}"').join(','),
    ].join('\r\n');
    await Clipboard.setData(ClipboardData(text: csv));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Allocation CSV copied to clipboard.')),
    );
  }

  Widget _transferButton(_AllocationData data) => OutlinedButton.icon(
    onPressed: () {
      ApiRecord? active;
      for (final record in data.allocations) {
        if (record['status'] == 'ACTIVE') {
          active = record;
          break;
        }
      }
      if (active == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No active allocation is available.')),
        );
      } else {
        _transfer(active);
      }
    },
    icon: const Icon(Icons.swap_horiz),
    label: const Text('Transfer'),
  );

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 110, child: Text(label)),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<_AllocationData>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LoadingState(message: 'Loading allocations...');
      }
      if (snapshot.hasError) {
        return ErrorState(
          message: friendlyErrorMessage(snapshot.error!),
          onRetry: _reload,
        );
      }
      final data = snapshot.requireData;
      final tabRecords = _tabRecords(data.allocations);
      final filtered = _filtered(tabRecords);
      final active = data.allocations
          .where((r) => r['status'] == 'ACTIVE')
          .length;
      final transferred = data.allocations
          .where((r) => r['status'] == 'ENDED')
          .length;
      final movedOut = data.allocations
          .where((r) => r['status'] == 'SETTLEMENT_PENDING')
          .length;
      final rooms =
          tabRecords
              .map(_roomName)
              .where((value) => value.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      final pageCount = filtered.isEmpty
          ? 1
          : (filtered.length + _pageSize - 1) ~/ _pageSize;
      if (_page >= pageCount) _page = pageCount - 1;
      final visible = filtered
          .skip(_page * _pageSize)
          .take(_pageSize)
          .toList(growable: false);

      return LayoutBuilder(
        builder: (context, constraints) {
          final mobile = constraints.maxWidth < 700;
          return ListView(
            padding: EdgeInsets.all(mobile ? 16 : 20),
            children: [
              PageHeader(
                title: 'Allocations',
                subtitle:
                    'Assign beds to tenants, manage transfers and move-outs.',
                trailing: mobile
                    ? null
                    : Wrap(
                        spacing: 8,
                        children: [
                          if (widget.allowCreate)
                            FilledButton.icon(
                              onPressed: () => _create(data),
                              icon: const Icon(Icons.add),
                              label: const Text('New Allocation'),
                            ),
                          _transferButton(data),
                        ],
                      ),
              ),
              const SizedBox(height: 18),
              if (mobile)
                Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _Kpi(
                            label: 'Total Allocations',
                            value: '${data.allocations.length}',
                            icon: Icons.person,
                            tint: AppColors.kpiPurple,
                            iconColor: AppColors.kpiPurpleIcon,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _Kpi(
                            label: 'Active',
                            value: '$active',
                            icon: Icons.bed_outlined,
                            tint: AppColors.kpiBlue,
                            iconColor: AppColors.kpiBlueIcon,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _Kpi(
                            label: 'Transferred',
                            value: '$transferred',
                            icon: Icons.swap_horiz,
                            tint: AppColors.kpiGreen,
                            iconColor: AppColors.success,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _Kpi(
                            label: 'Moved Out',
                            value: '$movedOut',
                            icon: Icons.login_outlined,
                            tint: AppColors.kpiOrange,
                            iconColor: AppColors.warning,
                          ),
                        ),
                      ],
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: _Kpi(
                        label: 'Total Allocations',
                        value: '${data.allocations.length}',
                        icon: Icons.person,
                        tint: AppColors.kpiPurple,
                        iconColor: AppColors.kpiPurpleIcon,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _Kpi(
                        label: 'Active',
                        value: '$active',
                        icon: Icons.bed_outlined,
                        tint: AppColors.kpiBlue,
                        iconColor: AppColors.kpiBlueIcon,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _Kpi(
                        label: 'Transferred',
                        value: '$transferred',
                        icon: Icons.swap_horiz,
                        tint: AppColors.kpiGreen,
                        iconColor: AppColors.success,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _Kpi(
                        label: 'Moved Out',
                        value: '$movedOut',
                        icon: Icons.login_outlined,
                        tint: AppColors.kpiOrange,
                        iconColor: AppColors.warning,
                      ),
                    ),
                  ],
                ),
              if (mobile) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (widget.allowCreate)
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => _create(data),
                          icon: const Icon(Icons.add),
                          label: const Text('New Allocation'),
                        ),
                      ),
                    if (widget.allowCreate) const SizedBox(width: 8),
                    Expanded(child: _transferButton(data)),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              DashboardPanel(
                title: '',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _tabButton(
                          'Active Allocations',
                          active,
                          _AllocationTab.active,
                        ),
                        _tabButton(
                          'Transferred',
                          transferred,
                          _AllocationTab.transferred,
                        ),
                        _tabButton(
                          'Moved Out',
                          movedOut,
                          _AllocationTab.movedOut,
                        ),
                        _tabButton(
                          'Allocation History',
                          null,
                          _AllocationTab.history,
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _export(filtered),
                          icon: const Icon(Icons.download_outlined),
                          label: const Text('Export'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SizedBox(
                          width: mobile ? constraints.maxWidth : 280,
                          child: TextField(
                            controller: _search,
                            decoration: const InputDecoration(
                              hintText: 'Search tenant, room or bed...',
                              prefixIcon: Icon(Icons.search),
                              isDense: true,
                            ),
                            onChanged: (_) => setState(() => _page = 0),
                          ),
                        ),
                        SizedBox(
                          width: mobile ? constraints.maxWidth : 160,
                          child: DropdownButtonFormField<String?>(
                            initialValue: _selectedPropertyId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              hintText: 'All Properties',
                              isDense: true,
                            ),
                            items: [
                              if (widget.propertyId == null)
                                const DropdownMenuItem<String?>(
                                  value: null,
                                  child: Text('All Properties'),
                                ),
                              for (final property in data.properties)
                                DropdownMenuItem<String?>(
                                  value: property['id']?.toString(),
                                  child: Text(
                                    property['name']?.toString() ?? 'Property',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: widget.propertyId != null
                                ? null
                                : (value) {
                                    setState(() {
                                      _selectedPropertyId = value;
                                      _room = null;
                                      _page = 0;
                                    });
                                    _reload();
                                  },
                          ),
                        ),
                        if (!mobile)
                          SizedBox(
                            width: 150,
                            child: DropdownButtonFormField<String?>(
                              initialValue: _room,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                hintText: 'All Rooms',
                                isDense: true,
                              ),
                              items: [
                                const DropdownMenuItem<String?>(
                                  value: null,
                                  child: Text('All Rooms'),
                                ),
                                for (final room in rooms)
                                  DropdownMenuItem<String?>(
                                    value: room,
                                    child: Text(room),
                                  ),
                              ],
                              onChanged: (value) => setState(() {
                                _room = value;
                                _page = 0;
                              }),
                            ),
                          ),
                        if (!mobile)
                          SizedBox(
                            width: 150,
                            child: DropdownButtonFormField<String>(
                              initialValue: _status,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                hintText: 'All Status',
                                isDense: true,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: null,
                                  child: Text('All Status'),
                                ),
                                DropdownMenuItem(
                                  value: 'ACTIVE',
                                  child: Text('Active'),
                                ),
                                DropdownMenuItem(
                                  value: 'ENDED',
                                  child: Text('Ended'),
                                ),
                                DropdownMenuItem(
                                  value: 'SETTLEMENT_PENDING',
                                  child: Text('Moved Out'),
                                ),
                              ],
                              onChanged: (value) => setState(() {
                                _status = value;
                                _page = 0;
                              }),
                            ),
                          ),
                        OutlinedButton.icon(
                          onPressed: _pickDate,
                          icon: const Icon(Icons.calendar_month),
                          label: const Text('Date Range'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (filtered.isEmpty)
                      const EmptyState(
                        message: 'No allocations match the selected filters.',
                      )
                    else if (mobile)
                      Column(
                        children: [
                          for (final record in visible)
                            _MobileCard(
                              record: record,
                              onTap: () => _details(record),
                            ),
                          _Pagination(
                            page: _page,
                            pageCount: pageCount,
                            total: filtered.length,
                            onPageChanged: (value) =>
                                setState(() => _page = value),
                          ),
                        ],
                      )
                    else
                      Column(
                        children: [
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: DataTable(
                              headingRowColor: WidgetStatePropertyAll(
                                AppColors.tableHeader,
                              ),
                              columns: const [
                                DataColumn(label: Text('#')),
                                DataColumn(label: Text('Tenant')),
                                DataColumn(label: Text('Property')),
                                DataColumn(label: Text('Room')),
                                DataColumn(label: Text('Bed')),
                                DataColumn(label: Text('Allocated On')),
                                DataColumn(label: Text('Expected Move-out')),
                                DataColumn(label: Text('Rent')),
                                DataColumn(label: Text('Status')),
                                DataColumn(label: Text('Actions')),
                              ],
                              rows: [
                                for (var i = 0; i < visible.length; i++)
                                  DataRow(
                                    cells: [
                                      DataCell(
                                        Text('${_page * _pageSize + i + 1}'),
                                      ),
                                      DataCell(
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _AllocationAvatar(
                                              name: _tenantName(visible[i]),
                                              size: 32,
                                            ),
                                            const SizedBox(width: 8),
                                            Column(
                                              mainAxisSize: MainAxisSize.min,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  _tenantName(visible[i]),
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                Text(
                                                  _tenantCode(visible[i]),
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .bodySmall,
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      DataCell(Text(_propertyName(visible[i]))),
                                      DataCell(Text(_roomName(visible[i]))),
                                      DataCell(Text(_bedName(visible[i]))),
                                      DataCell(
                                        Text(_date(visible[i]['startedAt'])),
                                      ),
                                      DataCell(
                                        Text(
                                          _date(
                                            visible[i]['expectedMoveOutDate'],
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        Text(
                                          _money(visible[i]['rentAmountPaise']),
                                        ),
                                      ),
                                      DataCell(
                                        AppStatusChip(
                                          status: _chipStatus(
                                            visible[i]['status'],
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                              tooltip: 'View allocation',
                                              onPressed: () =>
                                                  _details(visible[i]),
                                              icon: const Icon(
                                                Icons.visibility_outlined,
                                              ),
                                            ),
                                            if (visible[i]['status'] ==
                                                'ACTIVE')
                                              IconButton(
                                                tooltip: 'Transfer',
                                                onPressed: () =>
                                                    _transfer(visible[i]),
                                                icon: const Icon(
                                                  Icons.swap_horiz,
                                                ),
                                              ),
                                            if (visible[i]['status'] ==
                                                    'ACTIVE' &&
                                                widget.allowMoveOut)
                                              IconButton(
                                                tooltip: 'Move out',
                                                onPressed: () =>
                                                    _moveOut(visible[i]),
                                                icon: const Icon(
                                                  Icons.logout,
                                                  color: AppColors.error,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                          _Pagination(
                            page: _page,
                            pageCount: pageCount,
                            total: filtered.length,
                            onPageChanged: (value) =>
                                setState(() => _page = value),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      );
    },
  );

  Widget _tabButton(String label, int? count, _AllocationTab tab) =>
      FilledButton(
        onPressed: () => setState(() {
          _tab = tab;
          _page = 0;
        }),
        style: FilledButton.styleFrom(
          backgroundColor: _tab == tab ? AppColors.primary : AppColors.surface,
          foregroundColor: _tab == tab ? Colors.white : AppColors.text,
          side: BorderSide(
            color: _tab == tab ? AppColors.primary : AppColors.border,
          ),
          elevation: 0,
          visualDensity: VisualDensity.compact,
        ),
        child: Text(count == null ? label : '$label ($count)'),
      );
}

class _AllocationData {
  const _AllocationData({
    required this.allocations,
    required this.properties,
    required this.tenants,
  });

  final List<ApiRecord> allocations;
  final List<ApiRecord> properties;
  final List<ApiRecord> tenants;
}

class _CreateResult {
  const _CreateResult({
    required this.tenantId,
    required this.bedId,
    this.depositPaise,
    this.depositReason,
    this.expectedMoveOutDate,
  });

  final String tenantId;
  final String bedId;
  final String? depositPaise;
  final String? depositReason;
  final String? expectedMoveOutDate;
}

class _TransferResult {
  const _TransferResult({
    required this.bedId,
    required this.reason,
    this.expectedMoveOutDate,
  });

  final String bedId;
  final String reason;
  final String? expectedMoveOutDate;
}

class _ExpectedMoveOutResult {
  const _ExpectedMoveOutResult({required this.date, required this.reason});

  final String date;
  final String reason;
}

class _ExpectedMoveOutDialog extends StatefulWidget {
  const _ExpectedMoveOutDialog({required this.initialDate});

  final String? initialDate;

  @override
  State<_ExpectedMoveOutDialog> createState() => _ExpectedMoveOutDialogState();
}

class _ExpectedMoveOutDialogState extends State<_ExpectedMoveOutDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _date;
  final _reason = TextEditingController();

  @override
  void initState() {
    super.initState();
    final value = widget.initialDate;
    _date = TextEditingController(
      text: value == null || value.length < 10 ? '' : value.substring(0, 10),
    );
  }

  @override
  void dispose() {
    _date.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Change expected move-out'),
    content: Form(
      key: _formKey,
      child: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _date,
              decoration: const InputDecoration(
                labelText: 'Expected move-out date (YYYY-MM-DD)',
              ),
              validator: (value) {
                final text = value?.trim() ?? '';
                return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)
                    ? null
                    : 'Use YYYY-MM-DD';
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _reason,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Reason'),
              validator: (value) => (value?.trim().length ?? 0) < 3
                  ? 'Provide a reason of at least 3 characters'
                  : null,
            ),
          ],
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
          Navigator.pop(
            context,
            _ExpectedMoveOutResult(
              date: _date.text.trim(),
              reason: _reason.text.trim(),
            ),
          );
        },
        child: const Text('Update'),
      ),
    ],
  );
}

class _CreateDialog extends StatefulWidget {
  const _CreateDialog({
    required this.api,
    required this.properties,
    required this.tenants,
    required this.initialPropertyId,
  });

  final OwnerAdminApi api;
  final List<ApiRecord> properties;
  final List<ApiRecord> tenants;
  final String? initialPropertyId;

  @override
  State<_CreateDialog> createState() => _CreateDialogState();
}

class _CreateDialogState extends State<_CreateDialog> {
  final _formKey = GlobalKey<FormState>();
  final _deposit = TextEditingController();
  final _reason = TextEditingController();
  final _expectedMoveOut = TextEditingController();
  String? _propertyId;
  String? _tenantId;
  String? _bedId;
  List<ApiRecord> _beds = const [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _propertyId = widget.initialPropertyId;
    if (_propertyId == null && widget.properties.isNotEmpty) {
      _propertyId = widget.properties.first['id']?.toString();
    }
    if (_propertyId != null) _loadBeds();
  }

  @override
  void dispose() {
    _deposit.dispose();
    _reason.dispose();
    _expectedMoveOut.dispose();
    super.dispose();
  }

  Future<void> _loadBeds() async {
    setState(() {
      _loading = true;
      _error = null;
      _bedId = null;
    });
    try {
      final beds = await widget.api.getAllPages(
        '/beds/available',
        query: {'propertyId': _propertyId},
      );
      if (!mounted) return;
      setState(() {
        _beds = beds;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = friendlyErrorMessage(error);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tenants = widget.tenants
        .where(
          (tenant) =>
              _propertyId == null ||
              tenant['propertyId']?.toString() == _propertyId,
        )
        .toList(growable: false);
    return AlertDialog(
      title: const Text('New Allocation'),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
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
                  onChanged: (value) {
                    setState(() {
                      _propertyId = value;
                      _tenantId = null;
                    });
                    _loadBeds();
                  },
                  validator: (value) =>
                      value == null ? 'Select a property' : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _tenantId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Tenant'),
                  items: [
                    for (final tenant in tenants)
                      DropdownMenuItem(
                        value: tenant['id']?.toString(),
                        child: Text(_tenantFullName(tenant)),
                      ),
                  ],
                  onChanged: (value) => setState(() => _tenantId = value),
                  validator: (value) =>
                      value == null ? 'Select a tenant' : null,
                ),
                const SizedBox(height: 12),
                if (_loading)
                  const LinearProgressIndicator()
                else if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  )
                else
                  DropdownButtonFormField<String>(
                    initialValue: _bedId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Available bed',
                    ),
                    items: [
                      for (final bed in _beds)
                        DropdownMenuItem(
                          value: bed['id']?.toString(),
                          child: Text(_bedPath(bed)),
                        ),
                    ],
                    onChanged: (value) => setState(() => _bedId = value),
                    validator: (value) =>
                        value == null ? 'Select an available bed' : null,
                  ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _deposit,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Deposit override (rupees, optional)',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _reason,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Deposit override reason',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _expectedMoveOut,
                  decoration: const InputDecoration(
                    labelText: 'Expected move-out date (YYYY-MM-DD)',
                  ),
                  validator: (value) {
                    final text = value?.trim() ?? '';
                    if (text.isEmpty) return null;
                    return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)
                        ? null
                        : 'Use YYYY-MM-DD';
                  },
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
            final deposit = _deposit.text.trim();
            final reason = _reason.text.trim();
            if (deposit.isNotEmpty && reason.length < 3) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'A reason of at least 3 characters is required.',
                  ),
                ),
              );
              return;
            }
            if (deposit.isEmpty && reason.isNotEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Enter a deposit override amount for this reason.',
                  ),
                ),
              );
              return;
            }
            final rupees = int.tryParse(deposit);
            Navigator.pop(
              context,
              _CreateResult(
                tenantId: _tenantId!,
                bedId: _bedId!,
                depositPaise: rupees == null ? null : (rupees * 100).toString(),
                depositReason: deposit.isEmpty ? null : reason,
                expectedMoveOutDate: _expectedMoveOut.text.trim().isEmpty
                    ? null
                    : _expectedMoveOut.text.trim(),
              ),
            );
          },
          child: const Text('Allocate'),
        ),
      ],
    );
  }
}

class _TransferDialog extends StatefulWidget {
  const _TransferDialog({required this.api, required this.allocation});

  final OwnerAdminApi api;
  final ApiRecord allocation;

  @override
  State<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends State<_TransferDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reason = TextEditingController();
  final _expectedMoveOut = TextEditingController();
  String? _bedId;
  List<ApiRecord> _beds = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadBeds();
  }

  @override
  void dispose() {
    _reason.dispose();
    _expectedMoveOut.dispose();
    super.dispose();
  }

  String? get _propertyId {
    final bed = _map(widget.allocation['bed']);
    final room = _map(bed?['room']);
    final floor = _map(room?['floor']);
    final building = _map(floor?['building']);
    return building?['propertyId']?.toString();
  }

  Future<void> _loadBeds() async {
    final propertyId = _propertyId;
    if (propertyId == null) {
      setState(() {
        _loading = false;
        _error = 'Allocation property could not be determined.';
      });
      return;
    }
    try {
      final beds = await widget.api.getAllPages(
        '/beds/available',
        query: {'propertyId': propertyId},
      );
      if (!mounted) return;
      setState(() {
        _beds = beds;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = friendlyErrorMessage(error);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Transfer allocation'),
    content: Form(
      key: _formKey,
      child: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_loading)
              const LinearProgressIndicator()
            else if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              )
            else
              DropdownButtonFormField<String>(
                initialValue: _bedId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Destination bed'),
                items: [
                  for (final bed in _beds)
                    DropdownMenuItem(
                      value: bed['id']?.toString(),
                      child: Text(_bedPath(bed)),
                    ),
                ],
                onChanged: (value) => setState(() => _bedId = value),
                validator: (value) =>
                    value == null ? 'Select a destination bed' : null,
              ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _reason,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Reason'),
              validator: (value) => (value?.trim().length ?? 0) < 3
                  ? 'Provide a reason of at least 3 characters'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _expectedMoveOut,
              decoration: const InputDecoration(
                labelText: 'Expected move-out date (YYYY-MM-DD)',
              ),
              validator: (value) {
                final text = value?.trim() ?? '';
                if (text.isEmpty) return null;
                return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)
                    ? null
                    : 'Use YYYY-MM-DD';
              },
            ),
          ],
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
          Navigator.pop(
            context,
            _TransferResult(
              bedId: _bedId!,
              reason: _reason.text.trim(),
              expectedMoveOutDate: _expectedMoveOut.text.trim().isEmpty
                  ? null
                  : _expectedMoveOut.text.trim(),
            ),
          );
        },
        child: const Text('Transfer'),
      ),
    ],
  );
}

class _Kpi extends StatelessWidget {
  const _Kpi({
    required this.label,
    required this.value,
    required this.icon,
    required this.tint,
    required this.iconColor,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color tint;
  final Color iconColor;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => KpiCard(
      width: constraints.maxWidth,
      label: label,
      value: value,
      icon: icon,
      tint: tint,
      iconColor: iconColor,
    ),
  );
}

class _AllocationAvatar extends StatelessWidget {
  const _AllocationAvatar({required this.name, required this.size});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part[0].toUpperCase())
        .join();
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: AppColors.kpiPink,
      foregroundColor: AppColors.error,
      child: Text(initials),
    );
  }
}

class _MobileCard extends StatelessWidget {
  const _MobileCard({required this.record, required this.onTap});

  final ApiRecord record;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = _tenantName(record);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              _AllocationAvatar(name: name, size: 42),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        AppStatusChip(status: _chipStatus(record['status'])),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _tenantCode(record),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${_propertyName(record)} | ${_roomName(record)} | ${_bedName(record)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Expected move-out: ${_date(record['expectedMoveOutDate'])}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pagination extends StatelessWidget {
  const _Pagination({
    required this.page,
    required this.pageCount,
    required this.total,
    required this.onPageChanged,
  });

  final int page;
  final int pageCount;
  final int total;
  final ValueChanged<int> onPageChanged;

  @override
  Widget build(BuildContext context) {
    final first = total == 0 ? 0 : page * 6 + 1;
    final last = ((page + 1) * 6).clamp(0, total);
    return LayoutBuilder(
      builder: (context, constraints) {
        final buttons = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Previous page',
              onPressed: page > 0 ? () => onPageChanged(page - 1) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text('${page + 1}'),
            IconButton(
              tooltip: 'Next page',
              onPressed: page + 1 < pageCount
                  ? () => onPageChanged(page + 1)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        );
        final text = Text('Showing $first-$last of $total allocations');
        if (constraints.maxWidth < 420) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [text, buttons],
          );
        }
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [text, const SizedBox(width: 8), buttons],
        );
      },
    );
  }
}

Map<String, dynamic>? _map(Object? value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

String _tenantFullName(ApiRecord tenant) {
  final name = '${tenant['firstName'] ?? ''} ${tenant['lastName'] ?? ''}'
      .trim();
  return name.isEmpty ? 'Tenant' : name;
}

String _tenantName(ApiRecord allocation) {
  final tenant = _map(allocation['tenant']);
  return _tenantFullName(tenant ?? const {});
}

String _tenantCode(ApiRecord allocation) {
  final tenant = _map(allocation['tenant']);
  final id = tenant?['id']?.toString();
  if (id == null || id.isEmpty) return 'TEN000';
  return id.substring(0, id.length < 6 ? id.length : 6).toUpperCase();
}

String _propertyName(ApiRecord allocation) =>
    allocation['_propertyName']?.toString() ?? 'Property';

String? _propertyIdOf(ApiRecord allocation) {
  final bed = _map(allocation['bed']);
  final room = _map(bed?['room']);
  final floor = _map(room?['floor']);
  final building = _map(floor?['building']);
  return building?['propertyId']?.toString();
}

String _roomName(ApiRecord allocation) {
  final bed = _map(allocation['bed']);
  final room = _map(bed?['room']);
  return room?['name']?.toString() ?? '';
}

String _bedName(ApiRecord allocation) {
  final bed = _map(allocation['bed']);
  return bed?['name']?.toString() ?? '';
}

String _bedPath(ApiRecord bed) {
  final room = _map(bed['room']);
  final floor = _map(room?['floor']);
  final building = _map(floor?['building']);
  return [
    if (building?['name'] != null) building?['name'],
    if (room?['name'] != null) room?['name'],
    bed['name'],
  ].whereType<Object>().join(' · ');
}

String _date(Object? value) {
  final date = DateTime.tryParse(value?.toString() ?? '');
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
  return '${months[date.month - 1]} ${date.day}, ${date.year}';
}

String _money(Object? value) {
  final paise = BigInt.tryParse(value?.toString() ?? '');
  if (paise == null) return '—';
  final rupees = (paise ~/ BigInt.from(100)).toString();
  final fraction = (paise % BigInt.from(100)).toString().padLeft(2, '0');
  final parts = <String>[];
  var remaining = rupees;
  while (remaining.length > 3) {
    parts.insert(0, remaining.substring(remaining.length - 3));
    remaining = remaining.substring(0, remaining.length - 3);
  }
  parts.insert(0, remaining);
  return '₹${parts.join(',')}.$fraction';
}

String _statusLabel(Object? status) => switch (status?.toString()) {
  'ACTIVE' => 'Active',
  'ENDED' => 'Transferred',
  'SETTLEMENT_PENDING' => 'Moved Out',
  'CANCELLED' => 'Cancelled',
  _ => status?.toString() ?? 'Unknown',
};

String _chipStatus(Object? status) => switch (status?.toString()) {
  'ACTIVE' => 'Active',
  'ENDED' => 'Transferred',
  'SETTLEMENT_PENDING' => 'Moved Out',
  'CANCELLED' => 'Cancelled',
  _ => status?.toString() ?? 'Unknown',
};
