import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/network/dio_provider.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';

class PropertyLinksSection extends ConsumerStatefulWidget {
  const PropertyLinksSection({
    required this.properties,
    this.isLoading = false,
    this.errorMessage,
    this.onRetry,
    this.embedded = false,
    super.key,
  });

  final List<ApiRecord> properties;
  final bool isLoading;
  final String? errorMessage;
  final VoidCallback? onRetry;
  final bool embedded;

  @override
  ConsumerState<PropertyLinksSection> createState() =>
      _PropertyLinksSectionState();
}

Future<void> _openExternalLink(BuildContext context, String value) async {
  final uri = Uri.tryParse(value);
  if (uri == null || uri.scheme != 'https') {
    _showMessage(context, 'This link is not a valid HTTPS URL.');
    return;
  }
  try {
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        context.mounted) {
      _showMessage(context, 'Unable to open this link.');
    }
  } catch (error) {
    if (context.mounted) {
      _showMessage(context, 'Unable to open this link: $error');
    }
  }
}

class _PropertyLinksSectionState extends ConsumerState<PropertyLinksSection> {
  late List<ApiRecord> _properties;
  final Set<String> _syncingPropertyIds = {};

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _properties = widget.properties;
  }

  @override
  void didUpdateWidget(covariant PropertyLinksSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.properties, widget.properties)) {
      _properties = widget.properties;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading) {
      return const LoadingState(message: 'Loading property links…');
    }
    if (widget.errorMessage != null) {
      return ErrorState(message: widget.errorMessage!, onRetry: widget.onRetry);
    }
    return ListView(
      padding: widget.embedded ? EdgeInsets.zero : const EdgeInsets.all(20),
      shrinkWrap: widget.embedded,
      physics: widget.embedded ? const NeverScrollableScrollPhysics() : null,
      children: [
        Text(
          widget.embedded ? 'Pinned Property Intake Links' : 'Property links',
          style: widget.embedded
              ? Theme.of(context).textTheme.titleLarge
              : Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        const Text(
          'Property intake sheets and forms stay linked to their property records.',
        ),
        const SizedBox(height: 12),
        if (_properties.isEmpty)
          const EmptyState(message: 'No properties are available.')
        else
          for (final property in _properties)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            property['name']?.toString() ?? 'Property',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        PermissionGate(
                          permission: 'property.manage',
                          propertyId: property['id']?.toString(),
                          child: IconButton(
                            tooltip: 'Edit property links',
                            onPressed: () => _editLinks(context, property),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                        ),
                        if (property['googleSheetUrl'] != null)
                          PermissionGate(
                            permission: 'intake.review',
                            propertyId: property['id']?.toString(),
                            child: IconButton(
                              tooltip: 'Sync intake now',
                              onPressed:
                                  _syncingPropertyIds.contains(
                                    property['id']?.toString(),
                                  )
                                  ? null
                                  : () => _syncNow(context, property),
                              icon:
                                  _syncingPropertyIds.contains(
                                    property['id']?.toString(),
                                  )
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.sync),
                            ),
                          ),
                      ],
                    ),
                    _IntakeSyncStatus(property: property),
                    const SizedBox(height: 8),
                    _PropertyLinkRow(
                      label: 'Google Sheet',
                      value: property['googleSheetUrl']?.toString(),
                    ),
                    _PropertyLinkRow(
                      label: 'Google Form',
                      value: property['googleFormUrl']?.toString(),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  Future<void> _editLinks(BuildContext context, ApiRecord property) async {
    final id = property['id']?.toString();
    if (id == null) return;
    final values = await showDialog<Map<String, String?>>(
      context: context,
      builder: (context) => _PropertyLinksEditDialog(
        propertyName: property['name']?.toString() ?? 'property',
        sheetUrl: property['googleSheetUrl']?.toString() ?? '',
        formUrl: property['googleFormUrl']?.toString() ?? '',
        notificationEmail: property['notificationEmail']?.toString() ?? '',
      ),
    );
    if (values == null || !mounted || !context.mounted) return;
    try {
      final updated = await _api.patch('/properties/$id/links', values);
      if (!mounted) return;
      setState(() {
        _properties = [
          for (final item in _properties)
            if (item['id'] == id) updated else item,
        ];
      });
    } catch (error) {
      if (context.mounted) _showMessage(context, _errorMessage(error));
    }
  }

  Future<void> _syncNow(BuildContext context, ApiRecord property) async {
    final id = property['id']?.toString();
    if (id == null) return;
    setState(() => _syncingPropertyIds.add(id));
    try {
      final result = await _api.post(
        '/properties/$id/intake-requests/sync',
        const {},
      );
      if (!mounted || !context.mounted) return;
      setState(() {
        _properties = [
          for (final item in _properties)
            if (item['id'] == id) {...item, ...result} else item,
        ];
      });
      _showMessage(
        context,
        'Sync complete: ${result['rowCount'] ?? result['intakeLastSyncRowCount'] ?? 0} rows scanned, '
        '${result['importedCount'] ?? 0} new requests.',
      );
    } catch (error) {
      if (mounted) widget.onRetry?.call();
      if (context.mounted) _showMessage(context, _errorMessage(error));
    } finally {
      if (mounted) setState(() => _syncingPropertyIds.remove(id));
    }
  }
}

class _IntakeSyncStatus extends StatelessWidget {
  const _IntakeSyncStatus({required this.property});

  final ApiRecord property;

  @override
  Widget build(BuildContext context) {
    final rawDate = property['intakeLastSyncAt']?.toString();
    final date = rawDate == null ? null : DateTime.tryParse(rawDate);
    final rowCount = property['intakeLastSyncRowCount'] ?? 0;
    final error = property['intakeLastSyncError']?.toString();
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Last sync: ${date == null ? 'Never' : date.toLocal().toString().split('.').first}'
            ' · $rowCount rows',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Text(
            error == null || error.isEmpty
                ? date == null
                      ? 'Status: Not synced'
                      : 'Status: Connected'
                : 'Status: Needs attention',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: error == null || error.isEmpty
                  ? const Color(0xFF15803D)
                  : Theme.of(context).colorScheme.error,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (error != null && error.isNotEmpty)
            Text(
              'Last error: $error',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }
}

class _PropertyLinksEditDialog extends StatefulWidget {
  const _PropertyLinksEditDialog({
    required this.propertyName,
    required this.sheetUrl,
    required this.formUrl,
    required this.notificationEmail,
  });

  final String propertyName;
  final String sheetUrl;
  final String formUrl;
  final String notificationEmail;

  @override
  State<_PropertyLinksEditDialog> createState() =>
      _PropertyLinksEditDialogState();
}

class _PropertyLinksEditDialogState extends State<_PropertyLinksEditDialog> {
  late final TextEditingController _sheetController;
  late final TextEditingController _formController;
  late final TextEditingController _notificationEmailController;

  @override
  void initState() {
    super.initState();
    _sheetController = TextEditingController(text: widget.sheetUrl);
    _formController = TextEditingController(text: widget.formUrl);
    _notificationEmailController = TextEditingController(
      text: widget.notificationEmail,
    );
  }

  @override
  void dispose() {
    _sheetController.dispose();
    _formController.dispose();
    _notificationEmailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Links for ${widget.propertyName}'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _sheetController,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Google Sheet URL',
                hintText: 'https://docs.google.com/spreadsheets/...',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _formController,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Google Form URL',
                hintText: 'https://docs.google.com/forms/...',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notificationEmailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Notification email',
                hintText: 'property@example.com',
              ),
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
        onPressed: () => Navigator.pop(context, {
          'googleSheetUrl': _sheetController.text.trim().isEmpty
              ? null
              : _sheetController.text.trim(),
          'googleFormUrl': _formController.text.trim().isEmpty
              ? null
              : _formController.text.trim(),
          'notificationEmail': _notificationEmailController.text.trim().isEmpty
              ? null
              : _notificationEmailController.text.trim(),
        }),
        child: const Text('Save'),
      ),
    ],
  );
}

