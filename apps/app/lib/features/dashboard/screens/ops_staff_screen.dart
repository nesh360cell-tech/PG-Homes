import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/network/dio_provider.dart';
import '../../../core/property_scope_provider.dart';
import '../../../shared/widgets/shared_widgets.dart';
import '../../owner_admin/api_records_section.dart';
import '../../owner_admin/complaint_tickets_section.dart';
import '../../owner_admin/owner_admin_api.dart';

class OpsStaffScreen extends ConsumerStatefulWidget {
  const OpsStaffScreen({super.key});

  @override
  ConsumerState<OpsStaffScreen> createState() => _OpsStaffScreenState();
}

class _OpsStaffSection {
  const _OpsStaffSection({
    required this.id,
    required this.label,
    required this.icon,
    required this.permission,
    required this.build,
  });

  final String id;
  final String label;
  final IconData icon;
  final String permission;
  final Widget Function(String propertyId) build;
}

class _OpsStaffScreenState extends ConsumerState<OpsStaffScreen> {
  List<ApiRecord> _properties = const [];
  String? _propertyError;
  String? _selectedSectionId;
  bool _loadingProperties = true;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _loadProperties();
  }

  Future<void> _loadProperties() async {
    setState(() {
      _loadingProperties = true;
      _propertyError = null;
    });
    try {
      final properties = await _api.getAllPages('/properties');
      if (!mounted) return;
      setState(() {
        _properties = properties;
        final selectedPropertyId = ref.read(propertyScopeProvider);
        if (!_properties.any(
          (property) => property['id'] == selectedPropertyId,
        )) {
          ref
              .read(propertyScopeProvider.notifier)
              .select(
                _properties.isEmpty
                    ? null
                    : _properties.first['id']?.toString(),
              );
        }
        _loadingProperties = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _propertyError = error is DioException
            ? _apiErrorMessage(error)
            : friendlyErrorMessage(error);
        _loadingProperties = false;
      });
    }
  }

  List<_OpsStaffSection> _sections() {
    final propertyId = ref.read(propertyScopeProvider);
    return [
          _OpsStaffSection(
            id: 'visitors',
            label: 'Visitor log',
            icon: Icons.badge_outlined,
            permission: 'visitor.manage',
            build: (id) => VisitorTasksSection(
              key: ValueKey('ops-visitors:$id'),
              propertyId: id,
            ),
          ),
          _OpsStaffSection(
            id: 'complaints',
            label: 'Complaint queue',
            icon: Icons.assignment_outlined,
            permission: 'complaint.manage',
            build: (id) => ComplaintTicketsSection(
              key: ValueKey('ops-complaints:$id'),
              properties: _properties,
              propertyId: id,
              allowPlatformSupport: false,
            ),
          ),
          _OpsStaffSection(
            id: 'notices',
            label: 'Notices',
            icon: Icons.campaign_outlined,
            permission: 'notice.read',
            build: (id) => PropertyNoticesSection(
              key: ValueKey('ops-notices:$id'),
              propertyId: id,
            ),
          ),
        ]
        .where((section) {
          return ref
              .read(authControllerProvider)
              .session!
              .can(section.permission, propertyId: propertyId);
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(authControllerProvider);
    final selectedPropertyId = ref.watch(propertyScopeProvider);
    final sections = _sections();
    final selectedIndex = sections.indexWhere(
      (section) => section.id == _selectedSectionId,
    );
    final activeIndex = selectedIndex < 0 ? 0 : selectedIndex;
    final actions = [
      IconButton(
        tooltip: 'Refresh assigned properties',
        onPressed: _loadProperties,
        icon: const Icon(Icons.refresh),
      ),
      IconButton(
        tooltip: 'Sign out',
        onPressed: () async {
          try {
            await ref.read(authControllerProvider.notifier).logout();
            if (context.mounted) context.go('/login');
          } catch (error) {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Signed out locally; server logout failed: $error',
                ),
              ),
            );
            context.go('/login');
          }
        },
        icon: const Icon(Icons.logout),
      ),
    ];
    final body = _body(sections, activeIndex, selectedPropertyId);

    if (sections.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Operations'), actions: actions),
        body: body,
      );
    }

    return ResponsiveScaffold(
      title: 'Operations',
      propertyScope: _propertySelector(selectedPropertyId),
      destinations: [
        for (final section in sections)
          AppNavigationDestination(label: section.label, icon: section.icon),
      ],
      selectedIndex: activeIndex,
      onDestinationSelected: (index) {
        setState(() => _selectedSectionId = sections[index].id);
      },
      mobileDestinations: [
        for (final section in sections)
          AppNavigationDestination(label: section.label, icon: section.icon),
      ],
      mobileSelectedIndex: activeIndex,
      onMobileDestinationSelected: (index) {
        setState(() => _selectedSectionId = sections[index].id);
      },
      actions: actions,
      body: body,
    );
  }

  Widget _propertySelector(String? selectedPropertyId) {
    final items = [
      for (final property in _properties)
        DropdownMenuItem<String>(
          value: property['id']?.toString(),
          child: Text(
            property['name']?.toString() ?? 'Property',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
    return DropdownButtonFormField<String>(
      initialValue: selectedPropertyId,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Property scope',
        prefixIcon: Icon(Icons.apartment),
      ),
      items: items,
      onChanged: (value) {
        ref.read(propertyScopeProvider.notifier).select(value);
      },
    );
  }

  Widget _body(
    List<_OpsStaffSection> sections,
    int activeIndex,
    String? selectedPropertyId,
  ) {
    if (_loadingProperties) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_propertyError != null) {
      return ErrorState(message: _propertyError!, onRetry: _loadProperties);
    }
    if (_properties.isEmpty || selectedPropertyId == null) {
      return const EmptyState(
        message: 'No assigned properties are available for this account.',
        icon: Icons.apartment,
      );
    }
    if (sections.isEmpty) {
      return const EmptyState(
        message: 'Your account does not have access to operations tasks.',
      );
    }

    return sections[activeIndex].build(selectedPropertyId);
  }
}

