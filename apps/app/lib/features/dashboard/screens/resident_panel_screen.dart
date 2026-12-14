import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/network/dio_provider.dart';
import '../../../shared/widgets/shared_widgets.dart';
import '../../owner_admin/api_records_section.dart';
import '../../owner_admin/complaint_tickets_section.dart';
import '../../owner_admin/owner_admin_api.dart';

class ResidentPanelScreen extends ConsumerStatefulWidget {
  const ResidentPanelScreen({super.key});

  @override
  ConsumerState<ResidentPanelScreen> createState() =>
      _ResidentPanelScreenState();
}

class _ResidentPanelScreenState extends ConsumerState<ResidentPanelScreen> {
  late final Razorpay _razorpay;
  late Future<ApiRecord> _profileFuture;
  int _selectedIndex = 0;
  VoidCallback? _refreshInvoices;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  bool get _supportsCheckout =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _profileFuture = _loadProfile();
    _razorpay = Razorpay()
      ..on(Razorpay.EVENT_PAYMENT_SUCCESS, _onPaymentSuccess)
      ..on(Razorpay.EVENT_PAYMENT_ERROR, _onPaymentError)
      ..on(Razorpay.EVENT_EXTERNAL_WALLET, _onExternalWallet);
  }

  @override
  void dispose() {
    _razorpay.clear();
    super.dispose();
  }

  Future<ApiRecord> _loadProfile() async {
    final response = await ref.read(dioProvider).get<dynamic>('/tenants/me');
    final data = response.data;
    if (data is Map) return Map<String, dynamic>.from(data);
    throw const FormatException(
      'The API returned an invalid resident profile.',
    );
  }

  void _reloadProfile() {
    setState(() {
      _profileFuture = _loadProfile();
    });
  }

  @override
  Widget build(BuildContext context) {
    final destinations = const [
      AppNavigationDestination(label: 'Home', icon: Icons.home_outlined),
      AppNavigationDestination(
        label: 'Invoices',
        icon: Icons.receipt_long_outlined,
      ),
      AppNavigationDestination(label: 'Receipts', icon: Icons.receipt_outlined),
      AppNavigationDestination(
        label: 'Complaints',
        icon: Icons.report_problem_outlined,
      ),
      AppNavigationDestination(label: 'Notices', icon: Icons.campaign_outlined),
    ];

    return ResponsiveScaffold(
      title: 'Resident',
      destinations: destinations,
      selectedIndex: _selectedIndex,
      onDestinationSelected: (index) => setState(() => _selectedIndex = index),
      mobileDestinations: destinations,
      mobileSelectedIndex: _selectedIndex,
      onMobileDestinationSelected: (index) =>
          setState(() => _selectedIndex = index),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _reloadProfile,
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
      body: FutureBuilder<ApiRecord>(
        future: _profileFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LoadingState(message: 'Loading your account…');
          }
          if (snapshot.hasError) {
            return ErrorState(
              message: _errorMessage(snapshot.error!),
              onRetry: _reloadProfile,
            );
          }
          final profile = snapshot.requireData;
          final propertyId = profile['propertyId']?.toString();
          if (propertyId == null || propertyId.isEmpty) {
            return const EmptyState(
              message: 'Your resident profile is not linked to a property.',
              icon: Icons.person_off_outlined,
            );
          }
          return _buildSection(context, profile, propertyId);
        },
      ),
    );
  }

  Widget _buildSection(
    BuildContext context,
    ApiRecord profile,
    String propertyId,
  ) {
    switch (_selectedIndex) {
      case 0:
        return _ResidentHomeSection(profile: profile);
      case 1:
        return _invoiceSection(profile, propertyId);
      case 2:
        return _receiptSection();
      case 3:
        return PermissionGate(
          permission: 'complaint.create',
          propertyId: propertyId,
          fallback: const EmptyState(
            message: 'Your account cannot create complaints for this property.',
          ),
          child: ResidentComplaintsSection(propertyId: propertyId),
        );
      case 4:
        return PermissionGate(
          permission: 'notice.read',
          propertyId: propertyId,
          fallback: const EmptyState(
            message: 'Notices are not available for your account.',
          ),
          child: ApiRecordsSection(
            title: 'Property notices',
            path: '/properties/$propertyId/notices',
            permissionPropertyId: propertyId,
            columns: const [
              (key: 'title', label: 'Notice'),
              (key: 'body', label: 'Details'),
              (key: 'publishedAt', label: 'Published'),
              (key: 'expiresAt', label: 'Expires'),
            ],
            emptyMessage: 'There are no current notices for your property.',
          ),
        );
      default:
        return const EmptyState(message: 'Choose a resident section.');
    }
  }

  Widget _invoiceSection(ApiRecord profile, String propertyId) =>
      ApiRecordsSection(
        title: 'My invoices',
        path: '/invoices',
        permissionPropertyId: propertyId,
        columns: const [
          (key: 'number', label: 'Invoice'),
          (key: 'kind', label: 'Type'),
          (key: 'status', label: 'Status'),
          (key: 'totalPaise', label: 'Total (INR)'),
          (key: 'dueAt', label: 'Due'),
        ],
        emptyMessage: 'You have no invoices.',
        rowActions: (context, invoice, reload) {
          const payableStatuses = {'ISSUED', 'PARTIALLY_PAID', 'OVERDUE'};
          if (!payableStatuses.contains(invoice['status'])) return const [];
          return [
            PermissionGate(
              permission: 'invoice.read',
              propertyId: propertyId,
              child: IconButton(
                tooltip: 'Pay online with Razorpay',
                icon: const Icon(Icons.payment_outlined),
                onPressed: () =>
                    _startCheckout(context, profile, invoice, reload),
              ),
            ),
          ];
        },
      );

  Widget _receiptSection() => ApiRecordsSection(
    title: 'My receipts',
    path: '/receipts',
    columns: const [
      (key: 'number', label: 'Receipt'),
      (key: 'documentType', label: 'Type'),
      (key: 'ledgerEntry.invoice.number', label: 'Invoice'),
      (key: 'ledgerEntry.amountPaise', label: 'Amount (INR)'),
      (key: 'issuedAt', label: 'Issued'),
    ],
    emptyMessage: 'Receipts appear here after payments are verified.',
    onOpenRecord: (receipt) => _showReceipt(context, receipt),
  );

  Future<void> _startCheckout(
    BuildContext context,
    ApiRecord profile,
    ApiRecord invoice,
    VoidCallback reload,
  ) async {
    if (!_supportsCheckout) {
      _showMessage('Razorpay checkout is available on Android and iOS.');
      return;
    }
    final invoiceId = invoice['id']?.toString();
    if (invoiceId == null) {
      _showMessage('This invoice cannot be opened for payment.');
      return;
    }

    try {
      final order = await _api.post('/payments/create', {
        'invoiceId': invoiceId,
        'idempotencyKey':
            'resident-$invoiceId-${DateTime.now().microsecondsSinceEpoch}',
      });
      final keyId = order['keyId']?.toString();
      final orderId = order['razorpayOrderId']?.toString();
      final amount = int.tryParse(order['amountPaise']?.toString() ?? '');
      if (keyId == null || orderId == null || amount == null || amount <= 0) {
        throw const FormatException(
          'The payment service returned an invalid checkout order.',
        );
      }

      _refreshInvoices = reload;
      _razorpay.open({
        'key': keyId,
        'order_id': orderId,
        'amount': amount,
        'currency': order['currency']?.toString() ?? 'INR',
        'name': 'Hostel',
        'description': 'Invoice ${invoice['number'] ?? ''}',
        'prefill': {
          if (profile['email'] != null) 'email': profile['email'],
          if (profile['phone'] != null) 'contact': profile['phone'],
        },
      });
    } catch (error) {
      if (context.mounted) _showMessage(_errorMessage(error));
    }
  }

  void _onPaymentSuccess(PaymentSuccessResponse response) {
    _refreshInvoices?.call();
    _showMessage(
      'Checkout completed. Payment is awaiting server verification.',
    );
  }

  void _onPaymentError(PaymentFailureResponse response) {
    final message = response.message;
    _showMessage(
      message == null || message.isEmpty
          ? 'Razorpay checkout did not complete.'
          : 'Razorpay checkout did not complete: $message',
    );
  }

  void _onExternalWallet(ExternalWalletResponse response) {
    final wallet = response.walletName;
    _showMessage(
      wallet == null || wallet.isEmpty
          ? 'External wallet selected.'
          : 'External wallet selected: $wallet',
    );
  }

  Future<void> _showReceipt(BuildContext context, ApiRecord receipt) async {
    final ledgerEntry = _asRecord(receipt['ledgerEntry']);
    final invoice = _asRecord(ledgerEntry?['invoice']);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Receipt #${receipt['number'] ?? ''}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Type: ${receipt['documentType'] ?? '—'}'),
            Text('Invoice: ${invoice?['number'] ?? '—'}'),
            Text('Amount: ${_formatPaise(ledgerEntry?['amountPaise'])}'),
            Text('Issued: ${_formatDate(receipt['issuedAt'])}'),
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

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _errorMessage(Object error) {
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
}

class _ResidentHomeSection extends StatelessWidget {
  const _ResidentHomeSection({required this.profile});

  final ApiRecord profile;

  @override
  Widget build(BuildContext context) {
    final property = _asRecord(profile['property']);
    final allocation = _asRecord(profile['currentAllocation']);
    final bed = _asRecord(allocation?['bed']);
    final room = _asRecord(bed?['room']);
    final floor = _asRecord(room?['floor']);
    final building = _asRecord(floor?['building']);

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('My profile', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(
                  '${profile['firstName'] ?? ''} ${profile['lastName'] ?? ''}'
                      .trim(),
                ),
                subtitle: const Text('Resident'),
              ),
              if (profile['email'] != null)
                ListTile(
                  leading: const Icon(Icons.email_outlined),
                  title: Text(profile['email'].toString()),
                ),
              if (profile['phone'] != null)
                ListTile(
                  leading: const Icon(Icons.phone_outlined),
                  title: Text(profile['phone'].toString()),
                ),
              ListTile(
                leading: const Icon(Icons.apartment_outlined),
                title: Text(property?['name']?.toString() ?? 'Your property'),
                subtitle: Text(property?['address']?.toString() ?? ''),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text(
          'Current allocation',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        if (allocation == null)
          const EmptyState(message: 'No current allocation was returned.')
        else
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.bed_outlined),
                  title: Text(
                    'Bed ${bed?['name'] ?? '—'} · Room ${room?['name'] ?? '—'}',
                  ),
                  subtitle: Text(
                    [
                      building?['name'],
                      floor?['name'],
                    ].whereType<String>().join(' · '),
                  ),
                  trailing: AppStatusChip(
                    status: allocation['status']?.toString() ?? 'ACTIVE',
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.calendar_today_outlined),
                  title: Text(
                    'Started ${_formatDate(allocation['startedAt'])}',
                  ),
                  subtitle: Text(
                    'Monthly rent ${_formatPaise(allocation['rentAmountPaise'])}',
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

ApiRecord? _asRecord(Object? value) {
  if (value == null) return null;
  if (value is Map) return Map<String, dynamic>.from(value);
  throw const FormatException('The API returned an invalid resident record.');
}

String _formatPaise(Object? value) {
  final paise = BigInt.tryParse(value?.toString() ?? '');
  if (paise == null) return '—';
  final rupees = paise ~/ BigInt.from(100);
  final remainder = (paise % BigInt.from(100)).toString().padLeft(2, '0');
  return 'INR $rupees.$remainder';
}

String _formatDate(Object? value) {
  final date = DateTime.tryParse(value?.toString() ?? '');
  if (date == null) return '—';
  return '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}
