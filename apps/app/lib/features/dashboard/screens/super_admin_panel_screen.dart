import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/network/dio_provider.dart';
import '../../../shared/widgets/shared_widgets.dart';
import '../../owner_admin/api_records_section.dart';
import '../../owner_admin/owner_admin_api.dart';

class SuperAdminPanelScreen extends ConsumerStatefulWidget {
  const SuperAdminPanelScreen({super.key});

  @override
  ConsumerState<SuperAdminPanelScreen> createState() =>
      _SuperAdminPanelScreenState();
}

class _SuperAdminSection {
  const _SuperAdminSection({
    required this.id,
    required this.label,
    required this.icon,
    required this.permission,
  });

  final String id;
  final String label;
  final IconData icon;
  final String permission;
}

class _SuperAdminPanelScreenState extends ConsumerState<SuperAdminPanelScreen> {
  static const _allSections = [
    _SuperAdminSection(
      id: 'organizations',
      label: 'Organizations',
      icon: Icons.apartment_outlined,
      permission: 'organization.read',
    ),
    _SuperAdminSection(
      id: 'plans',
      label: 'Plans',
      icon: Icons.sell_outlined,
      permission: 'plan.manage',
    ),
    _SuperAdminSection(
      id: 'subscriptions',
      label: 'Subscriptions',
      icon: Icons.subscriptions_outlined,
      permission: 'subscription.manage',
    ),
    _SuperAdminSection(
      id: 'usage',
      label: 'Usage',
      icon: Icons.bar_chart_outlined,
      permission: 'organization.read',
    ),
    _SuperAdminSection(
      id: 'support',
      label: 'Support tickets',
      icon: Icons.support_agent_outlined,
      permission: 'support.manage',
    ),
  ];

