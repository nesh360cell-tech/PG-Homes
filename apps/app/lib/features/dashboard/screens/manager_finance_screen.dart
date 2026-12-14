import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/network/dio_provider.dart';
import '../../../core/property_scope_provider.dart';
import '../../../shared/widgets/shared_widgets.dart';
import '../../owner_admin/inventory_change_requests_section.dart';
import '../../owner_admin/api_records_section.dart';
import '../../owner_admin/owner_admin_api.dart';
import '../../owner_admin/owner_admin_billing_operations.dart';
import '../../owner_admin/operations_management_section.dart' as operations;
import '../../owner_admin/owner_admin_intake_links.dart';
import '../../owner_admin/owner_admin_intake_workspace.dart';
import '../../owner_admin/owner_admin_inventory_sections.dart'
    hide AllocationManagementSection;
import '../../owner_admin/links_workspace_section.dart';
import '../../owner_admin/owner_admin_reports_sections.dart';
import '../../owner_admin/allocation_management_section.dart';

class ManagerPanelScreen extends StatelessWidget {
  const ManagerPanelScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const _AssignedPropertiesPanel(role: _PanelRole.manager);
}

class FinancePanelScreen extends StatelessWidget {
  const FinancePanelScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const _AssignedPropertiesPanel(role: _PanelRole.finance);
}

enum _PanelRole { manager, finance }

