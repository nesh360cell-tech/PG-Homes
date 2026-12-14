import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/dio_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'api_records_section.dart';
import 'owner_admin_api.dart';

export 'tenant_management_section.dart';

class InventoryManagementSection extends ConsumerStatefulWidget {
  const InventoryManagementSection({
    required this.onPropertySelected,
    required this.onMutation,
    super.key,
  });

  final ValueChanged<ApiRecord> onPropertySelected;
  final VoidCallback onMutation;

  @override
  ConsumerState<InventoryManagementSection> createState() =>
      _InventoryManagementSectionState();
}

class _InventoryManagementSectionState
    extends ConsumerState<InventoryManagementSection> {
  ApiRecord? _property;
  ApiRecord? _building;
  ApiRecord? _floor;
  ApiRecord? _room;

  int get _level => _room != null
      ? 4
      : _floor != null
      ? 3
      : _building != null
      ? 2
      : _property != null
      ? 1
      : 0;

  void _openProperty(ApiRecord property) {
    setState(() {
      _property = property;
      _building = null;
      _floor = null;
      _room = null;
    });
    widget.onPropertySelected(property);
  }

  void _openBuilding(ApiRecord building) {
    setState(() {
      _building = building;
      _floor = null;
      _room = null;
    });
  }

  void _openFloor(ApiRecord floor) {
    setState(() {
      _floor = floor;
      _room = null;
    });
  }

  void _openRoom(ApiRecord room) => setState(() => _room = room);

  void _back() {
    setState(() {
      if (_room != null) {
        _room = null;
      } else if (_floor != null) {
        _floor = null;
      } else if (_building != null) {
        _building = null;
      } else {
        _property = null;
      }
    });
    if (_property == null) widget.onPropertySelected({});
  }

  @override
  Widget build(BuildContext context) {
    if (_property == null) {
      return _PropertyOverview(
        onPropertySelected: _openProperty,
        onMutation: widget.onMutation,
      );
    }

    final title = switch (_level) {
      1 => 'Buildings',
      2 => 'Floors',
      3 => 'Rooms',
      _ => 'Beds',
    };
    final path = switch (_level) {
      1 => '/properties/${_property!['id']}/buildings',
      2 =>
        '/properties/${_property!['id']}/buildings/${_building!['id']}/floors',
      3 =>
        '/properties/${_property!['id']}/buildings/${_building!['id']}/floors/${_floor!['id']}/rooms',
      _ =>
        '/properties/${_property!['id']}/buildings/${_building!['id']}/floors/${_floor!['id']}/rooms/${_room!['id']}/beds',
    };
    final columns = switch (_level) {
      1 => const [
        (key: 'name', label: 'Building'),
        (key: 'isActive', label: 'Active'),
      ],
      2 => const [
        (key: 'name', label: 'Floor'),
        (key: 'level', label: 'Level'),
        (key: 'isActive', label: 'Active'),
      ],
      3 => const [
        (key: 'name', label: 'Room'),
        (key: 'capacity', label: 'Room capacity'),
        (key: 'amenities', label: 'Amenities'),
        (key: 'isActive', label: 'Active'),
      ],
      _ => const [
        (key: 'name', label: 'Bed'),
        (key: 'monthlyRentPaise', label: 'Monthly rent'),
        (key: 'depositAmountPaise', label: 'Deposit'),
        (key: 'isActive', label: 'Active'),
      ],
    };
    final createFields = switch (_level) {
      1 => const [ApiField(name: 'name', label: 'Building name')],
      2 => const [
        ApiField(name: 'name', label: 'Floor name'),
        ApiField(
          name: 'level',
          label: 'Level number',
          type: ApiFieldType.number,
          required: false,
        ),
      ],
      3 => const [
        ApiField(name: 'name', label: 'Room name'),
        ApiField(
          name: 'capacity',
          label: 'Bed count',
          type: ApiFieldType.number,
          required: false,
          initialValue: 1,
        ),
        ApiField(
          name: 'amenities',
          label: 'Amenities (comma separated)',
          type: ApiFieldType.textList,
          required: false,
        ),
      ],
      _ => const [
        ApiField(name: 'name', label: 'Bed name'),
        ApiField(
          name: 'monthlyRentPaise',
          label: 'Monthly rent (rupees)',
          type: ApiFieldType.paise,
        ),
        ApiField(
          name: 'depositAmountPaise',
          label: 'Deposit (rupees)',
          type: ApiFieldType.paise,
        ),
      ],
    };
    final editFields = switch (_level) {
      1 => const [
        ApiField(name: 'name', label: 'Building name'),
        ApiField(
          name: 'isActive',
          label: 'Active',
          type: ApiFieldType.boolean,
          required: false,
        ),
      ],
      2 => const [
        ApiField(name: 'name', label: 'Floor name'),
        ApiField(
          name: 'level',
          label: 'Level number',
          type: ApiFieldType.number,
          required: false,
        ),
        ApiField(
          name: 'isActive',
          label: 'Active',
          type: ApiFieldType.boolean,
          required: false,
        ),
      ],
      3 => const [
        ApiField(name: 'name', label: 'Room name'),
        ApiField(
          name: 'capacity',
          label: 'Bed count',
          type: ApiFieldType.number,
          required: false,
        ),
        ApiField(
          name: 'amenities',
          label: 'Amenities (comma separated)',
          type: ApiFieldType.textList,
          required: false,
        ),
        ApiField(
          name: 'isActive',
          label: 'Active',
          type: ApiFieldType.boolean,
          required: false,
        ),
      ],
      _ => const [
        ApiField(name: 'name', label: 'Bed name'),
        ApiField(
          name: 'monthlyRentPaise',
          label: 'Monthly rent (rupees)',
          type: ApiFieldType.paise,
          required: false,
        ),
        ApiField(
          name: 'depositAmountPaise',
          label: 'Deposit (rupees)',
          type: ApiFieldType.paise,
          required: false,
        ),
        ApiField(
          name: 'isActive',
          label: 'Active',
          type: ApiFieldType.boolean,
          required: false,
        ),
      ],
    };

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Row(
            children: [
              if (_level > 0)
                IconButton(
                  tooltip: 'Back',
                  onPressed: _back,
                  icon: const Icon(Icons.arrow_back),
                ),
              Expanded(
                child: Text(
                  _breadcrumb,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ApiRecordsSection(
            key: ValueKey(path),
            title: title,
            path: path,
            columns: columns,
            createFields: createFields,
            editFields: editFields,
            createPermission: 'inventory.manage',
            editPermission: 'inventory.request',
            requestEntityType: switch (_level) {
              1 => 'BUILDING',
              2 => 'FLOOR',
              3 => 'ROOM',
              _ => 'BED',
            },
            permissionPropertyId: _property?['id']?.toString(),
            onMutation: widget.onMutation,
            emptyMessage: _level == 1
                ? 'No buildings found.'
                : 'No ${title.toLowerCase()} found.',
            onOpenRecord: switch (_level) {
              0 => _openProperty,
              1 => _openBuilding,
              2 => _openFloor,
              3 => _openRoom,
              _ => null,
            },
            rowActions: (context, record, reload) => [
              PermissionGate(
                permission: 'inventory.request',
                propertyId: _level == 0
                    ? record['id']?.toString()
                    : _property?['id']?.toString(),
                child: IconButton(
                  tooltip: 'Request deletion',
                  onPressed: () => _requestDelete(context, record, reload),
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _requestDelete(
    BuildContext context,
    ApiRecord record,
    VoidCallback reload,
  ) async {
    final id = record['id']?.toString();
    final propertyId = _level == 0 ? id : _property?['id']?.toString();
    if (id == null || propertyId == null) return;
    final reason = await showConfirmWithReasonDialog(
      context: context,
      title: 'Request deletion?',
      message: 'An owner must approve this deletion. Properties with inventory, tenants, financial records, audit logs, or prior requests cannot be permanently deleted. Deactivate the property through Edit to retain its history.',
      confirmLabel: 'Submit request',
    );
    if (reason == null || !mounted || !context.mounted) return;

    try {
      final entityType = switch (_level) {
        0 => 'PROPERTY',
        1 => 'BUILDING',
        2 => 'FLOOR',
        3 => 'ROOM',
        _ => 'BED',
      };
      await OwnerAdminApi(ref.read(dioProvider))
          .post('/inventory/change-requests', {
            'propertyId': propertyId,
            'entityType': entityType,
            'entityId': id,
            'action': 'DELETE',
            'reason': reason,
          });
      if (!mounted || !context.mounted) return;
      reload();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Deletion request submitted')),
      );
    } on DioException catch (error) {
      if (!mounted || !context.mounted) return;
      final response = error.response?.data;
      final message = response is Map ? response['message']?.toString() : null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            message ?? error.message ?? 'Could not submit the request',
          ),
        ),
      );
    }
  }

  String get _breadcrumb => [
    if (_property != null) _property!['name']?.toString() ?? 'Property',
    if (_building != null) _building!['name']?.toString() ?? 'Building',
    if (_floor != null) _floor!['name']?.toString() ?? 'Floor',
    if (_room != null) _room!['name']?.toString() ?? 'Room',
  ].join('  /  ');
}

class _PropertyOverview extends ConsumerStatefulWidget {
  const _PropertyOverview({
    required this.onPropertySelected,
    required this.onMutation,
  });

  final ValueChanged<ApiRecord> onPropertySelected;
  final VoidCallback onMutation;

  @override
  ConsumerState<_PropertyOverview> createState() => _PropertyOverviewState();
}

class _PropertyOverviewState extends ConsumerState<_PropertyOverview> {
  final _search = TextEditingController();
  late Future<List<ApiRecord>> _propertiesFuture;
  String _statusFilter = 'All Status';
  bool _gridView = true;

  @override
  void initState() {
    super.initState();
    _propertiesFuture = _loadProperties();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<List<ApiRecord>> _loadProperties() =>
      OwnerAdminApi(ref.read(dioProvider)).getAllPages('/properties');

  void _refresh() {
    setState(() {
      _propertiesFuture = _loadProperties();
    });
  }

  Future<void> _openForm({ApiRecord? property}) async {
    final values = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (context) => _PropertyFormDialog(property: property),
    );
    if (values == null || !mounted) return;

    final api = OwnerAdminApi(ref.read(dioProvider));
    try {
      if (property == null) {
        await api.post('/properties', values);
      } else {
        final propertyId = property['id']?.toString();
        if (propertyId == null) return;
        final reason = await showConfirmWithReasonDialog(
          context: context,
          title: 'Request property change',
          message: 'An owner must approve this change before it is applied.',
          confirmLabel: 'Submit request',
        );
        if (reason == null || !mounted) return;
        await api.post('/inventory/change-requests', {
          'propertyId': propertyId,
          'entityType': 'PROPERTY',
          'entityId': propertyId,
          'action': 'MODIFY',
          'proposedValues': values,
          'reason': reason,
        });
      }
      if (!mounted) return;
      _refresh();
      widget.onMutation();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            property == null
                ? 'Property added'
                : 'Property change request submitted',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showPropertyError(context, error);
    }
  }

  void _showDetails(ApiRecord property) {
    showDialog<void>(
      context: context,
      builder: (context) => _PropertyDetailsDialog(property: property),
    );
  }

  Future<void> _requestDelete(ApiRecord property) async {
    final propertyId = property['id']?.toString();
    if (propertyId == null) return;
    final reason = await showConfirmWithReasonDialog(
      context: context,
      title: 'Request property deletion',
      message: 'An owner must approve this request. Permanent deletion is limited to unused properties; inventory, tenants, financial records, audit logs, or prior requests must be retained. Deactivate the property through Edit instead.',
      confirmLabel: 'Submit request',
    );
    if (reason == null || !mounted) return;
    try {
      await OwnerAdminApi(ref.read(dioProvider))
          .post('/inventory/change-requests', {
            'propertyId': propertyId,
            'entityType': 'PROPERTY',
            'entityId': propertyId,
            'action': 'DELETE',
            'reason': reason,
          });
      if (!mounted) return;
      _refresh();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Property deletion request submitted')),
      );
    } catch (error) {
      if (!mounted) return;
      _showPropertyError(context, error);
    }
  }

  List<ApiRecord> _filter(List<ApiRecord> properties) {
    final search = _search.text.trim().toLowerCase();
    return properties
        .where((property) {
          final active = property['isActive'] != false;
          final matchesStatus =
              _statusFilter == 'All Status' ||
              (_statusFilter == 'Active' && active) ||
              (_statusFilter == 'Inactive' && !active);
          final matchesSearch =
              search.isEmpty ||
              (property['name']?.toString().toLowerCase().contains(search) ??
                  false) ||
              (property['address']?.toString().toLowerCase().contains(search) ??
                  false);
          return matchesStatus && matchesSearch;
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<ApiRecord>>(
      future: _propertiesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LoadingState(message: 'Loading properties...');
        }
        if (snapshot.hasError) {
          return ErrorState(
            message: friendlyErrorMessage(snapshot.error!),
            onRetry: _refresh,
          );
        }
        final properties = snapshot.requireData;
        final visibleProperties = _filter(properties);
        final totalRooms = properties.fold<int>(
          0,
          (sum, property) => sum + _recordCount(property['roomCount']),
        );
        final totalBeds = properties.fold<int>(
          0,
          (sum, property) => sum + _recordCount(property['bedCount']),
        );
        final availableBeds = properties.fold<int>(
          0,
          (sum, property) => sum + _recordCount(property['availableBedCount']),
        );

        return LayoutBuilder(
          builder: (context, constraints) {
            final mobile = constraints.maxWidth < 700;
            final horizontalPadding = mobile ? 16.0 : 20.0;
            return ListView(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                20,
                horizontalPadding,
                24,
              ),
              children: [
                PageHeader(
                  title: 'Properties & Inventory',
                  subtitle: 'Manage properties, rooms, beds and inventory in one place.',
                  trailing: PermissionGate(
                    permission: 'property.manage',
                    child: FilledButton.icon(
                      onPressed: () => _openForm(),
                      icon: const Icon(Icons.add),
                      label: const Text('Add Property'),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                _PropertyKpis(
                  width: constraints.maxWidth,
                  properties: properties.length,
                  rooms: totalRooms,
                  beds: totalBeds,
                  availableBeds: availableBeds,
                ),
                const SizedBox(height: 22),
                DashboardPanel(
                  title: 'Properties',
                  child: Column(
                    children: [
                      _PropertyFilters(
                        search: _search,
                        status: _statusFilter,
                        gridView: _gridView,
                        onSearchChanged: (_) => setState(() {}),
                        onStatusChanged: (value) => setState(() {
                          _statusFilter = value ?? 'All Status';
                        }),
                        onGridViewChanged: (value) => setState(() {
                          _gridView = value;
                        }),
                      ),
                      const SizedBox(height: 16),
                      if (visibleProperties.isEmpty)
                        EmptyState(
                          message: properties.isEmpty
                              ? 'Add your first property to manage its inventory.'
                              : 'No properties match these filters.',
                          icon: Icons.apartment_outlined,
                          action: properties.isEmpty
                              ? PermissionGate(
                                  permission: 'property.manage',
                                  child: FilledButton.icon(
                                    onPressed: () => _openForm(),
                                    icon: const Icon(Icons.add),
                                    label: const Text('Add Property'),
                                  ),
                                )
                              : null,
                        )
                      else if (mobile || !_gridView)
                        Column(
                          children: [
                            for (final property in visibleProperties)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: _PropertyCard(
                                  property: property,
                                  compact: true,
                                  onDetails: () => _showDetails(property),
                                  onEdit: () => _openForm(property: property),
                                  onManage: () =>
                                      widget.onPropertySelected(property),
                                ),
                              ),
                          ],
                        )
                      else
                        LayoutBuilder(
                          builder: (context, cardConstraints) {
                            final crossAxisCount =
                                (cardConstraints.maxWidth / 260).floor().clamp(
                                  1,
                                  3,
                                );
                            return GridView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: visibleProperties.length,
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: crossAxisCount,
                                    crossAxisSpacing: 12,
                                    mainAxisSpacing: 12,
                                    mainAxisExtent: 390,
                                  ),
                              itemBuilder: (context, index) {
                                final property = visibleProperties[index];
                                return _PropertyCard(
                                  property: property,
                                  onDetails: () => _showDetails(property),
                                  onEdit: () => _openForm(property: property),
                                  onManage: () =>
                                      widget.onPropertySelected(property),
                                );
                              },
                            );
                          },
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                DashboardPanel(
                  title: 'Inventory Overview',
                  child: properties.isEmpty
                      ? const Text(
                          'Inventory will appear after properties are added.',
                        )
                      : _InventoryOverviewTable(
                          properties: visibleProperties,
                          onDetails: _showDetails,
                          onEdit: (property) => _openForm(property: property),
                          onDelete: _requestDelete,
                          onManage: widget.onPropertySelected,
                          compact: mobile,
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _PropertyKpis extends StatelessWidget {
  const _PropertyKpis({
    required this.width,
    required this.properties,
    required this.rooms,
    required this.beds,
    required this.availableBeds,
  });

  final double width;
  final int properties;
  final int rooms;
  final int beds;
  final int availableBeds;

  @override
  Widget build(BuildContext context) {
    final mobile = width < 700;
    final gap = 12.0;
    final itemWidth = mobile ? (width - gap) / 2 : (width - gap * 3) / 4;
    return Wrap(
      spacing: gap,
      runSpacing: gap,
      children: [
        KpiCard(
          width: itemWidth,
          label: 'Total Properties',
          value: '$properties',
          icon: Icons.apartment,
          tint: AppColors.kpiPurple,
          iconColor: AppColors.kpiPurpleIcon,
        ),
        KpiCard(
          width: itemWidth,
          label: 'Total Rooms',
          value: '$rooms',
          icon: Icons.meeting_room_outlined,
          tint: AppColors.kpiBlue,
          iconColor: AppColors.kpiBlueIcon,
        ),
        KpiCard(
          width: itemWidth,
          label: 'Total Beds',
          value: '$beds',
          icon: Icons.bed_outlined,
          tint: AppColors.kpiOrange,
          iconColor: AppColors.kpiOrangeIcon,
        ),
        KpiCard(
          width: itemWidth,
          label: 'Available Beds',
          value: '$availableBeds',
          icon: Icons.bed_outlined,
          tint: AppColors.kpiGreen,
          iconColor: AppColors.kpiGreenIcon,
        ),
      ],
    );
  }
}

class _PropertyFilters extends StatelessWidget {
  const _PropertyFilters({
    required this.search,
    required this.status,
    required this.gridView,
    required this.onSearchChanged,
    required this.onStatusChanged,
    required this.onGridViewChanged,
  });

  final TextEditingController search;
  final String status;
  final bool gridView;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<String?> onStatusChanged;
  final ValueChanged<bool> onGridViewChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 680;
      final controls = [
        SizedBox(
          width: compact ? constraints.maxWidth : 240,
          child: TextField(
            controller: search,
            onChanged: onSearchChanged,
            decoration: const InputDecoration(
              hintText: 'Search properties...',
              prefixIcon: Icon(Icons.search),
              isDense: true,
            ),
          ),
        ),
        SizedBox(
          width: compact ? constraints.maxWidth : 150,
          child: DropdownButtonFormField<String>(
            initialValue: status,
            isExpanded: true,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.filter_list),
              isDense: true,
            ),
            items: const [
              DropdownMenuItem(value: 'All Status', child: Text('All Status')),
              DropdownMenuItem(value: 'Active', child: Text('Active')),
              DropdownMenuItem(value: 'Inactive', child: Text('Inactive')),
            ],
            onChanged: onStatusChanged,
          ),
        ),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, icon: Icon(Icons.grid_view)),
            ButtonSegment(value: false, icon: Icon(Icons.view_list)),
          ],
          selected: {gridView},
          showSelectedIcon: false,
          onSelectionChanged: (values) => onGridViewChanged(values.first),
        ),
      ];
      return compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                controls[0],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: controls[1]),
                    const SizedBox(width: 8),
                    controls[2],
                  ],
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: controls[0]),
                const SizedBox(width: 8),
                controls[1],
                const Spacer(),
                controls[2],
              ],
            );
    },
  );
}

class _PropertyCard extends StatelessWidget {
  const _PropertyCard({
    required this.property,
    required this.onDetails,
    required this.onEdit,
    required this.onManage,
    this.compact = false,
  });

  final ApiRecord property;
  final VoidCallback onDetails;
  final VoidCallback onEdit;
  final VoidCallback onManage;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final name = property['name']?.toString() ?? 'Property';
    final active = property['isActive'] != false;
    final beds = _recordCount(property['bedCount']);
    final occupied = _recordCount(property['occupiedBedCount']);
    final occupancy = beds == 0 ? 0 : (occupied * 100 / beds).round();
    final image = _PropertyImage(
      url: property['imageUrl']?.toString(),
      width: compact ? 92 : double.infinity,
      height: compact ? 104 : 116,
    );
    final detail = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: AppColors.text,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            AppStatusChip(status: active ? 'Active' : 'Inactive'),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            const Icon(Icons.location_on, size: 15, color: AppColors.error),
            const SizedBox(width: 3),
            Expanded(
              child: Text(
                property['address']?.toString().isNotEmpty == true
                    ? property['address'].toString()
                    : 'Address not provided',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: AppColors.secondaryText),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        if (_propertyTypeLabel(property['type']) case final type?)
          Align(
            alignment: Alignment.centerLeft,
            child: AppStatusChip(status: 'application', label: type),
          ),
        Row(
          children: [
            _PropertyMetric(
              icon: Icons.apartment,
              value: _recordCount(property['floorCount']),
              label: 'Floors',
            ),
            _PropertyMetric(
              icon: Icons.meeting_room_outlined,
              value: _recordCount(property['roomCount']),
              label: 'Rooms',
            ),
            _PropertyMetric(
              icon: Icons.bed_outlined,
              value: beds,
              label: 'Beds',
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: occupancy / 100,
                  minHeight: 8,
                  color: AppColors.collected,
                  backgroundColor: AppColors.successContainer,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$occupancy%',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            PermissionGate(
              permission: 'property.read',
              propertyId: property['id']?.toString(),
              child: OutlinedButton(
                onPressed: onDetails,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.kpiPurpleIcon,
                  side: const BorderSide(color: AppColors.kpiPurpleIcon),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                ),
                child: const Text('View Details'),
              ),
            ),
            PermissionGate(
              permission: 'inventory.request',
              propertyId: property['id']?.toString(),
              child: OutlinedButton(
                onPressed: onEdit,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.text,
                  side: const BorderSide(color: AppColors.border),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                ),
                child: const Text('Edit'),
              ),
            ),
            PermissionGate(
              permission: 'inventory.manage',
              propertyId: property['id']?.toString(),
              child: FilledButton(
                onPressed: onManage,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text('Manage Inventory'),
              ),
            ),
          ],
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x143C3278),
            blurRadius: 16,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: compact
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                image,
                const SizedBox(width: 10),
                Expanded(child: detail),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                image,
                const SizedBox(height: 8),
                Expanded(child: detail),
              ],
            ),
    );
  }
}