  String? _selectedSection;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authControllerProvider).session!;
    final sections = _allSections
        .where((section) => session.can(section.permission))
        .toList(growable: false);
    final selectedIndex = sections.indexWhere(
      (section) => section.id == _selectedSection,
    );
    final activeIndex = selectedIndex < 0 ? 0 : selectedIndex;
    final actions = [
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
    final body = sections.isEmpty
        ? const EmptyState(message: 'This account has no Super Admin access.')
        : _buildSection(sections[activeIndex].id);

    if (sections.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Super Admin'), actions: actions),
        body: body,
      );
    }

    return ResponsiveScaffold(
      title: 'Super Admin',
      destinations: [
        for (final section in sections)
          AppNavigationDestination(label: section.label, icon: section.icon),
      ],
      selectedIndex: activeIndex,
      onDestinationSelected: (index) {
        setState(() => _selectedSection = sections[index].id);
      },
      mobileDestinations: [
        for (final section in sections)
          AppNavigationDestination(label: section.label, icon: section.icon),
      ],
      mobileSelectedIndex: activeIndex,
      onMobileDestinationSelected: (index) {
        setState(() => _selectedSection = sections[index].id);
      },
      actions: actions,
      body: body,
    );
  }

  Widget _buildSection(String id) {
    switch (id) {
      case 'organizations':
        return ApiRecordsSection(
          title: 'Organizations',
          path: '/super-admin/organizations',
          columns: const [
            (key: 'name', label: 'Name'),
            (key: 'slug', label: 'Slug'),
            (key: 'isActive', label: 'Active'),
            (key: '_count.properties', label: 'Properties'),
            (key: '_count.memberships', label: 'Members'),
            (key: '_count.tenants', label: 'Tenants'),
          ],
          emptyMessage: 'No organizations found.',
          rowActions: (context, organization, reload) {
            final id = organization['id']?.toString();
            if (id == null) return const [];
            final isActive = organization['isActive'] == true;
            return [
              PermissionGate(
                permission: 'organization.update',
                child: IconButton(
                  tooltip: isActive
                      ? 'Deactivate organization'
                      : 'Activate organization',
                  icon: Icon(
                    isActive
                        ? Icons.pause_circle_outline
                        : Icons.play_circle_outline,
                  ),
                  onPressed: () =>
                      _changeOrganizationStatus(context, id, !isActive, reload),
                ),
              ),
            ];
          },
        );
      case 'plans':
        return ApiRecordsSection(
          title: 'Plans',
          path: '/super-admin/plans',
          columns: const [
            (key: 'name', label: 'Name'),
            (key: 'key', label: 'Key'),
            (key: 'pricePaise', label: 'Price (INR)'),
            (key: 'interval', label: 'Interval'),
            (key: 'isActive', label: 'Active'),
            (key: '_count.subscriptions', label: 'Subscriptions'),
          ],
          createPermission: 'plan.manage',
          createDefaults: const {'currency': 'INR', 'isActive': true},
          createFields: const [
            ApiField(name: 'key', label: 'Plan key'),
            ApiField(name: 'name', label: 'Name'),
            ApiField(
              name: 'description',
              label: 'Description',
              type: ApiFieldType.multiline,
              required: false,
            ),
            ApiField(
              name: 'pricePaise',
              label: 'Price (INR)',
              type: ApiFieldType.paise,
            ),
            ApiField(name: 'interval', label: 'Billing interval'),
          ],
          editPermission: 'plan.manage',
          editFields: const [
            ApiField(name: 'name', label: 'Name', required: false),
            ApiField(
              name: 'description',
              label: 'Description',
              type: ApiFieldType.multiline,
              required: false,
            ),
            ApiField(
              name: 'isActive',
              label: 'Active',
              type: ApiFieldType.boolean,
              required: false,
            ),
          ],
          emptyMessage: 'No plans found.',
        );
      case 'subscriptions':
        return const _SubscriptionsSection();
      case 'usage':
        return ApiRecordsSection(
          title: 'Organization usage',
          path: '/super-admin/usage',
          columns: const [
            (key: 'name', label: 'Organization'),
            (key: 'slug', label: 'Slug'),
            (key: 'isActive', label: 'Active'),
            (key: 'propertyCount', label: 'Properties'),
            (key: 'activeBedCount', label: 'Beds'),
            (key: 'activeTenantCount', label: 'Tenants'),
            (key: 'activeAllocationCount', label: 'Allocations'),
            (key: 'activeMembershipCount', label: 'Members'),
            (key: 'leadCount', label: 'Leads'),
            (key: 'activeBookingCount', label: 'Active bookings'),
            (key: 'openComplaintCount', label: 'Open complaints'),
            (key: 'outstandingInvoiceCount', label: 'Outstanding invoices'),
            (key: 'activeSubscriptionCount', label: 'Active subscriptions'),
          ],
          emptyMessage: 'No usage records found.',
        );
      case 'support':
        return ApiRecordsSection(
          title: 'Support tickets',
          path: '/super-admin/support-tickets',
          columns: const [
            (key: 'subject', label: 'Subject'),
            (key: 'organization.name', label: 'Organization'),
            (key: 'status', label: 'Status'),
            (key: 'priority', label: 'Priority'),
            (key: 'updatedAt', label: 'Updated'),
          ],
          emptyMessage: 'No support tickets found.',
          onOpenRecord: (ticket) => _showTicketMessages(context, ticket),
          rowActions: (context, ticket, reload) {
            final id = ticket['id']?.toString();
            if (id == null) return const [];
            return [
              PermissionGate(
                permission: 'support.manage',
                child: IconButton(
                  tooltip: 'Reply',
                  icon: const Icon(Icons.reply_outlined),
                  onPressed: () => _replyToTicket(context, id, reload),
                ),
              ),
              PermissionGate(
                permission: 'support.manage',
                child: IconButton(
                  tooltip: 'Change status',
                  icon: const Icon(Icons.sync_alt),
                  onPressed: () => _changeTicketStatus(context, id, reload),
                ),
              ),
            ];
          },
        );
      default:
        return const EmptyState(message: 'Choose a Super Admin section.');
    }
  }

  Future<void> _changeOrganizationStatus(
    BuildContext context,
    String organizationId,
    bool isActive,
    VoidCallback reload,
  ) async {
    final reason = await showConfirmWithReasonDialog(
      context: context,
      title: isActive ? 'Activate organization' : 'Deactivate organization',
      message: 'Provide a reason for this organization status change.',
      confirmLabel: isActive ? 'Activate' : 'Deactivate',
    );
    if (reason == null || !context.mounted) return;
    try {
      await _api.patch('/super-admin/organizations/$organizationId/status', {
        'isActive': isActive,
        'reason': reason,
      });
      reload();
    } catch (error) {
      if (!context.mounted) return;
      _showError(context, error);
    }
  }

  Future<void> _replyToTicket(
    BuildContext context,
    String ticketId,
    VoidCallback reload,
  ) async {
    final body = await _showLongTextDialog(
      context,
      title: 'Reply to support ticket',
      label: 'Reply',
      confirmLabel: 'Send reply',
    );
    if (body == null || !context.mounted) return;
    try {
      await _api.post('/super-admin/support-tickets/$ticketId/messages', {
        'body': body,
      });
      reload();
    } catch (error) {
      if (!context.mounted) return;
      _showError(context, error);
    }
  }

  Future<void> _changeTicketStatus(
    BuildContext context,
    String ticketId,
    VoidCallback reload,
  ) async {
    final update = await _showTicketStatusDialog(context);
    if (update == null || !context.mounted) return;
    try {
      await _api.patch('/super-admin/support-tickets/$ticketId/status', {
        'status': update.status,
        'reason': update.reason,
      });
      reload();
    } catch (error) {
      if (!context.mounted) return;
      _showError(context, error);
    }
  }

  Future<void> _showTicketMessages(
    BuildContext context,
    ApiRecord ticket,
  ) async {
    final messages = ticket['messages'];
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(ticket['subject']?.toString() ?? 'Support ticket'),
        content: SizedBox(
          width: 520,
          child: messages is List && messages.isNotEmpty
              ? ListView(
                  shrinkWrap: true,
                  children: [
                    for (final message in messages.whereType<Map>())
                      ListTile(
                        title: Text(
                          message['creator'] is Map
                              ? (message['creator'] as Map)['name']
                                        ?.toString() ??
                                    'User'
                              : 'User',
                        ),
                        subtitle: Text(message['body']?.toString() ?? ''),
                      ),
                  ],
                )
              : const Text('No messages on this ticket.'),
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

  void _showError(BuildContext context, Object error) {
    final message = error is DioException
        ? _apiErrorMessage(error)
        : friendlyErrorMessage(error);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _SubscriptionsSection extends ConsumerStatefulWidget {
  const _SubscriptionsSection();

  @override
  ConsumerState<_SubscriptionsSection> createState() =>
      _SubscriptionsSectionState();
}

class _SubscriptionsSectionState extends ConsumerState<_SubscriptionsSection> {
  late Future<({List<ApiRecord> organizations, List<ApiRecord> plans})>
  _optionsFuture;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _optionsFuture = _loadOptions();
  }

  Future<({List<ApiRecord> organizations, List<ApiRecord> plans})>
  _loadOptions() async {
    final results = await Future.wait([
      _api.getAllPages('/super-admin/organizations'),
      _api.getAllPages('/super-admin/plans', query: const {'isActive': true}),
    ]);
    return (organizations: results[0], plans: results[1]);
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<({List<ApiRecord> organizations, List<ApiRecord> plans})>(
        future: _optionsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LoadingState(message: 'Loading subscription options…');
          }
          if (snapshot.hasError) {
            return ErrorState(
              message: _apiErrorMessage(snapshot.error!),
              onRetry: () {
                setState(() {
                  _optionsFuture = _loadOptions();
                });
              },
            );
          }

          final options = snapshot.requireData;
          final fields = options.organizations.isEmpty || options.plans.isEmpty
              ? const <ApiField>[]
              : [
                  ApiField(
                    name: 'organizationId',
                    label: 'Organization',
                    type: ApiFieldType.choice,
                    options: [
                      for (final organization in options.organizations)
                        AppDropdownOption<String>(
                          value: organization['id'].toString(),
                          label: organization['name'].toString(),
                        ),
                    ],
                  ),
                  ApiField(
                    name: 'planId',
                    label: 'Plan',
                    type: ApiFieldType.choice,
                    options: [
                      for (final plan in options.plans)
                        AppDropdownOption<String>(
                          value: plan['id'].toString(),
                          label: plan['name'].toString(),
                        ),
                    ],
                  ),
                  const ApiField(
                    name: 'reason',
                    label: 'Reason',
                    type: ApiFieldType.multiline,
                  ),
                ];

          return ApiRecordsSection(
            title: 'Subscriptions',
            path: '/super-admin/subscriptions',
            columns: const [
              (key: 'organization.name', label: 'Organization'),
              (key: 'plan.name', label: 'Plan'),
              (key: 'status', label: 'Status'),
              (key: 'startedAt', label: 'Started'),
              (key: 'endsAt', label: 'Ends'),
            ],
            createPermission: 'subscription.manage',
            createFields: fields,
            emptyMessage: options.organizations.isEmpty || options.plans.isEmpty
                ? 'Add an organization and an active plan before creating a subscription.'
                : 'No subscriptions found.',
            rowActions: (context, subscription, reload) {
              final id = subscription['id']?.toString();
              final status = subscription['status']?.toString();
              if (id == null || (status != 'ACTIVE' && status != 'PAST_DUE')) {
                return const [];
              }
              return [
                PermissionGate(
                  permission: 'subscription.manage',
                  child: IconButton(
                    tooltip: 'Cancel subscription',
                    icon: const Icon(Icons.cancel_outlined),
                    onPressed: () => _cancelSubscription(context, id, reload),
                  ),
                ),
              ];
            },
          );
        },
      );

  Future<void> _cancelSubscription(
    BuildContext context,
    String subscriptionId,
    VoidCallback reload,
  ) async {
    final reason = await showConfirmWithReasonDialog(
      context: context,
      title: 'Cancel subscription',
      message: 'Provide a reason for cancelling this subscription.',
      confirmLabel: 'Cancel subscription',
    );
    if (reason == null || !context.mounted) return;
    try {
      await _api.post('/super-admin/subscriptions/$subscriptionId/cancel', {
        'reason': reason,
      });
      reload();
    } catch (error) {
      if (!context.mounted) return;
      final message = error is DioException
          ? _apiErrorMessage(error)
          : friendlyErrorMessage(error);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

class _TicketStatusUpdate {
  const _TicketStatusUpdate(this.status, this.reason);

  final String status;
  final String reason;
}

Future<_TicketStatusUpdate?> _showTicketStatusDialog(BuildContext context) {
  return showDialog<_TicketStatusUpdate>(
    context: context,
    builder: (context) => const _TicketStatusDialog(),
  );
}

class _TicketStatusDialog extends StatefulWidget {
  const _TicketStatusDialog();

  @override
  State<_TicketStatusDialog> createState() => _TicketStatusDialogState();
}

class _TicketStatusDialogState extends State<_TicketStatusDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reasonController = TextEditingController();
  String _status = 'IN_PROGRESS';

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Change ticket status'),
    content: Form(
      key: _formKey,
      child: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _status,
              decoration: const InputDecoration(labelText: 'Status'),
              items: const [
                DropdownMenuItem(value: 'OPEN', child: Text('Open')),
                DropdownMenuItem(
                  value: 'IN_PROGRESS',
                  child: Text('In progress'),
                ),
                DropdownMenuItem(value: 'RESOLVED', child: Text('Resolved')),
                DropdownMenuItem(value: 'CLOSED', child: Text('Closed')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _status = value);
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _reasonController,
              maxLines: 3,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Reason',
                alignLabelWithHint: true,
              ),
              validator: (value) => (value?.trim().length ?? 0) < 3
                  ? 'Enter a reason of at least 3 characters'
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
          Navigator.pop(
            context,
            _TicketStatusUpdate(_status, _reasonController.text.trim()),
          );
        },
        child: const Text('Save'),
      ),
    ],
  );
}

