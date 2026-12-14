import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/network/dio_provider.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';

class TenantProfileScreen extends ConsumerStatefulWidget {
  const TenantProfileScreen({required this.tenantId, super.key});

  final String tenantId;

  @override
  ConsumerState<TenantProfileScreen> createState() =>
      _TenantProfileScreenState();
}

class _TenantProfileScreenState extends ConsumerState<TenantProfileScreen> {
  late Future<_ProfileData> _profileFuture;
  bool _sendingReminder = false;
  bool _updatingCommunicationPreferences = false;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _profileFuture = _loadProfile();
  }

  Future<_ProfileData> _loadProfile() async {
    final session = ref.read(authControllerProvider).session;
    if (session == null) {
      throw StateError('A signed-in session is required to load this profile.');
    }

    final resident = await _api.getRecord('/tenants/${widget.tenantId}');
    final propertyId = resident['propertyId']?.toString();
    if (propertyId == null || propertyId.isEmpty) {
      throw const FormatException('This tenant has no assigned property.');
    }

    final propertyScope = <String, Object?>{'propertyId': propertyId};
    final canReadAllocations = session.can(
      'allocation.read',
      propertyId: propertyId,
    );
    final canReadInvoices =
        session.can('invoice.summary.read', propertyId: propertyId) ||
        session.can('invoice.manage', propertyId: propertyId);
    final canReadPayments =
        session.can('payment.read', propertyId: propertyId) && canReadInvoices;
    final canUpdatePreferences = session.can(
      'tenant.update',
      propertyId: propertyId,
    );
    final canReadNotifications = session.can(
      'notifications.view',
      propertyId: propertyId,
    );
    final results = await Future.wait<Object>([
      _api.getAllPages('/properties'),
      if (canReadAllocations)
        _api.getAllPages('/allocations', query: propertyScope)
      else
        Future<List<ApiRecord>>.value(const []),
      if (canReadInvoices)
        _api.getAllPages('/invoices', query: propertyScope)
      else
        Future<List<ApiRecord>>.value(const []),
      if (canReadPayments)
        _api.getAllPages('/payments', query: propertyScope)
      else
        Future<List<ApiRecord>>.value(const []),
      if (canReadNotifications)
        _api.getPage(
          '/notifications',
          limit: 10,
          query: {'tenantId': widget.tenantId, ...propertyScope},
        )
      else
        Future<ApiPage>.value(
          const ApiPage(data: [], page: 1, pageSize: 10, total: 0),
        ),
    ]);

    final properties = results[0] as List<ApiRecord>;
    final allocations = results[1] as List<ApiRecord>;
    final invoices = results[2] as List<ApiRecord>;
    final payments = results[3] as List<ApiRecord>;
    final notifications = results[4] as ApiPage;
    return _ProfileData(
      tenant: resident,
      property: properties.firstWhere(
        (property) => property['id']?.toString() == propertyId,
        orElse: () => const <String, dynamic>{},
      ),
      allocations: allocations
          .where(
            (allocation) =>
                _map(allocation['tenant'])?['id']?.toString() ==
                widget.tenantId,
          )
          .toList(growable: false),
      invoices: invoices
          .where(
            (invoice) => invoice['tenantId']?.toString() == widget.tenantId,
          )
          .toList(growable: false),
      payments: payments,
      canReadInvoices: canReadInvoices,
      canReadPayments: canReadPayments,
      canSendReminder: session.can('invoice.manage', propertyId: propertyId),
      canUpdatePreferences: canUpdatePreferences,
      canReadNotifications: canReadNotifications,
      notifications: notifications.data,
    );
  }

  void _reload() {
    setState(() {
      _profileFuture = _loadProfile();
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_ProfileData>(
    future: _profileFuture,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Scaffold(
          body: ErrorState(
            message: _errorMessage(snapshot.error!),
            onRetry: _reload,
          ),
        );
      }
      if (!snapshot.hasData) {
        return const Scaffold(
          body: LoadingState(message: 'Loading tenant profile...'),
        );
      }
      return _buildProfile(context, snapshot.data!);
    },
  );

  Widget _buildProfile(BuildContext context, _ProfileData data) {
    final tenant = data.tenant;
    final allocation = _latestAllocation(data.allocations);
    final phone = tenant['phone']?.toString() ?? '';
    final email = tenant['email']?.toString() ?? '';
    final active = tenant['isActive'] == true;
    final unpaidInvoices = _unpaidRentInvoices(data.invoices);
    final dueAmount = _amountDue(unpaidInvoices, data);
    final canSendReminder =
        data.canSendReminder &&
        email.trim().isNotEmpty &&
        unpaidInvoices.isNotEmpty;
    final propertyId = tenant['propertyId']?.toString();
    final canReadIdProof =
        propertyId != null &&
        (ref
                .read(authControllerProvider)
                .session
                ?.can('tenant.idproof.read', propertyId: propertyId) ??
            false);
    final width = MediaQuery.sizeOf(context).width;
    final contentWidth = width >= 700 ? 480.0 : width;

    return Scaffold(
      backgroundColor: const Color(0xFFF5F8F7),
      body: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: contentWidth,
            child: Column(
              children: [
                _profileHeader(context, tenant, active, dueAmount),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _destinationTile(
                              icon: Icons.apartment,
                              label: 'Property',
                              onTap: () => _openProperty(context, data),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _destinationTile(
                              icon: Icons.payments_outlined,
                              label: 'Payment',
                              onTap: () => _openPayments(context, data),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _destinationTile(
                              icon: Icons.account_balance_wallet_outlined,
                              label: 'Deposit',
                              onTap: () => _openDeposit(context),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (data.canSendReminder)
                        OutlinedButton(
                          onPressed: canSendReminder && !_sendingReminder
                              ? () => _sendPaymentReminder(
                                  context,
                                  unpaidInvoices.first,
                                )
                              : null,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF3853DE),
                            side: const BorderSide(color: Color(0xFF8DA0F4)),
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          child: Text(
                            _sendingReminder
                                ? 'SENDING REMINDER...'
                                : 'SEND PAYMENT REMINDER',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      if (data.canSendReminder && !canSendReminder) ...[
                        const SizedBox(height: 6),
                        Text(
                          email.trim().isEmpty
                              ? 'No stored email address is available.'
                              : 'There are no unpaid rent invoices to remind about.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFF5B6075),
                            fontSize: 12,
                          ),
                        ),
                      ],
                      if (data.canUpdatePreferences ||
                          data.canReadNotifications) ...[
                        const SizedBox(height: 16),
                        _communicationCard(data),
                      ],
                      const SizedBox(height: 18),
                      _detailsGrid(tenant, allocation, canReadIdProof),
                    ],
                  ),
                ),
                _bottomBar(context, email, phone),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _profileHeader(
    BuildContext context,
    ApiRecord tenant,
    bool active,
    int? duePaise,
  ) {
    final photoUrl = tenant['photoUrl']?.toString();
    final name = _fullName(tenant);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
      decoration: const BoxDecoration(
        color: Color(0xFF4F6CE2),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).maybePop(),
                color: Colors.white,
                icon: const Icon(Icons.arrow_back),
              ),
              const Expanded(
                child: Text(
                  'Profile',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              CircleAvatar(
                radius: 34,
                backgroundColor: Colors.white,
                foregroundImage: photoUrl != null && photoUrl.isNotEmpty
                    ? NetworkImage(photoUrl)
                    : null,
                child: photoUrl == null || photoUrl.isEmpty
                    ? Text(
                        _initials(tenant),
                        style: const TextStyle(
                          color: Color(0xFF4F6CE2),
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Amount due · ${duePaise == null ? 'Unavailable' : _rupees(duePaise)}',
                      style: const TextStyle(color: Color(0xFFE2E8FF)),
                    ),
                    const SizedBox(height: 7),
                    _residentStatus(active),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _residentStatus(bool active) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xFF3853DE),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Text(
        active ? 'Active resident' : 'Moved out',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );

  Widget _destinationTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) => Material(
    color: const Color(0xFF3C5BDE),
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AspectRatio(
        aspectRatio: 1,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 25),
            const SizedBox(height: 8),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _detailsGrid(
    ApiRecord tenant,
    ApiRecord? allocation,
    bool canReadIdProof,
  ) {
    final bed = _map(allocation?['bed']);
    final room = _map(bed?['room']);
    final capacity = room?['capacity']?.toString();
    final startedAt = allocation?['startedAt']?.toString();
    final endedAt = allocation?['endedAt']?.toString();
    final expectedMoveOutDate = allocation?['expectedMoveOutDate']?.toString();
    final rent = _paise(allocation?['rentAmountPaise']);
    final fields = <(String, String)>[
      ('Move-in date', _date(startedAt)),
      ('Move-out date', _date(endedAt)),
      ('Expected move-out', _date(expectedMoveOutDate)),
      (
        'Room and bed',
        allocation == null
            ? 'Not available'
            : 'Room ${room?['name'] ?? '—'} · Bed ${bed?['name'] ?? '—'}',
      ),
      ('Sharing', capacity == null ? 'Not available' : '$capacity-share'),
      ('Monthly rent', rent == null ? 'Not available' : _rupees(rent)),
      ('Deposit held', 'Not available'),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final tileWidth = (constraints.maxWidth - 10) / 2;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final (label, value) in fields)
              SizedBox(
                width: tileWidth,
                height: 88,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x103C3278),
                        blurRadius: 12,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF5B6075),
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          value,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF0C0E1E),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (canReadIdProof && tenant['hasGovernmentIdDocument'] == true)
              SizedBox(
                width: tileWidth,
                height: 88,
                child: OutlinedButton.icon(
                  onPressed: () => _openIdProof(context),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Open ID Proof'),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _openIdProof(BuildContext context) async {
    try {
      final response = await _api.post(
        '/tenants/${widget.tenantId}/id-proof/open',
        const {},
      );
      final url = response['url']?.toString();
      if (url == null || !context.mounted) return;
      final uri = Uri.tryParse(url);
      if (uri == null || uri.scheme != 'https') {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('The ID proof link is invalid.')),
          );
        }
        return;
      }
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyErrorMessage(error))));
    }
  }

  Widget _bottomBar(BuildContext context, String email, String phone) =>
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
        decoration: const BoxDecoration(
          color: Colors.white,
          boxShadow: [BoxShadow(color: Color(0x160C0E1E), blurRadius: 12)],
        ),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: email.trim().isEmpty
                    ? null
                    : () => _launchContact(
                        context,
                        Uri(scheme: 'mailto', path: email.trim()),
                      ),
                icon: const Icon(Icons.email_outlined),
                label: const Text('SEND EMAIL'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF1B2645),
                  side: const BorderSide(color: Color(0xFFE6E8F2)),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: phone.trim().isEmpty
                    ? null
                    : () => _launchContact(
                        context,
                        Uri(scheme: 'tel', path: phone.trim()),
                      ),
                icon: const Icon(Icons.call_outlined),
                label: const Text('START CALL'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF1B2645),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
              ),
            ),
          ],
        ),
      );

  Future<void> _launchContact(BuildContext context, Uri uri) async {
    final launched = await launchUrl(uri);
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the contact app.')),
      );
    }
  }

  Future<void> _sendPaymentReminder(
    BuildContext context,
    ApiRecord invoice,
  ) async {
    if (_sendingReminder) return;
    setState(() {
      _sendingReminder = true;
    });
    try {
      await _api.post('/tenants/${widget.tenantId}/payment-reminder', {
        'invoiceId': invoice['id'].toString(),
      });
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Payment reminder sent.')));
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyErrorMessage(error))));
    } finally {
      if (mounted) {
        setState(() {
          _sendingReminder = false;
        });
      }
    }
  }

  Widget _communicationCard(_ProfileData data) => Card(
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Communication', style: Theme.of(context).textTheme.titleMedium),
          if (data.canUpdatePreferences)
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Email opt-out'),
              subtitle: const Text(
                'When enabled, this tenant will not receive automated email.',
              ),
              value: data.tenant['emailOptedOutAt'] != null,
              onChanged: _updatingCommunicationPreferences
                  ? null
                  : (value) => _updateEmailOptOut(value),
            ),
          if (data.canUpdatePreferences) ...[
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('WhatsApp notifications consent'),
              subtitle: const Text(
                'Only turn this on if the resident agreed to receive WhatsApp messages',
              ),
              value: data.tenant['whatsappConsentAt'] != null,
              onChanged: _updatingCommunicationPreferences
                  ? null
                  : (value) => _updateWhatsAppConsent(value),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Consent date: ${data.tenant['whatsappConsentAt'] == null ? 'No consent recorded' : _displayNotificationTime(data.tenant['whatsappConsentAt'])} · Source: ${data.tenant['whatsappConsentSource'] == null ? '—' : _displayNotificationType(data.tenant['whatsappConsentSource'])}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
          if (data.canReadNotifications) ...[
            const Divider(),
            const Text(
              'Recent notification statuses',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            if (data.notifications.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('No notifications recorded for this tenant.'),
              )
            else
              for (final notification in data.notifications.take(5))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_displayNotificationType(notification['type'])),
                  subtitle: Text(
                    _displayNotificationTime(notification['createdAt']),
                  ),
                  trailing: AppStatusChip(
                    status: notification['status']?.toString() ?? 'UNKNOWN',
                    label: _displayNotificationType(notification['status']),
                  ),
                ),
          ],
        ],
      ),
    ),
  );

  Future<void> _updateEmailOptOut(bool optedOut) async {
    setState(() => _updatingCommunicationPreferences = true);
    try {
      await _api.patch(
        '/tenants/${widget.tenantId}/communication-preferences',
        {'emailOptOut': optedOut},
      );
      if (!mounted) return;
      _reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_errorMessage(error))));
      }
    } finally {
      if (mounted) {
        setState(() => _updatingCommunicationPreferences = false);
      }
    }
  }

  Future<void> _updateWhatsAppConsent(bool consent) async {
    setState(() => _updatingCommunicationPreferences = true);
    try {
      await _api.patch(
        '/tenants/${widget.tenantId}/communication-preferences',
        {'whatsappConsent': consent},
      );
      if (!mounted) return;
      _reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_errorMessage(error))));
      }
    } finally {
      if (mounted) {
        setState(() => _updatingCommunicationPreferences = false);
      }
    }
  }

  static String _displayNotificationType(Object? value) {
    final text = value?.toString() ?? 'Notification';
    return text
        .split('_')
        .map(
          (part) => part.isEmpty
              ? part
              : '${part[0]}${part.substring(1).toLowerCase()}',
        )
        .join(' ');
  }

  static String _displayNotificationTime(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return 'Time unavailable';
    final local = date.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/'
        '${local.month.toString().padLeft(2, '0')}/${local.year} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  void _openProperty(BuildContext context, _ProfileData data) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _TenantDestinationScreen(
          title: 'Property',
          records: data.property.isEmpty ? const [] : [data.property],
          fields: const ['name', 'address', 'type'],
          emptyMessage: 'Property details are unavailable.',
        ),
      ),
    );
  }

  void _openPayments(BuildContext context, _ProfileData data) {
    if (!data.canReadPayments) {
      _showMessage(context, 'You do not have permission to read payments.');
      return;
    }
    final invoices = data.invoices
        .map((item) => item['id']?.toString())
        .toSet();
    final payments = data.payments
        .where((payment) => invoices.contains(payment['invoiceId']?.toString()))
        .toList(growable: false);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _TenantDestinationScreen(
          title: 'Payments',
          records: payments,
          fields: const ['invoice.number', 'amountPaise', 'status', 'paidAt'],
          emptyMessage: data.canReadInvoices
              ? 'No payments are recorded for this tenant.'
              : 'Invoice access is required to filter payments to this tenant.',
        ),
      ),
    );
  }

  void _openDeposit(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _TenantDestinationScreen(
          title: 'Deposit',
          records: const [],
          fields: const [],
          emptyMessage: 'Deposit settlement history and the remaining held balance are not available from the current API.',
        ),
      ),
    );
  }

  void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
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

