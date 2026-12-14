import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/network/dio_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';

class InventoryChangeRequestsSection extends ConsumerStatefulWidget {
  const InventoryChangeRequestsSection({
    this.propertyId,
    this.canReview = false,
    this.onPropertyDeleted,
    super.key,
  });

  final String? propertyId;
  final bool canReview;
  final VoidCallback? onPropertyDeleted;

  @override
  ConsumerState<InventoryChangeRequestsSection> createState() =>
      _InventoryChangeRequestsSectionState();
}

class _InventoryChangeRequestsSectionState
    extends ConsumerState<InventoryChangeRequestsSection> {
  static const _pageSize = 20;

  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  late Future<List<ApiRecord>> _propertiesFuture;
  late Future<ApiPage> _requestsFuture;
  late Future<_RequestSummary> _summaryFuture;
  String? _selectedPropertyId;
  String? _selectedAction;
  String? _selectedStatus;
  DateTimeRange? _dateRange;
  int _page = 1;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  bool get _canReview =>
      widget.canReview &&
      (ref
              .read(authControllerProvider)
              .session
              ?.can('inventory.request.review') ??
          false);

  String? get _fixedPropertyId => widget.canReview ? null : widget.propertyId;

  @override
  void initState() {
    super.initState();
    _selectedPropertyId = widget.propertyId;
    _propertiesFuture = _api.getAllPages('/properties');
    _refreshFutures();
  }

  @override
  void didUpdateWidget(covariant InventoryChangeRequestsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId) {
      _selectedPropertyId = widget.propertyId;
      _page = 1;
      _refreshFutures();
      _propertiesFuture = _api.getAllPages('/properties');
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Map<String, Object?> _query() => {
    if (_selectedPropertyId != null) 'propertyId': _selectedPropertyId,
    if (_selectedAction != null) 'action': _selectedAction,
    if (_selectedStatus != null) 'status': _selectedStatus,
    if (_searchController.text.trim().isNotEmpty)
      'search': _searchController.text.trim(),
    if (_dateRange != null) 'from': _dateString(_dateRange!.start),
    if (_dateRange != null) 'to': _dateString(_dateRange!.end),
  };

  void _refreshFutures() {
    _requestsFuture = _api.getPage(
      '/inventory/change-requests',
      page: _page,
      limit: _pageSize,
      query: _query(),
    );
    _summaryFuture = _loadSummary();
  }

  Future<_RequestSummary> _loadSummary() async {
    final response = await ref
        .read(dioProvider)
        .get<dynamic>(
          '/inventory/change-requests/summary',
          queryParameters: {
            if (_selectedPropertyId != null) 'propertyId': _selectedPropertyId,
          },
        );
    final value = response.data;
    if (value is! Map) {
      throw const FormatException(
        'The API returned an invalid request summary.',
      );
    }
    return _RequestSummary.fromMap(Map<String, dynamic>.from(value));
  }

  void _reload({bool resetPage = false}) {
    if (!mounted) return;
    setState(() {
      if (resetPage) _page = 1;
      _refreshFutures();
    });
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(
      const Duration(milliseconds: 300),
      () => _reload(resetPage: true),
    );
  }

  Future<void> _selectDateRange() async {
    final today = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(today.year - 10),
      lastDate: DateTime(today.year + 2),
      initialDateRange: _dateRange,
    );
    if (range == null || !mounted) return;
    setState(() {
      _dateRange = range;
      _page = 1;
      _refreshFutures();
    });
  }

  Future<void> _createRequest(List<ApiRecord> properties) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => _NewChangeRequestDialog(
        properties: properties,
        initialPropertyId: _selectedPropertyId,
        fixedPropertyId: _fixedPropertyId,
      ),
    );
    if (result == true && mounted) {
      _reload(resetPage: true);
    }
  }

  Future<void> _showDetails(ApiRecord request) {
    final id = request['id']?.toString();
    if (id == null) return Future<void>.value();
    return showDialog<void>(
      context: context,
      builder: (context) => _ChangeRequestDetailDialog(
        requestId: id,
        canReview: _canReview,
        onReview: (detail, approve) async {
          final reviewed = await _review(detail, approve: approve);
          if (reviewed && context.mounted) Navigator.pop(context);
          return reviewed;
        },
      ),
    );
  }

  Future<bool> _review(ApiRecord request, {required bool approve}) async {
    final id = request['id']?.toString();
    if (id == null) return false;
    final reason = await showConfirmWithReasonDialog(
      context: context,
      title: approve
          ? 'Approve inventory request?'
          : 'Reject inventory request?',
      message: approve
          ? 'The proposed change will be applied immediately. Provide a review reason.'
          : 'Enter a reason for rejecting this request.',
      confirmLabel: approve ? 'Approve' : 'Reject',
      reasonLabel: approve ? 'Approval reason' : 'Rejection reason',
    );
    if (reason == null || !mounted) return false;
    try {
      await _api.post(
        '/inventory/change-requests/$id/${approve ? 'approve' : 'reject'}',
        {'reason': reason},
      );
      if (!mounted) return false;
      final deletedProperty =
          approve &&
          request['entityType'] == 'PROPERTY' &&
          request['action'] == 'DELETE';
      if (deletedProperty) {
        widget.onPropertyDeleted?.call();
        if (!mounted) return false;
        setState(() {
          _selectedPropertyId = null;
          _page = 1;
          _propertiesFuture = _api.getAllPages('/properties');
          _refreshFutures();
        });
      } else {
        _reload();
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(approve ? 'Request approved' : 'Request rejected'),
        ),
      );
      return true;
    } catch (error) {
      if (!mounted) return false;
      _showError(error);
      return false;
    }
  }

  void _showError(Object error) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_requestErrorMessage(error))));
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(authControllerProvider);
    return FutureBuilder<List<ApiRecord>>(
      future: _propertiesFuture,
      builder: (context, propertySnapshot) {
        if (propertySnapshot.connectionState != ConnectionState.done) {
          return const LoadingState(message: 'Loading properties...');
        }
        if (propertySnapshot.hasError) {
          return ErrorState(
            message: _requestErrorMessage(propertySnapshot.error!),
            onRetry: () {
              setState(() {
                _propertiesFuture = _api.getAllPages('/properties');
              });
            },
          );
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final mobile = constraints.maxWidth < 700;
            return ListView(
              padding: EdgeInsets.fromLTRB(
                mobile ? 16 : 20,
                20,
                mobile ? 16 : 20,
                24,
              ),
              children: [
                PageHeader(
                  title: 'Inventory Requests',
                  subtitle: 'Review and approve inventory changes, additions or removals.',
                  trailing: PermissionGate(
                    permission: 'inventory.request',
                    child: FilledButton.icon(
                      onPressed: () =>
                          _createRequest(propertySnapshot.requireData),
                      icon: const Icon(Icons.add),
                      label: const Text('New Request'),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                _RequestSummaryCards(
                  future: _summaryFuture,
                  width: constraints.maxWidth - (mobile ? 32 : 40),
                  onRetry: _reload,
                ),
                const SizedBox(height: 20),
                DashboardPanel(
                  title: 'Requests',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _RequestFilters(
                        properties: propertySnapshot.requireData,
                        selectedPropertyId: _selectedPropertyId,
                        fixedPropertyId: _fixedPropertyId,
                        selectedAction: _selectedAction,
                        selectedStatus: _selectedStatus,
                        searchController: _searchController,
                        dateRange: _dateRange,
                        onPropertyChanged: (value) {
                          setState(() {
                            _selectedPropertyId = value;
                            _page = 1;
                            _refreshFutures();
                          });
                        },
                        onActionChanged: (value) {
                          setState(() {
                            _selectedAction = value;
                            _page = 1;
                            _refreshFutures();
                          });
                        },
                        onStatusChanged: (value) {
                          setState(() {
                            _selectedStatus = value;
                            _page = 1;
                            _refreshFutures();
                          });
                        },
                        onSearchChanged: _onSearchChanged,
                        onDateRangePressed: _selectDateRange,
                        onClearDateRange: () {
                          setState(() {
                            _dateRange = null;
                            _page = 1;
                            _refreshFutures();
                          });
                        },
                      ),
                      const SizedBox(height: 14),
                      FutureBuilder<ApiPage>(
                        future: _requestsFuture,
                        builder: (context, snapshot) {
                          if (snapshot.connectionState !=
                              ConnectionState.done) {
                            return const SizedBox(
                              height: 240,
                              child: LoadingState(
                                message: 'Loading inventory requests...',
                              ),
                            );
                          }
                          if (snapshot.hasError) {
                            return SizedBox(
                              height: 240,
                              child: ErrorState(
                                message: _requestErrorMessage(snapshot.error!),
                                onRetry: _reload,
                              ),
                            );
                          }
                          final page = snapshot.requireData;
                          if (page.total == 0) {
                            return const EmptyState(
                              message:
                                  'No inventory requests match these filters.',
                              icon: Icons.pending_actions_outlined,
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (mobile)
                                _RequestCards(
                                  requests: page.data,
                                  onOpen: _showDetails,
                                )
                              else
                                _RequestTable(
                                  requests: page.data,
                                  canReview: _canReview,
                                  onOpen: _showDetails,
                                  onReview: _review,
                                ),
                              const SizedBox(height: 12),
                              _RequestPagination(
                                page: page,
                                onPageChanged: (value) {
                                  setState(() {
                                    _page = value;
                                    _refreshFutures();
                                  });
                                },
                              ),
                            ],
                          );
                        },
                      ),
                    ],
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

class _RequestSummary {
  const _RequestSummary({
    required this.total,
    required this.pending,
    required this.approved,
    required this.rejected,
    required this.cancelled,
  });

  final int total;
  final int pending;
  final int approved;
  final int rejected;
  final int cancelled;

  factory _RequestSummary.fromMap(Map<String, dynamic> value) =>
      _RequestSummary(
        total: _asInt(value['total']),
        pending: _asInt(value['pending']),
        approved: _asInt(value['approved']),
        rejected: _asInt(value['rejected']),
        cancelled: _asInt(value['cancelled']),
      );
}

class _RequestSummaryCards extends StatelessWidget {
  const _RequestSummaryCards({
    required this.future,
    required this.width,
    required this.onRetry,
  });

  final Future<_RequestSummary> future;
  final double width;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => FutureBuilder<_RequestSummary>(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Row(
          children: [
            Expanded(
              child: Text(
                'Could not load request totals: ${_requestErrorMessage(snapshot.error!)}',
                style: const TextStyle(color: AppColors.error),
              ),
            ),
            IconButton(
              tooltip: 'Retry request totals',
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
            ),
          ],
        );
      }
      final values = snapshot.data;
      final mobile = width < 700;
      final gap = 12.0;
      final cardWidth = mobile ? (width - gap) / 2 : (width - gap * 4) / 5;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          KpiCard(
            width: cardWidth,
            label: 'Total Requests',
            value: values == null ? '—' : '${values.total}',
            icon: Icons.assignment_outlined,
            tint: AppColors.kpiPurple,
            iconColor: AppColors.kpiPurpleIcon,
          ),
          KpiCard(
            width: cardWidth,
            label: 'Pending',
            value: values == null ? '—' : '${values.pending}',
            icon: Icons.hourglass_top,
            tint: AppColors.kpiBlue,
            iconColor: AppColors.kpiBlueIcon,
          ),
          KpiCard(
            width: cardWidth,
            label: 'Approved',
            value: values == null ? '—' : '${values.approved}',
            icon: Icons.check_circle_outline,
            tint: AppColors.kpiGreen,
            iconColor: AppColors.kpiGreenIcon,
          ),
          KpiCard(
            width: cardWidth,
            label: 'Rejected',
            value: values == null ? '—' : '${values.rejected}',
            icon: Icons.cancel_outlined,
            tint: AppColors.kpiOrange,
            iconColor: AppColors.kpiOrangeIcon,
          ),
          KpiCard(
            width: cardWidth,
            label: 'Cancelled',
            value: values == null ? '—' : '${values.cancelled}',
            icon: Icons.block_outlined,
            tint: AppColors.kpiPink,
            iconColor: AppColors.kpiPinkIcon,
          ),
        ],
      );
    },
  );
}

class _RequestFilters extends StatelessWidget {
  const _RequestFilters({
    required this.properties,
    required this.selectedPropertyId,
    required this.fixedPropertyId,
    required this.selectedAction,
    required this.selectedStatus,
    required this.searchController,
    required this.dateRange,
    required this.onPropertyChanged,
    required this.onActionChanged,
    required this.onStatusChanged,
    required this.onSearchChanged,
    required this.onDateRangePressed,
    required this.onClearDateRange,
  });

  final List<ApiRecord> properties;
  final String? selectedPropertyId;
  final String? fixedPropertyId;
  final String? selectedAction;
  final String? selectedStatus;
  final TextEditingController searchController;
  final DateTimeRange? dateRange;
  final ValueChanged<String?> onPropertyChanged;
  final ValueChanged<String?> onActionChanged;
  final ValueChanged<String?> onStatusChanged;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onDateRangePressed;
  final VoidCallback onClearDateRange;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 820;
      final search = SizedBox(
        width: compact ? constraints.maxWidth : 240,
        child: TextField(
          controller: searchController,
          onChanged: onSearchChanged,
          decoration: const InputDecoration(
            hintText: 'Search by property, room or record...',
            prefixIcon: Icon(Icons.search),
            isDense: true,
          ),
        ),
      );
      final property = SizedBox(
        width: compact ? constraints.maxWidth : 155,
        child: DropdownButtonFormField<String?>(
          key: ValueKey<String?>('request-property-$selectedPropertyId'),
          initialValue: selectedPropertyId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'All Properties',
            isDense: true,
          ),
          items: [
            if (fixedPropertyId == null)
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('All Properties'),
              ),
            for (final item in properties)
              DropdownMenuItem<String?>(
                value: item['id']?.toString(),
                child: Text(
                  item['name']?.toString() ?? 'Property',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: fixedPropertyId == null ? onPropertyChanged : null,
        ),
      );
      final action = SizedBox(
        width: compact ? constraints.maxWidth : 125,
        child: DropdownButtonFormField<String?>(
          key: ValueKey<String?>('request-action-$selectedAction'),
          initialValue: selectedAction,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'All Actions',
            isDense: true,
          ),
          items: const [
            DropdownMenuItem<String?>(value: null, child: Text('All Actions')),
            DropdownMenuItem<String?>(value: 'MODIFY', child: Text('Modify')),
            DropdownMenuItem<String?>(value: 'DELETE', child: Text('Delete')),
          ],
          onChanged: onActionChanged,
        ),
      );
      final status = SizedBox(
        width: compact ? constraints.maxWidth : 125,
        child: DropdownButtonFormField<String?>(
          key: ValueKey<String?>('request-status-$selectedStatus'),
          initialValue: selectedStatus,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'All Status',
            isDense: true,
          ),
          items: const [
            DropdownMenuItem<String?>(value: null, child: Text('All Status')),
            DropdownMenuItem<String?>(value: 'PENDING', child: Text('Pending')),
            DropdownMenuItem<String?>(
              value: 'APPROVED',
              child: Text('Approved'),
            ),
            DropdownMenuItem<String?>(
              value: 'REJECTED',
              child: Text('Rejected'),
            ),
            DropdownMenuItem<String?>(
              value: 'CANCELLED',
              child: Text('Cancelled'),
            ),
          ],
          onChanged: onStatusChanged,
        ),
      );
      final date = OutlinedButton.icon(
        onPressed: onDateRangePressed,
        icon: const Icon(Icons.calendar_today_outlined),
        label: Text(
          dateRange == null
              ? 'Date Range'
              : '${_dateString(dateRange!.start)} – ${_dateString(dateRange!.end)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
      final filters = [property, action, status, date];
      return compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                search,
                const SizedBox(height: 8),
                for (final filter in filters) ...[
                  filter,
                  const SizedBox(height: 8),
                ],
                if (dateRange != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: onClearDateRange,
                      child: const Text('Clear date range'),
                    ),
                  ),
              ],
            )
          : Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                search,
                property,
                action,
                status,
                date,
                if (dateRange != null)
                  IconButton(
                    tooltip: 'Clear date range',
                    onPressed: onClearDateRange,
                    icon: const Icon(Icons.close),
                  ),
              ],
            );
    },
  );
}

