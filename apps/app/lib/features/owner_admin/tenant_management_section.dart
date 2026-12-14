import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/network/dio_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';
import 'tenant_profile_screen.dart';

class TenantManagementSection extends ConsumerStatefulWidget {
  const TenantManagementSection({required this.propertyId, super.key});

  final String? propertyId;

  @override
  ConsumerState<TenantManagementSection> createState() =>
      _TenantManagementSectionState();
}

class _TenantManagementSectionState
    extends ConsumerState<TenantManagementSection> {
  static const _pageSize = 6;

  late Future<_TenantDataset> _datasetFuture;
  final _searchController = TextEditingController();
  String? _selectedPropertyId;
  String? _selectedRoomId;
  String _statusFilter = '__all__';
  int _page = 0;
  bool _filtersExpanded = false;
  bool _listView = false;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _selectedPropertyId = widget.propertyId;
    _datasetFuture = _loadDataset();
  }

  @override
  void didUpdateWidget(covariant TenantManagementSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId) {
      _selectedPropertyId = widget.propertyId;
      _selectedRoomId = null;
      _page = 0;
      _datasetFuture = _loadDataset();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<_TenantDataset> _loadDataset() async {
    final session = ref.read(authControllerProvider).session;
    if (session == null) {
      throw StateError('A signed-in session is required to load tenants.');
    }
    final selectedPropertyId = _selectedPropertyId;
    final properties = await _api.getAllPages('/properties');
    final scopedProperties = selectedPropertyId == null
        ? properties
        : properties
              .where((property) => property['id'] == selectedPropertyId)
              .toList(growable: false);
    final tenants = await _api.getAllPages(
      '/tenants',
      query: {'propertyId': selectedPropertyId},
    );

    final allocationProperties = scopedProperties.where((property) {
      final id = property['id']?.toString();
      return id != null && session.can('allocation.read', propertyId: id);
    });
    final invoiceProperties = scopedProperties.where((property) {
      final id = property['id']?.toString();
      return id != null &&
          (session.can('invoice.summary.read', propertyId: id) ||
              session.can('invoice.manage', propertyId: id));
    });
    final allocationResults = await Future.wait(
      allocationProperties.map((property) {
        final id = property['id'].toString();
        return _api.getAllPages('/allocations', query: {'propertyId': id});
      }),
    );
    final invoiceResults = await Future.wait(
      invoiceProperties.map((property) {
        final id = property['id'].toString();
        return _api.getAllPages('/invoices', query: {'propertyId': id});
      }),
    );

    return _TenantDataset(
      properties: properties,
      tenants: tenants,
      allocations: allocationResults.expand((records) => records).toList(),
      invoices: invoiceResults.expand((records) => records).toList(),
      allocationPropertyIds: allocationProperties
          .map((property) => property['id'].toString())
          .toSet(),
      invoicePropertyIds: invoiceProperties
          .map((property) => property['id'].toString())
          .toSet(),
    );
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _page = 0;
      _datasetFuture = _loadDataset();
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_TenantDataset>(
    future: _datasetFuture,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return ErrorState(
          message: _errorMessage(snapshot.error!),
          onRetry: _reload,
        );
      }
      if (!snapshot.hasData) {
        return const LoadingState(message: 'Loading tenants...');
      }
      return _buildContent(context, snapshot.data!);
    },
  );

  Widget _buildContent(BuildContext context, _TenantDataset dataset) {
    final propertiesById = {
      for (final property in dataset.properties)
        if (property['id'] != null) property['id'].toString(): property,
    };
    final allocationsByTenant = _activeAllocations(dataset.allocations);
    final viewRecords = dataset.tenants
        .map(
          (tenant) => _TenantView(
            tenant: tenant,
            property: propertiesById[tenant['propertyId']?.toString()],
            allocation: allocationsByTenant[tenant['id']?.toString()],
            allocationAvailable: dataset.allocationPropertyIds.contains(
              tenant['propertyId']?.toString(),
            ),
            rentStatus: _rentStatus(tenant, dataset),
          ),
        )
        .toList(growable: false);

    final rooms = <String, String>{};
    for (final record in viewRecords) {
      final room = _map(record.allocation?['bed'])?['room'];
      final roomId = _map(room)?['id']?.toString();
      final roomName = _map(room)?['name']?.toString();
      if (roomId != null && roomName != null) rooms[roomId] = roomName;
    }

    final filtered = viewRecords
        .where((record) {
          final query = _searchController.text.trim().toLowerCase();
          final name =
              '${record.tenant['firstName'] ?? ''} ${record.tenant['lastName'] ?? ''}'
                  .toLowerCase();
          final matchesSearch =
              query.isEmpty ||
              name.contains(query) ||
              (record.tenant['phone']?.toString().toLowerCase().contains(
                    query,
                  ) ??
                  false) ||
              (record.tenant['email']?.toString().toLowerCase().contains(
                    query,
                  ) ??
                  false);
          if (!matchesSearch) return false;
          if (_selectedRoomId != null) {
            final room = _map(record.allocation?['bed'])?['room'];
            if (_map(room)?['id']?.toString() != _selectedRoomId) return false;
          }
          if (_statusFilter == 'ACTIVE' && record.tenant['isActive'] != true) {
            return false;
          }
          if (_statusFilter == 'INACTIVE' &&
              record.tenant['isActive'] == true) {
            return false;
          }
          if (_statusFilter == 'PAID' &&
              record.rentStatus.kind != _RentKind.paid) {
            return false;
          }
          if (_statusFilter == 'OVERDUE' &&
              record.rentStatus.kind != _RentKind.overdue) {
            return false;
          }
          if (_statusFilter == 'DUE' &&
              record.rentStatus.kind != _RentKind.due) {
            return false;
          }
          return true;
        })
        .toList(growable: false);
    final pageCount = (filtered.length + _pageSize - 1) ~/ _pageSize;
    final safePage = pageCount == 0 ? 0 : _page.clamp(0, pageCount - 1);
    final pageRecords = filtered
        .skip(safePage * _pageSize)
        .take(_pageSize)
        .toList(growable: false);
    final currentAllocations = viewRecords
        .where((record) => record.allocation != null)
        .toList(growable: false);
    final selectedPropertyIsListed = dataset.properties.any(
      (property) => property['id']?.toString() == _selectedPropertyId,
    );
    final invoiceAvailableForScope =
        dataset.invoicePropertyIds.isNotEmpty &&
        viewRecords.every(
          (record) => dataset.invoicePropertyIds.contains(
            record.tenant['propertyId']?.toString(),
          ),
        );
    final allocationAvailableForScope =
        dataset.allocationPropertyIds.isNotEmpty &&
        viewRecords.every(
          (record) => dataset.allocationPropertyIds.contains(
            record.tenant['propertyId']?.toString(),
          ),
        );
    final paidCount = invoiceAvailableForScope
        ? viewRecords
              .where((record) => record.rentStatus.kind == _RentKind.paid)
              .length
        : null;
    final dueCount = invoiceAvailableForScope
        ? viewRecords
              .where(
                (record) =>
                    record.rentStatus.kind == _RentKind.due ||
                    record.rentStatus.kind == _RentKind.overdue,
              )
              .length
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final mobile = constraints.maxWidth < 700;
        final cardWidth = constraints.maxWidth >= 1100
            ? (constraints.maxWidth - 40) / 3
            : (constraints.maxWidth - 12) / 2;
        final kpiWidth = ((constraints.maxWidth - 12) / 2).clamp(140.0, 250.0);

        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            PageHeader(
              title: 'Tenants',
              subtitle:
                  'Manage residents, view details, and track rent status.',
              trailing: Wrap(
                spacing: 8,
                children: [
                  PermissionGate(
                    permission: 'tenant.update',
                    propertyId: _selectedPropertyId,
                    child: FilledButton.icon(
                      onPressed: () => _addTenant(dataset.properties),
                      icon: const Icon(Icons.add),
                      label: const Text('Add Tenant'),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _exportCsv(filtered),
                    icon: const Icon(Icons.download_outlined),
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
                _TenantKpi(
                  width: kpiWidth,
                  label: 'Total Tenants',
                  value: '${viewRecords.length}',
                  icon: Icons.groups_2_outlined,
                  tint: const Color(0xFFFAE8FD),
                  iconColor: const Color(0xFF8B3DF0),
                ),
                _TenantKpi(
                  width: kpiWidth,
                  label: 'Allocated Beds',
                  value: allocationAvailableForScope
                      ? '${currentAllocations.length}'
                      : '—',
                  icon: Icons.bed_outlined,
                  tint: const Color(0xFFE2EFFD),
                  iconColor: const Color(0xFF2F80ED),
                ),
                _TenantKpi(
                  width: kpiWidth,
                  label: 'Rent Active',
                  value: paidCount?.toString() ?? '—',
                  icon: Icons.currency_rupee,
                  tint: const Color(0xFFE0FDEE),
                  iconColor: const Color(0xFF16A34A),
                ),
                _TenantKpi(
                  width: kpiWidth,
                  label: 'Rent Due',
                  value: dueCount?.toString() ?? '—',
                  icon: Icons.error_outline,
                  tint: const Color(0xFFFEF0D7),
                  iconColor: const Color(0xFFF59E0B),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: 'Search by name, phone or email...',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _page = 0);
                              },
                              icon: const Icon(Icons.close),
                            ),
                    ),
                    onChanged: (_) => setState(() => _page = 0),
                  ),
                ),
                if (mobile)
                  IconButton(
                    tooltip: 'Filters',
                    onPressed: () =>
                        setState(() => _filtersExpanded = !_filtersExpanded),
                    icon: const Icon(Icons.filter_list),
                  ),
              ],
            ),
            if (!mobile || _filtersExpanded) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 190,
                    child: DropdownButtonFormField<String>(
                      initialValue: _selectedPropertyId ?? '__all__',
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Property'),
                      items: [
                        const DropdownMenuItem(
                          value: '__all__',
                          child: Text('All Properties'),
                        ),
                        if (_selectedPropertyId != null &&
                            !selectedPropertyIsListed)
                          DropdownMenuItem(
                            value: _selectedPropertyId!,
                            child: Text('Selected property'),
                          ),
                        for (final property in dataset.properties)
                          if (property['id'] != null)
                            DropdownMenuItem(
                              value: property['id'].toString(),
                              child: Text(
                                property['name']?.toString() ?? 'Property',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                      ],
                      onChanged: (value) {
                        setState(() {
                          _selectedPropertyId = value == '__all__'
                              ? null
                              : value;
                          _selectedRoomId = null;
                          _page = 0;
                          _datasetFuture = _loadDataset();
                        });
                      },
                    ),
                  ),
                  SizedBox(
                    width: 170,
                    child: DropdownButtonFormField<String>(
                      initialValue: _selectedRoomId ?? '__all__',
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Room'),
                      items: [
                        const DropdownMenuItem(
                          value: '__all__',
                          child: Text('All Rooms'),
                        ),
                        for (final entry in rooms.entries)
                          DropdownMenuItem(
                            value: entry.key,
                            child: Text(
                              'Room ${entry.value}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) => setState(() {
                        _selectedRoomId = value == '__all__' ? null : value;
                        _page = 0;
                      }),
                    ),
                  ),
                  SizedBox(
                    width: 170,
                    child: DropdownButtonFormField<String>(
                      initialValue: _statusFilter,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Status'),
                      items: const [
                        DropdownMenuItem(
                          value: '__all__',
                          child: Text('All Status'),
                        ),
                        DropdownMenuItem(
                          value: 'ACTIVE',
                          child: Text('Active'),
                        ),
                        DropdownMenuItem(
                          value: 'INACTIVE',
                          child: Text('Inactive'),
                        ),
                        DropdownMenuItem(
                          value: 'PAID',
                          child: Text('Rent Paid'),
                        ),
                        DropdownMenuItem(
                          value: 'OVERDUE',
                          child: Text('Overdue'),
                        ),
                        DropdownMenuItem(value: 'DUE', child: Text('Rent Due')),
                      ],
                      onChanged: (value) => setState(() {
                        _statusFilter = value ?? '__all__';
                        _page = 0;
                      }),
                    ),
                  ),
                  if (!mobile) ...[
                    IconButton(
                      tooltip: 'Grid view',
                      onPressed: () => setState(() => _listView = false),
                      color: !_listView ? AppColors.primary : null,
                      icon: const Icon(Icons.grid_view),
                    ),
                    IconButton(
                      tooltip: 'List view',
                      onPressed: () => setState(() => _listView = true),
                      color: _listView ? AppColors.primary : null,
                      icon: const Icon(Icons.view_list),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 16),
            if (pageRecords.isEmpty)
              const EmptyState(message: 'No tenants match these filters.')
            else if (mobile)
              for (final record in pageRecords)
                _TenantCompactRow(
                  record: record,
                  onTap: () => _showTenantDetails(context, record),
                )
            else if (_listView)
              for (final record in pageRecords)
                _TenantListRow(
                  record: record,
                  onView: () => _showTenantDetails(context, record),
                  onEdit: () => _editTenant(record),
                  onMore: (action) => _handleMoreAction(action, record),
                  canEdit: _canEditTenant(record),
                  canAllocate: _canAllocate(record),
                )
            else
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final record in pageRecords)
                    SizedBox(
                      width: cardWidth,
                      child: _TenantCard(
                        record: record,
                        canEdit: _canEditTenant(record),
                        canAllocate: _canAllocate(record),
                        onView: () => _showTenantDetails(context, record),
                        onEdit: () => _editTenant(record),
                        onMore: (action) => _handleMoreAction(action, record),
                      ),
                    ),
                ],
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Showing ${filtered.isEmpty ? 0 : safePage * _pageSize + 1}-'
                    '${(safePage * _pageSize + pageRecords.length)} of '
                    '${filtered.length} tenants',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: AppColors.secondaryText),
                  ),
                ),
                IconButton(
                  tooltip: 'Previous page',
                  onPressed: safePage > 0
                      ? () => setState(() => _page = safePage - 1)
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('${safePage + 1}'),
                IconButton(
                  tooltip: 'Next page',
                  onPressed: safePage + 1 < pageCount
                      ? () => setState(() => _page = safePage + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Map<String, ApiRecord> _activeAllocations(List<ApiRecord> allocations) {
    final now = DateTime.now();
    final result = <String, ApiRecord>{};
    for (final allocation in allocations) {
      if (allocation['status'] != 'ACTIVE') continue;
      final startedAt = DateTime.tryParse(
        allocation['startedAt']?.toString() ?? '',
      );
      final endedAt = DateTime.tryParse(
        allocation['endedAt']?.toString() ?? '',
      );
      if (startedAt == null ||
          startedAt.isAfter(now) ||
          (endedAt != null && !endedAt.isAfter(now))) {
        continue;
      }
      final tenant = _map(allocation['tenant']);
      final tenantId = tenant?['id']?.toString();
      if (tenantId == null) continue;
      final existing = result[tenantId];
      final existingStart = DateTime.tryParse(
        existing?['startedAt']?.toString() ?? '',
      );
      if (existingStart == null || startedAt.isAfter(existingStart)) {
        result[tenantId] = allocation;
      }
    }
    return result;
  }

  _RentStatus _rentStatus(ApiRecord tenant, _TenantDataset dataset) {
    final propertyId = tenant['propertyId']?.toString();
    if (propertyId == null ||
        !dataset.invoicePropertyIds.contains(propertyId)) {
      return const _RentStatus(
        kind: _RentKind.unavailable,
        label: 'Rent status unavailable',
      );
    }
    final tenantId = tenant['id']?.toString();
    final unpaid =
        dataset.invoices.where((invoice) {
          final status = invoice['status']?.toString();
          return invoice['tenantId']?.toString() == tenantId &&
              invoice['kind'] == 'RENT' &&
              const {'ISSUED', 'PARTIALLY_PAID', 'OVERDUE'}.contains(status);
        }).toList()..sort((first, second) {
          final firstDate = DateTime.tryParse(
            first['createdAt']?.toString() ?? '',
          );
          final secondDate = DateTime.tryParse(
            second['createdAt']?.toString() ?? '',
          );
          return (secondDate ?? DateTime(1970)).compareTo(
            firstDate ?? DateTime(1970),
          );
        });
    if (unpaid.isEmpty) {
      return const _RentStatus(kind: _RentKind.paid, label: 'Rent Paid');
    }
    final invoice = unpaid.first;
    final dueAt = DateTime.tryParse(invoice['dueAt']?.toString() ?? '');
    if (invoice['status'] == 'OVERDUE' ||
        (dueAt != null && _dayDifference(dueAt, DateTime.now()) < 0)) {
      return const _RentStatus(kind: _RentKind.overdue, label: 'Overdue');
    }
    if (dueAt == null) {
      return const _RentStatus(
        kind: _RentKind.due,
        label: 'Rent due · date unavailable',
      );
    }
    final days = _dayDifference(dueAt, DateTime.now());
    return _RentStatus(kind: _RentKind.due, label: 'Due in $days days');
  }

  int _dayDifference(DateTime dueAt, DateTime now) {
    final due = DateTime(dueAt.year, dueAt.month, dueAt.day);
    final today = DateTime(now.year, now.month, now.day);
    return due.difference(today).inDays;
  }

  bool _canEditTenant(_TenantView record) {
    final session = ref.read(authControllerProvider).session;
    return session?.can(
          'tenant.update',
          propertyId: record.tenant['propertyId']?.toString(),
        ) ??
        false;
  }

  bool _canAllocate(_TenantView record) {
    final session = ref.read(authControllerProvider).session;
    final propertyId = record.tenant['propertyId']?.toString();
    return propertyId != null &&
        record.allocation == null &&
        (session?.can('allocation.create', propertyId: propertyId) ?? false) &&
        (session?.can('allocation.read', propertyId: propertyId) ?? false);
  }

  Future<void> _addTenant(List<ApiRecord> properties) async {
    final availableProperties = properties
        .where((property) {
          final id = property['id']?.toString();
          return id != null &&
              (ref
                      .read(authControllerProvider)
                      .session
                      ?.can('tenant.update', propertyId: id) ??
                  false);
        })
        .toList(growable: false);
    final values = await _showTenantForm(
      context,
      properties: availableProperties,
      initialPropertyId: _selectedPropertyId,
    );
    if (values == null || !mounted) return;
    try {
      await _api.post('/tenants', values);
      _reload();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _editTenant(_TenantView record) async {
    if (!_canEditTenant(record)) return;
    final values = await _showTenantForm(
      context,
      properties: null,
      initial: record.tenant,
    );
    if (values == null || !mounted) return;
    final id = record.tenant['id']?.toString();
    if (id == null) return;
    try {
      await _api.patch('/tenants/$id', values);
      _reload();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _handleMoreAction(
    _TenantAction action,
    _TenantView record,
  ) async {
    switch (action) {
      case _TenantAction.allocate:
        await _allocateBed(record);
        break;
      case _TenantAction.reminder:
        await _openEmail(record, reminder: true);
        break;
      case _TenantAction.email:
        await _openEmail(record);
        break;
      case _TenantAction.invite:
        await _inviteResident(record);
        break;
    }
  }

  Future<void> _allocateBed(_TenantView record) async {
    final propertyId = record.tenant['propertyId']?.toString();
    final tenantId = record.tenant['id']?.toString();
    if (propertyId == null || tenantId == null || !_canAllocate(record)) return;
    try {
      final beds = await _api.getAllPages(
        '/beds/available',
        query: {'propertyId': propertyId},
      );
      if (!mounted) return;
      if (beds.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No beds are currently available.')),
        );
        return;
      }
      final bedId = await _showAvailableBedsDialog(context, beds);
      if (bedId == null || !mounted) return;
      await _api.post('/allocations', {'tenantId': tenantId, 'bedId': bedId});
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bed allocated successfully.')),
      );
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<String?> _showAvailableBedsDialog(
    BuildContext context,
    List<ApiRecord> beds,
  ) {
    String? selectedBedId;
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Allocate bed'),
          content: DropdownButtonFormField<String>(
            initialValue: selectedBedId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Available bed'),
            items: [
              for (final bed in beds)
                if (bed['id'] != null)
                  DropdownMenuItem(
                    value: bed['id'].toString(),
                    child: Text(_bedLabel(bed)),
                  ),
            ],
            onChanged: (value) => setDialogState(() => selectedBedId = value),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: selectedBedId == null
                  ? null
                  : () => Navigator.pop(dialogContext, selectedBedId),
              child: const Text('Allocate'),
            ),
          ],
        ),
      ),
    );
  }

  String _bedLabel(ApiRecord bed) {
    final room = _map(bed['room']);
    final floor = _map(room?['floor']);
    final building = _map(floor?['building']);
    final parts = [
      building?['name'],
      room?['name'] == null ? null : 'Room ${room!['name']}',
      bed['name'],
      if (room?['capacity'] != null) '${room!['capacity']}-share',
    ].whereType<Object>();
    return parts.join(' · ');
  }

  Future<void> _openEmail(_TenantView record, {bool reminder = false}) async {
    final email = record.tenant['email']?.toString();
    if (email == null || email.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This tenant has no stored email address.'),
        ),
      );
      return;
    }
    final name = _fullName(record.tenant);
    final uri = Uri(
      scheme: 'mailto',
      path: email,
      queryParameters: reminder
          ? {
              'subject': 'Rent reminder',
              'body': 'Hello $name, this is a reminder about your rent.',
            }
          : null,
    );
    try {
      if (!await launchUrl(uri)) {
        throw StateError('No email app is available to open this message.');
      }
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _inviteResident(_TenantView record) async {
    final tenantId = record.tenant['id']?.toString();
    if (tenantId == null || !_canEditTenant(record)) return;
    final reason = await showConfirmWithReasonDialog(
      context: context,
      title: 'Invite resident',
      message: 'Send a resident sign-in invitation?',
      confirmLabel: 'Send invitation',
    );
    if (reason == null || !mounted) return;
    try {
      await _api.post('/tenants/$tenantId/resident-invitation', {
        'reason': reason,
      });
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invitation sent successfully.')),
      );
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _exportCsv(List<_TenantView> records) async {
    final rows = <List<String>>[
      [
        'Name',
        'Property',
        'Room',
        'Bed',
        'Sharing',
        'Phone',
        'Email',
        'Rent status',
      ],
      for (final record in records)
        [
          _fullName(record.tenant),
          record.property?['name']?.toString() ?? '',
          _map(_map(record.allocation?['bed'])?['room'])?['name']?.toString() ??
              '',
          _map(record.allocation?['bed'])?['name']?.toString() ?? '',
          _map(
                _map(record.allocation?['bed'])?['room'],
              )?['capacity']?.toString() ??
              '',
          record.tenant['phone']?.toString() ?? '',
          record.tenant['email']?.toString() ?? '',
          record.rentStatus.label,
        ],
    ];
    final csv = rows
        .map(
          (row) =>
              row.map((value) => '"${value.replaceAll('"', '""')}"').join(','),
        )
        .join('\r\n');
    await Clipboard.setData(ClipboardData(text: csv));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Tenant CSV copied to clipboard.')),
    );
  }

  void _showTenantDetails(BuildContext context, _TenantView record) {
    final tenantId = record.tenant['id']?.toString();
    if (tenantId == null || tenantId.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TenantProfileScreen(tenantId: tenantId),
      ),
    );
  }

  Future<Map<String, Object?>?> _showTenantForm(
    BuildContext context, {
    required List<ApiRecord>? properties,
    String? initialPropertyId,
    ApiRecord? initial,
  }) => showDialog<Map<String, Object?>>(
    context: context,
    builder: (context) => _TenantFormDialog(
      properties: properties ?? const [],
      initialPropertyId: initialPropertyId,
      initial: initial,
    ),
  );

  void _showError(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_errorMessage(error))));
  }

  String _errorMessage(Object error) {
    final data = error is DioException ? error.response?.data : null;
    if (data is Map && data['message'] is List) {
      return (data['message'] as List).join(', ');
    }
    if (data is Map && data['message'] is String) {
      return data['message'] as String;
    }
    if (error is DioException && error.response == null) {
      return 'Could not reach the server. Check your connection.';
    }
    return friendlyErrorMessage(error);
  }
}