class _PropertyMetric extends StatelessWidget {
  const _PropertyMetric({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final int value;
  final String label;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Row(
      children: [
        Icon(icon, size: 16, color: AppColors.secondaryText),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            '$value $label',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      ],
    ),
  );
}

class _PropertyImage extends StatelessWidget {
  const _PropertyImage({
    required this.url,
    required this.width,
    required this.height,
  });

  final String? url;
  final double width;
  final double height;

  Widget _placeholder() => Container(
    width: width,
    height: height,
    decoration: const BoxDecoration(
      gradient: LinearGradient(colors: [Color(0xFFF9E5FA), Color(0xFFE7EEFF)]),
      borderRadius: BorderRadius.all(Radius.circular(12)),
    ),
    child: const Icon(
      Icons.apartment,
      size: 42,
      color: AppColors.kpiPurpleIcon,
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (url == null || url!.isEmpty) return _placeholder();
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.network(
        url!,
        width: width,
        height: height,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => _placeholder(),
      ),
    );
  }
}

class _InventoryOverviewTable extends StatelessWidget {
  const _InventoryOverviewTable({
    required this.properties,
    required this.onDetails,
    required this.onEdit,
    required this.onDelete,
    required this.onManage,
    required this.compact,
  });

  final List<ApiRecord> properties;
  final ValueChanged<ApiRecord> onDetails;
  final ValueChanged<ApiRecord> onEdit;
  final ValueChanged<ApiRecord> onDelete;
  final ValueChanged<ApiRecord> onManage;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (properties.isEmpty) {
      return const Text('No properties match the selected filters.');
    }
    if (compact) {
      return Column(
        children: [
          for (final property in properties)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    property['name']?.toString() ?? 'Property',
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${_recordCount(property['roomCount'])} rooms · '
                    '${_recordCount(property['bedCount'])} beds · '
                    '${_recordCount(property['occupiedBedCount'])} occupied · '
                    '${_recordCount(property['availableBedCount'])} vacant',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(
                      spacing: 0,
                      children: [
                        PermissionGate(
                          permission: 'property.read',
                          propertyId: property['id']?.toString(),
                          child: IconButton(
                            tooltip: 'View details',
                            onPressed: () => onDetails(property),
                            icon: const Icon(Icons.visibility_outlined),
                          ),
                        ),
                        PermissionGate(
                          permission: 'inventory.request',
                          propertyId: property['id']?.toString(),
                          child: IconButton(
                            tooltip: 'Request property edit',
                            onPressed: () => onEdit(property),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                        ),
                        PermissionGate(
                          permission: 'inventory.request',
                          propertyId: property['id']?.toString(),
                          child: IconButton(
                            tooltip: 'Request property deletion',
                            onPressed: () => onDelete(property),
                            icon: const Icon(
                              Icons.delete_outline,
                              color: AppColors.error,
                            ),
                          ),
                        ),
                        PermissionGate(
                          permission: 'inventory.manage',
                          propertyId: property['id']?.toString(),
                          child: IconButton(
                            tooltip: 'Manage inventory',
                            onPressed: () => onManage(property),
                            icon: const Icon(Icons.widgets_outlined),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowColor: WidgetStatePropertyAll(AppColors.tableHeader),
        columns: const [
          DataColumn(label: Text('Property')),
          DataColumn(label: Text('Rooms')),
          DataColumn(label: Text('Beds')),
          DataColumn(label: Text('Occupied')),
          DataColumn(label: Text('Vacant')),
          DataColumn(label: Text('Status')),
          DataColumn(label: Text('Actions')),
        ],
        rows: [
          for (final property in properties)
            DataRow(
              cells: [
                DataCell(
                  SizedBox(
                    width: 190,
                    child: Text(
                      property['name']?.toString() ?? 'Property',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                DataCell(Text('${_recordCount(property['roomCount'])}')),
                DataCell(Text('${_recordCount(property['bedCount'])}')),
                DataCell(Text('${_recordCount(property['occupiedBedCount'])}')),
                DataCell(
                  Text('${_recordCount(property['availableBedCount'])}'),
                ),
                DataCell(
                  AppStatusChip(
                    status: property['isActive'] == false
                        ? 'Inactive'
                        : 'Active',
                  ),
                ),
                DataCell(
                  Row(
                    children: [
                      PermissionGate(
                        permission: 'property.read',
                        propertyId: property['id']?.toString(),
                        child: IconButton(
                          tooltip: 'View details',
                          onPressed: () => onDetails(property),
                          icon: const Icon(Icons.visibility_outlined),
                        ),
                      ),
                      PermissionGate(
                        permission: 'inventory.request',
                        propertyId: property['id']?.toString(),
                        child: IconButton(
                          tooltip: 'Request property edit',
                          onPressed: () => onEdit(property),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                      ),
                      PermissionGate(
                        permission: 'inventory.request',
                        propertyId: property['id']?.toString(),
                        child: IconButton(
                          tooltip: 'Request property deletion',
                          onPressed: () => onDelete(property),
                          icon: const Icon(
                            Icons.delete_outline,
                            color: AppColors.error,
                          ),
                        ),
                      ),
                      PermissionGate(
                        permission: 'inventory.manage',
                        propertyId: property['id']?.toString(),
                        child: IconButton(
                          tooltip: 'Manage inventory',
                          onPressed: () => onManage(property),
                          icon: const Icon(Icons.widgets_outlined),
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
}

class _PropertyDetailsDialog extends StatelessWidget {
  const _PropertyDetailsDialog({required this.property});

  final ApiRecord property;

  @override
  Widget build(BuildContext context) {
    final beds = _recordCount(property['bedCount']);
    final occupied = _recordCount(property['occupiedBedCount']);
    return AlertDialog(
      title: Text(property['name']?.toString() ?? 'Property details'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PropertyImage(
              url: property['imageUrl']?.toString(),
              width: double.infinity,
              height: 150,
            ),
            const SizedBox(height: 12),
            Text(property['address']?.toString() ?? 'Address not provided'),
            const SizedBox(height: 8),
            Text('Type: ${_propertyTypeLabel(property['type']) ?? 'Not set'}'),
            Text('Floors: ${_recordCount(property['floorCount'])}'),
            Text('Rooms: ${_recordCount(property['roomCount'])}'),
            Text('Beds: $beds'),
            Text('Occupied: $occupied'),
            Text('Vacant: ${_recordCount(property['availableBedCount'])}'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _PropertyFormDialog extends StatefulWidget {
  const _PropertyFormDialog({this.property});

  final ApiRecord? property;

  @override
  State<_PropertyFormDialog> createState() => _PropertyFormDialogState();
}

class _PropertyFormDialogState extends State<_PropertyFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _address;
  late final TextEditingController _imageUrl;
  String? _type;
  bool _isActive = true;

  bool get _editing => widget.property != null;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(
      text: widget.property?['name']?.toString() ?? '',
    );
    _address = TextEditingController(
      text: widget.property?['address']?.toString() ?? '',
    );
    _imageUrl = TextEditingController(
      text: widget.property?['imageUrl']?.toString() ?? '',
    );
    _type = widget.property?['type']?.toString();
    _isActive = widget.property?['isActive'] != false;
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _imageUrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_editing ? 'Edit property' : 'Add Property'),
    content: SizedBox(
      width: 440,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Property name'),
                validator: (value) => (value?.trim().length ?? 0) < 2
                    ? 'Enter at least 2 characters'
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _address,
                decoration: const InputDecoration(labelText: 'Address'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Property type'),
                items: const [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Not specified'),
                  ),
                  DropdownMenuItem<String?>(
                    value: 'WOMENS_PG',
                    child: Text("Women's PG"),
                  ),
                  DropdownMenuItem<String?>(
                    value: 'MENS_PG',
                    child: Text("Men's PG"),
                  ),
                  DropdownMenuItem<String?>(
                    value: 'FAMILY_PG',
                    child: Text('Family PG'),
                  ),
                ],
                onChanged: (value) => setState(() => _type = value),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _imageUrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Image URL (HTTPS)',
                  helperText:
                      'Paste a secure image URL; file upload is not available.',
                ),
                validator: (value) {
                  final url = value?.trim() ?? '';
                  if (url.isEmpty) return null;
                  final uri = Uri.tryParse(url);
                  if (uri == null ||
                      uri.scheme != 'https' ||
                      uri.host.isEmpty) {
                    return 'Enter a valid HTTPS URL';
                  }
                  return null;
                },
              ),
              if (_editing) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Active'),
                  value: _isActive,
                  onChanged: (value) => setState(() => _isActive = value),
                ),
              ],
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
          final values = <String, Object?>{
            'name': _name.text.trim(),
            'address': _address.text.trim().isEmpty
                ? null
                : _address.text.trim(),
            'imageUrl': _imageUrl.text.trim().isEmpty
                ? null
                : _imageUrl.text.trim(),
            'type': _type,
            if (_editing) 'isActive': _isActive,
          };
          Navigator.pop(context, values);
        },
        child: Text(_editing ? 'Continue' : 'Add Property'),
      ),
    ],
  );
}

String? _propertyTypeLabel(Object? type) => switch (type?.toString()) {
  'WOMENS_PG' => "Women's PG",
  'MENS_PG' => "Men's PG",
  'FAMILY_PG' => 'Family PG',
  _ => null,
};

void _showPropertyError(BuildContext context, Object error) {
  final data = error is DioException ? error.response?.data : null;
  final message = data is Map && data['message'] is String
      ? data['message'] as String
      : error is DioException && error.response == null
      ? 'Could not reach the server. Check your connection.'
      : friendlyErrorMessage(error);
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

class EmptyBedsSection extends ConsumerStatefulWidget {
  const EmptyBedsSection({required this.propertyId, super.key});

  final String? propertyId;

  @override
  ConsumerState<EmptyBedsSection> createState() => _EmptyBedsSectionState();
}

class _EmptyBedsSectionState extends ConsumerState<EmptyBedsSection> {
  Future<List<ApiRecord>>? _propertiesFuture;
  Future<List<ApiRecord>>? _floorsFuture;
  int? _capacityFilter;
  String? _selectedPropertyId;
  String? _selectedFloorId;
  String? _selectedRoomId;
  String? _statusFilter;
  final Set<String> _selectedBedIds = {};

  @override
  void initState() {
    super.initState();
    _selectedPropertyId = widget.propertyId;
    _load();
  }

  @override
  void didUpdateWidget(covariant EmptyBedsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId) {
      _selectedPropertyId = widget.propertyId;
      _load();
    }
  }

  void _load() {
    final api = OwnerAdminApi(ref.read(dioProvider));
    _propertiesFuture = api.getAllPages(
      '/properties',
      query: {'isActive': true},
    );
    _floorsFuture = _loadFloors(api);
    _selectedFloorId = null;
    _selectedRoomId = null;
    _selectedBedIds.clear();
  }

  Future<List<ApiRecord>> _loadFloors(OwnerAdminApi api) async {
    final properties = await _propertiesFuture!;
    final selectedId = _selectedPropertyId;
    final selectedProperties = selectedId == null
        ? properties
        : properties.where((property) => property['id'] == selectedId).toList();
    final results = await Future.wait(
      selectedProperties.map((property) async {
        final propertyId = property['id']?.toString();
        if (propertyId == null) return <ApiRecord>[];
        final floors = await api.getData(
          '/properties/$propertyId/empty-beds',
          query: _capacityFilter == null
              ? const {}
              : {'capacity': _capacityFilter},
        );
        return floors
            .map(
              (floor) => <String, dynamic>{
                ...floor,
                'propertyId': propertyId,
                'propertyName': property['name']?.toString() ?? 'Property',
              },
            )
            .toList();
      }),
    );
    return results.expand((floors) => floors).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<ApiRecord>>(
      future: _propertiesFuture,
      builder: (context, propertiesSnapshot) {
        if (propertiesSnapshot.hasError) {
          return ErrorState(
            message: friendlyErrorMessage(propertiesSnapshot.error!),
            onRetry: () => setState(_load),
          );
        }
        if (!propertiesSnapshot.hasData) {
          return const LoadingState(message: 'Loading properties...');
        }
        final properties = propertiesSnapshot.data!;
        return FutureBuilder<List<ApiRecord>>(
          future: _floorsFuture,
          builder: (context, floorsSnapshot) {
            if (floorsSnapshot.hasError) {
              return ErrorState(
                message: friendlyErrorMessage(floorsSnapshot.error!),
                onRetry: () => setState(_load),
              );
            }
            if (!floorsSnapshot.hasData) {
              return const LoadingState(message: 'Loading beds...');
            }
            final allFloors = floorsSnapshot.data!;
            final floors = _applyFilters(allFloors);
            final vacant = <ApiRecord>[];
            for (final floor in floors) {
              for (final room in _recordList(floor['rooms'])) {
                for (final bed in _roomBeds(room)) {
                  if (bed['status'] == 'VACANT' &&
                      (_statusFilter == null || _statusFilter == 'VACANT')) {
                    vacant.add({
                      ...bed,
                      'propertyId': floor['propertyId'],
                      'propertyName': floor['propertyName'],
                      'floorName': floor['name'],
                      'roomName': room['name'],
                      'capacity': room['capacity'],
                    });
                  }
                }
              }
            }
            return LayoutBuilder(
              builder: (context, constraints) {
                final mobile = constraints.maxWidth < 700;
                final kpiWidth = ((constraints.maxWidth - 44) / 2).clamp(
                  140.0,
                  250.0,
                );
                final selected = vacant
                    .where((bed) => _selectedBedIds.contains(bed['id']))
                    .toList();
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 220,
                          child: DropdownButtonFormField<String>(
                            initialValue: _selectedPropertyId ?? '__all__',
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Property',
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: '__all__',
                                child: Text('All Properties'),
                              ),
                              for (final property in properties)
                                if (property['id'] != null)
                                  DropdownMenuItem(
                                    value: property['id'].toString(),
                                    child: Text(
                                      property['name']?.toString() ??
                                          'Property',
                                    ),
                                  ),
                            ],
                            onChanged: (value) => setState(() {
                              _selectedPropertyId = value == '__all__'
                                  ? null
                                  : value;
                              _load();
                            }),
                          ),
                        ),
                        _filterDropdown(
                          label: 'Floor',
                          value: _selectedFloorId,
                          values: allFloors
                              .map((floor) => floor['id'].toString())
                              .toSet(),
                          labelFor: (id) {
                            final floor = allFloors.firstWhere(
                              (item) => item['id'].toString() == id,
                            );
                            return '${floor['propertyName']} · ${floor['name']}';
                          },
                          onChanged: (value) => setState(() {
                            _selectedFloorId = value;
                            _selectedBedIds.clear();
                          }),
                        ),
                        _filterDropdown(
                          label: 'Room',
                          value: _selectedRoomId,
                          values: allFloors
                              .expand((floor) => _recordList(floor['rooms']))
                              .map((room) => room['id'].toString())
                              .toSet(),
                          labelFor: (id) {
                            for (final floor in allFloors) {
                              for (final room in _recordList(floor['rooms'])) {
                                if (room['id'].toString() == id) {
                                  return 'Room ${room['name']}';
                                }
                              }
                            }
                            return 'Room';
                          },
                          onChanged: (value) => setState(() {
                            _selectedRoomId = value;
                            _selectedBedIds.clear();
                          }),
                        ),
                        _filterDropdown(
                          label: 'Bed Status',
                          value: _statusFilter,
                          values: const {'VACANT', 'OCCUPIED', 'RESERVED'},
                          labelFor: (value) =>
                              value[0] + value.substring(1).toLowerCase(),
                          onChanged: (value) => setState(() {
                            _statusFilter = value;
                            _selectedBedIds.clear();
                          }),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => setState(_load),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Refresh'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final capacity in [2, 3, 4])
                          FilterChip(
                            label: Text('$capacity-share'),
                            selected: _capacityFilter == capacity,
                            onSelected: (selected) => setState(() {
                              _capacityFilter = selected ? capacity : null;
                              _load();
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        _EmptyBedsKpi(
                          width: kpiWidth,
                          label: 'Total Beds',
                          count: _sum(allFloors, 'totalBedCount'),
                          icon: Icons.bed_outlined,
                          tint: const Color(0xFFFAE8FD),
                          iconColor: const Color(0xFF8B3DF0),
                        ),
                        _EmptyBedsKpi(
                          width: kpiWidth,
                          label: 'Occupied',
                          count: _sum(allFloors, 'occupiedBedCount'),
                          icon: Icons.person_outline,
                          tint: const Color(0xFFE2EFFD),
                          iconColor: const Color(0xFF2F80ED),
                        ),
                        _EmptyBedsKpi(
                          width: kpiWidth,
                          label: 'Empty',
                          count: _sum(allFloors, 'vacantBedCount'),
                          icon: Icons.check_circle_outline,
                          tint: const Color(0xFFE0FDEE),
                          iconColor: const Color(0xFF16A34A),
                        ),
                        _EmptyBedsKpi(
                          width: kpiWidth,
                          label: 'Reserved',
                          count: _sum(allFloors, 'reservedBedCount'),
                          icon: Icons.event_busy_outlined,
                          tint: const Color(0xFFFEF0D7),
                          iconColor: const Color(0xFFF59E0B),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    if (mobile)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Room & Bed Layout',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          const _BedStatusLegend(),
                        ],
                      )
                    else
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Room & Bed Layout',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          const _BedStatusLegend(),
                        ],
                      ),
                    const SizedBox(height: 10),
                    if (floors.isEmpty)
                      const EmptyState(
                        message: 'No rooms found for these filters.',
                      )
                    else if (mobile)
                      for (final floor in floors)
                        ExpansionTile(
                          key: PageStorageKey<String>(
                            'empty-floor-${floor['id']}',
                          ),
                          title: Text(
                            '${floor['name']} (${_recordList(floor['rooms']).length} Rooms)',
                          ),
                          subtitle: Text(
                            floor['propertyName']?.toString() ?? '',
                          ),
                          children: [
                            for (final room in _recordList(floor['rooms']))
                              if (_selectedRoomId == null ||
                                  room['id'].toString() == _selectedRoomId)
                                _RoomBedCard(room: room, beds: _roomBeds(room)),
                          ],
                        )
                    else
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final floor in floors)
                            for (final room in _recordList(floor['rooms']))
                              if (_selectedRoomId == null ||
                                  room['id'].toString() == _selectedRoomId)
                                SizedBox(
                                  width: (constraints.maxWidth - 44) / 2,
                                  child: _RoomBedCard(
                                    room: room,
                                    beds: _roomBeds(room),
                                  ),
                                ),
                        ],
                      ),
                    const SizedBox(height: 24),
                    Text(
                      'Vacant Beds (${vacant.length})',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    if (vacant.isEmpty)
                      const EmptyState(
                        message: 'No vacant beds match these filters.',
                      )
                    else
                      Card(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            columns: const [
                              DataColumn(label: Text('')),
                              DataColumn(label: Text('Property')),
                              DataColumn(label: Text('Floor')),
                              DataColumn(label: Text('Room')),
                              DataColumn(label: Text('Bed')),
                              DataColumn(label: Text('Sharing')),
                              DataColumn(label: Text('Status')),
                              DataColumn(label: Text('Action')),
                            ],
                            rows: [
                              for (final bed in vacant)
                                DataRow(
                                  cells: [
                                    DataCell(
                                      Checkbox(
                                        value: _selectedBedIds.contains(
                                          bed['id'],
                                        ),
                                        onChanged: (checked) => setState(() {
                                          final id = bed['id'].toString();
                                          checked == true
                                              ? _selectedBedIds.add(id)
                                              : _selectedBedIds.remove(id);
                                        }),
                                      ),
                                    ),
                                    DataCell(
                                      Text(bed['propertyName'].toString()),
                                    ),
                                    DataCell(Text(bed['floorName'].toString())),
                                    DataCell(Text(bed['roomName'].toString())),
                                    DataCell(Text(bed['name'].toString())),
                                    DataCell(Text('${bed['capacity']}-share')),
                                    const DataCell(
                                      _BedStatusChip(status: 'VACANT'),
                                    ),
                                    DataCell(
                                      PermissionGate(
                                        permission: 'allocation.create',
                                        propertyId: bed['propertyId']
                                            ?.toString(),
                                        deniedBehavior:
                                            PermissionDeniedBehavior.disable,
                                        child: TextButton(
                                          onPressed: () =>
                                              _openAllocationForm(bed),
                                          child: const Text('Allocate'),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Align(
                        alignment: mobile
                            ? Alignment.center
                            : Alignment.centerRight,
                        child: SizedBox(
                          width: mobile ? double.infinity : null,
                          child: PermissionGate(
                            permission: 'allocation.create',
                            propertyId: selected.length == 1
                                ? selected.single['propertyId']?.toString()
                                : _selectedPropertyId,
                            deniedBehavior: PermissionDeniedBehavior.disable,
                            child: FilledButton.icon(
                              onPressed: selected.length == 1
                                  ? () => _openAllocationForm(selected.single)
                                  : null,
                              icon: const Icon(Icons.add),
                              label: const Text('Allocate Bed'),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _openAllocationForm(ApiRecord bed) async {
    final propertyId = bed['propertyId']?.toString() ?? _selectedPropertyId;
    final bedId = bed['id']?.toString();
    if (propertyId == null || bedId == null) return;
    final api = OwnerAdminApi(ref.read(dioProvider));
    try {
      final tenants = await api.getAllPages(
        '/tenants',
        query: {'propertyId': propertyId},
      );
      if (!mounted) return;
      if (tenants.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Add a tenant before allocating a bed.'),
          ),
        );
        return;
      }
      final tenantId = await _showBedAllocationForm(bed, tenants);
      if (tenantId == null || !mounted) return;
      await api.post('/allocations', {'tenantId': tenantId, 'bedId': bedId});
      if (!mounted) return;
      setState(_load);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bed allocated successfully.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_apiErrorMessage(error))));
    }
  }

  List<ApiRecord> _applyFilters(List<ApiRecord> floors) {
    return floors
        .map((floor) {
          var rooms = _recordList(floor['rooms']);
          if (_selectedRoomId != null) {
            rooms = rooms
                .where((room) => room['id'].toString() == _selectedRoomId)
                .toList();
          }
          if (_statusFilter != null) {
            rooms = rooms
                .where(
                  (room) =>
                      _roomBeds(room)
                          .any((bed) => bed['status'] == _statusFilter),
                )
                .toList();
          }
          return {...floor, 'rooms': rooms};
        })
        .where((floor) {
          if (_selectedFloorId != null &&
              floor['id'].toString() != _selectedFloorId) {
            return false;
          }
          return _recordList(floor['rooms']).isNotEmpty;
        })
        .toList(growable: false);
  }

  Widget _filterDropdown({
    required String label,
    required String? value,
    required Set<String> values,
    required String Function(String) labelFor,
    required ValueChanged<String?> onChanged,
  }) {
    return SizedBox(
      width: 170,
      child: DropdownButtonFormField<String>(
        initialValue: value ?? '__all__',
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          DropdownMenuItem<String>(value: '__all__', child: Text('All $label')),
          for (final item in values)
            DropdownMenuItem(value: item, child: Text(labelFor(item))),
        ],
        onChanged: (selected) =>
            onChanged(selected == '__all__' ? null : selected),
      ),
    );
  }

  Future<String?> _showBedAllocationForm(
    ApiRecord bed,
    List<ApiRecord> tenants,
  ) {
    String? selectedTenantId;
    final options = tenants
        .where((tenant) => tenant['id'] != null)
        .map(
          (tenant) => DropdownMenuItem<String>(
            value: tenant['id'].toString(),
            child: Text(
              '${tenant['firstName'] ?? ''} ${tenant['lastName'] ?? ''}'.trim(),
            ),
          ),
        )
        .toList(growable: false);
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Allocate ${bed['name'] ?? 'bed'}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Selected bed'),
              Text(
                bed['name']?.toString() ?? 'Bed',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: selectedTenantId,
                decoration: const InputDecoration(labelText: 'Tenant'),
                items: options,
                onChanged: (value) =>
                    setDialogState(() => selectedTenantId = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: selectedTenantId == null
                  ? null
                  : () => Navigator.pop(dialogContext, selectedTenantId),
              child: const Text('Allocate'),
            ),
          ],
        ),
      ),
    );
  }

  int _sum(List<ApiRecord> floors, String key) =>
      floors.fold<int>(0, (total, floor) => total + _recordCount(floor[key]));
}

class _EmptyBedsKpi extends StatelessWidget {
  const _EmptyBedsKpi({
    required this.width,
    required this.label,
    required this.count,
    required this.icon,
    required this.tint,
    required this.iconColor,
  });

  final double width;
  final String label;
  final int count;
  final IconData icon;
  final Color tint;
  final Color iconColor;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: KpiCard(
      width: width,
      label: label,
      value: '$count',
      icon: icon,
      tint: tint,
      iconColor: iconColor,
    ),
  );
}

List<ApiRecord> _recordList(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((record) => Map<String, dynamic>.from(record))
      .toList(growable: false);
}

List<ApiRecord> _roomBeds(ApiRecord room) {
  return _recordList(room['beds'])
      .where((bed) => bed['status'] != null)
      .toList(growable: false);
}

int _recordCount(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

String _apiErrorMessage(Object error) {
  final data = error is DioException ? error.response?.data : null;
  if (data is Map && data['message'] != null) {
    final message = data['message'];
    if (message is List) return message.join(', ');
    if (message is String) return message;
  }
  if (error is DioException && error.response == null) {
    return 'Could not reach the server. Check your connection.';
  }
  return friendlyErrorMessage(error);
}

class _RoomBedCard extends StatelessWidget {
  const _RoomBedCard({required this.room, required this.beds});

  final ApiRecord room;
  final List<ApiRecord> beds;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Room ${room['name'] ?? ''}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text('${beds.length} Beds'),
              const Icon(Icons.expand_more),
            ],
          ),
          Text('${room['capacity'] ?? 0}-share'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final bed in beds)
                _BedStatusChip(
                  status: bed['status']?.toString() ?? 'VACANT',
                  label: bed['name']?.toString(),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _BedStatusLegend extends StatelessWidget {
  const _BedStatusLegend();

  @override
  Widget build(BuildContext context) => const Wrap(
    spacing: 8,
    children: [
      _BedStatusChip(status: 'VACANT'),
      _BedStatusChip(status: 'OCCUPIED'),
      _BedStatusChip(status: 'RESERVED'),
    ],
  );
}

class _BedStatusChip extends StatelessWidget {
  const _BedStatusChip({required this.status, this.label});

  final String status;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'OCCUPIED' => const Color(0xFFBE123C),
      'RESERVED' => const Color(0xFFB45309),
      _ => const Color(0xFF15803D),
    };
    final background = switch (status) {
      'OCCUPIED' => const Color(0xFFFFE0E6),
      'RESERVED' => const Color(0xFFFEF0D7),
      _ => const Color(0xFFDDF8E6),
    };
    final text = switch (status) {
      'OCCUPIED' => 'Occupied',
      'RESERVED' => 'Reserved',
      _ => 'Vacant',
    };
    return Chip(
      label: Text(label == null ? text : '$label · $text'),
      backgroundColor: background,
      labelStyle: TextStyle(
        color: color,
        fontWeight: FontWeight.w700,
        fontSize: 12,
      ),
      visualDensity: VisualDensity.compact,
    );
  }
}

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
  late Future<_AllocationChoices>? _choicesFuture;

  @override
  void initState() {
    super.initState();
    _refreshChoices();
  }

  @override
  void didUpdateWidget(covariant AllocationManagementSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId) _refreshChoices();
  }

  void _refreshChoices() {
    final propertyId = widget.propertyId;
    _choicesFuture = propertyId == null
        ? null
        : _loadAllocationChoices(
            OwnerAdminApi(ref.read(dioProvider)),
            propertyId,
          );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.propertyId == null) {
      return const EmptyState(
        message: 'Select a property to manage allocations.',
      );
    }
    final api = OwnerAdminApi(ref.read(dioProvider));
    return FutureBuilder<_AllocationChoices>(
      future: _choicesFuture,
      builder: (context, snapshot) {
        final choices = snapshot.data;
        if (snapshot.hasError) {
          return ErrorState(
            message: friendlyErrorMessage(snapshot.error!),
            onRetry: () => setState(_refreshChoices),
          );
        }
        return ApiRecordsSection(
          title: 'Allocations',
          path: '/allocations',
          query: {'propertyId': widget.propertyId},
          columns: const [
            (key: 'tenant.firstName', label: 'Tenant'),
            (key: 'tenant.lastName', label: 'Surname'),
            (key: 'bed.room.floor.building.name', label: 'Building'),
            (key: 'bed.room.name', label: 'Room'),
            (key: 'bed.name', label: 'Bed'),
            (key: 'status', label: 'Status'),
            (key: 'startedAt', label: 'Started'),
            (key: 'endedAt', label: 'Ended'),
          ],
          createPermission: 'allocation.create',
          permissionPropertyId: widget.propertyId,
          createFields: choices == null || !widget.allowCreate
              ? const []
              : [
                  ApiField(
                    name: 'tenantId',
                    label: 'Tenant',
                    type: ApiFieldType.choice,
                    options: choices.tenants,
                  ),
                  ApiField(
                    name: 'bedId',
                    label: 'Available bed',
                    type: ApiFieldType.choice,
                    options: choices.beds,
                  ),
                ],
          rowActions: (context, record, reload) {
            if (record['status'] != 'ACTIVE') return const [];
            final allocationId = record['id']?.toString();
            final tenantId =
                record['tenantId']?.toString() ?? _nestedId(record['tenant']);
            if (allocationId == null || tenantId == null) return const [];
            return [
              if (choices != null && choices.beds.isNotEmpty)
                PermissionGate(
                  permission: 'allocation.transfer',
                  propertyId: widget.propertyId,
                  child: IconButton(
                    tooltip: 'Transfer to another bed',
                    icon: const Icon(Icons.swap_horiz),
                    onPressed: () async {
                      final selection = await _showTransferDialog(
                        context,
                        choices.beds,
                      );
                      if (selection == null) return;
                      if (!context.mounted) return;
                      try {
                        await api.post(
                          '/allocations/$allocationId/transfer',
                          selection,
                        );
                        if (!context.mounted) return;
                        reload();
                      } catch (error) {
                        if (!context.mounted) return;
                        _showSectionError(context, error);
                      }
                    },
                  ),
                ),
              if (widget.allowMoveOut)
                PermissionGate(
                  permission: 'allocation.move_out_settle',
                  propertyId: widget.propertyId,
                  child: IconButton(
                    tooltip: 'Move out tenant',
                    icon: const Icon(Icons.logout),
                    onPressed: () async {
                      final reason = await showConfirmWithReasonDialog(
                        context: context,
                        title: 'Move out tenant',
                        message: 'End this allocation and begin the move-out settlement?',
                        confirmLabel: 'Move out',
                      );
                      if (reason == null) return;
                      if (!context.mounted) return;
                      try {
                        await api.post('/move-outs', {
                          'tenantId': tenantId,
                          'reason': reason,
                        });
                        if (!context.mounted) return;
                        reload();
                      } catch (error) {
                        if (!context.mounted) return;
                        _showSectionError(context, error);
                      }
                    },
                  ),
                ),
            ];
          },
        );
      },
    );
  }
}

class _AllocationChoices {
  const _AllocationChoices({required this.tenants, required this.beds});

  final List<AppDropdownOption<String>> tenants;
  final List<AppDropdownOption<String>> beds;
}

Future<_AllocationChoices> _loadAllocationChoices(
  OwnerAdminApi api,
  String propertyId,
) async {
  final results = await Future.wait([
    api.getAllPages('/tenants', query: {'propertyId': propertyId}),
    api.getAllPages('/beds/available', query: {'propertyId': propertyId}),
  ]);
  final tenantOptions = results[0]
      .map(
        (tenant) => AppDropdownOption<String>(
          value: tenant['id'].toString(),
          label: '${tenant['firstName'] ?? ''} ${tenant['lastName'] ?? ''}'
              .trim(),
        ),
      )
      .toList(growable: false);
  final bedOptions = results[1]
      .map((bed) {
        final room = bed['room'];
        final floor = room is Map ? room['floor'] : null;
        final building = floor is Map ? floor['building'] : null;
        final path = [
          if (building is Map) building['name'],
          if (room is Map) room['name'],
          bed['name'],
        ].whereType<Object>().join(' · ');
        return AppDropdownOption<String>(
          value: bed['id'].toString(),
          label: path,
        );
      })
      .toList(growable: false);
  return _AllocationChoices(tenants: tenantOptions, beds: bedOptions);
}

Future<Map<String, Object?>?> _showTransferDialog(
  BuildContext context,
  List<AppDropdownOption<String>> beds,
) {
  return showDialog<Map<String, Object?>>(
    context: context,
    builder: (context) => _TransferDialog(beds: beds),
  );
}

class _TransferDialog extends StatefulWidget {
  const _TransferDialog({required this.beds});

  final List<AppDropdownOption<String>> beds;

  @override
  State<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends State<_TransferDialog> {
  final _reason = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  String? _bedId;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Transfer allocation'),
    content: Form(
      key: _formKey,
      child: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppDropdownFormField<String>(
              label: 'Available bed',
              options: widget.beds,
              value: _bedId,
              onChanged: (value) => setState(() => _bedId = value),
              validator: (value) =>
                  value == null ? 'Select an available bed' : null,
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
          if (!(_formKey.currentState?.validate() ?? false)) return;
          Navigator.pop(context, {
            'bedId': _bedId!,
            'reason': _reason.text.trim(),
          });
        },
        child: const Text('Transfer'),
      ),
    ],
  );
}

String? _nestedId(Object? value) =>
    value is Map ? value['id']?.toString() : null;

void _showSectionError(BuildContext context, Object error) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(friendlyErrorMessage(error))));
}
