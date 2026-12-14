import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/dio_provider.dart';
import '../../../shared/widgets/shared_widgets.dart';
import '../../owner_admin/owner_admin_api.dart';

class PublicPropertiesScreen extends ConsumerStatefulWidget {
  const PublicPropertiesScreen({super.key});

  @override
  ConsumerState<PublicPropertiesScreen> createState() =>
      _PublicPropertiesScreenState();
}

class _PublicPropertiesScreenState
    extends ConsumerState<PublicPropertiesScreen> {
  static const _pageSize = 12;

  int _page = 1;
  late Future<ApiPage> _propertiesFuture;

  @override
  void initState() {
    super.initState();
    _propertiesFuture = _loadProperties();
  }

  Future<ApiPage> _loadProperties() async {
    final response = await ref
        .read(dioProvider)
        .get<dynamic>(
          '/public/properties',
          queryParameters: {'page': _page, 'limit': _pageSize},
          options: Options(extra: const {'skipAuth': true}),
        );
    return ApiPage.fromResponse(response.data);
  }

  void _reload() {
    setState(() {
      _propertiesFuture = _loadProperties();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Find a hostel'),
      actions: [
        TextButton.icon(
          onPressed: () => context.go('/login'),
          icon: const Icon(Icons.login),
          label: const Text('Sign in'),
        ),
      ],
    ),
    body: FutureBuilder<ApiPage>(
      future: _propertiesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LoadingState(message: 'Loading properties…');
        }
        if (snapshot.hasError) {
          return ErrorState(
            message: _apiErrorMessage(snapshot.error!),
            onRetry: _reload,
          );
        }
        final result = snapshot.requireData;
        if (result.total == 0) {
          return const EmptyState(
            message: 'No publicly listed properties are available.',
            icon: Icons.apartment,
          );
        }
        final totalPages =
            (result.total + result.pageSize - 1) ~/ result.pageSize;

        return Column(
          children: [
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(20),
                itemCount: result.data.length,
                itemBuilder: (context, index) {
                  final property = result.data[index];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: ListTile(
                      contentPadding: const EdgeInsets.all(16),
                      leading: const Icon(Icons.apartment_outlined, size: 32),
                      title: Text(
                        property['name']?.toString() ?? 'Property',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          property['address']?.toString() ??
                              'Address available on enquiry.',
                        ),
                      ),
                      trailing: FilledButton(
                        onPressed: () => _startEnquiry(property),
                        child: const Text('Enquire'),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (totalPages > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'Previous page',
                      onPressed: _page > 1
                          ? () => _changePage(_page - 1)
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text('Page ${result.page} of $totalPages'),
                    IconButton(
                      tooltip: 'Next page',
                      onPressed: _page < totalPages
                          ? () => _changePage(_page + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    ),
  );

  void _changePage(int page) {
    setState(() {
      _page = page;
      _propertiesFuture = _loadProperties();
    });
  }

  Future<void> _startEnquiry(ApiRecord property) async {
    final propertyId = property['id']?.toString();
    if (propertyId == null) return;
    final values = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (context) => _EnquiryDialog(
        propertyName: property['name']?.toString() ?? 'property',
      ),
    );
    if (values == null || !mounted) return;

    try {
      await ref
          .read(dioProvider)
          .post<dynamic>(
            '/public/enquiry',
            data: {'propertyId': propertyId, ...values},
            options: Options(extra: const {'skipAuth': true}),
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your enquiry has been sent.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_apiErrorMessage(error))));
    }
  }
}

class _EnquiryDialog extends StatefulWidget {
  const _EnquiryDialog({required this.propertyName});

  final String propertyName;

  @override
  State<_EnquiryDialog> createState() => _EnquiryDialogState();
}

class _EnquiryDialogState extends State<_EnquiryDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _messageController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final email = _emailController.text.trim();
    final phone = _phoneController.text.trim();
    Navigator.pop(context, <String, Object?>{
      'name': _nameController.text.trim(),
      if (email.isNotEmpty) 'email': email,
      if (phone.isNotEmpty) 'phone': phone,
      'message': _messageController.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('Enquire about ${widget.propertyName}'),
    content: Form(
      key: _formKey,
      child: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _nameController,
              maxLength: 160,
              decoration: const InputDecoration(labelText: 'Your name'),
              validator: (value) =>
                  (value?.trim().length ?? 0) < 2 ? 'Enter your name' : null,
            ),
            TextFormField(
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              maxLength: 254,
              decoration: const InputDecoration(labelText: 'Email (optional)'),
              validator: (value) {
                final email = value?.trim() ?? '';
                if (email.isEmpty && _phoneController.text.trim().isEmpty) {
                  return 'Provide an email or phone number';
                }
                if (email.isNotEmpty &&
                    !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
                  return 'Enter a valid email address';
                }
                return null;
              },
            ),
            TextFormField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              maxLength: 20,
              decoration: const InputDecoration(labelText: 'Phone (optional)'),
              validator: (value) {
                final phone = value?.trim() ?? '';
                if (phone.isEmpty && _emailController.text.trim().isEmpty) {
                  return 'Provide an email or phone number';
                }
                if (phone.isNotEmpty &&
                    !RegExp(r'^\+?[0-9 ()-]{7,20}$').hasMatch(phone)) {
                  return 'Enter a valid phone number';
                }
                return null;
              },
            ),
            TextFormField(
              controller: _messageController,
              maxLength: 5000,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'How can we help?',
                alignLabelWithHint: true,
              ),
              validator: (value) =>
                  (value?.trim().length ?? 0) < 3 ? 'Enter a message' : null,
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
      FilledButton(onPressed: _submit, child: const Text('Send enquiry')),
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
