import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/auth_session.dart';
import '../../core/network/dio_provider.dart';
import '../../core/property_scope_provider.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';
import 'owner_admin_sections.dart' hide AllocationManagementSection;
import 'owner_admin_intake_links.dart';
import 'owner_admin_intake_workspace.dart';
import 'complaint_tickets_section.dart';
import 'inventory_change_requests_section.dart';
import 'allocation_management_section.dart';
import 'communication_setup_section.dart';

enum OwnerPanelSection {
  dashboard('Dashboard', Icons.dashboard_outlined, 'organization.read'),
  inventory('Properties & inventory', Icons.apartment, 'property.read'),
  inventoryRequests(
    'Requests',
    Icons.pending_actions_outlined,
    'inventory.request.review',
  ),
  emptyBeds('Empty Beds', Icons.bed_outlined, 'property.read'),
  tenants('Tenants', Icons.people_outline, 'tenant.read'),
  allocations('Allocations', Icons.bed_outlined, 'allocation.read'),
  billing('Invoices & payments', Icons.receipt_long, 'invoice.read'),
  operations('Operations', Icons.assignment_outlined, 'complaint.manage'),
  staff('Staff & roles', Icons.badge_outlined, 'staff.manage'),
  reports('Reports', Icons.bar_chart, 'invoice.summary.read'),
  audit('Audit log', Icons.history, 'audit.read'),
  links('Links', Icons.link, 'property.read'),
  intake('Intake', Icons.how_to_reg_outlined, 'intake.read'),
  communication('Communication', Icons.forum_outlined, 'integrations.manage'),
  supportTickets(
    'Support tickets',
    Icons.support_agent_outlined,
    'complaint.manage',
  );

  const OwnerPanelSection(this.label, this.icon, this.permission);

  final String label;
  final IconData icon;
  final String permission;
}

class OwnerAdminScreen extends ConsumerStatefulWidget {
  const OwnerAdminScreen({super.key});

  @override
  ConsumerState<OwnerAdminScreen> createState() => _OwnerAdminScreenState();
}