class _TenantDataset {
  const _TenantDataset({
    required this.properties,
    required this.tenants,
    required this.allocations,
    required this.invoices,
    required this.allocationPropertyIds,
    required this.invoicePropertyIds,
  });

  final List<ApiRecord> properties;
  final List<ApiRecord> tenants;
  final List<ApiRecord> allocations;
  final List<ApiRecord> invoices;
  final Set<String> allocationPropertyIds;
  final Set<String> invoicePropertyIds;
}

class _TenantFormDialog extends StatefulWidget {
  const _TenantFormDialog({
    required this.properties,
    required this.initialPropertyId,
    required this.initial,
  });

  final List<ApiRecord> properties;
  final String? initialPropertyId;
  final ApiRecord? initial;

  @override
  State<_TenantFormDialog> createState() => _TenantFormDialogState();
}

class _TenantFormDialogState extends State<_TenantFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _firstName;
  late final TextEditingController _lastName;
  late final TextEditingController _email;
  late final TextEditingController _phone;
  late final TextEditingController _dateOfBirth;
  String? _selectedPropertyId;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _firstName = TextEditingController(
      text: initial?['firstName']?.toString() ?? '',
    );
    _lastName = TextEditingController(
      text: initial?['lastName']?.toString() ?? '',
    );
    _email = TextEditingController(text: initial?['email']?.toString() ?? '');
    _phone = TextEditingController(text: initial?['phone']?.toString() ?? '');
    final dateText = initial?['dateOfBirth']?.toString() ?? '';
    _dateOfBirth = TextEditingController(
      text: dateText.length >= 10 ? dateText.substring(0, 10) : dateText,
    );
    _selectedPropertyId = widget.initialPropertyId;
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _email.dispose();
    _phone.dispose();
    _dateOfBirth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.initial == null ? 'Add tenant' : 'Edit tenant'),
    content: SizedBox(
      width: 420,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.initial == null)
                DropdownButtonFormField<String>(
                  initialValue: _selectedPropertyId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Property'),
                  items: [
                    if (_selectedPropertyId != null &&
                        !widget.properties.any(
                          (property) =>
                              property['id']?.toString() == _selectedPropertyId,
                        ))
                      DropdownMenuItem(
                        value: _selectedPropertyId,
                        child: const Text('Selected property'),
                      ),
                    for (final property in widget.properties)
                      if (property['id'] != null)
                        DropdownMenuItem(
                          value: property['id'].toString(),
                          child: Text(
                            property['name']?.toString() ?? 'Property',
                          ),
                        ),
                  ],
                  validator: (value) =>
                      value == null ? 'Choose a property' : null,
                  onChanged: (value) =>
                      setState(() => _selectedPropertyId = value),
                ),
              TextFormField(
                controller: _firstName,
                decoration: const InputDecoration(labelText: 'First name'),
                validator: _requiredValidator,
              ),
              TextFormField(
                controller: _lastName,
                decoration: const InputDecoration(labelText: 'Last name'),
                validator: _requiredValidator,
              ),
              TextFormField(
                controller: _email,
                decoration: const InputDecoration(labelText: 'Email'),
                keyboardType: TextInputType.emailAddress,
                validator: _emailValidator,
              ),
              TextFormField(
                controller: _phone,
                decoration: const InputDecoration(labelText: 'Phone'),
                keyboardType: TextInputType.phone,
              ),
              TextFormField(
                controller: _dateOfBirth,
                decoration: const InputDecoration(
                  labelText: 'Date of birth (YYYY-MM-DD)',
                ),
                validator: _dateValidator,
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
        onPressed: _submit,
        child: Text(widget.initial == null ? 'Add Tenant' : 'Save'),
      ),
    ],
  );

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(context, {
      if (widget.initial == null) 'propertyId': _selectedPropertyId,
      'firstName': _firstName.text.trim(),
      'lastName': _lastName.text.trim(),
      'email': _email.text.trim().isEmpty ? null : _email.text.trim(),
      'phone': _phone.text.trim().isEmpty ? null : _phone.text.trim(),
      'dateOfBirth': _dateOfBirth.text.trim().isEmpty
          ? null
          : _dateOfBirth.text.trim(),
    });
  }

  String? _requiredValidator(String? value) =>
      value == null || value.trim().isEmpty ? 'This field is required' : null;

  String? _emailValidator(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value.trim())
        ? null
        : 'Enter a valid email address';
  }

  String? _dateValidator(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return DateTime.tryParse(value.trim()) == null ? 'Use YYYY-MM-DD' : null;
  }
}

