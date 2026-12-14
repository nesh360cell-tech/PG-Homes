import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/dio_provider.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';

enum ApiFieldType {
  text,
  multiline,
  email,
  phone,
  number,
  paise,
  date,
  textList,
  boolean,
  choice,
}

class ApiField {
  const ApiField({
    required this.name,
    required this.label,
    this.type = ApiFieldType.text,
    this.required = true,
    this.options = const [],
    this.initialValue,
    this.initialValuePath,
  });

  final String name;
  final String label;
  final ApiFieldType type;
  final bool required;
  final List<AppDropdownOption<String>> options;
  final Object? initialValue;
  final String? initialValuePath;
}

typedef ApiRowActionBuilder = List<Widget> Function(
  BuildContext context,
  ApiRecord record,
  VoidCallback reload,
);

class ApiRecordsSection extends ConsumerStatefulWidget {
  const ApiRecordsSection({
    required this.title,
    required this.path,
    required this.columns,
    this.paginated = true,
    this.createPath,
    this.query = const {},
    this.createDefaults = const {},
    this.createFields = const [],
    this.editFields = const [],
    this.createPermission,
    this.editPermission,
    this.permissionPropertyId,
    this.requestEntityType,
    this.rowActions,
    this.onOpenRecord,
    this.onMutation,
    this.emptyMessage,
    super.key,
  });

  final String title;
  final String path;
  final String? createPath;
  final List<({String key, String label})> columns;
  final bool paginated;
  final Map<String, Object?> query;
  final Map<String, Object?> createDefaults;
  final List<ApiField> createFields;
  final List<ApiField> editFields;
  final String? createPermission;
  final String? editPermission;
  final String? permissionPropertyId;
  final String? requestEntityType;
  final ApiRowActionBuilder? rowActions;
  final ValueChanged<ApiRecord>? onOpenRecord;
  final VoidCallback? onMutation;
  final String? emptyMessage;

  @override
  ConsumerState<ApiRecordsSection> createState() => _ApiRecordsSectionState();
}

class _ApiRecordsSectionState extends ConsumerState<ApiRecordsSection> {
  static const _pageSize = 20;