Future<String?> _showLongTextDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String confirmLabel,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) =>
        _LongTextDialog(title: title, label: label, confirmLabel: confirmLabel),
  );
}

class _LongTextDialog extends StatefulWidget {
  const _LongTextDialog({
    required this.title,
    required this.label,
    required this.confirmLabel,
  });

  final String title;
  final String label;
  final String confirmLabel;

  @override
  State<_LongTextDialog> createState() => _LongTextDialogState();
}

class _LongTextDialogState extends State<_LongTextDialog> {
  final _formKey = GlobalKey<FormState>();
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: _formKey,
      child: SizedBox(
        width: 480,
        child: TextFormField(
          controller: _controller,
          maxLines: 6,
          maxLength: 10000,
          decoration: InputDecoration(
            labelText: widget.label,
            alignLabelWithHint: true,
          ),
          validator: (value) => value == null || value.trim().isEmpty
              ? '${widget.label} is required'
              : null,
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
          Navigator.pop(context, _controller.text.trim());
        },
        child: Text(widget.confirmLabel),
      ),
    ],
  );
}

String _apiErrorMessage(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map && data['message'] is String) {
      return data['message'] as String;
    }
    if (error.response == null) {
      return 'Could not reach the server. Check your connection.';
    }
    return 'Request failed (${error.response?.statusCode ?? 'unknown status'}).';
  }
  return friendlyErrorMessage(error);
}
