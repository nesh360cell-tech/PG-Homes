import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/auth_session.dart';
import '../../core/network/dio_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';

class StaffManagementSection extends ConsumerStatefulWidget {
  const StaffManagementSection({required this.propertyId, super.key});

  final String? propertyId;

  @override
  ConsumerState<StaffManagementSection> createState() =>
      _StaffManagementSectionState();
}

class _StaffManagementSectionState
    extends ConsumerState<StaffManagementSection> {
  static const _pageSize = 6;

  final _searchController = TextEditingController();
  late Future<_StaffData> _dataFuture;
  int _tab = 0;
  int _page = 0;
  String _roleFilter = 'ALL';
  String _propertyFilter = 'ALL';
  String _statusFilter = 'ALL';
  bool _gridView = true;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  AuthSession? get _session => ref.read(authControllerProvider).session;

  bool get _canGrantRoles =>
      _session?.can('role.grant', propertyId: widget.propertyId) ?? false;

  Set<String> get _actorPermissions => _session?.permissions ?? const {};

  @override
  void initState() {
    super.initState();
    _dataFuture = _loadData();
  }

  @override
  void didUpdateWidget(covariant StaffManagementSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId) {
      _page = 0;
      _roleFilter = 'ALL';
      _propertyFilter = 'ALL';
      _dataFuture = _loadData();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<_StaffData> _loadData() async {
    final staff = await _api.getAllPages(
      '/staff',
      limit: 100,
      query: {'propertyId': widget.propertyId, 'status': 'ALL'},
    );
    var roles = <ApiRecord>[];
    var permissions = <ApiRecord>[];
    var properties = <ApiRecord>[];
    if (_canGrantRoles) {
      roles = await _api.getData('/staff/roles');
      permissions = await _api.getData('/staff/permissions');
    }
    if (_session?.roleKey == 'owner_admin' &&
        (_session?.can('property.read') ?? false)) {
      properties = await _api.getAllPages(
        '/properties',
        limit: 100,
        query: const {'isActive': true},
      );
    }
    if (properties.isEmpty) properties = _assignedProperties(staff);
    return _StaffData(
      staff: staff,
      roles: roles,
      permissions: permissions,
      properties: properties,
    );
  }

  List<ApiRecord> _assignedProperties(List<ApiRecord> staff) {
    final byId = <String, ApiRecord>{};
    for (final member in staff) {
      for (final assignment in _mapList(member['assignments'])) {
        final property = _map(assignment['property']);
        final id = assignment['propertyId']?.toString();
        if (id != null && id.isNotEmpty) {
          byId[id] = {'id': id, 'name': property['name'] ?? 'Property'};
        }
      }
    }
    final scopedId = widget.propertyId;
    if (scopedId != null && !byId.containsKey(scopedId)) {
      byId[scopedId] = {'id': scopedId, 'name': 'Selected property'};
    }
    return byId.values.toList(growable: false);
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _page = 0;
      _dataFuture = _loadData();
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        child: PageHeader(
          title: 'Staff & Roles',
          subtitle: 'Manage staff members, roles, and access permissions.',
          trailing: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PermissionGate(
                permission: 'role.grant',
                propertyId: widget.propertyId,
                child: FilledButton.icon(
                  onPressed: _inviteStaff,
                  icon: const Icon(Icons.add),
                  label: const Text('Add Staff'),
                ),
              ),
              PermissionGate(
                permission: 'role.grant',
                propertyId: widget.propertyId,
                child: OutlinedButton.icon(
                  onPressed: _createRole,
                  icon: const Icon(Icons.add),
                  label: const Text('Create Role'),
                ),
              ),
            ],
          ),
        ),
      ),
      Expanded(
        child: FutureBuilder<_StaffData>(
          future: _dataFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LoadingState(message: 'Loading staff and roles…');
            }
            if (snapshot.hasError) {
              return ErrorState(
                message: _errorMessage(snapshot.error!),
                onRetry: _reload,
              );
            }
            return _buildDashboard(snapshot.requireData);
          },
        ),
      ),
    ],
  );

  Widget _buildDashboard(_StaffData data) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _buildKpis(data),
      _buildTabs(data),
      if (_tab == 0) ...[
        _buildStaffFilters(data),
        Expanded(child: _buildStaffContent(data)),
      ] else
        Expanded(
          child: _tab == 1 ? _buildRoles(data) : _buildPermissions(data),
        ),
    ],
  );

  Widget _buildKpis(_StaffData data) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 560;
      final cardWidth = compact
          ? (constraints.maxWidth - 8) / 2
          : (constraints.maxWidth - 24) / 4;
      final active = data.staff.where(_isActive).length;
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            KpiCard(
              width: cardWidth,
              label: 'Total Staff',
              value: data.staff.length.toString(),
              icon: Icons.groups_rounded,
              tint: const Color(0xFFFAE8FD),
              iconColor: const Color(0xFF8B3DF0),
            ),
            KpiCard(
              width: cardWidth,
              label: 'Active Staff',
              value: active.toString(),
              icon: Icons.verified_user_outlined,
              tint: const Color(0xFFE2EFFD),
              iconColor: const Color(0xFF2F80ED),
            ),
            KpiCard(
              width: cardWidth,
              label: 'Roles',
              value: data.roles.length.toString(),
              icon: Icons.admin_panel_settings_outlined,
              tint: const Color(0xFFE0FDEE),
              iconColor: const Color(0xFF16A34A),
            ),
            KpiCard(
              width: cardWidth,
              label: 'Permissions',
              value: data.permissions.length.toString(),
              icon: Icons.key_outlined,
              tint: const Color(0xFFFEF0D7),
              iconColor: const Color(0xFFF59E0B),
            ),
          ],
        ),
      );
    },
  );

  Widget _buildTabs(_StaffData data) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 560;
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
        child: Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _tabChip('Staff Members', data.staff.length, 0),
                    const SizedBox(width: 8),
                    _tabChip('Roles', data.roles.length, 1),
                    const SizedBox(width: 8),
                    _tabChip('Permissions', data.permissions.length, 2),
                  ],
                ),
              ),
            ),
            if (_tab == 0 && !compact)
              PermissionGate(
                permission: 'export.create',
                child: OutlinedButton.icon(
                  onPressed: () => _exportStaff(data.staff),
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Export'),
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _tabChip(String label, int count, int index) => ChoiceChip(
    label: Text('$label ($count)'),
    selected: _tab == index,
    onSelected: (_) => setState(() {
      _tab = index;
      _page = 0;
    }),
  );

  Widget _buildStaffFilters(_StaffData data) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
    child: LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 700) {
          return Row(
            children: [
              Expanded(
                child: AppSearchBar(
                  hintText: 'Search name, email or phone...',
                  controller: _searchController,
                  onChanged: _onSearch,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Staff filters',
                onPressed: () => _showFilters(data),
                icon: const Icon(Icons.tune),
              ),
            ],
          );
        }
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: math.min(300, constraints.maxWidth),
              child: AppSearchBar(
                hintText: 'Search name, email or phone...',
                controller: _searchController,
                onChanged: _onSearch,
              ),
            ),
            _roleFilterDropdown(data, width: 140),
            _propertyFilterDropdown(data, width: 160),
            _statusFilterDropdown(width: 130),
            ToggleButtons(
              isSelected: [_gridView, !_gridView],
              onPressed: (index) => setState(() => _gridView = index == 0),
              borderRadius: BorderRadius.circular(12),
              constraints: const BoxConstraints(minWidth: 42, minHeight: 40),
              children: const [
                Icon(Icons.grid_view_rounded),
                Icon(Icons.view_list_rounded),
              ],
            ),
            PermissionGate(
              permission: 'export.create',
              child: OutlinedButton.icon(
                onPressed: () => _exportStaff(data.staff),
                icon: const Icon(Icons.download_outlined),
                label: const Text('Export'),
              ),
            ),
          ],
        );
      },
    ),
  );

  void _onSearch(String value) {
    setState(() {
      _page = 0;
    });
  }

  Future<void> _showFilters(_StaffData data) async {
    await AppFilterSheet.show<void>(
      context: context,
      builder: (context) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Filter staff', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            _roleFilterDropdown(data),
            const SizedBox(height: 10),
            _propertyFilterDropdown(data),
            const SizedBox(height: 10),
            _statusFilterDropdown(),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Apply filters'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _roleFilterDropdown(_StaffData data, {double? width}) => SizedBox(
    width: width,
    child: DropdownButtonFormField<String>(
      initialValue: _roleFilter,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Role',
        border: OutlineInputBorder(),
        isDense: true,
      ),
      items: [
        const DropdownMenuItem(value: 'ALL', child: Text('All Roles')),
        for (final role in data.roles)
          DropdownMenuItem(
            value: role['id']?.toString() ?? '',
            child: Text(role['name']?.toString() ?? 'Role'),
          ),
      ],
      onChanged: (value) => setState(() {
        _roleFilter = value ?? 'ALL';
        _page = 0;
      }),
    ),
  );

  Widget _propertyFilterDropdown(_StaffData data, {double? width}) => SizedBox(
    width: width,
    child: DropdownButtonFormField<String>(
      initialValue: _propertyFilter,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Property',
        border: OutlineInputBorder(),
        isDense: true,
      ),
      items: [
        const DropdownMenuItem(value: 'ALL', child: Text('All Properties')),
        for (final property in data.properties)
          DropdownMenuItem(
            value: property['id']?.toString() ?? '',
            child: Text(
              property['name']?.toString() ?? 'Property',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (value) => setState(() {
        _propertyFilter = value ?? 'ALL';
        _page = 0;
      }),
    ),
  );

  Widget _statusFilterDropdown({double? width}) => SizedBox(
    width: width,
    child: DropdownButtonFormField<String>(
      initialValue: _statusFilter,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Status',
        border: OutlineInputBorder(),
        isDense: true,
      ),
      items: const [
        DropdownMenuItem(value: 'ALL', child: Text('All Status')),
        DropdownMenuItem(value: 'ACTIVE', child: Text('Active')),
        DropdownMenuItem(value: 'INACTIVE', child: Text('Inactive')),
      ],
      onChanged: (value) => setState(() {
        _statusFilter = value ?? 'ALL';
        _page = 0;
      }),
    ),
  );

  Widget _buildStaffContent(_StaffData data) {
    final staff = data.staff.where((member) => _matchesStaff(member)).toList();
    final pageCount = math.max(1, (staff.length + _pageSize - 1) ~/ _pageSize);
    final page = _page.clamp(0, pageCount - 1);
    final pageStaff = staff.skip(page * _pageSize).take(_pageSize).toList();
    if (staff.isEmpty) {
      return EmptyState(
        message: data.staff.isEmpty
            ? 'No staff members found.'
            : 'No staff match these filters.',
        action: data.staff.isEmpty
            ? PermissionGate(
                permission: 'role.grant',
                propertyId: widget.propertyId,
                child: FilledButton.icon(
                  onPressed: _inviteStaff,
                  icon: const Icon(Icons.add),
                  label: const Text('Add first staff member'),
                ),
              )
            : null,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 720) {
          return Column(
            children: [
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                  itemCount: pageStaff.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) => _StaffCompactRow(
                    staff: pageStaff[index],
                    canManage: _canGrantRoles && _isActive(pageStaff[index]),
                    onView: () => _viewStaff(pageStaff[index]),
                    onEdit: () => _editStaff(pageStaff[index], data),
                    onDeactivate: () => _deactivateStaff(pageStaff[index]),
                  ),
                ),
              ),
              _buildPagination(staff.length, page, pageStaff.length),
            ],
          );
        }
        final rightColumnWidth = constraints.maxWidth >= 1050 ? 250.0 : 220.0;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: _gridView
                        ? GridView.builder(
                            padding: const EdgeInsets.fromLTRB(20, 2, 12, 12),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: constraints.maxWidth >= 1050
                                      ? 3
                                      : constraints.maxWidth >= 900
                                      ? 2
                                      : 1,
                                  mainAxisExtent: 232,
                                  crossAxisSpacing: 10,
                                  mainAxisSpacing: 10,
                                ),
                            itemCount: pageStaff.length,
                            itemBuilder: (context, index) => _StaffCard(
                              staff: pageStaff[index],
                              canManage:
                                  _canGrantRoles && _isActive(pageStaff[index]),
                              onView: () => _viewStaff(pageStaff[index]),
                              onEdit: () => _editStaff(pageStaff[index], data),
                              onDeactivate: () =>
                                  _deactivateStaff(pageStaff[index]),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(20, 2, 12, 12),
                            itemCount: pageStaff.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, index) => _StaffCompactRow(
                              staff: pageStaff[index],
                              canManage:
                                  _canGrantRoles && _isActive(pageStaff[index]),
                              onView: () => _viewStaff(pageStaff[index]),
                              onEdit: () => _editStaff(pageStaff[index], data),
                              onDeactivate: () =>
                                  _deactivateStaff(pageStaff[index]),
                            ),
                          ),
                  ),
                  _buildPagination(staff.length, page, pageStaff.length),
                ],
              ),
            ),
            SizedBox(width: rightColumnWidth, child: _buildSidePanels(data)),
          ],
        );
      },
    );
  }

  Widget _buildSidePanels(_StaffData data) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 2, 20, 12),
    child: Column(
      children: [
        Expanded(child: _roleManagementPanel(data)),
        const SizedBox(height: 12),
        Expanded(child: _accessPermissionsPanel(data)),
      ],
    ),
  );

  Widget _roleManagementPanel(_StaffData data) => _SidePanel(
    title: 'Role Management',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              for (final role in data.roles.take(6))
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.shield_outlined,
                    color: _roleColor(role['key']?.toString()),
                    size: 20,
                  ),
                  title: Text(
                    role['name']?.toString() ?? 'Role',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(
                    '${_staffCountForRole(data.staff, role['id']?.toString())} staff',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  onTap: () => setState(() => _tab = 1),
                ),
              if (data.roles.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Role list is not available for this account.'),
                ),
            ],
          ),
        ),
        TextButton(
          onPressed: () => setState(() => _tab = 1),
          child: const Text('View All Roles →'),
        ),
      ],
    ),
  );

  Widget _accessPermissionsPanel(_StaffData data) => _SidePanel(
    title: 'Access Permissions',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              for (final permission in data.permissions.take(7))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle,
                        color: Color(0xFF16A34A),
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _permissionLabel(permission['key']?.toString() ?? ''),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              if (data.permissions.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Permission catalog is not available.'),
                ),
            ],
          ),
        ),
        TextButton(
          onPressed: () => setState(() => _tab = 2),
          child: const Text('Manage Permissions →'),
        ),
      ],
    ),
  );

  Widget _buildRoles(_StaffData data) {
    if (data.roles.isEmpty) {
      return EmptyState(
        message: _canGrantRoles
            ? 'No assignable roles are available.'
            : 'Role management requires the role grant permission.',
        action: _canGrantRoles
            ? FilledButton.icon(
                onPressed: _createRole,
                icon: const Icon(Icons.add),
                label: const Text('Create Role'),
              )
            : null,
      );
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        for (final role in data.roles)
          Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: _roleColor(role['key']?.toString())
                    .withValues(alpha: 0.12),
                child: Icon(
                  Icons.admin_panel_settings_outlined,
                  color: _roleColor(role['key']?.toString()),
                ),
              ),
              title: Text(role['name']?.toString() ?? 'Role'),
              subtitle: Text(
                '${_rolePermissions(role).length} permissions · '
                '${_staffCountForRole(data.staff, role['id']?.toString())} staff'
                '${role['isSystem'] == true ? ' · System role' : ''}',
              ),
              trailing: role['isSystem'] == true
                  ? const Icon(Icons.lock_outline)
                  : IconButton(
                      tooltip: 'Edit role',
                      onPressed: () => _editRole(role, data.permissions),
                      icon: const Icon(Icons.edit_outlined),
                    ),
              onTap: role['isSystem'] == true
                  ? null
                  : () => _editRole(role, data.permissions),
            ),
          ),
      ],
    );
  }

  Widget _buildPermissions(_StaffData data) {
    if (data.permissions.isEmpty) {
      return const EmptyState(message: 'Permission catalog is unavailable.');
    }
    final grouped = _groupPermissions(data.permissions);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        for (final entry in grouped.entries)
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    entry.key,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const Divider(),
                  for (final permission in entry.value)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.check_circle,
                        color: Color(0xFF16A34A),
                      ),
                      title: Text(
                        _permissionLabel(permission['key']?.toString() ?? ''),
                      ),
                      subtitle: permission['description'] == null
                          ? null
                          : Text(permission['description'].toString()),
                      trailing: Text(
                        permission['key']?.toString() ?? '',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: AppColors.secondaryText),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPagination(int total, int page, int length) {
    final pageCount = math.max(1, (total + _pageSize - 1) ~/ _pageSize);
    final first = total == 0 ? 0 : page * _pageSize + 1;
    final last = page * _pageSize + length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final controls = Row(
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
          if (constraints.maxWidth < 420) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [Text('Showing $first-$last of $total'), controls],
            );
          }
          return Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [Text('Showing $first-$last of $total'), controls],
          );
        },
      ),
    );
  }

  bool _matchesStaff(ApiRecord member) {
    if (_roleFilter != 'ALL' &&
        _map(member['role'])['id']?.toString() != _roleFilter) {
      return false;
    }
    if (_propertyFilter != 'ALL' &&
        !_mapList(member['assignments']).any(
          (assignment) =>
              assignment['propertyId']?.toString() == _propertyFilter,
        )) {
      return false;
    }
    if (_statusFilter == 'ACTIVE' && !_isActive(member)) return false;
    if (_statusFilter == 'INACTIVE' && _isActive(member)) return false;
    final search = _searchController.text.trim().toLowerCase();
    if (search.isEmpty) return true;
    final user = _map(member['user']);
    return [
      user['name'],
      user['email'],
      user['phone'],
    ].any((value) => value?.toString().toLowerCase().contains(search) == true);
  }

  bool _isActive(ApiRecord member) => member['isActive'] == true;

  int _staffCountForRole(List<ApiRecord> staff, String? roleId) => staff
      .where((member) => _map(member['role'])['id']?.toString() == roleId)
      .length;

  String _propertyNames(ApiRecord member) {
    final assignments = _mapList(member['assignments']);
    if (assignments.isEmpty) {
      return _map(member['role'])['key'] == 'owner_admin'
          ? 'All Properties'
          : 'No property assigned';
    }
    return assignments
        .map((assignment) {
          final property = _map(assignment['property']);
          return property['name']?.toString() ?? 'Property';
        })
        .join(', ');
  }

  Future<void> _inviteStaff() async {
    final data = await _dataFuture;
    if (!mounted) return;
    if (data.roles.isEmpty) {
      _showMessage('No assignable roles are available for this account.');
      return;
    }
    final result = await showDialog<_StaffFormResult>(
      context: context,
      builder: (context) => _StaffFormDialog(
        title: 'Invite staff member',
        roles: data.roles,
        properties: data.properties,
        initialRoleId: data.roles.first['id']?.toString(),
        initialPropertyIds: widget.propertyId == null
            ? const {}
            : {widget.propertyId!},
        includeIdentity: true,
      ),
    );
    if (result == null || !mounted) return;
    try {
      await _api.post('/staff/invitations', {
        'email': result.email,
        'name': result.name,
        'roleId': result.roleId,
        'propertyIds': result.propertyIds.toList(),
        'reason': result.reason,
      });
      if (!mounted) return;
      _showMessage('Invitation sent to ${result.email}.');
      _reload();
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _editStaff(ApiRecord member, _StaffData data) async {
    if (member['id'] == null) return;
    final result = await showDialog<_StaffFormResult>(
      context: context,
      builder: (context) => _StaffFormDialog(
        title: 'Edit staff access',
        roles: data.roles,
        properties: data.properties,
        initialRoleId: _map(member['role'])['id']?.toString(),
        initialPropertyIds: _mapList(member['assignments'])
            .map((assignment) => assignment['propertyId']?.toString())
            .whereType<String>()
            .toSet(),
        includeIdentity: false,
      ),
    );
    if (result == null || !mounted) return;
    try {
      await _api.patch('/staff/${member['id']}', {
        'roleId': result.roleId,
        'propertyIds': result.propertyIds.toList(),
        'reason': result.reason,
      });
      if (mounted) _reload();
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _deactivateStaff(ApiRecord member) async {
    final membershipId = member['id']?.toString();
    if (membershipId == null) return;
    final reason = await showConfirmWithReasonDialog(
      context: context,
      title: 'Deactivate staff member',
      message: 'This will revoke the staff member’s organization access.',
      confirmLabel: 'Deactivate',
    );
    if (reason == null || !mounted) return;
    try {
      await _api.delete('/staff/$membershipId', data: {'reason': reason});
      if (mounted) _reload();
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  void _viewStaff(ApiRecord member) {
    final user = _map(member['user']);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(user['name']?.toString() ?? 'Staff member'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Role: ${_map(member['role'])['name'] ?? '—'}'),
            Text('Properties: ${_propertyNames(member)}'),
            Text('Phone: ${user['phone'] ?? '—'}'),
            Text('Email: ${user['email'] ?? '—'}'),
            Text('Status: ${_isActive(member) ? 'Active' : 'Inactive'}'),
          ],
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

  Future<void> _createRole() async {
    final data = await _dataFuture;
    if (!mounted) return;
    if (data.permissions.isEmpty) {
      _showMessage('Permission catalog is unavailable.');
      return;
    }
    final result = await showDialog<_RoleFormResult>(
      context: context,
      builder: (context) => _RoleFormDialog(
        permissions: data.permissions,
        allowedPermissions: _actorPermissions,
      ),
    );
    if (result == null || !mounted) return;
    try {
      await _api.post('/staff/roles', {
        'name': result.name,
        'permissions': result.permissions,
        'reason': result.reason,
      });
      if (mounted) _reload();
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _editRole(ApiRecord role, List<ApiRecord> permissions) async {
    final roleId = role['id']?.toString();
    if (roleId == null || role['isSystem'] == true) return;
    final result = await showDialog<_RoleFormResult>(
      context: context,
      builder: (context) => _RoleFormDialog(
        role: role,
        permissions: permissions,
        allowedPermissions: _actorPermissions,
      ),
    );
    if (result == null || !mounted) return;
    try {
      await _api.patch('/staff/roles/$roleId', {
        'name': result.name,
        'permissions': result.permissions,
        'reason': result.reason,
      });
      if (mounted) _reload();
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _exportStaff(List<ApiRecord> staff) async {
    final rows = <List<String>>[
      ['Name', 'Email', 'Phone', 'Role', 'Properties', 'Status'],
      for (final member in staff)
        [
          _map(member['user'])['name']?.toString() ?? '',
          _map(member['user'])['email']?.toString() ?? '',
          _map(member['user'])['phone']?.toString() ?? '',
          _map(member['role'])['name']?.toString() ?? '',
          _propertyNames(member),
          _isActive(member) ? 'Active' : 'Inactive',
        ],
    ];
    final csv = rows.map((row) => row.map(_csv).join(',')).join('\n');
    try {
      await Clipboard.setData(ClipboardData(text: csv));
      if (mounted) _showMessage('Staff list copied as CSV.');
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  String _csv(String value) => '"${value.replaceAll('"', '""')}"';

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _showError(Object error) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_errorMessage(error))));
  }

  String _errorMessage(Object error) {
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map && data['message'] is String) {
        return data['message'] as String;
      }
      if (data is Map && data['message'] is List) {
        return (data['message'] as List).join(', ');
      }
      if (data is Map && data['error'] is Map) {
        final nested = data['error'] as Map;
        if (nested['message'] is String) {
          return nested['message'] as String;
        }
      }
      if (error.response == null) {
        return 'Could not reach the server. Check your connection.';
      }
      return 'Request failed (${error.response?.statusCode ?? 'unknown status'}).';
    }
    return friendlyErrorMessage(error);
  }
}

class _StaffData {
  const _StaffData({
    required this.staff,
    required this.roles,
    required this.permissions,
    required this.properties,
  });

  final List<ApiRecord> staff;
  final List<ApiRecord> roles;
  final List<ApiRecord> permissions;
  final List<ApiRecord> properties;
}

class _StaffCard extends StatelessWidget {
  const _StaffCard({
    required this.staff,
    required this.canManage,
    required this.onView,
    required this.onEdit,
    required this.onDeactivate,
  });

  final ApiRecord staff;
  final bool canManage;
  final VoidCallback onView;
  final VoidCallback onEdit;
  final VoidCallback onDeactivate;

  @override
  Widget build(BuildContext context) {
    final user = _map(staff['user']);
    final role = _map(staff['role']);
    final roleName = role['name']?.toString() ?? 'Staff';
    final roleColor = _roleColor(role['key']?.toString());
    final name = user['name']?.toString() ?? 'Staff member';
    final phone = user['phone']?.toString();
    final email = user['email']?.toString() ?? '—';
    final assignments = _mapList(staff['assignments']);
    final propertyNames = assignments.isEmpty
        ? (role['key'] == 'owner_admin'
              ? 'All Properties'
              : 'No property assigned')
        : assignments
              .map(
                (item) =>
                    _map(item['property'])['name']?.toString() ?? 'Property',
              )
              .join(', ');
    final photo = user['photoUrl']?.toString();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _StaffAvatar(name: name, photoUrl: photo, radius: 19),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                AppStatusChip(
                  status: staff['isActive'] == true ? 'Active' : 'Inactive',
                ),
              ],
            ),
            const SizedBox(height: 5),
            Align(
              alignment: Alignment.centerLeft,
              child: _RoleBadge(name: roleName, color: roleColor),
            ),
            const SizedBox(height: 7),
            _StaffInfoLine(icon: Icons.apartment_outlined, text: propertyNames),
            if (phone != null && phone.isNotEmpty)
              _StaffInfoLine(icon: Icons.phone_outlined, text: phone),
            _StaffInfoLine(icon: Icons.email_outlined, text: email),
            const Spacer(),
            Row(
              children: [
                TextButton.icon(
                  onPressed: onView,
                  icon: const Icon(Icons.visibility_outlined, size: 17),
                  label: const Text('View'),
                ),
                if (canManage)
                  TextButton.icon(
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    label: const Text('Edit'),
                  ),
                const Spacer(),
                if (canManage)
                  PopupMenuButton<String>(
                    tooltip: 'More staff actions',
                    onSelected: (value) {
                      if (value == 'deactivate') onDeactivate();
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                        value: 'deactivate',
                        child: Text('Deactivate'),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StaffCompactRow extends StatelessWidget {
  const _StaffCompactRow({
    required this.staff,
    required this.canManage,
    required this.onView,
    required this.onEdit,
    required this.onDeactivate,
  });

  final ApiRecord staff;
  final bool canManage;
  final VoidCallback onView;
  final VoidCallback onEdit;
  final VoidCallback onDeactivate;

  @override
  Widget build(BuildContext context) {
    final user = _map(staff['user']);
    final role = _map(staff['role']);
    final name = user['name']?.toString() ?? 'Staff member';
    final roleColor = _roleColor(role['key']?.toString());
    final assignments = _mapList(staff['assignments']);
    final properties = assignments.isEmpty
        ? (role['key'] == 'owner_admin'
              ? 'All Properties'
              : 'No property assigned')
        : assignments
              .map(
                (item) =>
                    _map(item['property'])['name']?.toString() ?? 'Property',
              )
              .join(', ');
    return Card(
      child: InkWell(
        onTap: onView,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              _StaffAvatar(
                name: name,
                photoUrl: user['photoUrl']?.toString(),
                radius: 21,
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
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        AppStatusChip(
                          status: staff['isActive'] == true
                              ? 'Active'
                              : 'Inactive',
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    _RoleBadge(
                      name: role['name']?.toString() ?? 'Staff',
                      color: roleColor,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      properties,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: AppColors.secondaryText),
                    ),
                  ],
                ),
              ),
              if (canManage)
                PopupMenuButton<String>(
                  tooltip: 'More staff actions',
                  onSelected: (value) {
                    if (value == 'view') onView();
                    if (value == 'edit') onEdit();
                    if (value == 'deactivate') onDeactivate();
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(value: 'view', child: Text('View')),
                    const PopupMenuItem(value: 'edit', child: Text('Edit')),
                    const PopupMenuItem(
                      value: 'deactivate',
                      child: Text('Deactivate'),
                    ),
                  ],
                  icon: const Icon(Icons.chevron_right),
                )
              else
                IconButton(
                  tooltip: 'View staff member',
                  onPressed: onView,
                  icon: const Icon(Icons.chevron_right),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StaffAvatar extends StatelessWidget {
  const _StaffAvatar({
    required this.name,
    required this.photoUrl,
    required this.radius,
  });

  final String name;
  final String? photoUrl;
  final double radius;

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
      radius: radius,
      backgroundColor: const Color(0xFFF3E8FF),
      foregroundImage: photoUrl == null || photoUrl!.isEmpty
          ? null
          : NetworkImage(photoUrl!),
      child: Text(
        initials.isEmpty ? '?' : initials,
        style: const TextStyle(
          color: Color(0xFF7E22CE),
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _RoleBadge extends StatelessWidget {
  const _RoleBadge({required this.name, required this.color});

  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
    ),
  );
}

class _StaffInfoLine extends StatelessWidget {
  const _StaffInfoLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Icon(icon, size: 15, color: AppColors.secondaryText),
        const SizedBox(width: 7),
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

class _SidePanel extends StatelessWidget {
  const _SidePanel({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const Divider(height: 18),
          Expanded(child: child),
        ],
      ),
    ),
  );
}

class _StaffFormResult {
  const _StaffFormResult({
    this.email = '',
    this.name = '',
    required this.roleId,
    required this.propertyIds,
    required this.reason,
  });

  final String email;
  final String name;
  final String roleId;
  final Set<String> propertyIds;
  final String reason;
}

class _StaffFormDialog extends StatefulWidget {
  const _StaffFormDialog({
    required this.title,
    required this.roles,
    required this.properties,
    required this.initialRoleId,
    required this.initialPropertyIds,
    required this.includeIdentity,
  });

  final String title;
  final List<ApiRecord> roles;
  final List<ApiRecord> properties;
  final String? initialRoleId;
  final Set<String> initialPropertyIds;
  final bool includeIdentity;

  @override
  State<_StaffFormDialog> createState() => _StaffFormDialogState();
}

class _StaffFormDialogState extends State<_StaffFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _reasonController = TextEditingController();
  late String? _roleId = widget.initialRoleId;
  late final Set<String> _propertyIds = {...widget.initialPropertyIds};

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false) || _roleId == null) {
      return;
    }
    Navigator.pop(
      context,
      _StaffFormResult(
        email: _emailController.text.trim(),
        name: _nameController.text.trim(),
        roleId: _roleId!,
        propertyIds: _propertyIds,
        reason: _reasonController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: SizedBox(
      width: 480,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.includeIdentity) ...[
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(labelText: 'Full name'),
                validator: _requiredValidator,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email'),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty || !text.contains('@')) {
                    return 'Enter a valid email address';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 10),
            ],
            DropdownButtonFormField<String>(
              initialValue: _roleId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Role'),
              items: [
                for (final role in widget.roles)
                  DropdownMenuItem(
                    value: role['id']?.toString(),
                    child: Text(role['name']?.toString() ?? 'Role'),
                  ),
              ],
              onChanged: (value) => setState(() => _roleId = value),
              validator: (value) => value == null ? 'Select a role' : null,
            ),
            const SizedBox(height: 10),
            Text(
              'Assigned properties',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (widget.properties.isEmpty)
              const Text('No property choices are available.')
            else
              ...widget.properties.map((property) {
                final id = property['id']?.toString();
                if (id == null) return const SizedBox.shrink();
                return CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _propertyIds.contains(id),
                  title: Text(property['name']?.toString() ?? 'Property'),
                  onChanged: (selected) => setState(() {
                    if (selected == true) {
                      _propertyIds.add(id);
                    } else {
                      _propertyIds.remove(id);
                    }
                  }),
                );
              }),
            const SizedBox(height: 8),
            TextFormField(
              controller: _reasonController,
              maxLength: 500,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Reason',
                alignLabelWithHint: true,
              ),
              validator: _reasonValidator,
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
        onPressed: _submit,
        child: Text(widget.includeIdentity ? 'Send invitation' : 'Save'),
      ),
    ],
  );
}

class _RoleFormResult {
  const _RoleFormResult({
    required this.name,
    required this.permissions,
    required this.reason,
  });

  final String name;
  final List<String> permissions;
  final String reason;
}

class _RoleFormDialog extends StatefulWidget {
  const _RoleFormDialog({
    required this.permissions,
    required this.allowedPermissions,
    this.role,
  });

  final List<ApiRecord> permissions;
  final Set<String> allowedPermissions;
  final ApiRecord? role;

  @override
  State<_RoleFormDialog> createState() => _RoleFormDialogState();
}

class _RoleFormDialogState extends State<_RoleFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _reasonController = TextEditingController();
  late final Set<String> _selected = widget.role == null
      ? {}
      : _rolePermissions(widget.role!).toSet();

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.role?['name']?.toString() ?? '';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (widget.role == null && _selected.isEmpty) return;
    Navigator.pop(
      context,
      _RoleFormResult(
        name: _nameController.text.trim(),
        permissions: _selected.toList()..sort(),
        reason: _reasonController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final grouped = _groupPermissions(widget.permissions);
    return AlertDialog(
      scrollable: true,
      title: Text(widget.role == null ? 'Create role' : 'Edit role'),
      content: SizedBox(
        width: 560,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _nameController,
                maxLength: 80,
                decoration: const InputDecoration(labelText: 'Role name'),
                validator: _requiredValidator,
              ),
              const SizedBox(height: 8),
              Text(
                'Permissions',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              for (final entry in grouped.entries)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(entry.key),
                  subtitle: Text('${entry.value.length} permissions'),
                  initiallyExpanded: true,
                  children: [
                    for (final permission in entry.value)
                      Builder(
                        builder: (context) {
                          final key = permission['key']?.toString() ?? '';
                          final checked = _selected.contains(key);
                          final canGrant = widget.allowedPermissions.contains(
                            key,
                          );
                          return CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: checked,
                            title: Text(_permissionLabel(key)),
                            subtitle: Text(key),
                            onChanged: checked || canGrant
                                ? (value) => setState(() {
                                    if (value == true) {
                                      _selected.add(key);
                                    } else {
                                      _selected.remove(key);
                                    }
                                  })
                                : null,
                          );
                        },
                      ),
                  ],
                ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _reasonController,
                maxLength: 500,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Reason',
                  alignLabelWithHint: true,
                ),
                validator: _reasonValidator,
              ),
              if (widget.role == null && _selected.isEmpty)
                const Text(
                  'Choose at least one permission.',
                  style: TextStyle(color: Colors.red),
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
          onPressed: widget.role == null && _selected.isEmpty ? null : _submit,
          child: Text(widget.role == null ? 'Create role' : 'Save role'),
        ),
      ],
    );
  }
}

String? _requiredValidator(String? value) =>
    value == null || value.trim().length < 2
    ? 'Enter at least 2 characters'
    : null;

String? _reasonValidator(String? value) =>
    value == null || value.trim().length < 3 ? 'A reason is required' : null;

List<ApiRecord> _mapList(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList();
}

ApiRecord _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

Color _roleColor(String? roleKey) {
  final key = roleKey?.toLowerCase() ?? '';
  if (key.contains('operation') || key.contains('ops')) {
    return const Color(0xFFF43F5E);
  }
  if (key.contains('finance') || key.contains('account')) {
    return const Color(0xFF2F80ED);
  }
  if (key.contains('manager')) return const Color(0xFF7E22CE);
  if (key.contains('maintenance')) return const Color(0xFF2F80ED);
  if (key.contains('house')) return const Color(0xFFF59E0B);
  if (key.contains('security')) return const Color(0xFF8B3DF0);
  return const Color(0xFF8B3DF0);
}

List<String> _rolePermissions(ApiRecord role) =>
    _mapList(role['permissions'])
        .map((item) {
          final nested = _map(item['permission']);
          return (nested['key'] ?? item['key'])?.toString();
        })
        .whereType<String>()
        .toList(growable: false);

Map<String, List<ApiRecord>> _groupPermissions(List<ApiRecord> permissions) {
  final grouped = <String, List<ApiRecord>>{};
  for (final permission in permissions) {
    final key = permission['key']?.toString() ?? '';
    final module = key.split('.').first;
    grouped.putIfAbsent(_moduleLabel(module), () => []).add(permission);
  }
  return grouped;
}

String _moduleLabel(String module) => switch (module) {
  'organization' => 'Organization',
  'property' => 'Property',
  'inventory' => 'Inventory',
  'lead' => 'Leads',
  'tenant' => 'Tenants',
  'allocation' => 'Allocations',
  'invoice' => 'Invoices',
  'payment' => 'Payments',
  'complaint' => 'Complaints',
  'visitor' => 'Visitors',
  'staff' => 'Staff',
  'role' => 'Roles',
  'audit' => 'Audit',
  'export' => 'Exports',
  'expense' => 'Expenses',
  'notice' => 'Notices',
  'intake' => 'Intake',
  'support' => 'Support',
  'subscription' => 'Subscription',
  'plan' => 'Plans',
  _ => module,
};

String _permissionLabel(String key) => key
    .split('.')
    .last
    .split('_')
    .map(
      (word) =>
          word.isEmpty ? word : '${word[0].toUpperCase()}${word.substring(1)}',
    )
    .join(' ');