  late Future<ApiPage> _pageFuture;
  int _page = 1;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _pageFuture = _loadPage();
  }

  @override
  void didUpdateWidget(covariant ApiRecordsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        !_sameQuery(oldWidget.query, widget.query)) {
      _page = 1;
      _pageFuture = _loadPage();
    }
  }

  bool _sameQuery(Map<String, Object?> first, Map<String, Object?> second) {
    if (first.length != second.length) return false;
    return first.entries.every((entry) => second[entry.key] == entry.value);
  }

  Future<ApiPage> _loadPage() async {
    if (widget.paginated) {
      return _api.getPage(
        widget.path,
        page: _page,
        limit: _pageSize,
        query: widget.query,
      );
    }
    final data = await _api.getData(widget.path, query: widget.query);
    return ApiPage(
      data: data,
      page: 1,
      pageSize: data.isEmpty ? _pageSize : data.length,
      total: data.length,
    );
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _pageFuture = _loadPage();
    });
    widget.onMutation?.call();
  }

  Future<void> _changePage(int zeroBasedPage) async {
    setState(() {
      _page = zeroBasedPage + 1;
      _pageFuture = _loadPage();
    });
  }

  Future<void> _createRecord() async {
    final values = await showApiRecordForm(
      context,
      title: 'Create ${widget.title.toLowerCase()}',
      fields: widget.createFields,
      confirmLabel: 'Create',
    );
    if (values == null || !mounted) return;
    try {
      await _api.post(widget.createPath ?? widget.path, {
        ...widget.createDefaults,
        ...values,
      });
      _reload();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _editRecord(ApiRecord record) async {
    final id = record['id'];
    if (id == null) return;
    final values = await showApiRecordForm(
      context,
      title: 'Edit ${widget.title.toLowerCase()}',
      fields: widget.editFields
          .map(
            (field) => ApiField(
              name: field.name,
              label: field.label,
              type: field.type,
              required: field.required,
              options: field.options,
              initialValue: _readValue(
                record,
                field.initialValuePath ?? field.name,
              ),
              initialValuePath: field.initialValuePath,
            ),
          )
          .toList(growable: false),
      confirmLabel: 'Save',
    );
    if (values == null || !mounted) return;
    try {
      if (widget.requestEntityType != null) {
        final propertyId = widget.requestEntityType == 'PROPERTY'
            ? id.toString()
            : widget.permissionPropertyId;
        if (propertyId == null) return;
        final reason = await showConfirmWithReasonDialog(
          context: context,
          title: 'Request inventory change',
          message: 'An owner must approve this change before it is applied.',
          confirmLabel: 'Submit request',
        );
        if (reason == null || !mounted) return;
        await _api.post('/inventory/change-requests', {
          'propertyId': propertyId,
          'entityType': widget.requestEntityType,
          'entityId': id.toString(),
          'action': 'MODIFY',
          'proposedValues': values,
          'reason': reason,
        });
      } else {
        await _api.patch('${widget.path}/$id', values);
      }
      _reload();
    } catch (error) {
      _showError(error);
    }
  }

  void _showError(Object error) {
    final message = error is DioException
        ? _apiErrorMessage(error)
        : friendlyErrorMessage(error);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  static String _apiErrorMessage(DioException error) {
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

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final actions = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: () {
                      setState(() {
                        _pageFuture = _loadPage();
                      });
                    },
                    icon: const Icon(Icons.refresh),
                  ),
                  if (widget.createFields.isNotEmpty)
                    _permissionWrap(
                      widget.createPermission,
                      FilledButton.icon(
                        onPressed: _createRecord,
                        icon: const Icon(Icons.add),
                        label: const Text('Add'),
                      ),
                    ),
                ],
              );
              final title = Text(
                widget.title,
                style: Theme.of(context).textTheme.titleLarge,
              );
              if (constraints.maxWidth < 440) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    title,
                    Align(alignment: Alignment.centerRight, child: actions),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: title),
                  actions,
                ],
              );
            },
          ),
        ),
        Expanded(
          child: FutureBuilder<ApiPage>(
            future: _pageFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LoadingState(message: 'Loading records…');
              }
              if (snapshot.hasError) {
                return ErrorState(
                  message: _errorMessage(snapshot.error!),
                  onRetry: () {
                    setState(() {
                      _pageFuture = _loadPage();
                    });
                  },
                );
              }
              final result = snapshot.requireData;
              if (result.total == 0) {
                return EmptyState(
                  message:
                      widget.emptyMessage ??
                      'No ${widget.title.toLowerCase()} found.',
                  action: widget.createFields.isEmpty
                      ? null
                      : _permissionWrap(
                          widget.createPermission,
                          FilledButton.icon(
                            onPressed: _createRecord,
                            icon: const Icon(Icons.add),
                            label: const Text('Add first record'),
                          ),
                        ),
                );
              }
              return PaginatedDataTableView(
                columns: [
                  for (final column in widget.columns)
                    DataColumn(label: Text(column.label)),
                  if (widget.editFields.isNotEmpty || widget.rowActions != null)
                    const DataColumn(label: Text('Actions')),
                ],
                rows: result.data
                    .map(
                      (record) => DataRow(
                        onSelectChanged: widget.onOpenRecord == null
                            ? null
                            : (selected) {
                                if (selected == true) {
                                  widget.onOpenRecord!(record);
                                }
                              },
                        cells: [
                          for (final column in widget.columns)
                            DataCell(_buildCell(column, record)),
                          if (widget.editFields.isNotEmpty ||
                              widget.rowActions != null)
                            DataCell(
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (widget.editFields.isNotEmpty)
                                    _permissionWrap(
                                      widget.editPermission,
                                      IconButton(
                                        tooltip: 'Edit',
                                        onPressed: () => _editRecord(record),
                                        icon: const Icon(Icons.edit_outlined),
                                      ),
                                      propertyId:
                                          widget.requestEntityType == 'PROPERTY'
                                          ? record['id']?.toString()
                                          : widget.permissionPropertyId,
                                    ),
                                  ...?widget.rowActions?.call(
                                    context,
                                    record,
                                    _reload,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    )
                    .toList(growable: false),
                totalItems: result.total,
                page: _page - 1,
                pageSize: result.pageSize,
                onPageChanged: _changePage,
              );
            },
          ),
        ),
      ],
    );
  }

  String _errorMessage(Object error) => error is DioException
      ? _apiErrorMessage(error)
      : friendlyErrorMessage(error);

  Widget _permissionWrap(
    String? permission,
    Widget child, {
    String? propertyId,
  }) => permission == null
      ? child
      : PermissionGate(
          permission: permission,
          propertyId: propertyId ?? widget.permissionPropertyId,
          child: child,
        );

  Widget _buildCell(({String key, String label}) column, ApiRecord record) {
    final value = _readValue(record, column.key);
    if (column.key == 'status' && value is String) {
      return AppStatusChip(status: value);
    }
    return Text(_formatCell(column.key, value));
  }
}