class _PropertyLinkRow extends StatelessWidget {
  const _PropertyLinkRow({required this.label, required this.value});

  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final hasLink = value != null && value!.isNotEmpty;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        label == 'Google Sheet'
            ? Icons.table_chart_outlined
            : Icons.assignment_outlined,
      ),
      title: Text(label),
      subtitle: Text(
        hasLink ? value! : 'Not set',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Wrap(
        spacing: 4,
        children: [
          IconButton(
            tooltip: 'Open $label',
            onPressed: hasLink ? () => _open(context, value!) : null,
            icon: const Icon(Icons.open_in_new),
          ),
          IconButton(
            tooltip: 'Copy $label URL',
            onPressed: hasLink ? () => _copy(context, value!) : null,
            icon: const Icon(Icons.copy_outlined),
          ),
        ],
      ),
    );
  }

  Future<void> _open(BuildContext context, String value) async {
    await _openExternalLink(context, value);
  }

  Future<void> _copy(BuildContext context, String value) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (context.mounted) _showMessage(context, 'Link copied.');
    } catch (error) {
      if (context.mounted) {
        _showMessage(context, 'Unable to copy this link: $error');
      }
    }
  }
}

class IntakeRequestsSection extends ConsumerStatefulWidget {
  const IntakeRequestsSection({required this.propertyId, super.key});