class VisitorTasksSection extends ConsumerWidget {
  const VisitorTasksSection({required this.propertyId, super.key});

  final String propertyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = OwnerAdminApi(ref.read(dioProvider));
    final propertyPath = '/properties/$propertyId';
    return ApiRecordsSection(
      title: 'Visitor entry and exit',
      path: '$propertyPath/visitors',
      permissionPropertyId: propertyId,
      columns: const [
        (key: 'name', label: 'Visitor'),
        (key: 'purpose', label: 'Purpose'),
        (key: 'status', label: 'Status'),
        (key: 'expectedAt', label: 'Expected'),
      ],
      emptyMessage: 'No visitor entries for this property.',
      rowActions: (context, visitor, reload) {
        final visitorId = visitor['id'];
        if (visitorId == null) return const [];
        final status = visitor['status'];
        final action = switch (status) {
          'EXPECTED' => (
            endpoint: 'check-in',
            label: 'Check in visitor',
            icon: Icons.login,
          ),
          'CHECKED_IN' => (
            endpoint: 'check-out',
            label: 'Check out visitor',
            icon: Icons.logout,
          ),
          _ => null,
        };
        if (action == null) return const [];
        return [
          PermissionGate(
            permission: 'visitor.manage',
            propertyId: propertyId,
            child: IconButton(
              tooltip: action.label,
              icon: Icon(action.icon),
              onPressed: () async {
                final reason = await showConfirmWithReasonDialog(
                  context: context,
                  title: action.label,
                  message: 'Confirm this visitor status change.',
                  confirmLabel: action.label,
                );
                if (reason == null || !context.mounted) return;
                try {
                  await api.post(
                    '$propertyPath/visitors/$visitorId/${action.endpoint}',
                    {'reason': reason},
                  );
                  if (context.mounted) reload();
                } catch (error) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(friendlyErrorMessage(error))),
                  );
                }
              },
            ),
          ),
        ];
      },
    );
  }
}

class AssignedComplaintsSection extends StatelessWidget {
  const AssignedComplaintsSection({required this.propertyId, super.key});

  final String propertyId;

  @override
  Widget build(BuildContext context) => ApiRecordsSection(
    title: 'Assigned property complaints',
    path: '/properties/$propertyId/complaints',
    permissionPropertyId: propertyId,
    columns: const [
      (key: 'subject', label: 'Subject'),
      (key: 'status', label: 'Status'),
      (key: 'createdAt', label: 'Reported'),
    ],
    editPermission: 'complaint.manage',
    emptyMessage: 'No complaints for this property.',
    editFields: const [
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
    ],
  );
}

class PropertyNoticesSection extends StatelessWidget {
  const PropertyNoticesSection({required this.propertyId, super.key});

  final String propertyId;

  @override
  Widget build(BuildContext context) => ApiRecordsSection(
    title: 'Property notices',
    path: '/properties/$propertyId/notices',
    columns: const [
      (key: 'title', label: 'Notice'),
      (key: 'body', label: 'Details'),
      (key: 'publishedAt', label: 'Published'),
      (key: 'expiresAt', label: 'Expires'),
    ],
    emptyMessage: 'No current notices for this property.',
  );
}

String _apiErrorMessage(DioException error) {
  final data = error.response?.data;
  if (data is Map && data['message'] is String) {
    return data['message'] as String;
  }
  if (error.response == null) {
    return 'Could not reach the server. Check your connection.';
  }
  return 'Request failed (${error.response?.statusCode ?? 'unknown status'}).';
}