class _TenantView {
  const _TenantView({
    required this.tenant,
    required this.property,
    required this.allocation,
    required this.allocationAvailable,
    required this.rentStatus,
  });

  final ApiRecord tenant;
  final ApiRecord? property;
  final ApiRecord? allocation;
  final bool allocationAvailable;
  final _RentStatus rentStatus;
}

enum _RentKind { paid, due, overdue, unavailable }

class _RentStatus {
  const _RentStatus({required this.kind, required this.label});

  final _RentKind kind;
  final String label;
}

enum _TenantAction { allocate, reminder, email, invite }

class _TenantKpi extends StatelessWidget {
  const _TenantKpi({
    required this.width,
    required this.label,
    required this.value,
    required this.icon,
    required this.tint,
    required this.iconColor,
  });

  final double width;
  final String label;
  final String value;
  final IconData icon;
  final Color tint;
  final Color iconColor;

  @override
  Widget build(BuildContext context) => KpiCard(
    width: width,
    label: label,
    value: value,
    icon: icon,
    tint: tint,
    iconColor: iconColor,
  );
}

class _TenantAvatar extends StatelessWidget {
  const _TenantAvatar({required this.tenant});

  final ApiRecord tenant;

  @override
  Widget build(BuildContext context) {
    final initials =
        [
              tenant['firstName']?.toString().trim(),
              tenant['lastName']?.toString().trim(),
            ]
            .whereType<String>()
            .where((name) => name.isNotEmpty)
            .map((name) => name[0].toUpperCase())
            .take(2)
            .join();
    return CircleAvatar(
      backgroundColor: const Color(0xFFE2EFFD),
      child: Text(
        initials.isEmpty ? '?' : initials,
        style: const TextStyle(
          color: Color(0xFF2F80ED),
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _TenantCard extends StatelessWidget {
  const _TenantCard({
    required this.record,
    required this.canEdit,
    required this.canAllocate,
    required this.onView,
    required this.onEdit,
    required this.onMore,
  });

  final _TenantView record;
  final bool canEdit;
  final bool canAllocate;
  final VoidCallback onView;
  final VoidCallback onEdit;
  final ValueChanged<_TenantAction> onMore;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _TenantAvatar(tenant: record.tenant),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _fullName(record.tenant),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                _RentChip(record.rentStatus),
              ],
            ),
            const SizedBox(height: 12),
            _TenantInfoLine(
              icon: Icons.bed_outlined,
              text: _allocationLabel(record),
            ),
            if (record.tenant['phone'] != null &&
                record.tenant['phone'].toString().isNotEmpty)
              _TenantInfoLine(
                icon: Icons.phone_outlined,
                text: record.tenant['phone'].toString(),
              ),
            if (record.tenant['email'] != null &&
                record.tenant['email'].toString().isNotEmpty)
              _TenantInfoLine(
                icon: Icons.mail_outline,
                text: record.tenant['email'].toString(),
              ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onView,
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    label: const Text('View'),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: canEdit ? onEdit : null,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit'),
                  ),
                ),
                _TenantMoreMenu(
                  canAllocate: canAllocate,
                  canInvite: canEdit,
                  onSelected: onMore,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TenantListRow extends StatelessWidget {
  const _TenantListRow({
    required this.record,
    required this.canEdit,
    required this.canAllocate,
    required this.onView,
    required this.onEdit,
    required this.onMore,
  });

  final _TenantView record;
  final bool canEdit;
  final bool canAllocate;
  final VoidCallback onView;
  final VoidCallback onEdit;
  final ValueChanged<_TenantAction> onMore;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: _TenantAvatar(tenant: record.tenant),
        title: Text(_fullName(record.tenant)),
        subtitle: Text(
          '${_allocationLabel(record)}\n'
          '${record.tenant['phone'] ?? ''}  ${record.tenant['email'] ?? ''}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        isThreeLine: true,
        trailing: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _RentChip(record.rentStatus),
            IconButton(
              tooltip: 'View tenant',
              onPressed: onView,
              icon: const Icon(Icons.visibility_outlined),
            ),
            IconButton(
              tooltip: 'Edit tenant',
              onPressed: canEdit ? onEdit : null,
              icon: const Icon(Icons.edit_outlined),
            ),
            _TenantMoreMenu(
              canAllocate: canAllocate,
              canInvite: canEdit,
              onSelected: onMore,
            ),
          ],
        ),
      ),
    );
  }
}