  final String? propertyId;

  @override
  ConsumerState<IntakeRequestsSection> createState() =>
      _IntakeRequestsSectionState();
}

class _IntakeRequestsSectionState extends ConsumerState<IntakeRequestsSection> {
  late Future<List<ApiRecord>> _requests;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _requests = _load();
  }

  @override
  void didUpdateWidget(covariant IntakeRequestsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.propertyId != widget.propertyId) _requests = _load();
  }

  Future<List<ApiRecord>> _load() {
    final propertyId = widget.propertyId;
    if (propertyId == null) {
      return Future.value(const <ApiRecord>[]);
    }
    return _api.getAllPages(
      '/properties/$propertyId/intake-requests',
      limit: 100,
    );
  }

  void _reload() {
    setState(() {
      _requests = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.propertyId == null) {
      return const EmptyState(message: 'Choose a property to review intake.');
    }
    return PermissionGate(
      permission: 'intake.read',
      propertyId: widget.propertyId,
      fallback: const EmptyState(
        message: 'You do not have access to this property’s intake.',
      ),
      child: FutureBuilder<List<ApiRecord>>(
        future: _requests,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LoadingState(message: 'Loading intake requests…');
          }
          if (snapshot.hasError) {
            return ErrorState(
              message: _errorMessage(snapshot.error!),
              onRetry: _reload,
            );
          }
          final requests = snapshot.requireData;
          if (requests.isEmpty) {
            return const EmptyState(
              message: 'No pending intake requests for this property.',
            );
          }
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                'Pending intake requests',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              for (final request in requests)
                PermissionGate(
                  permission: 'intake.read',
                  propertyId: widget.propertyId,
                  child: Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.person_outline),
                      ),
                      title: Text(
                        '${_raw(request, 'First name')} ${_raw(request, 'Last name')}'
                            .trim(),
                      ),
                      subtitle: Text(
                        [
                          _raw(request, 'Email'),
                          _raw(request, 'Phone'),
                          if (_validationErrors(request).isNotEmpty)
                            '${_validationErrors(request).length} validation issue(s)',
                        ].where((value) => value.isNotEmpty).join(' · '),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _review(request),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _review(ApiRecord request) async {
    final propertyId = widget.propertyId;
    if (propertyId == null) return;
    final changed = await showIntakeReviewDialog(
      context: context,
      api: _api,
      propertyId: propertyId,
      request: request,
    );
    if (changed == true && mounted) _reload();
  }
}

Future<bool?> showIntakeReviewDialog({
  required BuildContext context,
  required OwnerAdminApi api,
  required String propertyId,
  required ApiRecord request,
}) => showDialog<bool>(
  context: context,
  builder: (context) =>
      _IntakeReviewDialog(api: api, propertyId: propertyId, request: request),
);

class _IntakeReviewDialog extends StatefulWidget {
  const _IntakeReviewDialog({
    required this.api,
    required this.propertyId,
    required this.request,
  });

  final OwnerAdminApi api;
  final String propertyId;
  final ApiRecord request;

  @override
  State<_IntakeReviewDialog> createState() => _IntakeReviewDialogState();
}

class _IntakeReviewDialogState extends State<_IntakeReviewDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reasonController = TextEditingController();
  late Future<List<_VacantBed>> _beds;
  String? _selectedBedId;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _beds = _loadBeds();
  }

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  Future<List<_VacantBed>> _loadBeds() async {
    final floors = await widget.api.getData(
      '/properties/${widget.propertyId}/empty-beds',
    );
    final beds = <_VacantBed>[];
    for (final floor in floors) {
      final floorName = floor['name']?.toString() ?? 'Floor';
      for (final room in _asRecords(floor['rooms'])) {
        final roomName = room['name']?.toString() ?? 'Room';
        for (final bed in _asRecords(room['vacantBeds'])) {
          final id = bed['id']?.toString();
          if (id == null) continue;
          beds.add(
            _VacantBed(
              id: id,
              label:
                  '$floorName · $roomName · ${bed['name']?.toString() ?? 'Bed'}',
            ),
          );
        }
      }
    }
    return beds;
  }

  @override
  Widget build(BuildContext context) {
    final errors = _validationErrors(widget.request);
    return AlertDialog(
      title: const Text('Review intake request'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _detail(
                  'Name',
                  '${_raw(widget.request, 'First name')} ${_raw(widget.request, 'Last name')}'
                      .trim(),
                ),
                _detail('Email', _raw(widget.request, 'Email')),
                _detail('Phone', _raw(widget.request, 'Phone')),
                _detail(
                  'Expected move-in',
                  _raw(widget.request, 'Expected move-in date'),
                ),
                _detail(
                  'Expected move-out',
                  _raw(widget.request, 'Expected move-out date'),
                ),
                if (_raw(widget.request, 'Government ID').isNotEmpty)
                  PermissionGate(
                    permission: 'tenant.idproof.read',
                    propertyId: widget.propertyId,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(
                            width: 145,
                            child: Text('Government ID'),
                          ),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _openExternalLink(
                                context,
                                _raw(widget.request, 'Government ID'),
                              ),
                              icon: const Icon(Icons.open_in_new, size: 17),
                              label: const Text('Open ID Proof'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                _detail('Notes', _raw(widget.request, 'Notes')),
                if (errors.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    'This request cannot be approved until the sheet data is corrected:',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  for (final error in errors)
                    Text(
                      '- $error',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
                const SizedBox(height: 16),
                FutureBuilder<List<_VacantBed>>(
                  future: _beds,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const LinearProgressIndicator();
                    }
                    if (snapshot.hasError) {
                      return Text(
                        'Unable to load vacant beds: ${_errorMessage(snapshot.error!)}',
                      );
                    }
                    final beds = snapshot.requireData;
                    if (beds.isEmpty) {
                      return const Text('There are no vacant beds available.');
                    }
                    return DropdownButtonFormField<String>(
                      initialValue: _selectedBedId,
                      decoration: const InputDecoration(
                        labelText: 'Vacant bed',
                      ),
                      items: [
                        for (final bed in beds)
                          DropdownMenuItem(
                            value: bed.id,
                            child: Text(bed.label),
                          ),
                      ],
                      onChanged: _working
                          ? null
                          : (value) => setState(() => _selectedBedId = value),
                      validator: (value) =>
                          value == null ? 'Choose a vacant bed' : null,
                    );
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _reasonController,
                  enabled: !_working,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Rejection reason',
                    helperText: 'Required only when rejecting this request.',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : () => Navigator.pop(context, false),
          child: const Text('Close'),
        ),
        PermissionGate(
          permission: 'intake.review',
          propertyId: widget.propertyId,
          child: OutlinedButton(
            onPressed: _working ? null : _reject,
            child: const Text('Reject'),
          ),
        ),
        PermissionGate(
          permission: 'intake.review',
          propertyId: widget.propertyId,
          child: FilledButton(
            onPressed: _working || errors.isNotEmpty ? null : _approve,
            child: _working
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Approve'),
          ),
        ),
      ],
    );
  }

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 145, child: Text(label)),
        Expanded(child: Text(value.isEmpty ? 'Not provided' : value)),
      ],
    ),
  );

  Future<void> _approve() async {
    if (!_formKey.currentState!.validate() || _selectedBedId == null) return;
    await _runAction(
      () => widget.api.post(
        '/properties/${widget.propertyId}/intake-requests/${widget.request['id']}/approve',
        {'bedId': _selectedBedId!},
      ),
    );
  }

  Future<void> _reject() async {
    final reason = _reasonController.text.trim();
    if (reason.length < 3) {
      _showMessage(
        context,
        'Enter a rejection reason of at least 3 characters.',
      );
      return;
    }
    await _runAction(
      () => widget.api.post(
        '/properties/${widget.propertyId}/intake-requests/${widget.request['id']}/reject',
        {'reason': reason},
      ),
    );
  }

  Future<void> _runAction(Future<Object?> Function() action) async {
    setState(() => _working = true);
    try {
      await action();
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) _showMessage(context, _errorMessage(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }
}

class _VacantBed {
  const _VacantBed({required this.id, required this.label});

  final String id;
  final String label;
}

String _raw(ApiRecord request, String key) {
  final data = _asRecord(request['rawData']);
  return data[key]?.toString() ?? '';
}

List<String> _validationErrors(ApiRecord request) {
  final value = request['validationErrors'];
  return value is List
      ? value.whereType<String>().toList(growable: false)
      : const [];
}

ApiRecord _asRecord(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return const {};
}

List<ApiRecord> _asRecords(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList();
}

String _errorMessage(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map && data['message'] != null) {
      return data['message'].toString();
    }
  }
  return friendlyErrorMessage(error);
}

void _showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
