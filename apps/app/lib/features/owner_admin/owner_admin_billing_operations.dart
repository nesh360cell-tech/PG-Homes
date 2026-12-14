import 'dart:math';

import 'package:dio/dio.dart';
import 'package:fl_chart/fl_chart.dart' as fl;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/network/dio_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'api_records_section.dart';
import 'owner_admin_api.dart';

class BillingManagementSection extends ConsumerStatefulWidget {
  const BillingManagementSection({required this.propertyId, super.key});

  final String? propertyId;

  @override
  ConsumerState<BillingManagementSection> createState() =>
      _BillingManagementSectionState();
}

class _BillingManagementSectionState
    extends ConsumerState<BillingManagementSection> {
  static const _pageSize = 5;

  int _tab = 0;
  int _page = 0;
  String _search = '';
  String? _statusFilter;
  final Set<String> _selectedIds = {};
  late Future<_BillingRecords> _recordsFuture;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _recordsFuture = _loadRecords();
  }

  @override
  void didUpdateWidget(covariant BillingManagementSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId) {
      _page = 0;
      _recordsFuture = _loadRecords();
    }
  }

  Future<_BillingRecords> _loadRecords() async {
    final session = ref.read(authControllerProvider).session;
    final query = {'propertyId': widget.propertyId};
    final invoices = await _api.getAllPages(
      '/invoices',
      limit: 20,
      query: query,
    );
    final canReadPayments =
        session?.can('payment.read', propertyId: widget.propertyId) ?? false;
    if (!canReadPayments) {
      return _BillingRecords(invoices: invoices);
    }
    final results = await Future.wait([
      _api.getAllPages('/payments', limit: 20, query: query),
      _api.getAllPages('/refunds', limit: 20, query: query),
    ]);
    return _BillingRecords(
      invoices: invoices,
      payments: results[0],
      refunds: results[1],
    );
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _recordsFuture = _loadRecords();
      _page = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authControllerProvider).session;
    final canReadPayments =
        session?.can('payment.read', propertyId: widget.propertyId) ?? false;
    final canRecord =
        session?.can('payment.record', propertyId: widget.propertyId) ?? false;
    final canRefund =
        session?.can('payment.refund', propertyId: widget.propertyId) ?? false;
    final tabs = [
      'Invoices',
      if (canReadPayments) 'Payments',
      'Overdue',
      'Receipts',
      if (canReadPayments) 'Refunds',
    ];
    if (_tab >= tabs.length) _tab = 0;
    return FutureBuilder<_BillingRecords>(
      future: _recordsFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ErrorState(
            message: _billingError(snapshot.error!),
            onRetry: _reload,
          );
        }
        if (!snapshot.hasData) {
          return const LoadingState(message: 'Loading invoices and payments');
        }
        final records = snapshot.data!;
        final invoices = records.invoices;
        final payments = records.payments;
        final refunds = records.refunds;
        final paidByInvoice = _paidByInvoice(payments, refunds);
        final overdue = invoices
            .where((invoice) => invoice['status'] == 'OVERDUE')
            .toList(growable: false);
        final collected = _collectedAmount(payments, refunds);
        final pending = _invoiceBalanceSum(
          invoices.where(
            (invoice) =>
                const ['ISSUED', 'PARTIALLY_PAID'].contains(invoice['status']),
          ),
          paidByInvoice,
        );
        final overdueAmount = _invoiceBalanceSum(overdue, paidByInvoice);
        final activeRecords = switch (tabs[_tab]) {
          'Invoices' => invoices,
          'Overdue' => overdue,
          'Payments' => payments,
          'Refunds' => refunds,
          _ => _receipts(payments),
        };
        final filtered = _filterRecords(activeRecords, tabs[_tab]);
        final pageCount = max(
          1,
          (filtered.length + _pageSize - 1) ~/ _pageSize,
        );
        if (_page >= pageCount) _page = pageCount - 1;
        final start = _page * _pageSize;
        final visible = filtered.skip(start).take(_pageSize).toList();
        return LayoutBuilder(
          builder: (context, constraints) {
            final mobile = constraints.maxWidth < 700;
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _billingHeader(
                    context,
                    mobile: mobile,
                    canRecord: canRecord,
                    invoices: invoices,
                  ),
                  const SizedBox(height: 16),
                  _billingKpis(
                    context,
                    mobile: mobile,
                    financialValuesAvailable: canReadPayments,
                    totalInvoices: invoices.length,
                    collected: collected,
                    pending: pending,
                    overdue: overdueAmount,
                  ),
                  if (!mobile && canReadPayments) ...[
                    const SizedBox(height: 16),
                    _billingCharts(
                      context,
                      mobile: false,
                      invoices: invoices,
                      payments: payments,
                      refunds: refunds,
                      paidByInvoice: paidByInvoice,
                      collected: collected,
                      pending: pending,
                      overdue: overdueAmount,
                    ),
                  ],
                  const SizedBox(height: 16),
                  _billingControls(
                    context,
                    tabs,
                    invoices.length,
                    overdue.length,
                  ),
                  const SizedBox(height: 10),
                  if (tabs[_tab] == 'Receipts' &&
                      session?.roleKey != 'resident')
                    const SizedBox(
                      height: 190,
                      child: EmptyState(
                        title: 'Receipts are tenant-scoped',
                        message: 'The receipt list endpoint is restricted to resident accounts. Open a payment or invoice receipt from its permitted detail instead.',
                        icon: Icons.receipt_long_outlined,
                      ),
                    )
                  else if (filtered.isEmpty)
                    const SizedBox(
                      height: 190,
                      child: EmptyState(
                        title: 'No matching records',
                        message: 'Try changing your search or filters.',
                        icon: Icons.receipt_long_outlined,
                      ),
                    )
                  else
                    mobile
                        ? _mobileBillingRecords(
                            context,
                            tabs[_tab],
                            visible,
                            canRecord: canRecord,
                            canRefund: canRefund,
                            paidByInvoice: paidByInvoice,
                            payments: payments,
                            reload: _reload,
                          )
                        : _desktopBillingRecords(
                            context,
                            tabs[_tab],
                            visible,
                            canRecord: canRecord,
                            canRefund: canRefund,
                            paidByInvoice: paidByInvoice,
                            payments: payments,
                            reload: _reload,
                          ),
                  const SizedBox(height: 8),
                  if (filtered.isNotEmpty)
                    _billingPagination(
                      filtered.length,
                      start,
                      visible.length,
                      pageCount,
                      tabs[_tab],
                    ),
                  const SizedBox(height: 12),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _billingHeader(
    BuildContext context, {
    required bool mobile,
    required bool canRecord,
    required List<ApiRecord> invoices,
  }) {
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        PermissionGate(
          permission: 'invoice.manage',
          propertyId: widget.propertyId,
          child: FilledButton.icon(
            onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Manual invoice creation is not available in the API. Invoices are issued by rent-cycle and allocation workflows.',
                ),
              ),
            ),
            icon: const Icon(Icons.add),
            label: const Text('Create Invoice'),
          ),
        ),
        if (canRecord)
          OutlinedButton.icon(
            onPressed: invoices.any((invoice) => _isOpen(invoice['status']))
                ? () => _recordPaymentFromHeader(context, invoices)
                : null,
            icon: const Icon(Icons.credit_card),
            label: const Text('Record Payment'),
          ),
        OutlinedButton.icon(
          onPressed: () => _exportCurrentTab(context),
          icon: const Icon(Icons.download_outlined),
          label: const Text('Export'),
        ),
        IconButton(
          tooltip: 'Refresh billing records',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeader(
          title: 'Invoices & Payments',
          subtitle: 'Create invoices, track collections and manage payments.',
        ),
        const SizedBox(height: 12),
        if (mobile)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: double.infinity,
                child: PermissionGate(
                  permission: 'invoice.manage',
                  propertyId: widget.propertyId,
                  child: FilledButton.icon(
                    onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Manual invoice creation is not available in the API. Invoices are issued by rent-cycle and allocation workflows.',
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.add),
                    label: const Text('Create Invoice'),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (canRecord)
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed:
                            invoices.any(
                              (invoice) => _isOpen(invoice['status']),
                            )
                            ? () => _recordPaymentFromHeader(context, invoices)
                            : null,
                        icon: const Icon(Icons.credit_card),
                        label: const Text('Record Payment'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                      ),
                    ),
                  if (canRecord) const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _exportCurrentTab(context),
                      icon: const Icon(Icons.download_outlined),
                      label: const Text('Export'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  tooltip: 'Refresh billing records',
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh),
                ),
              ),
            ],
          )
        else
          Align(alignment: Alignment.centerRight, child: actions),
      ],
    );
  }

  Widget _billingKpis(
    BuildContext context, {
    required bool mobile,
    required bool financialValuesAvailable,
    required int totalInvoices,
    required int collected,
    required int pending,
    required int overdue,
  }) {
    final cards = [
      (
        'Total Invoices',
        '$totalInvoices',
        Icons.receipt_long,
        AppColors.kpiPurple,
        AppColors.kpiPurpleIcon,
      ),
      (
        'Collected',
        financialValuesAvailable ? _money(collected) : '—',
        Icons.check_circle_outline,
        AppColors.kpiGreen,
        AppColors.kpiGreenIcon,
      ),
      (
        'Pending',
        financialValuesAvailable ? _money(pending) : '—',
        Icons.schedule,
        AppColors.kpiOrange,
        AppColors.kpiOrangeIcon,
      ),
      (
        'Overdue',
        financialValuesAvailable ? _money(overdue) : '—',
        Icons.warning_amber_rounded,
        AppColors.kpiPink,
        AppColors.kpiPinkIcon,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = mobile ? 2 : 4;
        final gap = 10.0;
        final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: 10,
          children: [
            for (final (label, value, icon, tint, iconColor) in cards)
              KpiCard(
                width: width,
                label: label,
                value: value,
                icon: icon,
                tint: tint,
                iconColor: iconColor,
              ),
          ],
        );
      },
    );
  }

  Widget _billingCharts(
    BuildContext context, {
    required bool mobile,
    required List<ApiRecord> invoices,
    required List<ApiRecord> payments,
    required List<ApiRecord> refunds,
    required Map<String, int> paidByInvoice,
    required int collected,
    required int pending,
    required int overdue,
  }) {
    final months = _lastSixMonths();
    final collectedByMonth = <String, int>{
      for (final month in months) month.key: 0,
    };
    final pendingByMonth = <String, int>{
      for (final month in months) month.key: 0,
    };
    for (final payment in payments) {
      if (!const [
        'PAID',
        'PARTIALLY_REFUNDED',
        'REFUNDED',
      ].contains(payment['status'])) {
        continue;
      }
      final key = _monthKey(payment['paidAt']);
      if (key != null && collectedByMonth.containsKey(key)) {
        collectedByMonth[key] =
            collectedByMonth[key]! + _asInt(payment['amountPaise']);
      }
    }
    for (final refund in refunds) {
      if (!const [
        'COMPLETED',
        'PROCESSED',
        'SUCCEEDED',
      ].contains(refund['status'])) {
        continue;
      }
      final key = _monthKey(refund['processedAt'] ?? refund['createdAt']);
      if (key != null && collectedByMonth.containsKey(key)) {
        collectedByMonth[key] = max(
          0,
          collectedByMonth[key]! - _asInt(refund['amountPaise']),
        );
      }
    }
    for (final invoice in invoices) {
      if (!_isOpen(invoice['status'])) continue;
      final key = _monthKey(invoice['dueAt'] ?? invoice['issuedAt']);
      if (key != null && pendingByMonth.containsKey(key)) {
        final id = invoice['id']?.toString() ?? '';
        pendingByMonth[key] =
            pendingByMonth[key]! +
            max(0, _asInt(invoice['totalPaise']) - (paidByInvoice[id] ?? 0));
      }
    }
    final bars = _BillingTrendCard(
      months: months,
      collected: collectedByMonth,
      pending: pendingByMonth,
    );
    final donut = _BillingStatusCard(
      collected: collected,
      pending: max(0, pending - overdue),
      overdue: overdue,
    );
    if (mobile) {
      return Column(children: [bars, const SizedBox(height: 12), donut]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: bars),
        const SizedBox(width: 12),
        Expanded(child: donut),
      ],
    );
  }

  Widget _billingControls(
    BuildContext context,
    List<String> tabs,
    int invoiceCount,
    int overdueCount,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var index = 0; index < tabs.length; index++) ...[
                if (index > 0) const SizedBox(width: 6),
                ChoiceChip(
                  label: Text(switch (tabs[index]) {
                    'Invoices' => 'Invoices ($invoiceCount)',
                    'Overdue' => 'Overdue ($overdueCount)',
                    _ => tabs[index],
                  }),
                  selected: _tab == index,
                  onSelected: (_) => setState(() {
                    _tab = index;
                    _page = 0;
                    _statusFilter = null;
                  }),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: AppSearchBar(
                hintText: switch (tabs[_tab]) {
                  'Invoices' ||
                  'Overdue' => 'Search invoice, tenant or room...',
                  'Payments' => 'Search invoice, tenant or payment...',
                  'Refunds' => 'Search invoice, tenant or refund...',
                  _ => 'Search receipts...',
                },
                onChanged: (value) => setState(() {
                  _search = value.trim().toLowerCase();
                  _page = 0;
                }),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'Filter records',
              onPressed: () => AppFilterSheet.show<void>(
                context: context,
                builder: (context) => _BillingFilterSheet(
                  current: _statusFilter,
                  onSelected: (value) {
                    setState(() {
                      _statusFilter = value;
                      _page = 0;
                    });
                    Navigator.pop(context);
                  },
                ),
              ),
              icon: const Icon(Icons.tune),
            ),
          ],
        ),
      ],
    );
  }

  List<ApiRecord> _filterRecords(List<ApiRecord> records, String tab) {
    return records
        .where((record) {
          if (_statusFilter != null &&
              record['status']?.toString().toUpperCase() != _statusFilter) {
            return false;
          }
          if (_search.isEmpty) return true;
          final haystack = switch (tab) {
            'Payments' => [
              record['id'],
              record['invoice']?['number'],
              _tenantName(record['invoice']?['tenant']),
              record['provider'],
              record['status'],
            ],
            'Refunds' => [
              record['id'],
              record['payment']?['invoice']?['number'],
              _tenantName(record['payment']?['invoice']?['tenant']),
              record['reason'],
              record['status'],
            ],
            'Receipts' => [
              record['number'],
              record['documentType'],
              record['invoiceNumber'],
              record['paymentId'],
            ],
            _ => [
              record['number'],
              _tenantName(record['tenant']),
              record['allocation']?['bed']?['room']?['name'],
              record['status'],
            ],
          };
          return haystack.any(
            (value) =>
                value?.toString().toLowerCase().contains(_search) ?? false,
          );
        })
        .toList(growable: false);
  }

  Widget _mobileBillingRecords(
    BuildContext context,
    String tab,
    List<ApiRecord> records, {
    required bool canRecord,
    required bool canRefund,
    required Map<String, int> paidByInvoice,
    required List<ApiRecord> payments,
    required VoidCallback reload,
  }) => ListView.separated(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    padding: const EdgeInsets.only(bottom: 8),
    itemCount: records.length,
    separatorBuilder: (_, _) => const SizedBox(height: 8),
    itemBuilder: (context, index) => _billingCard(
      context,
      tab,
      records[index],
      canRecord: canRecord,
      canRefund: canRefund,
      paidByInvoice: paidByInvoice,
      payments: payments,
      reload: reload,
    ),
  );

  Widget _billingCard(
    BuildContext context,
    String tab,
    ApiRecord record, {
    required bool canRecord,
    required bool canRefund,
    required Map<String, int> paidByInvoice,
    required List<ApiRecord> payments,
    required VoidCallback reload,
  }) {
    if (tab == 'Payments') {
      return _BillingRecordCard(
        title: record['invoice']?['number']?.toString() ?? 'Payment',
        subtitle: _tenantName(record['invoice']?['tenant']),
        amount: _money(_asInt(record['amountPaise'])),
        status: _statusLabel(record['status']?.toString() ?? 'Unknown'),
        detail:
            '${record['provider'] ?? 'Payment'} · ${_formatDate(record['paidAt'] ?? record['recordedAt'])}',
        onOpen: () => _showPaymentDetail(context, record),
        action:
            canRefund &&
                const ['PAID', 'PARTIALLY_REFUNDED'].contains(record['status'])
            ? IconButton(
                tooltip: 'Request refund',
                onPressed: () => _requestRefund(context, record, reload),
                icon: const Icon(Icons.currency_exchange),
              )
            : null,
      );
    }
    if (tab == 'Refunds') {
      return _BillingRecordCard(
        title: record['payment']?['invoice']?['number']?.toString() ?? 'Refund',
        subtitle: _tenantName(record['payment']?['invoice']?['tenant']),
        amount: _money(_asInt(record['amountPaise'])),
        status: _statusLabel(record['status']?.toString() ?? 'Unknown'),
        detail: record['reason']?.toString() ?? 'Refund request',
        onOpen: () => _showPaymentDetail(context, record),
        action:
            record['status'] == 'PENDING' &&
                record['method'] != 'RAZORPAY' &&
                canRefund
            ? IconButton(
                tooltip: 'Complete manual refund',
                onPressed: () => _completeRefund(context, record, reload),
                icon: const Icon(Icons.check_circle_outline),
              )
            : null,
      );
    }
    if (tab == 'Receipts') {
      return _BillingRecordCard(
        title: record['number']?.toString() ?? 'Receipt',
        subtitle: record['invoiceNumber']?.toString() ?? 'Payment receipt',
        amount: _money(_asInt(record['amountPaise'])),
        status: record['documentType']?.toString() ?? 'Receipt',
        detail: _formatDate(record['issuedAt']),
        onOpen: () => _openReceipt(context, record),
        action: IconButton(
          tooltip: 'View receipt',
          onPressed: () => _openReceipt(context, record),
          icon: const Icon(Icons.receipt_long_outlined),
        ),
      );
    }
    final id = record['id']?.toString() ?? '';
    final property =
        record['allocation']?['bed']?['room']?['floor']?['building']?['property']?['name'];
    final room = record['allocation']?['bed']?['room']?['name'];
    final detail = [
      ?property,
      if (room != null) 'Room $room',
      'Due ${_formatDate(record['dueAt'])}',
    ].join(' · ');
    final invoicePayments = payments.where(
      (payment) => payment['invoiceId']?.toString() == id,
    );
    final receipt = _receiptFromPayments(invoicePayments);
    return _BillingRecordCard(
      title: record['number']?.toString() ?? 'Invoice',
      subtitle: _tenantName(record['tenant']),
      amount: _money(_asInt(record['totalPaise'])),
      status: _statusLabel(record['status']?.toString() ?? 'Unknown'),
      detail: detail,
      onOpen: () => _showInvoiceDetail(context, record),
      action: Wrap(
        spacing: 0,
        children: [
          IconButton(
            tooltip: 'View invoice',
            onPressed: () => _showInvoiceDetail(context, record),
            icon: const Icon(Icons.visibility_outlined),
          ),
          if (receipt != null)
            IconButton(
              tooltip: 'View receipt',
              onPressed: () => _openReceipt(context, receipt),
              icon: const Icon(Icons.download_outlined),
            ),
          if (canRecord && _isOpen(record['status']))
            IconButton(
              tooltip: 'Record payment',
              onPressed: () => _recordPayment(context, record, reload),
              icon: const Icon(Icons.add_card),
            ),
        ],
      ),
    );
  }

  Widget _desktopBillingRecords(
    BuildContext context,
    String tab,
    List<ApiRecord> records, {
    required bool canRecord,
    required bool canRefund,
    required Map<String, int> paidByInvoice,
    required List<ApiRecord> payments,
    required VoidCallback reload,
  }) {
    final headers = switch (tab) {
      'Payments' => const [
        'Payment',
        'Invoice',
        'Tenant',
        'Amount',
        'Date',
        'Status',
        'Actions',
      ],
      'Refunds' => const [
        'Invoice',
        'Tenant',
        'Amount',
        'Reason',
        'Status',
        'Actions',
      ],
      'Receipts' => const [
        'Receipt',
        'Invoice',
        'Amount',
        'Type',
        'Date',
        'Actions',
      ],
      _ => const [
        ' ',
        'Invoice No.',
        'Tenant',
        'Property',
        'Room',
        'Amount',
        'Due Date',
        'Status',
        'Actions',
      ],
    };
    final rows = <DataRow>[];
    for (var index = 0; index < records.length; index++) {
      final record = records[index];
      if (tab == 'Payments') {
        rows.add(
          DataRow(
            cells: [
              DataCell(Text(_shortId(record['id']))),
              DataCell(Text(record['invoice']?['number']?.toString() ?? '—')),
              DataCell(Text(_tenantName(record['invoice']?['tenant']))),
              DataCell(Text(_money(_asInt(record['amountPaise'])))),
              DataCell(
                Text(_formatDate(record['paidAt'] ?? record['recordedAt'])),
              ),
              DataCell(
                AppStatusChip(
                  status: _statusLabel(
                    record['status']?.toString() ?? 'Unknown',
                  ),
                ),
              ),
              DataCell(_paymentAction(context, record, canRefund, reload)),
            ],
          ),
        );
      } else if (tab == 'Refunds') {
        rows.add(
          DataRow(
            cells: [
              DataCell(
                Text(
                  record['payment']?['invoice']?['number']?.toString() ?? '—',
                ),
              ),
              DataCell(
                Text(_tenantName(record['payment']?['invoice']?['tenant'])),
              ),
              DataCell(Text(_money(_asInt(record['amountPaise'])))),
              DataCell(Text(record['reason']?.toString() ?? '—')),
              DataCell(
                AppStatusChip(
                  status: record['status']?.toString() ?? 'Unknown',
                ),
              ),
              DataCell(_refundAction(context, record, canRefund, reload)),
            ],
          ),
        );
      } else if (tab == 'Receipts') {
        rows.add(
          DataRow(
            cells: [
              DataCell(Text(record['number']?.toString() ?? '—')),
              DataCell(Text(record['invoiceNumber']?.toString() ?? '—')),
              DataCell(Text(_money(_asInt(record['amountPaise'])))),
              DataCell(Text(record['documentType']?.toString() ?? 'Receipt')),
              DataCell(Text(_formatDate(record['issuedAt']))),
              DataCell(
                IconButton(
                  tooltip: 'View receipt',
                  onPressed: () => _openReceipt(context, record),
                  icon: const Icon(Icons.download_outlined),
                ),
              ),
            ],
          ),
        );
      } else {
        final id = record['id']?.toString() ?? '';
        final allocation = record['allocation'];
        final room = allocation?['bed']?['room'];
        final property = room?['floor']?['building']?['property']?['name'];
        final receipt = _receiptFromPayments(
          payments.where((payment) => payment['invoiceId']?.toString() == id),
        );
        rows.add(
          DataRow(
            cells: [
              DataCell(
                Checkbox(
                  value: _selectedIds.contains(id),
                  onChanged: (selected) => setState(() {
                    if (selected == true) {
                      _selectedIds.add(id);
                    } else {
                      _selectedIds.remove(id);
                    }
                  }),
                ),
              ),
              DataCell(
                ActionChip(
                  label: Text(record['number']?.toString() ?? 'Invoice'),
                  onPressed: () => _showInvoiceDetail(context, record),
                ),
              ),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _TenantAvatar(name: _tenantName(record['tenant'])),
                    const SizedBox(width: 8),
                    Text(_tenantName(record['tenant'])),
                  ],
                ),
              ),
              DataCell(Text(property?.toString() ?? '—')),
              DataCell(Text(room?['name']?.toString() ?? '—')),
              DataCell(Text(_money(_asInt(record['totalPaise'])))),
              DataCell(Text(_formatDate(record['dueAt']))),
              DataCell(
                AppStatusChip(
                  status: record['status']?.toString() ?? 'Unknown',
                ),
              ),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'View invoice',
                      onPressed: () => _showInvoiceDetail(context, record),
                      icon: const Icon(Icons.visibility_outlined),
                    ),
                    if (receipt != null)
                      IconButton(
                        tooltip: 'View receipt',
                        onPressed: () => _openReceipt(context, receipt),
                        icon: const Icon(Icons.download_outlined),
                      ),
                    if (canRecord && _isOpen(record['status']))
                      IconButton(
                        tooltip: 'Record payment',
                        onPressed: () =>
                            _recordPayment(context, record, reload),
                        icon: const Icon(Icons.add_card),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      }
    }
    return Card(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: [
            for (final header in headers) DataColumn(label: Text(header)),
          ],
          rows: rows,
        ),
      ),
    );
  }

  Widget _paymentAction(
    BuildContext context,
    ApiRecord payment,
    bool canRefund,
    VoidCallback reload,
  ) {
    final receipt = _receiptFromPayments([payment]);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (receipt != null)
          IconButton(
            tooltip: 'View receipt',
            onPressed: () => _openReceipt(context, receipt),
            icon: const Icon(Icons.download_outlined),
          ),
        if (canRefund &&
            const ['PAID', 'PARTIALLY_REFUNDED'].contains(payment['status']))
          IconButton(
            tooltip: 'Request refund',
            onPressed: () => _requestRefund(context, payment, reload),
            icon: const Icon(Icons.currency_exchange),
          ),
      ],
    );
  }

  Widget _refundAction(
    BuildContext context,
    ApiRecord refund,
    bool canRefund,
    VoidCallback reload,
  ) {
    if (!canRefund ||
        refund['status'] != 'PENDING' ||
        refund['method'] == 'RAZORPAY') {
      return const SizedBox.shrink();
    }
    return IconButton(
      tooltip: 'Complete manual refund',
      onPressed: () => _completeRefund(context, refund, reload),
      icon: const Icon(Icons.check_circle_outline),
    );
  }

  Widget _billingPagination(
    int total,
    int start,
    int count,
    int pageCount,
    String tabName,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            'Showing ${total == 0 ? 0 : start + 1}-${start + count} of $total ${tabName.toLowerCase()}',
          ),
        ),
        IconButton(
          tooltip: 'Previous page',
          onPressed: _page == 0 ? null : () => setState(() => _page--),
          icon: const Icon(Icons.chevron_left),
        ),
        Text('${_page + 1} / $pageCount'),
        IconButton(
          tooltip: 'Next page',
          onPressed: _page + 1 >= pageCount
              ? null
              : () => setState(() => _page++),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    ),
  );

  Future<void> _recordPaymentFromHeader(
    BuildContext context,
    List<ApiRecord> invoices,
  ) async {
    final payable = invoices
        .where((invoice) => _isOpen(invoice['status']))
        .toList();
    final selected = await showDialog<ApiRecord>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Choose invoice'),
        children: [
          for (final invoice in payable)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, invoice),
              child: Text(
                '${invoice['number'] ?? 'Invoice'} · ${_tenantName(invoice['tenant'])}',
              ),
            ),
        ],
      ),
    );
    if (selected == null || !context.mounted) return;
    await _recordPayment(context, selected, _reload);
  }

  Future<void> _recordPayment(
    BuildContext context,
    ApiRecord invoice,
    VoidCallback reload,
  ) async {
    try {
      final id = invoice['id']?.toString();
      if (id == null) return;
      final current = await _api.getRecord('/invoices/$id');
      final balancePaise = _invoiceBalanceFromDetail(current);
      if (balancePaise <= 0) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('This invoice has no outstanding balance.'),
            ),
          );
        }
        return;
      }
      if (!context.mounted) return;
      final payment = await _showManualPaymentDialog(
        context,
        balancePaise: balancePaise,
      );
      if (payment == null || !context.mounted) return;
      await _api.post('/payments/record', {'invoiceId': id, ...payment});
      if (!context.mounted) return;
      reload();
    } catch (error) {
      if (context.mounted) _showActionError(context, error);
    }
  }

  int _invoiceBalanceFromDetail(ApiRecord invoice) {
    final entries = invoice['ledgerEntries'];
    if (entries is! List || invoice['totalPaise'] == null) {
      throw const FormatException(
        'The invoice response did not include balance details.',
      );
    }
    final netPaid = entries.whereType<Map>().fold<int>(0, (total, entry) {
      final amount = _asInt(entry['amountPaise']);
      return total + (entry['direction'] == 'IN' ? amount : -amount);
    });
    return max(0, _asInt(invoice['totalPaise']) - netPaid);
  }

  Future<void> _requestRefund(
    BuildContext context,
    ApiRecord payment,
    VoidCallback reload,
  ) async {
    final refund = await _showRefundDialog(context);
    if (refund == null || !context.mounted) return;
    try {
      await _api.post('/refunds', {
        'paymentId': payment['id'],
        ...refund,
        'idempotencyKey': _idempotencyKey(),
      });
      if (context.mounted) reload();
    } catch (error) {
      if (context.mounted) _showActionError(context, error);
    }
  }

  Future<void> _completeRefund(
    BuildContext context,
    ApiRecord refund,
    VoidCallback reload,
  ) async {
    final completion = await _showManualRefundCompletionDialog(context);
    if (completion == null || !context.mounted) return;
    try {
      await _api.post('/refunds/${refund['id']}/complete', completion);
      if (context.mounted) reload();
    } catch (error) {
      if (context.mounted) _showActionError(context, error);
    }
  }

  Future<void> _showInvoiceDetail(
    BuildContext context,
    ApiRecord invoice,
  ) async {
    final id = invoice['id']?.toString();
    if (id == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => _InvoiceDetailScreen(invoiceId: id),
      ),
    );
  }

  void _showPaymentDetail(BuildContext context, ApiRecord payment) {
    final invoice = payment['invoice'] ?? payment['payment']?['invoice'];
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(invoice?['number']?.toString() ?? 'Payment detail'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Tenant: ${_tenantName(invoice?['tenant'])}'),
            Text('Amount: ${_money(_asInt(payment['amountPaise']))}'),
            Text('Status: ${payment['status'] ?? 'Unknown'}'),
            if (payment['reason'] != null) Text('Reason: ${payment['reason']}'),
            Text('Method: ${payment['provider'] ?? payment['method'] ?? '—'}'),
            Text(
              'Recorded: ${_formatDate(payment['recordedAt'] ?? payment['createdAt'])}',
            ),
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

  void _openReceipt(BuildContext context, ApiRecord receipt) {
    final id = receipt['id']?.toString();
    if (id == null) return;
    showDialog<void>(
      context: context,
      builder: (context) => _ReceiptDetailDialog(receiptId: id),
    );
  }

  Future<void> _exportCurrentTab(BuildContext context) async {
    try {
      final records = await _recordsFuture;
      final tab = _tabName;
      final items = switch (tab) {
        'Payments' => records.payments,
        'Refunds' => records.refunds,
        'Receipts' => _receipts(records.payments),
        'Overdue' =>
          records.invoices
              .where((record) => record['status'] == 'OVERDUE')
              .toList(),
        _ => records.invoices,
      };
      final headers = ['id', 'number', 'status', 'amountPaise', 'date'];
      final csv = [
        headers.join(','),
        for (final record in items)
          [
            record['id'],
            record['number'] ?? record['invoice']?['number'],
            record['status'],
            record['totalPaise'] ?? record['amountPaise'],
            record['dueAt'] ?? record['paidAt'] ?? record['createdAt'],
          ].map(_csvCell).join(','),
      ].join('\n');
      await Clipboard.setData(ClipboardData(text: csv));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${items.length} $tab copied as CSV')),
        );
      }
    } catch (error) {
      if (context.mounted) _showActionError(context, error);
    }
  }

  String get _tabName {
    final canRead =
        ref
            .read(authControllerProvider)
            .session
            ?.can('payment.read', propertyId: widget.propertyId) ??
        false;
    final labels = [
      'Invoices',
      if (canRead) 'Payments',
      'Overdue',
      'Receipts',
      if (canRead) 'Refunds',
    ];
    return labels[_tab.clamp(0, labels.length - 1)];
  }

  List<ApiRecord> _receipts(List<ApiRecord> payments) {
    final result = <ApiRecord>[];
    for (final payment in payments) {
      final entries = payment['ledgerEntries'];
      if (entries is! List) continue;
      for (final entry in entries.whereType<Map>()) {
        final receipt = entry['receipt'];
        if (receipt is Map) {
          result.add({
            ...Map<String, dynamic>.from(receipt),
            'amountPaise': payment['amountPaise'],
            'paymentId': payment['id'],
            'invoiceNumber': payment['invoice']?['number'],
          });
        }
      }
    }
    return result;
  }

  ApiRecord? _receiptFromPayments(Iterable<ApiRecord> payments) {
    for (final payment in payments) {
      final entries = payment['ledgerEntries'];
      if (entries is! List) continue;
      for (final entry in entries.whereType<Map>()) {
        final receipt = entry['receipt'];
        if (receipt is Map) {
          return {
            ...Map<String, dynamic>.from(receipt),
            'amountPaise': payment['amountPaise'],
            'invoiceNumber': payment['invoice']?['number'],
          };
        }
      }
    }
    return null;
  }

  Map<String, int> _paidByInvoice(
    List<ApiRecord> payments,
    List<ApiRecord> refunds,
  ) {
    final totals = <String, int>{};
    for (final payment in payments) {
      if (!const [
        'PAID',
        'PARTIALLY_REFUNDED',
        'REFUNDED',
      ].contains(payment['status'])) {
        continue;
      }
      final id = payment['invoiceId']?.toString();
      if (id != null) {
        totals[id] = (totals[id] ?? 0) + _asInt(payment['amountPaise']);
      }
    }
    final paymentInvoice = {
      for (final payment in payments)
        if (payment['id'] != null)
          payment['id'].toString(): payment['invoiceId']?.toString(),
    };
    for (final refund in refunds) {
      if (!const [
        'COMPLETED',
        'PROCESSED',
        'SUCCEEDED',
      ].contains(refund['status'])) {
        continue;
      }
      final invoiceId = paymentInvoice[refund['paymentId']?.toString()];
      if (invoiceId != null) {
        totals[invoiceId] = max(
          0,
          (totals[invoiceId] ?? 0) - _asInt(refund['amountPaise']),
        );
      }
    }
    return totals;
  }

  int _collectedAmount(List<ApiRecord> payments, List<ApiRecord> refunds) {
    final paid = payments
        .where(
          (payment) => const [
            'PAID',
            'PARTIALLY_REFUNDED',
            'REFUNDED',
          ].contains(payment['status']),
        )
        .fold<int>(0, (sum, payment) => sum + _asInt(payment['amountPaise']));
    final refunded = refunds
        .where(
          (refund) => const [
            'COMPLETED',
            'PROCESSED',
            'SUCCEEDED',
          ].contains(refund['status']),
        )
        .fold<int>(0, (sum, refund) => sum + _asInt(refund['amountPaise']));
    return max(0, paid - refunded);
  }

  int _invoiceBalanceSum(
    Iterable<ApiRecord> invoices,
    Map<String, int> paidByInvoice,
  ) => invoices.fold<int>(0, (sum, invoice) {
    final id = invoice['id']?.toString() ?? '';
    return sum +
        max(0, _asInt(invoice['totalPaise']) - (paidByInvoice[id] ?? 0));
  });

  bool _isOpen(Object? status) =>
      const ['ISSUED', 'PARTIALLY_PAID', 'OVERDUE'].contains(status);

  List<({String key, String label})> _lastSixMonths() {
    final now = DateTime.now();
    return [
      for (var offset = 5; offset >= 0; offset--)
        (
          key:
              '${DateTime(now.year, now.month - offset).year}-${DateTime(now.year, now.month - offset).month.toString().padLeft(2, '0')}',
          label: _monthLabel(DateTime(now.year, now.month - offset).month),
        ),
    ];
  }

  String? _monthKey(Object? value) {
    if (value == null) return null;
    final date = DateTime.tryParse(value.toString());
    if (date == null) return null;
    return '${date.year}-${date.month.toString().padLeft(2, '0')}';
  }
}