class _TenantDestinationScreen extends StatelessWidget {
  const _TenantDestinationScreen({
    required this.title,
    required this.records,
    required this.fields,
    required this.emptyMessage,
  });

  final String title;
  final List<ApiRecord> records;
  final List<String> fields;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: records.isEmpty
        ? EmptyState(message: emptyMessage)
        : ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: records.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final record = records[index];
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final field in fields)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            '${_label(field)}: ${_formatValue(_nestedValue(record, field), field)}',
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
  );
}

class _ProfileData {
  const _ProfileData({
    required this.tenant,
    required this.property,
    required this.allocations,
    required this.invoices,
    required this.payments,
    required this.canReadInvoices,
    required this.canReadPayments,
    required this.canSendReminder,
    required this.canUpdatePreferences,
    required this.canReadNotifications,
    required this.notifications,
  });

  final ApiRecord tenant;
  final ApiRecord property;
  final List<ApiRecord> allocations;
  final List<ApiRecord> invoices;
  final List<ApiRecord> payments;
  final bool canReadInvoices;
  final bool canReadPayments;
  final bool canSendReminder;
  final bool canUpdatePreferences;
  final bool canReadNotifications;
  final List<ApiRecord> notifications;
}

ApiRecord? _latestAllocation(List<ApiRecord> allocations) {
  if (allocations.isEmpty) return null;
  final sorted = [...allocations]
    ..sort((first, second) {
      final a = DateTime.tryParse(first['startedAt']?.toString() ?? '');
      final b = DateTime.tryParse(second['startedAt']?.toString() ?? '');
      return (b ?? DateTime(1970)).compareTo(a ?? DateTime(1970));
    });
  return sorted.first;
}