class _TenantCompactRow extends StatelessWidget {
  const _TenantCompactRow({required this.record, required this.onTap});

  final _TenantView record;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        leading: _TenantAvatar(tenant: record.tenant),
        title: Text(
          _fullName(record.tenant),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          _allocationLabel(record),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _RentChip(record.rentStatus),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}

class _TenantInfoLine extends StatelessWidget {
  const _TenantInfoLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        Icon(icon, size: 17, color: AppColors.secondaryText),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    ),
  );
}

class _RentChip extends StatelessWidget {
  const _RentChip(this.status);

  final _RentStatus status;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (status.kind) {
      _RentKind.paid => (const Color(0xFFDDF8E6), const Color(0xFF15803D)),
      _RentKind.overdue => (const Color(0xFFFFE0E6), const Color(0xFFBE123C)),
      _RentKind.due => (const Color(0xFFFEF0D7), const Color(0xFFB45309)),
      _RentKind.unavailable => (
        const Color(0xFFE6E8F2),
        const Color(0xFF5B6075),
      ),
    };
    return Chip(
      label: Text(
        status.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: foreground,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
      backgroundColor: background,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
    );
  }
}

class _TenantMoreMenu extends StatelessWidget {
  const _TenantMoreMenu({
    required this.canAllocate,
    required this.canInvite,
    required this.onSelected,
  });