Future<Map<String, Object?>?> showApiRecordForm(
  BuildContext context, {
  required String title,
  required List<ApiField> fields,
  required String confirmLabel,
}) {
  return showDialog<Map<String, Object?>>(
    context: context,
    builder: (context) => _ApiRecordFormDialog(
      title: title,
      fields: fields,
      confirmLabel: confirmLabel,
    ),
  );
}

class _ApiRecordFormDialog extends StatefulWidget {
  const _ApiRecordFormDialog({
    required this.title,
    required this.fields,
    required this.confirmLabel,
  });

  final String title;
  final List<ApiField> fields;
  final String confirmLabel;

  @override
  State<_ApiRecordFormDialog> createState() => _ApiRecordFormDialogState();
}

class _ApiRecordFormDialogState extends State<_ApiRecordFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _controllers = <String, TextEditingController>{};
  final _booleans = <String, bool>{};
  final _choices = <String, String?>{};

  @override
  void initState() {
    super.initState();
    for (final field in widget.fields) {
      final value = field.initialValue;
      switch (field.type) {
        case ApiFieldType.boolean:
          _booleans[field.name] = value == true;
        case ApiFieldType.choice:
          _choices[field.name] = value?.toString();
        default:
          _controllers[field.name] = TextEditingController(
            text: _initialText(field),
          );
      }
    }
  }

  String _initialText(ApiField field) {
    final value = field.initialValue;
    if (value == null) return '';
    if (field.type == ApiFieldType.paise) {
      final paise = BigInt.tryParse(value.toString());
      if (paise != null) {
        final rupees = paise ~/ BigInt.from(100);
        final remainder = (paise % BigInt.from(100)).toString().padLeft(2, '0');
        return '$rupees.$remainder';
      }
    }
    if (value is DateTime) return value.toIso8601String().split('T').first;
    if (value is List) return value.join(', ');
    return value.toString();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final values = <String, Object?>{};
    for (final field in widget.fields) {
      switch (field.type) {
        case ApiFieldType.boolean:
          values[field.name] = _booleans[field.name] ?? false;
        case ApiFieldType.choice:
          final value = _choices[field.name];
          if (value != null) values[field.name] = value;
        case ApiFieldType.number:
          final text = _controllers[field.name]!.text.trim();
          if (text.isNotEmpty) values[field.name] = int.parse(text);
        case ApiFieldType.paise:
          final text = _controllers[field.name]!.text.trim();
          if (text.isNotEmpty) values[field.name] = _paise(text);
        case ApiFieldType.date:
          final text = _controllers[field.name]!.text.trim();
          if (text.isNotEmpty) {
            values[field.name] = text.length == 10
                ? text
                : DateTime.parse(text).toUtc().toIso8601String();
          }
        case ApiFieldType.textList:
          final text = _controllers[field.name]!.text.trim();
          if (text.isNotEmpty) {
            values[field.name] = text
                .split(',')
                .map((item) => item.trim())
                .where((item) => item.isNotEmpty)
                .toList(growable: false);
          } else if (field.initialValue != null) {
            values[field.name] = <String>[];
          }
        case ApiFieldType.text ||
            ApiFieldType.multiline ||
            ApiFieldType.email ||
            ApiFieldType.phone:
          final text = _controllers[field.name]!.text.trim();
          if (text.isNotEmpty) values[field.name] = text;
      }
    }
    Navigator.pop(context, values);
  }

  String _paise(String text) {
    final match = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(text);
    if (match == null) {
      throw const FormatException('Enter a valid rupee amount.');
    }
    final rupees = BigInt.parse(match.group(1)!);
    final fraction = (match.group(2) ?? '').padRight(2, '0');
    final paise =
        rupees * BigInt.from(100) +
        BigInt.parse(fraction.isEmpty ? '0' : fraction);
    return paise.toString();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [for (final field in widget.fields) _buildField(field)],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }

  Widget _buildField(ApiField field) {
    if (field.type == ApiFieldType.boolean) {
      return SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(field.label),
        value: _booleans[field.name] ?? false,
        onChanged: (value) => setState(() => _booleans[field.name] = value),
      );
    }
    if (field.type == ApiFieldType.choice) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: AppDropdownFormField<String>(
          label: field.label,
          options: field.options,
          value: _choices[field.name],
          onChanged: (value) => _choices[field.name] = value,
          validator: (value) => field.required && value == null
              ? 'Select ${field.label.toLowerCase()}'
              : null,
        ),
      );
    }

    final keyboardType = switch (field.type) {
      ApiFieldType.number || ApiFieldType.paise =>
        const TextInputType.numberWithOptions(decimal: true),
      ApiFieldType.email => TextInputType.emailAddress,
      ApiFieldType.phone => TextInputType.phone,
      ApiFieldType.date => TextInputType.datetime,
      _ => TextInputType.text,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppTextFormField(
        label: field.label,
        controller: _controllers[field.name],
        keyboardType: keyboardType,
        maxLines: switch (field.type) {
          ApiFieldType.multiline => 4,
          ApiFieldType.textList => 2,
          _ => 1,
        },
        validator: (value) {
          final text = value?.trim() ?? '';
          if (field.required && text.isEmpty) {
            return '${field.label} is required';
          }
          if (field.type == ApiFieldType.number &&
              text.isNotEmpty &&
              int.tryParse(text) == null) {
            return 'Enter a whole number';
          }
          if (field.type == ApiFieldType.paise &&
              text.isNotEmpty &&
              !RegExp(r'^\d+(?:\.\d{1,2})?$').hasMatch(text)) {
            return 'Enter a valid amount with up to 2 decimals';
          }
          if (field.type == ApiFieldType.date &&
              text.isNotEmpty &&
              DateTime.tryParse(text) == null) {
            return 'Enter a date as YYYY-MM-DD';
          }
          return null;
        },
      ),
    );
  }
}

Object? _readValue(ApiRecord record, String path) {
  Object? value = record;
  for (final part in path.split('.')) {
    if (value is Map) {
      value = value[part];
    } else {
      return null;
    }
  }
  return value;
}

String _formatCell(String key, Object? value) {
  if (value == null) return '—';
  if (key == 'capacity' && value is num) return '$value-share';
  if (key.toLowerCase().endsWith('paise')) {
    final paise = BigInt.tryParse(value.toString());
    if (paise != null) {
      final rupees = paise ~/ BigInt.from(100);
      final remainder = (paise % BigInt.from(100)).toString().padLeft(2, '0');
      return '₹$rupees.$remainder';
    }
  }
  if (value is DateTime) return value.toLocal().toString().split('.').first;
  if (value is List) return value.join(', ');
  if (value is Map) {
    if (key == 'proposedValues') {
      return value.entries
          .map((entry) => '${entry.key}: ${entry.value}')
          .join(' · ');
    }
    return value.values.join(' · ');
  }
  final text = value.toString();
  return text.length > 42 ? '${text.substring(0, 39)}…' : text;
}