class _PanelSection {
  const _PanelSection({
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

class _AssignedPropertiesPanel extends ConsumerStatefulWidget {
  const _AssignedPropertiesPanel({required this.role});

  final _PanelRole role;

  @override
  ConsumerState<_AssignedPropertiesPanel> createState() =>
      _AssignedPropertiesPanelState();
}

class _AssignedPropertiesPanelState
    extends ConsumerState<_AssignedPropertiesPanel> {
  List<ApiRecord> _properties = const [];
  String? _propertyError;
  String? _selectedSectionId;
  bool _loadingProperties = true;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  bool get _isManager => widget.role == _PanelRole.manager;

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

  List<_PanelSection> _allSections() {
    if (_isManager) {
      return [
        _PanelSection(
          id: 'inventory',
          label: 'Properties & inventory',
          icon: Icons.apartment,
          permission: 'property.read',
          build: (_) => InventoryManagementSection(
            onPropertySelected: (property) {
              final propertyId = property['id']?.toString();
              if (propertyId != null && mounted) {
                ref.read(propertyScopeProvider.notifier).select(propertyId);
              }
            },
            onMutation: _loadProperties,
          ),
        ),
        _PanelSection(
          id: 'links',
          label: 'Links',
          icon: Icons.link,
          permission: 'property.read',
          build: (propertyId) => LinksWorkspaceSection(
            key: ValueKey('links:$propertyId'),
            properties: _properties,
            propertyId: propertyId,
          ),
        ),
        _PanelSection(
          id: 'occupancy',
          label: 'Occupancy',
          icon: Icons.bed_outlined,
          permission: 'property.read',
          build: (propertyId) => OccupancyReportSection(
            key: ValueKey('occupancy:$propertyId'),
            propertyId: propertyId,
          ),
        ),
        _PanelSection(
          id: 'empty-beds',
          label: 'Empty Beds',
          icon: Icons.bed_outlined,
          permission: 'property.read',
          build: (propertyId) => EmptyBedsSection(
            key: ValueKey('empty-beds:$propertyId'),
            propertyId: propertyId,
          ),
        ),
        _PanelSection(
          id: 'inventory-requests',
          label: 'Requests',
          icon: Icons.pending_actions_outlined,
          permission: 'inventory.request',
          build: (propertyId) => InventoryChangeRequestsSection(
            key: ValueKey('inventory-requests:$propertyId'),
            propertyId: propertyId,
          ),
        ),
        _PanelSection(
          id: 'tenants',
          label: 'Tenants',
          icon: Icons.people_outline,
          permission: 'tenant.read',
          build: (propertyId) => TenantManagementSection(
            key: ValueKey('tenants:$propertyId'),
            propertyId: propertyId,
          ),
        ),
        _PanelSection(
          id: 'allocations',
          label: 'Allocations',
          icon: Icons.swap_horiz,
          permission: 'allocation.read',
          build: (propertyId) => AllocationManagementSection(
            key: ValueKey('allocations:$propertyId'),
            propertyId: propertyId,
            allowCreate: false,
            allowMoveOut: false,
          ),
        ),
        _PanelSection(
          id: 'intake',
          label: 'Intake',
          icon: Icons.how_to_reg_outlined,
          permission: 'intake.read',
          build: (propertyId) {
            final session = ref.read(authControllerProvider).session!;
            if (session.can('lead.manage', propertyId: propertyId) &&
                session.can('intake.read', propertyId: propertyId)) {
              return IntakeWorkspaceSection(
                key: ValueKey('intake-workspace:$propertyId'),
                properties: _properties,
                propertyId: propertyId,
              );
            }
            return IntakeRequestsSection(
              key: ValueKey('intake:$propertyId'),
              propertyId: propertyId,
            );
          },
        ),
        _PanelSection(
          id: 'operations',
          label: 'Operations',
          icon: Icons.assignment_outlined,
          permission: 'complaint.manage',
          build: (propertyId) => operations.OperationsManagementSection(
            key: ValueKey('operations:$propertyId'),
            propertyId: propertyId,
            includeExpenses: false,
          ),
        ),
        _PanelSection(
          id: 'invoice-summary',
          label: 'Invoice summary',
          icon: Icons.receipt_long,
          permission: 'invoice.summary.read',
          build: (propertyId) => CollectionsReportSection(
            key: ValueKey('invoice-summary:$propertyId'),
            propertyId: propertyId,
          ),
        ),
      ];
    }
    return [
      _PanelSection(
        id: 'billing',
        label: 'Invoices & payments',
        icon: Icons.receipt_long,
        permission: 'invoice.manage',
        build: (propertyId) => BillingManagementSection(
          key: ValueKey('billing:$propertyId'),
          propertyId: propertyId,
        ),
      ),
      _PanelSection(
        id: 'expenses',
        label: 'Expenses',
        icon: Icons.account_balance_wallet_outlined,
        permission: 'expense.manage',
        build: (propertyId) => FinanceExpensesSection(
          key: ValueKey('expenses:$propertyId'),
          propertyId: propertyId,
        ),
      ),
      _PanelSection(
        id: 'collections',
        label: 'Collections report',
        icon: Icons.bar_chart,
        permission: 'invoice.manage',
        build: (propertyId) => CollectionsReportSection(
          key: ValueKey('collections:$propertyId'),
          propertyId: propertyId,
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authControllerProvider).session!;
    final selectedPropertyId = ref.watch(propertyScopeProvider);
    final allSections = _allSections();
    final sections = allSections
        .where(
          (section) =>
              session.can(section.permission, propertyId: selectedPropertyId),
        )
        .toList(growable: false);
    final selectedIndex = sections.indexWhere(
      (section) => section.id == _selectedSectionId,
    );
    final activeIndex = selectedIndex < 0 ? 0 : selectedIndex;
    final title = _isManager ? 'Manager / Warden' : 'Finance';
    return ResponsiveScaffold(
      title: title,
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
      actions: [
        IconButton(
          tooltip: 'Refresh properties',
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
      ],
      body: _panelBody(sections, activeIndex, selectedPropertyId),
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

  Widget _panelBody(
    List<_PanelSection> sections,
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
        message: 'Your account does not have access to panel sections.',
      );
    }

    return sections[activeIndex].build(selectedPropertyId);
  }
}

class FinanceExpensesSection extends ConsumerWidget {
  const FinanceExpensesSection({required this.propertyId, super.key});

  final String propertyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = OwnerAdminApi(ref.read(dioProvider));
    final propertyPath = '/properties/$propertyId';
    return ApiRecordsSection(
      title: 'Expenses',
      path: '$propertyPath/expenses',
      permissionPropertyId: propertyId,
      columns: const [
        (key: 'description', label: 'Description'),
        (key: 'category', label: 'Category'),
        (key: 'amountPaise', label: 'Amount'),
        (key: 'status', label: 'Status'),
        (key: 'incurredAt', label: 'Incurred'),
      ],
      createPermission: 'expense.manage',
      createFields: const [
        ApiField(name: 'description', label: 'Description'),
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
        ApiField(name: 'reason', label: 'Reason'),
      ],
      rowActions: (context, expense, reload) {
        final id = expense['id'];
        if (id == null) return const [];
        final statuses = switch (expense['status']) {
          'DRAFT' => const ['APPROVED', 'CANCELLED'],
          'APPROVED' => const ['PAID', 'CANCELLED'],
          _ => const <String>[],
        };
        return [
          PermissionGate(
            permission: 'expense.manage',
            propertyId: propertyId,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final status in statuses)
                  IconButton(
                    tooltip: 'Mark ${status.toLowerCase()}',
                    icon: Icon(
                      status == 'CANCELLED'
                          ? Icons.cancel_outlined
                          : Icons.check_circle_outline,
                    ),
                    onPressed: () async {
                      final reason = await showConfirmWithReasonDialog(
                        context: context,
                        title: 'Update expense',
                        message:
                            'Change this expense to ${status.toLowerCase()}?',
                        confirmLabel: 'Continue',
                      );
                      if (reason == null || !context.mounted) return;
                      try {
                        await api.patch('$propertyPath/expenses/$id/status', {
                          'status': status,
                          'reason': reason,
                        });
                        if (context.mounted) reload();
                      } catch (error) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(friendlyErrorMessage(error))),
                        );
                      }
                    },
                  ),
              ],
            ),
          ),
        ];
      },
    );
  }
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