  final bool canAllocate;
  final bool canInvite;
  final ValueChanged<_TenantAction> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<_TenantAction>(
    tooltip: 'More actions',
    onSelected: onSelected,
    itemBuilder: (context) => [
      if (canAllocate)
        const PopupMenuItem(
          value: _TenantAction.allocate,
          child: ListTile(
            leading: Icon(Icons.bed_outlined),
            title: Text('Allocate bed'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      const PopupMenuItem(
        value: _TenantAction.reminder,
        child: ListTile(
          leading: Icon(Icons.notifications_none),
          title: Text('Send reminder'),
          contentPadding: EdgeInsets.zero,
        ),
      ),
      const PopupMenuItem(
        value: _TenantAction.email,
        child: ListTile(
          leading: Icon(Icons.email_outlined),
          title: Text('Email'),
          contentPadding: EdgeInsets.zero,
        ),
      ),
      if (canInvite)
        const PopupMenuItem(
          value: _TenantAction.invite,
          child: ListTile(
            leading: Icon(Icons.mark_email_read_outlined),
            title: Text('Invite resident'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
    ],
    child: const Padding(
      padding: EdgeInsets.symmetric(horizontal: 8),
      child: Icon(Icons.more_horiz),
    ),
  );
}

Map<String, dynamic>? _map(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

String _fullName(ApiRecord record) =>
    '${record['firstName'] ?? ''} ${record['lastName'] ?? ''}'.trim();

String _allocationLabel(_TenantView record) {
  if (!record.allocationAvailable) return 'Allocation unavailable';
  final bed = _map(record.allocation?['bed']);
  final room = _map(bed?['room']);
  if (room == null) return 'Not allocated';
  return 'Room ${room['name']} · Bed ${bed?['name'] ?? '—'} · '
      '${room['capacity'] ?? '—'}-share';
}