class _BillingRecords {
  const _BillingRecords({
    required this.invoices,
    this.payments = const [],
    this.refunds = const [],
  });

  final List<ApiRecord> invoices;
  final List<ApiRecord> payments;
  final List<ApiRecord> refunds;
}

class _BillingTrendCard extends StatelessWidget {
  const _BillingTrendCard({
    required this.months,
    required this.collected,
    required this.pending,
  });

  final List<({String key, String label})> months;
  final Map<String, int> collected;
  final Map<String, int> pending;

  @override
  Widget build(BuildContext context) {
    final highestPaise = months.fold<int>(
      0,
      (current, month) =>
          max(current, max(collected[month.key] ?? 0, pending[month.key] ?? 0)),
    );
    final chartMax = max(100, highestPaise ~/ 100).toDouble() * 1.15;
    return DashboardPanel(
      title: 'Collection Trend',
      child: Column(
        children: [
          SizedBox(
            height: 190,
            child: fl.BarChart(
              fl.BarChartData(
                alignment: fl.BarChartAlignment.spaceAround,
                maxY: chartMax,
                barTouchData: fl.BarTouchData(enabled: false),
                gridData: fl.FlGridData(
                  drawVerticalLine: false,
                  getDrawingHorizontalLine: (_) =>
                      const fl.FlLine(color: AppColors.border),
                ),
                borderData: fl.FlBorderData(show: false),
                titlesData: fl.FlTitlesData(
                  topTitles: const fl.AxisTitles(
                    sideTitles: fl.SideTitles(showTitles: false),
                  ),
                  rightTitles: const fl.AxisTitles(
                    sideTitles: fl.SideTitles(showTitles: false),
                  ),
                  leftTitles: fl.AxisTitles(
                    sideTitles: fl.SideTitles(
                      showTitles: true,
                      reservedSize: 38,
                      getTitlesWidget: (value, _) => Text(
                        _compactRupees(value.round()),
                        style: const TextStyle(
                          color: AppColors.secondaryText,
                          fontSize: 9,
                        ),
                      ),
                    ),
                  ),
                  bottomTitles: fl.AxisTitles(
                    sideTitles: fl.SideTitles(
                      showTitles: true,
                      reservedSize: 24,
                      getTitlesWidget: (value, _) {
                        final index = value.toInt();
                        if (index < 0 || index >= months.length) {
                          return const SizedBox.shrink();
                        }
                        return Text(
                          months[index].label,
                          style: const TextStyle(
                            color: AppColors.secondaryText,
                            fontSize: 9,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                barGroups: [
                  for (var index = 0; index < months.length; index++)
                    fl.BarChartGroupData(
                      x: index,
                      barsSpace: 3,
                      barRods: [
                        fl.BarChartRodData(
                          toY: (collected[months[index].key] ?? 0) / 100.0,
                          color: AppColors.chartPurpleStart,
                          width: 8,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                        ),
                        fl.BarChartRodData(
                          toY: (pending[months[index].key] ?? 0) / 100.0,
                          color: AppColors.chartPink,
                          width: 8,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Wrap(
            spacing: 16,
            children: [
              _ChartLegend(
                color: AppColors.chartPurpleStart,
                label: 'Collected',
              ),
              _ChartLegend(color: AppColors.chartPink, label: 'Pending'),
            ],
          ),
        ],
      ),
    );
  }
}

class _BillingStatusCard extends StatelessWidget {
  const _BillingStatusCard({
    required this.collected,
    required this.pending,
    required this.overdue,
  });

  final int collected;
  final int pending;
  final int overdue;

  @override
  Widget build(BuildContext context) {
    final total = collected + pending + overdue;
    final percent = total == 0 ? 0 : (collected * 100 / total).round();
    final segments = [
      (label: 'Collected', amount: collected, color: AppColors.collected),
      (label: 'Pending', amount: pending, color: AppColors.pending),
      (label: 'Overdue', amount: overdue, color: AppColors.overdue),
    ];
    return DashboardPanel(
      title: 'Payment Status',
      child: Column(
        children: [
          Row(
            children: [
              SizedBox(
                width: 132,
                height: 132,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    fl.PieChart(
                      fl.PieChartData(
                        centerSpaceRadius: 38,
                        sectionsSpace: 2,
                        startDegreeOffset: -90,
                        pieTouchData: fl.PieTouchData(enabled: false),
                        sections: [
                          for (final segment in segments.where(
                            (item) => item.amount > 0,
                          ))
                            fl.PieChartSectionData(
                              value: segment.amount.toDouble(),
                              color: segment.color,
                              radius: 14,
                              showTitle: false,
                            ),
                          if (total == 0)
                            fl.PieChartSectionData(
                              value: 1,
                              color: AppColors.border,
                              radius: 14,
                              showTitle: false,
                            ),
                        ],
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '$percent%',
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const Text(
                          'Collected',
                          style: TextStyle(
                            color: AppColors.secondaryText,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  children: [
                    for (final segment in segments)
                      _BillingLegendRow(
                        segment: segment,
                        percent: total == 0
                            ? 0
                            : (segment.amount * 100 / total).round(),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.kpiPurple,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Total',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Text(
                  _money(total),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BillingLegendRow extends StatelessWidget {
  const _BillingLegendRow({required this.segment, required this.percent});

  final ({String label, int amount, Color color}) segment;
  final int percent;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: segment.color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(segment.label, style: const TextStyle(fontSize: 11)),
        ),
        Text(
          _money(segment.amount),
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 10),
        ),
        const SizedBox(width: 8),
        Text('$percent%', style: const TextStyle(fontSize: 10)),
      ],
    ),
  );
}

class _ChartLegend extends StatelessWidget {
  const _ChartLegend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 5),
      Text(
        label,
        style: const TextStyle(color: AppColors.secondaryText, fontSize: 10),
      ),
    ],
  );
}

class _BillingRecordCard extends StatelessWidget {
  const _BillingRecordCard({
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.status,
    required this.detail,
    required this.onOpen,
    this.action,
  });

  final String title;
  final String subtitle;
  final String amount;
  final String status;
  final String detail;
  final VoidCallback onOpen;
  final Widget? action;

  @override
  Widget build(BuildContext context) => AppCard(
    padding: const EdgeInsets.all(14),
    child: InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(14),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.kpiPurple,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.receipt_long_outlined,
              color: AppColors.kpiPurpleIcon,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.secondaryText,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.secondaryText,
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 3),
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppStatusChip(status: status),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(amount, style: const TextStyle(fontWeight: FontWeight.w700)),
              ?action,
            ],
          ),
          const Icon(Icons.chevron_right, color: AppColors.secondaryText),
        ],
      ),
    ),
  );
}

class _TenantAvatar extends StatelessWidget {
  const _TenantAvatar({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final initials = name
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part.characters.first.toUpperCase())
        .join();
    return CircleAvatar(
      radius: 13,
      backgroundColor: AppColors.kpiPurple,
      child: Text(
        initials.isEmpty ? '?' : initials,
        style: const TextStyle(
          color: AppColors.kpiPurpleIcon,
          fontSize: 9,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _BillingFilterSheet extends StatelessWidget {
  const _BillingFilterSheet({required this.current, required this.onSelected});

  final String? current;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AppSectionTitle(
          title: 'Filter records',
          subtitle: 'Choose a status',
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            for (final status in [
              null,
              'PAID',
              'ISSUED',
              'PARTIALLY_PAID',
              'OVERDUE',
              'PENDING',
              'COMPLETED',
              'FAILED',
            ])
              ChoiceChip(
                label: Text(
                  status == null ? 'All statuses' : _statusLabel(status),
                ),
                selected: current == status,
                onSelected: (_) => onSelected(status),
              ),
          ],
        ),
      ],
    ),
  );
}

class _InvoiceDetailScreen extends ConsumerStatefulWidget {
  const _InvoiceDetailScreen({required this.invoiceId});

  final String invoiceId;

  @override
  ConsumerState<_InvoiceDetailScreen> createState() =>
      _InvoiceDetailScreenState();
}

class _InvoiceDetailScreenState extends ConsumerState<_InvoiceDetailScreen> {
  late Future<_InvoiceDetailData> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_InvoiceDetailData> _load() async {
    final api = OwnerAdminApi(ref.read(dioProvider));
    final invoice = await api.getRecord('/invoices/${widget.invoiceId}');
    final propertyId = _invoicePropertyId(invoice);
    final canReadNotifications =
        ref
            .read(authControllerProvider)
            .session
            ?.can('notifications.view', propertyId: propertyId) ??
        false;
    final notifications = canReadNotifications
        ? await api.getPage(
            '/notifications',
            limit: 20,
            query: {'invoiceId': widget.invoiceId, 'propertyId': ?propertyId},
          )
        : const ApiPage(data: [], page: 1, pageSize: 20, total: 0);
    return _InvoiceDetailData(
      invoice: invoice,
      notifications: notifications.data,
      canReadNotifications: canReadNotifications,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Invoice details')),
    body: SafeArea(
      child: FutureBuilder<_InvoiceDetailData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return ErrorState(message: _billingError(snapshot.error!));
          }
          if (!snapshot.hasData) return const LoadingState();
          final detail = snapshot.data!;
          final invoice = detail.invoice;
          final lines = invoice['lines'] is List
              ? (invoice['lines'] as List).whereType<Map>().toList()
              : const <Map>[];
          final allocation = invoice['allocation'];
          final room = allocation?['bed']?['room'];
          final property = room?['floor']?['building']?['property']?['name'];
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          invoice['number']?.toString() ?? 'Invoice details',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const Divider(height: 28),
                        _detailLine('Tenant', _tenantName(invoice['tenant'])),
                        _detailLine('Property', property?.toString() ?? '—'),
                        _detailLine('Room', room?['name']?.toString() ?? '—'),
                        _detailLine('Type', invoice['kind']?.toString() ?? '—'),
                        _detailLine(
                          'Status',
                          invoice['status']?.toString() ?? '—',
                        ),
                        if (detail.canReadNotifications)
                          _detailLine(
                            'Last reminder',
                            _lastReminder(detail.notifications),
                          ),
                        _detailLine('Due date', _formatDate(invoice['dueAt'])),
                        _detailLine(
                          'Subtotal',
                          _money(_asInt(invoice['subtotalPaise'])),
                        ),
                        _detailLine('Tax', _money(_asInt(invoice['taxPaise']))),
                        _detailLine(
                          'Total',
                          _money(_asInt(invoice['totalPaise'])),
                        ),
                        const SizedBox(height: 12),
                        const AppSectionTitle(title: 'Invoice items'),
                        const SizedBox(height: 8),
                        for (final line in lines)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              line['description']?.toString() ?? 'Line item',
                            ),
                            trailing: Text(_money(_asInt(line['amountPaise']))),
                          ),
                        if (detail.canReadNotifications) ...[
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () => _showNotificationHistory(
                              context,
                              detail.notifications,
                            ),
                            icon: const Icon(Icons.notifications_outlined),
                            label: const Text('Notification history'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );

  void _showNotificationHistory(
    BuildContext context,
    List<ApiRecord> notifications,
  ) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Notification history'),
        content: SizedBox(
          width: 420,
          child: notifications.isEmpty
              ? const Text('No notifications recorded for this invoice.')
              : ListView(
                  shrinkWrap: true,
                  children: [
                    for (final notification in notifications)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          _humanizeNotification(notification['type']),
                        ),
                        subtitle: Text(
                          _formatDateTime(notification['createdAt']),
                        ),
                        trailing: AppStatusChip(
                          status:
                              notification['status']?.toString() ?? 'UNKNOWN',
                          label: _humanizeNotification(notification['status']),
                        ),
                      ),
                  ],
                ),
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
}

class _InvoiceDetailData {
  const _InvoiceDetailData({
    required this.invoice,
    required this.notifications,
    required this.canReadNotifications,
  });

  final ApiRecord invoice;
  final List<ApiRecord> notifications;
  final bool canReadNotifications;
}

String? _invoicePropertyId(ApiRecord invoice) {
  final direct = invoice['propertyId']?.toString();
  if (direct != null && direct.isNotEmpty) return direct;
  final allocation = invoice['allocation'];
  final bed = allocation is Map ? allocation['bed'] : null;
  final room = bed is Map ? bed['room'] : null;
  final floor = room is Map ? room['floor'] : null;
  final building = floor is Map ? floor['building'] : null;
  final property = building is Map ? building['property'] : null;
  return property is Map ? property['id']?.toString() : null;
}

String _lastReminder(List<ApiRecord> notifications) {
  final reminders =
      notifications
          .where((notification) => notification['type'] == 'RENT_REMINDER')
          .toList()
        ..sort((first, second) {
          final a = DateTime.tryParse(first['createdAt']?.toString() ?? '');
          final b = DateTime.tryParse(second['createdAt']?.toString() ?? '');
          return (b ?? DateTime(1970)).compareTo(a ?? DateTime(1970));
        });
  return reminders.isEmpty
      ? '—'
      : _formatDateTime(reminders.first['createdAt']);
}

String _formatDateTime(Object? value) {
  final date = DateTime.tryParse(value?.toString() ?? '');
  if (date == null) return 'Time unavailable';
  return '${_formatDate(date)} ${date.toLocal().hour.toString().padLeft(2, '0')}:'
      '${date.toLocal().minute.toString().padLeft(2, '0')}';
}

String _humanizeNotification(Object? value) {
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

class _ReceiptDetailDialog extends ConsumerStatefulWidget {
  const _ReceiptDetailDialog({required this.receiptId});

  final String receiptId;

  @override
  ConsumerState<_ReceiptDetailDialog> createState() =>
      _ReceiptDetailDialogState();
}

class _ReceiptDetailDialogState extends ConsumerState<_ReceiptDetailDialog> {
  late Future<ApiRecord> _future;

  @override
  void initState() {
    super.initState();
    _future = OwnerAdminApi(ref.read(dioProvider))
        .getRecord('/receipts/${widget.receiptId}');
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Receipt details'),
    content: FutureBuilder<ApiRecord>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return Text(_billingError(snapshot.error!));
        if (!snapshot.hasData) {
          return const SizedBox(
            height: 100,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final receipt = snapshot.data!;
        final entry = receipt['ledgerEntry'];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Receipt #${receipt['number'] ?? '—'}'),
            Text('Invoice: ${entry?['invoice']?['number'] ?? '—'}'),
            Text('Amount: ${_money(_asInt(entry?['amountPaise']))}'),
            Text('Issued: ${_formatDate(receipt['issuedAt'])}'),
          ],
        );
      },
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}

String _tenantName(Object? tenant) {
  if (tenant is! Map) return 'Tenant';
  return [
    tenant['firstName'],
    tenant['lastName'],
  ].where((part) => part != null && part.toString().isNotEmpty).join(' ');
}

double _billingDialogWidth(BuildContext context) =>
    min(440, max(240, MediaQuery.sizeOf(context).width - 96));

int _asInt(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

String _money(int paise) {
  final rupees = paise.abs() ~/ 100;
  final amount = rupees.toString();
  final grouped = amount.length <= 3
      ? amount
      : '${amount.substring(0, amount.length - 3).replaceAllMapped(RegExp(r'\B(?=(\d{2})+(?!\d))'), (match) => ',')},${amount.substring(amount.length - 3)}';
  final fraction = (paise.abs() % 100).toString().padLeft(2, '0');
  return '${paise < 0 ? '-' : ''}₹$grouped.$fraction';
}

String _compactRupees(int rupees) {
  if (rupees >= 10000000) return '₹${(rupees / 10000000).toStringAsFixed(1)}Cr';
  if (rupees >= 100000) return '₹${(rupees / 100000).toStringAsFixed(1)}L';
  if (rupees >= 1000) return '₹${(rupees / 1000).toStringAsFixed(0)}K';
  return '₹$rupees';
}

String _formatDate(Object? value) {
  if (value == null) return '—';
  final date = DateTime.tryParse(value.toString());
  if (date == null) return value.toString();
  return '${date.day.toString().padLeft(2, '0')} ${_monthLabel(date.month)} ${date.year}';
}

String _monthLabel(int month) => const [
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
][month - 1];

String _shortId(Object? value) {
  final id = value?.toString() ?? '';
  return id.length <= 8 ? id : id.substring(0, 8);
}

String _statusLabel(String status) => switch (status) {
  'PARTIALLY_PAID' => 'Partially paid',
  'ISSUED' => 'Pending',
  'COMPLETED' => 'Completed',
  _ => status[0] + status.substring(1).toLowerCase(),
};

String _csvCell(Object? value) {
  final text = value?.toString() ?? '';
  return '"${text.replaceAll('"', '""')}"';
}

String _billingError(Object error) => friendlyErrorMessage(error);

Widget _detailLine(String label, String value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 5),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: 110,
        child: Text(
          label,
          style: const TextStyle(color: AppColors.secondaryText, fontSize: 12),
        ),
      ),
      Expanded(
        child: Text(
          value,
          style: const TextStyle(
            color: AppColors.text,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ],
  ),
);

class OperationsManagementSection extends ConsumerStatefulWidget {
  const OperationsManagementSection({
    required this.propertyId,
    this.includeExpenses = true,
    super.key,
  });

  final String? propertyId;
  final bool includeExpenses;

  @override
  ConsumerState<OperationsManagementSection> createState() =>
      _OperationsManagementSectionState();
}

class _OperationsManagementSectionState
    extends ConsumerState<OperationsManagementSection> {
  int _tab = 0;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  Widget build(BuildContext context) {
    if (widget.propertyId == null) {
      return const EmptyState(
        message: 'Select a property to manage its operations.',
      );
    }
    final propertyPath = '/properties/${widget.propertyId}';
    final tabs = widget.includeExpenses
        ? const ['Complaints', 'Visitors', 'Notices', 'Expenses']
        : const ['Complaints', 'Visitors', 'Notices'];
    final path = switch (_tab) {
      0 => '$propertyPath/complaints',
      1 => '$propertyPath/visitors',
      2 => '$propertyPath/notices',
      _ => '$propertyPath/expenses',
    };
    return Column(
      children: [
        _SectionTabs(
          labels: tabs,
          selectedIndex: _tab,
          onSelected: (index) => setState(() => _tab = index),
        ),
        Expanded(
          child: ApiRecordsSection(
            key: ValueKey(path),
            title: tabs[_tab],
            path: path,
            columns: switch (_tab) {
              0 => const [
                (key: 'subject', label: 'Subject'),
                (key: 'description', label: 'Description'),
                (key: 'status', label: 'Status'),
                (key: 'createdAt', label: 'Created'),
              ],
              1 => const [
                (key: 'name', label: 'Visitor'),
                (key: 'phone', label: 'Phone'),
                (key: 'purpose', label: 'Purpose'),
                (key: 'status', label: 'Status'),
                (key: 'expectedAt', label: 'Expected'),
              ],
              2 => const [
                (key: 'title', label: 'Title'),
                (key: 'publishedAt', label: 'Published at'),
                (key: 'expiresAt', label: 'Expires'),
                (key: 'createdAt', label: 'Created'),
              ],
              _ => const [
                (key: 'description', label: 'Description'),
                (key: 'category', label: 'Category'),
                (key: 'amountPaise', label: 'Amount'),
                (key: 'status', label: 'Status'),
                (key: 'incurredAt', label: 'Incurred'),
              ],
            },
            createPermission: switch (_tab) {
              0 => 'complaint.create',
              1 => 'visitor.manage',
              2 => 'property.manage',
              _ => 'expense.manage',
            },
            editPermission: switch (_tab) {
              0 => 'complaint.manage',
              2 => 'property.manage',
              _ => null,
            },
            permissionPropertyId: widget.propertyId,
            createFields: switch (_tab) {
              0 => const [
                ApiField(name: 'subject', label: 'Subject'),
                ApiField(name: 'description', label: 'Description'),
              ],
              1 => const [
                ApiField(name: 'name', label: 'Visitor name'),
                ApiField(
                  name: 'phone',
                  label: 'Phone',
                  type: ApiFieldType.phone,
                  required: false,
                ),
                ApiField(name: 'purpose', label: 'Purpose', required: false),
                ApiField(
                  name: 'tenantId',
                  label: 'Tenant ID (optional)',
                  required: false,
                ),
                ApiField(
                  name: 'expectedAt',
                  label: 'Expected date/time (ISO 8601)',
                  type: ApiFieldType.date,
                  required: false,
                ),
              ],
              2 => const [
                ApiField(name: 'title', label: 'Title'),
                ApiField(name: 'body', label: 'Notice'),
                ApiField(
                  name: 'expiresAt',
                  label: 'Expires on (YYYY-MM-DD)',
                  type: ApiFieldType.date,
                  required: false,
                ),
                ApiField(
                  name: 'publishNow',
                  label: 'Publish now',
                  type: ApiFieldType.boolean,
                  required: false,
                ),
              ],
              _ => const [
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
            },
            editFields: switch (_tab) {
              0 => const [
                ApiField(
                  name: 'status',
                  label: 'Status',
                  type: ApiFieldType.choice,
                  options: [
                    AppDropdownOption(value: 'OPEN', label: 'Open'),
                    AppDropdownOption(
                      value: 'IN_PROGRESS',
                      label: 'In progress',
                    ),
                    AppDropdownOption(value: 'RESOLVED', label: 'Resolved'),
                    AppDropdownOption(value: 'CLOSED', label: 'Closed'),
                  ],
                ),
              ],
              1 => const [],
              2 => const [
                ApiField(name: 'title', label: 'Title', required: false),
                ApiField(name: 'body', label: 'Notice', required: false),
                ApiField(
                  name: 'expiresAt',
                  label: 'Expires on (YYYY-MM-DD)',
                  type: ApiFieldType.date,
                  required: false,
                ),
              ],
              _ => const [],
            },
            rowActions: switch (_tab) {
              1 => (context, visitor, reload) => [
                PermissionGate(
                  permission: 'visitor.manage',
                  propertyId: widget.propertyId,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: _visitorActions(
                      context,
                      visitor,
                      reload,
                      propertyPath,
                    ),
                  ),
                ),
              ],
              2 => (context, notice, reload) => [
                PermissionGate(
                  permission: 'property.manage',
                  propertyId: widget.propertyId,
                  child: IconButton(
                    tooltip: notice['publishedAt'] == null
                        ? 'Publish notice'
                        : 'Unpublish notice',
                    icon: Icon(
                      notice['publishedAt'] == null
                          ? Icons.publish
                          : Icons.unpublished_outlined,
                    ),
                    onPressed: () async {
                      try {
                        await _api.patch(
                          '$propertyPath/notices/${notice['id']}',
                          {'publishNow': notice['publishedAt'] == null},
                        );
                        if (!context.mounted) return;
                        reload();
                      } catch (error) {
                        if (!context.mounted) return;
                        _showActionError(context, error);
                      }
                    },
                  ),
                ),
              ],
              3 => (context, expense, reload) => [
                PermissionGate(
                  permission: 'expense.manage',
                  propertyId: widget.propertyId,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: _expenseActions(
                      context,
                      expense,
                      reload,
                      propertyPath,
                    ),
                  ),
                ),
              ],
              _ => null,
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _visitorActions(
    BuildContext context,
    ApiRecord visitor,
    VoidCallback reload,
    String propertyPath,
  ) {
    final id = visitor['id'];
    final status = visitor['status'];
    final actions = <(String, String, IconData)>[];
    if (status == 'EXPECTED') {
      actions.add(('check-in', 'Check in visitor', Icons.login));
      actions.add(('cancel', 'Cancel visitor', Icons.cancel_outlined));
    }
    if (status == 'CHECKED_IN') {
      actions.add(('check-out', 'Check out visitor', Icons.logout));
    }
    return [
      for (final (endpoint, label, icon) in actions)
        IconButton(
          tooltip: label,
          icon: Icon(icon),
          onPressed: () async {
            final reason = await showConfirmWithReasonDialog(
              context: context,
              title: label,
              message: 'Confirm this visitor status change.',
            );
            if (reason == null) return;
            if (!context.mounted) return;
            try {
              await _api.post('$propertyPath/visitors/$id/$endpoint', {
                'reason': reason,
              });
              if (!context.mounted) return;
              reload();
            } catch (error) {
              if (!context.mounted) return;
              _showActionError(context, error);
            }
          },
        ),
    ];
  }

  List<Widget> _expenseActions(
    BuildContext context,
    ApiRecord expense,
    VoidCallback reload,
    String propertyPath,
  ) {
    final id = expense['id'];
    final statuses = switch (expense['status']) {
      'DRAFT' => const ['APPROVED', 'CANCELLED'],
      'APPROVED' => const ['PAID', 'CANCELLED'],
      _ => const <String>[],
    };
    return [
      for (final status in statuses)
        IconButton(
          tooltip: 'Mark ${status.toLowerCase()}',
          icon: Icon(
            status == 'CANCELLED' ? Icons.cancel_outlined : Icons.check_circle,
          ),
          onPressed: () async {
            final reason = await showConfirmWithReasonDialog(
              context: context,
              title: 'Update expense',
              message: 'Change this expense to ${status.toLowerCase()}?',
              confirmLabel: 'Continue',
            );
            if (reason == null) return;
            if (!context.mounted) return;
            try {
              await _api.patch('$propertyPath/expenses/$id/status', {
                'status': status,
                'reason': reason,
              });
              if (!context.mounted) return;
              reload();
            } catch (error) {
              if (!context.mounted) return;
              _showActionError(context, error);
            }
          },
        ),
    ];
  }
}

class _SectionTabs extends StatelessWidget {
  const _SectionTabs({
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
    child: Row(
      children: [
        for (var index = 0; index < labels.length; index++) ...[
          if (index > 0) const SizedBox(width: 8),
          ChoiceChip(
            label: Text(labels[index]),
            selected: selectedIndex == index,
            onSelected: (_) => onSelected(index),
          ),
        ],
      ],
    ),
  );
}

Future<Map<String, Object?>?> _showManualPaymentDialog(
  BuildContext context, {
  required int balancePaise,
}) => showDialog<Map<String, Object?>>(
  context: context,
  builder: (context) => _ManualPaymentDialog(balancePaise: balancePaise),
);

class _ManualPaymentDialog extends StatefulWidget {
  const _ManualPaymentDialog({required this.balancePaise});

  final int balancePaise;

  @override
  State<_ManualPaymentDialog> createState() => _ManualPaymentDialogState();
}

class _ManualPaymentDialogState extends State<_ManualPaymentDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reference = TextEditingController();
  final _reason = TextEditingController();
  String _method = 'CASH';

  @override
  void dispose() {
    _reference.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Record manual payment'),
    content: Form(
      key: _formKey,
      child: SizedBox(
        width: _billingDialogWidth(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Outstanding balance: ${_money(widget.balancePaise)}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 12),
            AppDropdownFormField<String>(
              label: 'Method',
              value: _method,
              options: const [
                AppDropdownOption(value: 'CASH', label: 'Cash'),
                AppDropdownOption(value: 'BANK', label: 'Bank transfer'),
              ],
              onChanged: (value) => setState(() => _method = value ?? 'CASH'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _reference,
              decoration: const InputDecoration(labelText: 'Reference number'),
              validator: (value) => (value?.trim().isEmpty ?? true)
                  ? 'Reference number is required'
                  : null,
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
            'method': _method,
            'referenceNumber': _reference.text.trim(),
            'reason': _reason.text.trim(),
          });
        },
        child: const Text('Record payment'),
      ),
    ],
  );
}

Future<Map<String, Object?>?> _showRefundDialog(BuildContext context) =>
    showDialog<Map<String, Object?>>(
      context: context,
      builder: (context) => const _RefundDialog(),
    );

class _RefundDialog extends StatefulWidget {
  const _RefundDialog();

  @override
  State<_RefundDialog> createState() => _RefundDialogState();
}

class _RefundDialogState extends State<_RefundDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reference = TextEditingController();
  final _reason = TextEditingController();
  String _method = 'RAZORPAY';

  @override
  void dispose() {
    _reference.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Request refund'),
    content: Form(
      key: _formKey,
      child: SizedBox(
        width: _billingDialogWidth(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppDropdownFormField<String>(
              label: 'Refund method',
              value: _method,
              options: const [
                AppDropdownOption(value: 'RAZORPAY', label: 'Razorpay'),
                AppDropdownOption(value: 'CASH', label: 'Cash'),
                AppDropdownOption(value: 'BANK', label: 'Bank transfer'),
              ],
              onChanged: (value) =>
                  setState(() => _method = value ?? 'RAZORPAY'),
            ),
            if (_method != 'RAZORPAY') ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _reference,
                decoration: const InputDecoration(
                  labelText: 'Reference number',
                ),
                validator: (value) =>
                    _method != 'RAZORPAY' && (value?.trim().isEmpty ?? true)
                    ? 'Reference number is required'
                    : null,
              ),
            ],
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
            'method': _method,
            if (_method != 'RAZORPAY')
              'referenceNumber': _reference.text.trim(),
            'reason': _reason.text.trim(),
          });
        },
        child: const Text('Request refund'),
      ),
    ],
  );
}

Future<Map<String, Object?>?> _showManualRefundCompletionDialog(
  BuildContext context,
) => showDialog<Map<String, Object?>>(
  context: context,
  builder: (context) => const _ManualRefundCompletionDialog(),
);

class _ManualRefundCompletionDialog extends StatefulWidget {
  const _ManualRefundCompletionDialog();

  @override
  State<_ManualRefundCompletionDialog> createState() =>
      _ManualRefundCompletionDialogState();
}

class _ManualRefundCompletionDialogState
    extends State<_ManualRefundCompletionDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reference = TextEditingController();
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reference.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Complete manual refund'),
    content: Form(
      key: _formKey,
      child: SizedBox(
        width: _billingDialogWidth(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _reference,
              decoration: const InputDecoration(labelText: 'Reference number'),
              validator: (value) => (value?.trim().isEmpty ?? true)
                  ? 'Reference number is required'
                  : null,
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
            'referenceNumber': _reference.text.trim(),
            'reason': _reason.text.trim(),
          });
        },
        child: const Text('Complete refund'),
      ),
    ],
  );
}

String _idempotencyKey() {
  final random = Random.secure();
  final entropy = List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return 'refund-${DateTime.now().microsecondsSinceEpoch}-$entropy';
}

void _showActionError(BuildContext context, Object error) {
  if (!context.mounted) return;
  final message = error is DioException
      ? error.response?.data is Map &&
                (error.response!.data as Map)['message'] is String
            ? (error.response!.data as Map)['message'] as String
            : error.response == null
            ? 'Could not reach the server. Check your connection.'
            : 'Request failed (${error.response?.statusCode ?? 'unknown status'}).'
      : friendlyErrorMessage(error);
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