List<ApiRecord> _unpaidRentInvoices(List<ApiRecord> invoices) =>
    invoices
        .where((invoice) {
          return invoice['kind'] == 'RENT' &&
              const {
                'ISSUED',
                'PARTIALLY_PAID',
                'OVERDUE',
              }.contains(invoice['status']);
        })
        .toList(growable: false)
      ..sort((a, b) {
        final first = DateTime.tryParse(a['createdAt']?.toString() ?? '');
        final second = DateTime.tryParse(b['createdAt']?.toString() ?? '');
        return (second ?? DateTime(1970)).compareTo(first ?? DateTime(1970));
      });

int? _amountDue(List<ApiRecord> invoices, _ProfileData data) {
  if (!data.canReadInvoices) return null;
  if (invoices.any((invoice) => invoice['status'] == 'PARTIALLY_PAID') &&
      !data.canReadPayments) {
    return null;
  }
  final paymentsByInvoice = <String, int>{};
  for (final payment in data.payments) {
    if (payment['status'] != 'PAID') continue;
    final invoiceId = payment['invoiceId']?.toString();
    final amount = _paise(payment['amountPaise']);
    if (invoiceId == null || amount == null) continue;
    paymentsByInvoice.update(
      invoiceId,
      (value) => value + amount,
      ifAbsent: () => amount,
    );
  }
  var total = 0;
  for (final invoice in invoices) {
    final amount = _paise(invoice['totalPaise']);
    if (amount == null) return null;
    total += amount - (paymentsByInvoice[invoice['id']?.toString()] ?? 0);
  }
  return total;
}

