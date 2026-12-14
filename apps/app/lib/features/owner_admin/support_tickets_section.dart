import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/dio_provider.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'api_records_section.dart';
import 'owner_admin_api.dart';

class OrganizationSupportTicketsSection extends ConsumerWidget {
  const OrganizationSupportTicketsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = OwnerAdminApi(ref.read(dioProvider));
    return ApiRecordsSection(
      title: 'Support tickets',
      path: '/support-tickets',
      columns: const [
        (key: 'subject', label: 'Subject'),
        (key: 'status', label: 'Status'),
        (key: 'priority', label: 'Priority'),
        (key: 'updatedAt', label: 'Updated'),
      ],
      createPermission: 'support.ticket.create',
      createFields: const [
        ApiField(name: 'subject', label: 'Subject'),
        ApiField(
          name: 'message',
          label: 'Message',
          type: ApiFieldType.multiline,
        ),
      ],
      emptyMessage: 'No support tickets. Create one to contact support.',
      onOpenRecord: (ticket) => _showTicketMessages(context, ticket),
      rowActions: (context, ticket, reload) {
        final ticketId = ticket['id']?.toString();
        if (ticketId == null) return const [];
        return [
          PermissionGate(
            permission: 'support.ticket.reply',
            child: IconButton(
              tooltip: 'Reply',
              icon: const Icon(Icons.reply_outlined),
              onPressed: () => _replyToTicket(context, api, ticketId, reload),
            ),
          ),
        ];
      },
    );
  }
}

Future<void> _replyToTicket(
  BuildContext context,
  OwnerAdminApi api,
  String ticketId,
  VoidCallback reload,
) async {
  try {
    final body = await showDialog<String>(
      context: context,
      builder: (context) => const _TicketReplyDialog(),
    );
    if (body == null || !context.mounted) return;
    await api.post('/support-tickets/$ticketId/messages', {'body': body});
    if (context.mounted) reload();
  } catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_apiErrorMessage(error))));
  }
}

class _TicketReplyDialog extends StatefulWidget {
  const _TicketReplyDialog();

  @override
  State<_TicketReplyDialog> createState() => _TicketReplyDialogState();
}

class _TicketReplyDialogState extends State<_TicketReplyDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reply to support ticket'),
    content: SizedBox(
      width: 460,
      child: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 10000,
        minLines: 3,
        maxLines: 8,
        decoration: const InputDecoration(
          labelText: 'Reply',
          alignLabelWithHint: true,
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
          final value = _controller.text.trim();
          if (value.isNotEmpty) Navigator.pop(context, value);
        },
        child: const Text('Send reply'),
      ),
    ],
  );
}

Future<void> _showTicketMessages(BuildContext context, ApiRecord ticket) async {
  final rawMessages = ticket['messages'];
  final messages = rawMessages is List
      ? rawMessages.whereType<Map>().toList(growable: false)
      : const <Map>[];
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(ticket['subject']?.toString() ?? 'Support ticket'),
      content: SizedBox(
        width: 520,
        height: 360,
        child: messages.isEmpty
            ? const Center(child: Text('No messages on this ticket.'))
            : ListView(
                children: [
                  for (final message in messages)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        message['creator'] is Map
                            ? (message['creator'] as Map)['name']?.toString() ??
                                  'User'
                            : 'User',
                      ),
                      subtitle: Text(message['body']?.toString() ?? ''),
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