class _OwnerAdminScreenState extends ConsumerState<OwnerAdminScreen> {
  OwnerPanelSection _section = OwnerPanelSection.dashboard;
  List<ApiRecord> _properties = const [];
  bool _loadingProperties = true;
  String? _propertyError;
  bool _showMore = false;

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
        if (selectedPropertyId != null &&
            !_properties.any(
              (property) => property['id'] == selectedPropertyId,
            )) {
          ref.read(propertyScopeProvider.notifier).select(null);
        }
        _loadingProperties = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _propertyError = error is DioException
            ? authErrorMessage(error)
            : friendlyErrorMessage(error);
        _loadingProperties = false;
      });
    }
  }

  List<OwnerPanelSection> _permittedSections(AuthSession session) =>
      OwnerPanelSection.values
          .where((section) => session.can(section.permission))
          .toList(growable: false);

  void _selectSection(OwnerPanelSection section) {
    setState(() {
      _section = section;
      _showMore = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authControllerProvider).session!;
    final selectedPropertyId = ref.watch(propertyScopeProvider);
    final sections = _permittedSections(session);
    final desktopIndex = sections.indexOf(_section);
    final mobileItems = <(String, IconData, OwnerPanelSection)>[
      ('Home', Icons.dashboard_outlined, OwnerPanelSection.dashboard),
      ('Spaces', Icons.apartment, OwnerPanelSection.inventory),
      ('People', Icons.people_outline, OwnerPanelSection.tenants),
      ('Billing', Icons.receipt_long, OwnerPanelSection.billing),
      ('More', Icons.more_horiz, OwnerPanelSection.dashboard),
    ];
    final activeMobileIndex = _showMore
        ? 4
        : switch (_section) {
            OwnerPanelSection.dashboard => 0,
            OwnerPanelSection.inventory => 1,
            OwnerPanelSection.tenants || OwnerPanelSection.allocations => 2,
            OwnerPanelSection.billing => 3,
            _ => 4,
          };

    return ResponsiveScaffold(
      title: 'Owner / Admin',
      propertyScope:
          _section == OwnerPanelSection.inventory ||
              _section == OwnerPanelSection.links ||
              _section == OwnerPanelSection.communication ||
              _section == OwnerPanelSection.supportTickets
          ? null
          : _propertySelector(context, selectedPropertyId),
      mobilePropertyScope: !_showMore && _section == OwnerPanelSection.dashboard
          ? _propertySelector(context, selectedPropertyId)
          : null,
      destinations: [
        for (final section in sections)
          AppNavigationDestination(label: section.label, icon: section.icon),
      ],
      selectedIndex: desktopIndex < 0 ? 0 : desktopIndex,
      onDestinationSelected: (index) => _selectSection(sections[index]),
      mobileDestinations: [
        for (final (label, icon, _) in mobileItems)
          AppNavigationDestination(label: label, icon: icon),
      ],
      mobileSelectedIndex: activeMobileIndex,
      onMobileDestinationSelected: (index) {
        if (index == 4) {
          setState(() => _showMore = true);
        } else {
          _selectSection(mobileItems[index].$3);
        }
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
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Signed out locally; server logout failed: $error',
                    ),
                  ),
                );
                context.go('/login');
              }
            }
          },
          icon: const Icon(Icons.logout),
        ),
      ],
      body: _showMore
          ? _MorePanel(sections: sections, onSelect: _selectSection)
          : _sectionBody(selectedPropertyId),
    );
  }

  Widget _propertySelector(BuildContext context, String? selectedPropertyId) {
    if (_loadingProperties) {
      return const LinearProgressIndicator();
    }
    if (_propertyError != null) {
      return ErrorState(message: _propertyError!, onRetry: _loadProperties);
    }
    if (_properties.isEmpty) {
      return const SizedBox.shrink();
    }
    final items = <DropdownMenuItem<String?>>[
      const DropdownMenuItem<String?>(
        value: null,
        child: Text('All properties'),
      ),
      for (final property in _properties)
        DropdownMenuItem<String?>(
          value: property['id'] as String,
          child: Text(
            property['name']?.toString() ?? 'Property',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
    return DropdownButtonFormField<String?>(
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

  Widget _sectionBody(String? selectedPropertyId) {
    if (_section == OwnerPanelSection.inventory) {
      return InventoryManagementSection(
        onPropertySelected: (property) {
          ref
              .read(propertyScopeProvider.notifier)
              .select(property['id'] as String?);
        },
        onMutation: _loadProperties,
      );
    }
    if (_section == OwnerPanelSection.inventoryRequests) {
      return InventoryChangeRequestsSection(
        propertyId: selectedPropertyId,
        canReview: true,
        onPropertyDeleted: () {
          ref.read(propertyScopeProvider.notifier).select(null);
          _loadProperties();
        },
      );
    }
    if (_section == OwnerPanelSection.emptyBeds) {
      return EmptyBedsSection(propertyId: selectedPropertyId);
    }
    if (_section == OwnerPanelSection.dashboard ||
        _section == OwnerPanelSection.reports) {
      return ReportsSection(
        propertyId: selectedPropertyId,
        dashboard: _section == OwnerPanelSection.dashboard,
        totalProperties: selectedPropertyId == null ? _properties.length : 1,
      );
    }
    if (_section == OwnerPanelSection.tenants) {
      return TenantManagementSection(propertyId: selectedPropertyId);
    }
    if (_section == OwnerPanelSection.allocations) {
      return AllocationManagementSection(propertyId: selectedPropertyId);
    }
    if (_section == OwnerPanelSection.billing) {
      return BillingManagementSection(propertyId: selectedPropertyId);
    }
    if (_section == OwnerPanelSection.operations) {
      return OperationsManagementSection(propertyId: selectedPropertyId);
    }
    if (_section == OwnerPanelSection.staff) {
      return StaffManagementSection(propertyId: selectedPropertyId);
    }
    if (_section == OwnerPanelSection.audit) {
      return AuditLogSection(propertyId: selectedPropertyId);
    }
    if (_section == OwnerPanelSection.links) {
      return LinksWorkspaceSection(
        properties: _properties,
        propertyId: selectedPropertyId,
        isLoading: _loadingProperties,
        errorMessage: _propertyError,
        onRetry: _loadProperties,
      );
    }
    if (_section == OwnerPanelSection.intake) {
      final session = ref.read(authControllerProvider).session!;
      if (session.can('lead.manage', propertyId: selectedPropertyId) &&
          session.can('intake.read', propertyId: selectedPropertyId)) {
        return IntakeWorkspaceSection(
          properties: _properties,
          propertyId: selectedPropertyId,
          isLoading: _loadingProperties,
          errorMessage: _propertyError,
          onRetry: _loadProperties,
        );
      }
      return IntakeRequestsSection(propertyId: selectedPropertyId);
    }
    if (_section == OwnerPanelSection.supportTickets) {
      return ComplaintTicketsSection(
        properties: _properties,
        propertyId: selectedPropertyId,
        isLoading: _loadingProperties,
        errorMessage: _propertyError,
        onRetry: _loadProperties,
      );
    }
    if (_section == OwnerPanelSection.communication) {
      return const CommunicationSetupSection();
    }
    return const SizedBox.shrink();
  }
}

class _MorePanel extends StatelessWidget {
  const _MorePanel({required this.sections, required this.onSelect});

  final List<OwnerPanelSection> sections;
  final ValueChanged<OwnerPanelSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final extra = sections
        .where(
          (section) =>
              section != OwnerPanelSection.dashboard &&
              section != OwnerPanelSection.inventory &&
              section != OwnerPanelSection.tenants &&
              section != OwnerPanelSection.billing,
        )
        .toList(growable: false);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('More tools', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        for (final section in extra)
          Card(
            child: ListTile(
              leading: Icon(section.icon),
              title: Text(section.label),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => onSelect(section),
            ),
          ),
      ],
    );
  }
}