int? _paise(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

String _rupees(int paise) {
  final rupees = paise.abs() ~/ 100;
  final digits = rupees.toString();
  if (digits.length <= 3) {
    return '₹${paise < 0 ? '-' : ''}$digits';
  }
  final lastThree = digits.substring(digits.length - 3);
  final preceding = digits.substring(0, digits.length - 3);
  final groups = <String>[];
  for (var index = preceding.length; index > 0; index -= 2) {
    final start = index - 2 < 0 ? 0 : index - 2;
    groups.insert(0, preceding.substring(start, index));
  }
  return '₹${paise < 0 ? '-' : ''}${groups.join(',')},$lastThree';
}

String _date(Object? value) {
  final date = DateTime.tryParse(value?.toString() ?? '');
  if (date == null) return 'Not available';
  return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
}

String _fullName(ApiRecord tenant) =>
    '${tenant['firstName'] ?? ''} ${tenant['lastName'] ?? ''}'.trim();

String _initials(ApiRecord tenant) {
  final parts = _fullName(tenant).split(RegExp(r'\s+'));
  return parts
      .where((part) => part.isNotEmpty)
      .take(2)
      .map((part) => part[0].toUpperCase())
      .join();
}

ApiRecord? _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : null;

Object? _nestedValue(ApiRecord record, String path) {
  Object? value = record;
  for (final part in path.split('.')) {
    value = _map(value)?[part];
  }
  return value;
}

String _label(String field) =>
    field.split('.').last.replaceAllMapped(RegExp(r'([A-Z])'), (match) {
      return ' ${match.group(1)}';
    });

String _formatValue(Object? value, String field) {
  if (value == null || value.toString().isEmpty) return 'Not available';
  if (field == 'amountPaise') {
    final amount = _paise(value);
    return amount == null ? 'Not available' : _rupees(amount);
  }
  if (field == 'paidAt') return _date(value);
  return value.toString();
}