class _RequestTable extends StatelessWidget {
  const _RequestTable({
    required this.requests,
    required this.canReview,
    required this.onOpen,
    required this.onReview,
  });

  final List<ApiRecord> requests;
  final bool canReview;
  final ValueChanged<ApiRecord> onOpen;
  final Future<bool> Function(ApiRecord request, {required bool approve})
  onReview;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: DataTable(
      columnSpacing: 12,
      horizontalMargin: 8,
      dataRowMinHeight: 58,
      dataRowMaxHeight: 76,
      headingRowColor: const WidgetStatePropertyAll(AppColors.tableHeader),
      columns: const [
        DataColumn(label: Text('Property')),
        DataColumn(label: Text('Level')),
        DataColumn(label: Text('Record')),
        DataColumn(label: Text('Action')),
        DataColumn(label: Text('Proposed Values')),
        DataColumn(label: Text('Reason')),
        DataColumn(label: Text('Status')),
        DataColumn(label: Text('Actions')),
      ],
      rows: [
        for (final request in requests)
          DataRow(
            cells: [
              DataCell(
                SizedBox(
                  width: 110,
                  child: Text(
                    _propertyLabel(request),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              DataCell(_levelChip(request['entityType'])),
              DataCell(
                SizedBox(
                  width: 125,
                  child: Text(
                    request['entityId']?.toString() ?? '—',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              DataCell(_actionChip(request['action'])),
              DataCell(
                SizedBox(
                  width: 160,
                  child: _proposedSummary(request['proposedValues']),
                ),
              ),
              DataCell(
                SizedBox(
                  width: 110,
                  child: Text(
                    request['reason']?.toString() ?? '—',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              DataCell(_statusChip(request['status'])),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'View request details',
                      onPressed: () => onOpen(request),
                      icon: const Icon(Icons.visibility_outlined),
                    ),
                    if (canReview && request['status'] == 'PENDING')
                      IconButton(
                        tooltip: 'Approve request',
                        onPressed: () => onReview(request, approve: true),
                        color: AppColors.success,
                        icon: const Icon(Icons.check_circle_outline),
                      ),
                    if (canReview && request['status'] == 'PENDING')
                      IconButton(
                        tooltip: 'Reject request',
                        onPressed: () => onReview(request, approve: false),
                        color: AppColors.error,
                        icon: const Icon(Icons.cancel_outlined),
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

class _RequestCards extends StatelessWidget {
  const _RequestCards({required this.requests, required this.onOpen});

  final List<ApiRecord> requests;
  final ValueChanged<ApiRecord> onOpen;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final request in requests)
        Card(
          margin: const EdgeInsets.only(bottom: 10),
          shape: RoundedRectangleBorder(
            side: const BorderSide(color: AppColors.border),
            borderRadius: BorderRadius.circular(16),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => onOpen(request),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _propertyLabel(request),
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      _statusChip(request['status']),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    request['entityId']?.toString() ?? '—',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: AppColors.secondaryText),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _levelChip(request['entityType']),
                      const SizedBox(width: 6),
                      _actionChip(request['action']),
                      const Spacer(),
                      const Icon(
                        Icons.chevron_right,
                        color: AppColors.secondaryText,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    request['reason']?.toString() ?? '—',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (request['proposedValues'] is Map) ...[
                    const SizedBox(height: 4),
                    _proposedSummary(request['proposedValues']),
                  ],
                ],
              ),
            ),
          ),
        ),
    ],
  );
}

class _RequestPagination extends StatelessWidget {
  const _RequestPagination({required this.page, required this.onPageChanged});

  final ApiPage page;
  final ValueChanged<int> onPageChanged;

  @override
  Widget build(BuildContext context) {
    final first = page.total == 0 ? 0 : (page.page - 1) * page.pageSize + 1;
    final last = (page.page * page.pageSize).clamp(0, page.total);
    return Row(
      children: [
        Expanded(
          child: Text(
            'Showing $first-$last of ${page.total} requests',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        IconButton(
          tooltip: 'Previous page',
          onPressed: page.page > 1 ? () => onPageChanged(page.page - 1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: AppColors.primary,
            shape: BoxShape.circle,
          ),
          child: Text(
            '${page.page}',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Next page',
          onPressed:
              page.page < (page.total + page.pageSize - 1) ~/ page.pageSize
              ? () => onPageChanged(page.page + 1)
              : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }
}

class _ChangeRequestDetailDialog extends ConsumerStatefulWidget {
  const _ChangeRequestDetailDialog({
    required this.requestId,
    required this.canReview,
    required this.onReview,
  });

  final String requestId;
  final bool canReview;
  final Future<bool> Function(ApiRecord request, bool approve) onReview;

  @override
  ConsumerState<_ChangeRequestDetailDialog> createState() =>
      _ChangeRequestDetailDialogState();
}

class _ChangeRequestDetailDialogState
    extends ConsumerState<_ChangeRequestDetailDialog> {
  late Future<ApiRecord> _requestFuture;

  @override
  void initState() {
    super.initState();
    _requestFuture = _loadRequest();
  }

  Future<ApiRecord> _loadRequest() async {
    final response = await ref
        .read(dioProvider)
        .get<dynamic>('/inventory/change-requests/${widget.requestId}');
    if (response.data is Map<String, dynamic>) {
      return response.data as Map<String, dynamic>;
    }
    if (response.data is Map) {
      return Map<String, dynamic>.from(response.data as Map);
    }
    throw const FormatException('The API returned an invalid request detail.');
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Request details'),
    content: SizedBox(
      width: 620,
      child: FutureBuilder<ApiRecord>(
        future: _requestFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox(
              height: 220,
              child: LoadingState(message: 'Loading request details...'),
            );
          }
          if (snapshot.hasError) {
            return SizedBox(
              height: 220,
              child: ErrorState(
                message: _requestErrorMessage(snapshot.error!),
                onRetry: () => setState(() {
                  _requestFuture = _loadRequest();
                }),
              ),
            );
          }
          final request = snapshot.requireData;
          final current = _asMap(request['currentValues']);
          final proposed = _asMap(request['proposedValues']);
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _levelChip(request['entityType']),
                    _actionChip(request['action']),
                    _statusChip(request['status']),
                  ],
                ),
                const SizedBox(height: 10),
                Text('Property: ${_propertyLabel(request)}'),
                Text('Record ID: ${request['entityId'] ?? '—'}'),
                Text('Reason: ${request['reason'] ?? '—'}'),
                if (request['rejectionReason'] != null)
                  Text(
                    '${request['status'] == 'CANCELLED' ? 'Cancellation' : 'Rejection'} reason: '
                    '${request['rejectionReason']}',
                  ),
                const SizedBox(height: 18),
                Text(
                  'Current versus proposed values',
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                if (current == null && proposed == null)
                  const Text('No current or proposed values are available.')
                else
                  _ComparisonTable(current: current, proposed: proposed),
                if (current == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('The current record is no longer available.'),
                  ),
              ],
            ),
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      FutureBuilder<ApiRecord>(
        future: _requestFuture,
        builder: (context, snapshot) {
          final request = snapshot.data;
          if (!widget.canReview ||
              request == null ||
              _asMap(request['currentValues']) == null ||
              request['status'] != 'PENDING') {
            return const SizedBox.shrink();
          }
          return Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  await widget.onReview(request, false);
                },
                icon: const Icon(Icons.close, color: AppColors.error),
                label: const Text('Reject'),
              ),
              FilledButton.icon(
                onPressed: () async {
                  await widget.onReview(request, true);
                },
                icon: const Icon(Icons.check),
                label: const Text('Approve'),
              ),
            ],
          );
        },
      ),
    ],
  );
}

class _ComparisonTable extends StatelessWidget {
  const _ComparisonTable({required this.current, required this.proposed});

  final Map<String, dynamic>? current;
  final Map<String, dynamic>? proposed;

  @override
  Widget build(BuildContext context) {
    final keys = {...?current?.keys, ...?proposed?.keys}.toList()..sort();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowColor: const WidgetStatePropertyAll(AppColors.tableHeader),
        columns: const [
          DataColumn(label: Text('Field')),
          DataColumn(label: Text('Current')),
          DataColumn(label: Text('Proposed')),
        ],
        rows: [
          for (final key in keys)
            DataRow(
              cells: [
                DataCell(Text(key)),
                DataCell(Text(_displayValue(current?[key]))),
                DataCell(Text(_displayValue(proposed?[key]))),
              ],
            ),
        ],
      ),
    );
  }
}

class _NewChangeRequestDialog extends ConsumerStatefulWidget {
  const _NewChangeRequestDialog({
    required this.properties,
    required this.initialPropertyId,
    required this.fixedPropertyId,
  });

  final List<ApiRecord> properties;
  final String? initialPropertyId;
  final String? fixedPropertyId;

  @override
  ConsumerState<_NewChangeRequestDialog> createState() =>
      _NewChangeRequestDialogState();
}

class _NewChangeRequestDialogState
    extends ConsumerState<_NewChangeRequestDialog> {
  final _reasonController = TextEditingController();
  final _proposedController = TextEditingController();
  String? _propertyId;
  String _entityType = 'BED';
  String _action = 'MODIFY';
  String? _buildingId;
  String? _floorId;
  String? _roomId;
  String? _entityId;
  List<ApiRecord> _buildings = const [];
  List<ApiRecord> _floors = const [];
  List<ApiRecord> _rooms = const [];
  List<ApiRecord> _records = const [];
  bool _loading = false;
  bool _submitting = false;
  String? _loadError;
  String? _formError;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  bool get _needsBuilding =>
      const {'FLOOR', 'ROOM', 'BED'}.contains(_entityType);
  bool get _needsFloor => const {'ROOM', 'BED'}.contains(_entityType);
  bool get _needsRoom => _entityType == 'BED';

  @override
  void initState() {
    super.initState();
    _propertyId =
        widget.fixedPropertyId ??
        widget.initialPropertyId ??
        (widget.properties.length == 1
            ? widget.properties.first['id']?.toString()
            : null);
    _loadBuildings();
  }

  @override
  void dispose() {
    _reasonController.dispose();
    _proposedController.dispose();
    super.dispose();
  }

  Future<void> _loadBuildings() async {
    final propertyId = _propertyId;
    setState(() {
      _loading = true;
      _loadError = null;
      _buildings = const [];
      _floors = const [];
      _rooms = const [];
      _records = const [];
      _buildingId = null;
      _floorId = null;
      _roomId = null;
      _entityId = null;
    });
    if (propertyId == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final buildings = await _api.getAllPages(
        '/properties/$propertyId/buildings',
      );
      if (!mounted) return;
      setState(() {
        _buildings = buildings;
        _loading = false;
        if (_entityType == 'BUILDING') _records = buildings;
        if (_entityType == 'PROPERTY') {
          _records = widget.properties
              .where((property) => property['id']?.toString() == propertyId)
              .toList(growable: false);
          _entityId = propertyId;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = _requestErrorMessage(error);
        _loading = false;
      });
    }
  }

  Future<void> _loadFloors(String buildingId) async {
    final propertyId = _propertyId;
    if (propertyId == null) return;
    setState(() {
      _buildingId = buildingId;
      _floorId = null;
      _roomId = null;
      _entityId = null;
      _floors = const [];
      _rooms = const [];
      _loading = true;
      _loadError = null;
    });
    try {
      final floors = await _api.getAllPages(
        '/properties/$propertyId/buildings/$buildingId/floors',
      );
      if (!mounted) return;
      setState(() {
        _floors = floors;
        _loading = false;
        if (_entityType == 'FLOOR') _records = floors;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = _requestErrorMessage(error);
        _loading = false;
      });
    }
  }

  Future<void> _loadRooms(String floorId) async {
    final propertyId = _propertyId;
    final buildingId = _buildingId;
    if (propertyId == null || buildingId == null) return;
    setState(() {
      _floorId = floorId;
      _roomId = null;
      _entityId = null;
      _rooms = const [];
      _loading = true;
      _loadError = null;
    });
    try {
      final rooms = await _api.getAllPages(
        '/properties/$propertyId/buildings/$buildingId/floors/$floorId/rooms',
      );
      if (!mounted) return;
      setState(() {
        _rooms = rooms;
        _loading = false;
        if (_entityType == 'ROOM') _records = rooms;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = _requestErrorMessage(error);
        _loading = false;
      });
    }
  }

  Future<void> _loadBeds(String roomId) async {
    final propertyId = _propertyId;
    final buildingId = _buildingId;
    final floorId = _floorId;
    if (propertyId == null || buildingId == null || floorId == null) return;
    setState(() {
      _roomId = roomId;
      _entityId = null;
      _loading = true;
      _loadError = null;
    });
    try {
      final beds = await _api.getAllPages(
        '/properties/$propertyId/buildings/$buildingId/floors/$floorId/rooms/$roomId/beds',
      );
      if (!mounted) return;
      setState(() {
        _records = beds;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = _requestErrorMessage(error);
        _loading = false;
      });
    }
  }

  void _selectEntityType(String? value) {
    if (value == null) return;
    setState(() {
      _entityType = value;
      _buildingId = null;
      _floorId = null;
      _roomId = null;
      _entityId = null;
      _floors = const [];
      _rooms = const [];
      _records = value == 'BUILDING'
          ? _buildings
          : value == 'PROPERTY'
          ? widget.properties
                .where((property) => property['id']?.toString() == _propertyId)
                .toList(growable: false)
          : const [];
      if (value == 'PROPERTY') _entityId = _propertyId;
    });
  }

  Future<void> _submit() async {
    if (_propertyId == null || _entityId == null) {
      setState(() => _formError = 'Select a property and inventory record.');
      return;
    }
    if (_reasonController.text.trim().length < 3) {
      setState(() => _formError = 'Enter a reason of at least 3 characters.');
      return;
    }
    Map<String, Object?>? proposedValues;
    if (_action == 'MODIFY') {
      try {
        final decoded = jsonDecode(_proposedController.text);
        if (decoded is! Map) {
          setState(() => _formError = 'Proposed values must be a JSON object.');
          return;
        }
        proposedValues = Map<String, Object?>.from(decoded);
        if (proposedValues.isEmpty) {
          setState(() => _formError = 'Enter at least one proposed value.');
          return;
        }
      } on FormatException {
        setState(() => _formError = 'Enter valid JSON for proposed values.');
        return;
      }
    }
    setState(() {
      _submitting = true;
      _formError = null;
    });
    try {
      final requestBody = <String, Object?>{
        'propertyId': _propertyId!,
        'entityType': _entityType,
        'entityId': _entityId!,
        'action': _action,
        'reason': _reasonController.text.trim(),
      };
      if (proposedValues case final values?) {
        requestBody['proposedValues'] = values;
      }
      await _api.post('/inventory/change-requests', requestBody);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _formError = _requestErrorMessage(error);
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New inventory request'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String?>(
              initialValue: _propertyId,
              decoration: const InputDecoration(labelText: 'Property'),
              items: [
                for (final property in widget.properties)
                  DropdownMenuItem<String?>(
                    value: property['id']?.toString(),
                    child: Text(property['name']?.toString() ?? 'Property'),
                  ),
              ],
              onChanged: widget.fixedPropertyId == null
                  ? (value) {
                      setState(() => _propertyId = value);
                      _loadBuildings();
                    }
                  : null,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _entityType,
              decoration: const InputDecoration(labelText: 'Inventory level'),
              items: const [
                DropdownMenuItem(value: 'PROPERTY', child: Text('Property')),
                DropdownMenuItem(value: 'BUILDING', child: Text('Building')),
                DropdownMenuItem(value: 'FLOOR', child: Text('Floor')),
                DropdownMenuItem(value: 'ROOM', child: Text('Room')),
                DropdownMenuItem(value: 'BED', child: Text('Bed')),
              ],
              onChanged: _selectEntityType,
            ),
            if (_needsBuilding) ...[
              const SizedBox(height: 12),
              _recordDropdown(
                label: 'Building',
                records: _buildings,
                value: _buildingId,
                onChanged: (value) {
                  if (value == null) return;
                  if (_entityType == 'BUILDING') {
                    setState(() => _entityId = value);
                  } else {
                    _loadFloors(value);
                  }
                },
              ),
            ],
            if (_needsFloor && _buildingId != null) ...[
              const SizedBox(height: 12),
              _recordDropdown(
                label: 'Floor',
                records: _floors,
                value: _floorId,
                onChanged: (value) {
                  if (value == null) return;
                  if (_entityType == 'FLOOR') {
                    setState(() => _entityId = value);
                  } else {
                    _loadRooms(value);
                  }
                },
              ),
            ],
            if (_needsRoom && _floorId != null) ...[
              const SizedBox(height: 12),
              _recordDropdown(
                label: 'Room',
                records: _rooms,
                value: _roomId,
                onChanged: (value) {
                  if (value != null) _loadBeds(value);
                },
              ),
            ],
            if (_entityType == 'PROPERTY' ||
                _entityType == 'BUILDING' ||
                _entityType == 'FLOOR' ||
                _entityType == 'ROOM' ||
                _entityType == 'BED') ...[
              if (_entityType == 'PROPERTY' ||
                  (_entityType == 'BUILDING' && !_loading) ||
                  (_entityType == 'FLOOR' && _buildingId != null) ||
                  (_entityType == 'ROOM' && _floorId != null) ||
                  (_entityType == 'BED' && _roomId != null)) ...[
                const SizedBox(height: 12),
                _recordDropdown(
                  label: 'Record',
                  records: _entityType == 'PROPERTY'
                      ? widget.properties
                            .where(
                              (property) =>
                                  property['id']?.toString() == _propertyId,
                            )
                            .toList(growable: false)
                      : _records,
                  value: _entityId,
                  onChanged: (value) => setState(() => _entityId = value),
                ),
              ],
            ],
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _action,
              decoration: const InputDecoration(labelText: 'Action'),
              items: const [
                DropdownMenuItem(value: 'MODIFY', child: Text('Modify')),
                DropdownMenuItem(value: 'DELETE', child: Text('Delete')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _action = value);
              },
            ),
            if (_action == 'MODIFY') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _proposedController,
                minLines: 3,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Proposed values (JSON object)',
                  hintText: '{"name": "New value"}',
                  alignLabelWithHint: true,
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _reasonController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Reason',
                alignLabelWithHint: true,
              ),
            ),
            if (_loading) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (_loadError != null) ...[
              const SizedBox(height: 8),
              Text(_loadError!, style: const TextStyle(color: AppColors.error)),
            ],
            if (_formError != null) ...[
              const SizedBox(height: 8),
              Text(_formError!, style: const TextStyle(color: AppColors.error)),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _submitting ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _submitting ? null : _submit,
        child: _submitting
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Submit request'),
      ),
    ],
  );

  Widget _recordDropdown({
    required String label,
    required List<ApiRecord> records,
    required String? value,
    required ValueChanged<String?> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      key: ValueKey('$label-${records.length}-$value'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final record in records)
          if (record['id'] case final id?)
            DropdownMenuItem<String>(
              value: id.toString(),
              child: Text(
                '${record['name'] ?? label} · ${record['id']}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
      ],
      onChanged: _loading || records.isEmpty ? null : onChanged,
    );
  }
}

Widget _levelChip(Object? value) {
  final text = value?.toString() ?? '—';
  final color = text == 'ROOM'
      ? AppColors.secondaryContainer
      : const Color(0xFFF3E8FF);
  return AppStatusChip(status: 'level', label: text, color: color);
}

Widget _actionChip(Object? value) {
  final action = value?.toString() ?? '';
  return AppStatusChip(
    status: action == 'DELETE' ? 'delete' : 'modify',
    label: action == 'DELETE' ? 'Delete' : 'Modify',
  );
}

Widget _statusChip(Object? value) {
  final status = value?.toString() ?? 'Unknown';
  return AppStatusChip(status: status, label: _titleCase(status));
}

Widget _proposedSummary(Object? value) {
  final map = _asMap(value);
  if (map == null || map.isEmpty) return const Text('—');
  final entries = map.entries.take(3);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final entry in entries)
        Text(
          '${entry.key}: ${_displayValue(entry.value)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
      if (map.length > 3)
        Text(
          '+${map.length - 3} more',
          style: const TextStyle(fontSize: 11, color: AppColors.secondaryText),
        ),
    ],
  );
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

String _displayValue(Object? value) {
  if (value == null) return '—';
  if (value is Map || value is List) return jsonEncode(value);
  if (value is bool) return value ? 'Yes' : 'No';
  return value.toString();
}

String _propertyLabel(ApiRecord request) {
  final property = _asMap(request['property']);
  return property?['name']?.toString() ?? 'Deleted Property';
}

int _asInt(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

String _dateString(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String _titleCase(String value) {
  if (value.isEmpty) return value;
  final lower = value.toLowerCase();
  return '${lower[0].toUpperCase()}${lower.substring(1)}';
}

String _requestErrorMessage(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map && data['message'] is String) {
      return data['message'] as String;
    }
    if (data is Map && data['message'] is List) {
      return (data['message'] as List).join(', ');
    }
    if (error.response == null) {
      return 'Could not reach the server. Check your connection.';
    }
    return 'Request failed (${error.response?.statusCode ?? 'unknown status'}).';
  }
  return friendlyErrorMessage(error);
}
