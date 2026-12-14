import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/network/dio_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/shared_widgets.dart';
import 'owner_admin_api.dart';

class CommunicationSetupSection extends ConsumerWidget {
  const CommunicationSetupSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => PermissionGate(
    permission: 'integrations.manage',
    child: const _CommunicationSetupContent(),
  );
}

class _CommunicationSetupContent extends ConsumerStatefulWidget {
  const _CommunicationSetupContent();

  @override
  ConsumerState<_CommunicationSetupContent> createState() =>
      _CommunicationSetupSectionState();
}

class _CommunicationSetupSectionState
    extends ConsumerState<_CommunicationSetupContent> {
  final _senderName = TextEditingController();
  final _fromEmail = TextEditingController();
  final _host = TextEditingController();
  final _port = TextEditingController(text: '587');
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _testRecipient = TextEditingController();
  final _paymentInstructions = TextEditingController();
  final _wabaId = TextEditingController();
  final _phoneNumberId = TextEditingController();
  final _accessToken = TextEditingController();
  final _apiVersion = TextEditingController(text: 'v21.0');

  late Future<_CommunicationData> _future;
  final Map<String, Object?> _settings = {};
  bool _secure = false;
  bool _hasPassword = false;
  bool _hasWhatsAppAccessToken = false;
  bool _savingEmail = false;
  bool _testingEmail = false;
  bool _disconnecting = false;
  bool _showWhatsAppForm = false;
  bool _savingWhatsApp = false;
  bool _verifyingWhatsApp = false;
  bool _submittingWhatsAppTemplates = false;
  bool _syncingWhatsAppTemplates = false;
  bool _disconnectingWhatsApp = false;
  bool _savingSettings = false;
  int _logPage = 1;

  OwnerAdminApi get _api => OwnerAdminApi(ref.read(dioProvider));

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void dispose() {
    _senderName.dispose();
    _fromEmail.dispose();
    _host.dispose();
    _port.dispose();
    _username.dispose();
    _password.dispose();
    _testRecipient.dispose();
    _paymentInstructions.dispose();
    _wabaId.dispose();
    _phoneNumberId.dispose();
    _accessToken.dispose();
    _apiVersion.dispose();
    super.dispose();
  }

  Future<_CommunicationData> _load() async {
    final session = ref.read(authControllerProvider).session;
    if (session == null) {
      throw StateError('A signed-in session is required.');
    }
    final results = await Future.wait<Object>([
      _api.getRecord('/integrations/communications'),
      _api.getRecord('/notification-settings'),
      if (session.can('notifications.view'))
        _api.getPage('/notifications', page: _logPage, limit: 10)
      else
        Future<ApiPage>.value(
          const ApiPage(data: [], page: 1, pageSize: 10, total: 0),
        ),
    ]);

    final integrationStatus = results[0] as ApiRecord;
    final email = _asRecord(integrationStatus['email']);
    final whatsapp = _asRecord(integrationStatus['whatsapp']);
    final settings = results[1] as ApiRecord;
    final logs = results[2] as ApiPage;

    _senderName.text = email['displayName']?.toString() ?? '';
    _fromEmail.text = email['fromAddress']?.toString() ?? '';
    final config = _asRecord(email['config']);
    _host.text = config['host']?.toString() ?? '';
    _port.text = config['port']?.toString() ?? '587';
    _username.text = config['username']?.toString() ?? '';
    _secure = config['secure'] == true;
    _hasPassword = email['hasPassword'] == true;
    final whatsappConfig = _asRecord(whatsapp['config']);
    _hasWhatsAppAccessToken = whatsapp['hasAccessToken'] == true;
    _wabaId.text = whatsappConfig['wabaId']?.toString() ?? '';
    _phoneNumberId.text = whatsappConfig['phoneNumberId']?.toString() ?? '';
    _apiVersion.text = whatsappConfig['apiVersion']?.toString() ?? 'v21.0';
    _paymentInstructions.text =
        settings['paymentInstructions']?.toString() ?? '';
    _settings
      ..clear()
      ..addAll(settings);
    return _CommunicationData(
      encryptionConfigured: integrationStatus['encryptionConfigured'] == true,
      email: email,
      whatsapp: whatsapp,
      settings: settings,
      logs: logs,
    );
  }

  void _reload() {
    setState(() {
      _future = _load();
    });
  }

  Future<void> _saveEmail() async {
    final port = int.tryParse(_port.text.trim());
    if (port == null || port < 1 || port > 65535) {
      _showMessage('Enter a valid SMTP port.');
      return;
    }
    setState(() => _savingEmail = true);
    try {
      final payload = <String, Object?>{
        'senderName': _senderName.text.trim(),
        'fromEmail': _fromEmail.text.trim(),
        'host': _host.text.trim(),
        'port': port,
        'secure': _secure,
        if (_username.text.trim().isNotEmpty) 'username': _username.text.trim(),
        if (_password.text.isNotEmpty) 'password': _password.text,
      };
      final email = await _api.put(
        '/integrations/communications/email',
        payload,
      );
      if (!mounted) return;
      _password.clear();
      _hasPassword = email['hasPassword'] == true || _hasPassword;
      _showMessage('Email settings saved. Send a test email to verify them.');
      _reload();
    } catch (error) {
      if (mounted) _showMessage(friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _savingEmail = false);
    }
  }

  Future<void> _sendTestEmail() async {
    setState(() => _testingEmail = true);
    try {
      final result = await _api.post(
        '/integrations/communications/email/test',
        {
          if (_testRecipient.text.trim().isNotEmpty)
            'to': _testRecipient.text.trim(),
        },
      );
      final integration = _asRecord(result['integration']);
      if (!mounted) return;
      _showMessage(
        result['message']?.toString() ?? 'Test email request completed.',
      );
      _reloadWithEmail(integration);
    } catch (error) {
      if (mounted) _showMessage(friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _testingEmail = false);
    }
  }

  void _reloadWithEmail(ApiRecord email) {
    setState(() {
      _future = _load().then((data) {
        return data.withEmail(email);
      });
    });
  }

  Future<void> _disconnectEmail() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect business email?'),
        content: const Text(
          'Email notifications will stop until an email integration is connected again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _disconnecting = true);
    try {
      await _api.delete('/integrations/communications/email');
      if (!mounted) return;
      _password.clear();
      _hasPassword = false;
      _showMessage('Business email disconnected.');
      _reload();
    } catch (error) {
      if (mounted) _showMessage(friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _disconnecting = false);
    }
  }

  Future<void> _saveWhatsApp() async {
    final wabaId = _wabaId.text.trim();
    final phoneNumberId = _phoneNumberId.text.trim();
    if (wabaId.isEmpty || phoneNumberId.isEmpty) {
      _showMessage(
        'Enter the WhatsApp Business Account ID and Phone Number ID.',
      );
      return;
    }
    if (!_hasWhatsAppToken && _accessToken.text.isEmpty) {
      _showMessage('Enter the WhatsApp access token.');
      return;
    }
    setState(() => _savingWhatsApp = true);
    try {
      await _api.put('/integrations/communications/whatsapp', {
        'wabaId': wabaId,
        'phoneNumberId': phoneNumberId,
        if (_accessToken.text.isNotEmpty) 'accessToken': _accessToken.text,
        'apiVersion': _apiVersion.text.trim().isEmpty
            ? 'v21.0'
            : _apiVersion.text.trim(),
      });
      if (!mounted) return;
      _accessToken.clear();
      _showWhatsAppForm = false;
      _showMessage('WhatsApp credentials saved. Verify the connection next.');
      _reload();
    } catch (error) {
      if (mounted) _showMessage(friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _savingWhatsApp = false);
    }
  }

  bool get _hasWhatsAppToken => _hasWhatsAppAccessToken;

  Future<void> _verifyWhatsApp() async {
    setState(() => _verifyingWhatsApp = true);
    try {
      final result = await _api.post(
        '/integrations/communications/whatsapp/test',
        const {},
      );
      if (!mounted) return;
      _showMessage(
        result['message']?.toString() ??
            'WhatsApp connection verified. No message was sent.',
      );
      _reload();
    } catch (error) {
      if (mounted) _showMessage(friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _verifyingWhatsApp = false);
    }
  }

  Future<void> _submitWhatsAppTemplates() async {
    setState(() => _submittingWhatsAppTemplates = true);
    try {
      await ref
          .read(dioProvider)
          .post<dynamic>(
            '/integrations/communications/whatsapp/templates/submit',
          );
      if (!mounted) return;
      _showMessage('WhatsApp templates submitted to Meta.');
      _reload();
    } catch (error) {
      if (mounted) _showMessage(friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _submittingWhatsAppTemplates = false);
    }
  }

  Future<void> _syncWhatsAppTemplates() async {
    setState(() => _syncingWhatsAppTemplates = true);
    try {
      await ref
          .read(dioProvider)
          .post<dynamic>(
            '/integrations/communications/whatsapp/templates/sync',
          );
      if (!mounted) return;
      _showMessage('WhatsApp template status refreshed.');
      _reload();
    } catch (error) {
      if (mounted) _showMessage(friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _syncingWhatsAppTemplates = false);
    }
  }

  Future<void> _disconnectWhatsApp() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect WhatsApp Business?'),
        content: const Text(
          'WhatsApp notifications will stop until a connection is verified again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _disconnectingWhatsApp = true);
    try {
      await _api.delete('/integrations/communications/whatsapp');
      if (!mounted) return;
      _accessToken.clear();
      _showMessage('WhatsApp Business disconnected.');
      _reload();
    } catch (error) {
      if (mounted) _showMessage(friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _disconnectingWhatsApp = false);
    }
  }

  Future<void> _saveSettings() async {
    setState(() => _savingSettings = true);
    try {
      final payload = <String, Object?>{
        'emailWelcomeEnabled': _settings['emailWelcomeEnabled'] == true,
        'emailRentInvoiceEnabled': _settings['emailRentInvoiceEnabled'] == true,
        'emailRentReminderEnabled':
            _settings['emailRentReminderEnabled'] == true,
        'whatsappWelcomeEnabled': _settings['whatsappWelcomeEnabled'] == true,
        'whatsappRentReminderEnabled':
            _settings['whatsappRentReminderEnabled'] == true,
        'reminderOffsetsDays': _offsets,
        'sendHour': _settings['sendHour'] is num
            ? (_settings['sendHour'] as num).toInt()
            : 10,
        'timezone': 'Asia/Kolkata',
        'paymentInstructions': _paymentInstructions.text.trim().isEmpty
            ? null
            : _paymentInstructions.text.trim(),
      };
      final settings = await _api.put('/notification-settings', payload);
      if (!mounted) return;
      _settings
        ..clear()
        ..addAll(settings);
      _paymentInstructions.text =
          settings['paymentInstructions']?.toString() ?? '';
      _showMessage('Automation preferences saved.');
    } catch (error) {
      if (mounted) _showMessage(friendlyErrorMessage(error));
    } finally {
      if (mounted) setState(() => _savingSettings = false);
    }
  }

  Future<void> _retryNotification(ApiRecord log) async {
    final id = log['id']?.toString();
    if (id == null) return;
    try {
      await _api.post('/notifications/$id/retry', const {});
      if (!mounted) return;
      _showMessage('Notification queued for retry.');
      _reload();
    } catch (error) {
      if (mounted) _showMessage(friendlyErrorMessage(error));
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_CommunicationData>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return ErrorState(
          message: friendlyErrorMessage(snapshot.error!),
          onRetry: _reload,
        );
      }
      if (!snapshot.hasData) {
        return const LoadingState(message: 'Loading communication settings...');
      }
      final data = snapshot.data!;
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PageHeader(
                  title: 'Business Communication Setup',
                  subtitle: 'Configure email delivery and tenant notification preferences.',
                  trailing: IconButton(
                    tooltip: 'Refresh communication settings',
                    onPressed: _reload,
                    icon: const Icon(Icons.refresh),
                  ),
                ),
                const SizedBox(height: 18),
                if (!data.encryptionConfigured) ...[
                  _warningBanner(
                    'Secure storage is not configured on the server',
                  ),
                  const SizedBox(height: 16),
                ],
                _emailCard(data),
                const SizedBox(height: 16),
                _whatsAppCard(data),
                const SizedBox(height: 16),
                _automationCard(data),
                if (ref
                        .watch(authControllerProvider)
                        .session
                        ?.can('notifications.view') ??
                    false) ...[
                  const SizedBox(height: 16),
                  _deliveryLog(data),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _emailCard(_CommunicationData data) {
    final email = data.email;
    final status = _status(email['status']?.toString());
    return _panel(
      title: 'Email',
      icon: Icons.email_outlined,
      trailing: AppStatusChip(status: status.$1, label: status.$2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (email['lastError'] != null &&
              email['lastError'].toString().isNotEmpty) ...[
            _warningBanner(email['lastError'].toString()),
            const SizedBox(height: 12),
          ],
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth < 620
                  ? constraints.maxWidth
                  : (constraints.maxWidth - 12) / 2;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _formField(
                    'Sender name',
                    _senderName,
                    width,
                    enabled: data.encryptionConfigured,
                  ),
                  _formField(
                    'From email',
                    _fromEmail,
                    width,
                    keyboardType: TextInputType.emailAddress,
                    enabled: data.encryptionConfigured,
                  ),
                  _formField(
                    'SMTP host',
                    _host,
                    width,
                    enabled: data.encryptionConfigured,
                  ),
                  _formField(
                    'Port',
                    _port,
                    width,
                    keyboardType: TextInputType.number,
                    enabled: data.encryptionConfigured,
                  ),
                  _formField(
                    'Username',
                    _username,
                    width,
                    enabled: data.encryptionConfigured,
                  ),
                  _formField(
                    'Password',
                    _password,
                    width,
                    obscureText: true,
                    hintText: _hasPassword
                        ? 'Saved - leave blank to keep'
                        : null,
                    enabled: data.encryptionConfigured,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Use SSL/TLS (port 465)'),
            value: _secure,
            onChanged: data.encryptionConfigured
                ? (value) => setState(() {
                    _secure = value;
                    _port.text = value ? '465' : '587';
                  })
                : null,
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 520;
              final testField = SizedBox(
                width: compact ? constraints.maxWidth : 260,
                child: TextField(
                  controller: _testRecipient,
                  keyboardType: TextInputType.emailAddress,
                  enabled: data.encryptionConfigured,
                  decoration: const InputDecoration(
                    labelText: 'Send test to (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              );
              final actions = Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton(
                    onPressed: data.encryptionConfigured && !_savingEmail
                        ? _saveEmail
                        : null,
                    child: Text(_savingEmail ? 'Saving...' : 'Save'),
                  ),
                  OutlinedButton.icon(
                    onPressed: data.encryptionConfigured && !_testingEmail
                        ? _sendTestEmail
                        : null,
                    icon: const Icon(Icons.send_outlined),
                    label: Text(
                      _testingEmail ? 'Sending...' : 'Send test email',
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _disconnecting ? null : _disconnectEmail,
                    icon: const Icon(Icons.link_off),
                    label: Text(
                      _disconnecting ? 'Disconnecting...' : 'Disconnect',
                    ),
                  ),
                ],
              );
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [testField, const SizedBox(height: 12), actions],
                );
              }
              return Wrap(
                alignment: WrapAlignment.spaceBetween,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [testField, actions],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _whatsAppCard(_CommunicationData data) {
    final whatsapp = data.whatsapp;
    final status = _whatsAppStatus(whatsapp['status']?.toString());
    final connected = status.$2 == 'Connected';
    final businessName = whatsapp['displayName']?.toString();
    final displayNumber = whatsapp['fromAddress']?.toString();
    final templates = whatsapp['templates'] is List
        ? (whatsapp['templates'] as List)
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList(growable: false)
        : const <ApiRecord>[];
    ApiRecord template(String type) => templates.firstWhere(
      (item) => item['type']?.toString() == type,
      orElse: () => const <String, dynamic>{},
    );

    return _panel(
      title: 'WhatsApp',
      icon: Icons.chat_outlined,
      trailing: AppStatusChip(status: status.$1, label: status.$2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _detailLine(
            'Display number',
            displayNumber == null || displayNumber.isEmpty
                ? '—'
                : displayNumber,
          ),
          _detailLine(
            'Business name',
            businessName == null || businessName.isEmpty ? '—' : businessName,
          ),
          if (whatsapp['lastError'] != null &&
              whatsapp['lastError'].toString().isNotEmpty) ...[
            const SizedBox(height: 8),
            _warningBanner(whatsapp['lastError'].toString()),
          ],
          const SizedBox(height: 8),
          for (final (type, title) in const [
            ('TENANT_WELCOME', 'WhatsApp welcome template'),
            ('RENT_REMINDER', 'WhatsApp rent reminder template'),
          ])
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(title),
              subtitle: Text(
                template(type)['rejectionReason']?.toString() ?? '',
              ),
              trailing: AppStatusChip(
                status: template(type)['status']?.toString() ?? 'DRAFT',
                label: _humanize(
                  template(type)['status']?.toString() ?? 'DRAFT',
                ),
              ),
            ),
          if (_showWhatsAppForm) ...[
            const Divider(),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth < 620
                    ? constraints.maxWidth
                    : (constraints.maxWidth - 12) / 2;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _whatsAppFormField('WABA ID', _wabaId, width),
                    _whatsAppFormField(
                      'Phone Number ID',
                      _phoneNumberId,
                      width,
                    ),
                    _whatsAppFormField(
                      'Access token',
                      _accessToken,
                      width,
                      obscureText: true,
                      hintText: _hasWhatsAppToken
                          ? 'Saved - leave blank to keep'
                          : null,
                    ),
                    _whatsAppFormField('API version', _apiVersion, width),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
          ],
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (!_showWhatsAppForm)
                OutlinedButton.icon(
                  onPressed: () => setState(() => _showWhatsAppForm = true),
                  icon: const Icon(Icons.link),
                  label: const Text('Connect WhatsApp Business'),
                ),
              if (_showWhatsAppForm) ...[
                FilledButton(
                  onPressed: _savingWhatsApp ? null : _saveWhatsApp,
                  child: Text(
                    _savingWhatsApp ? 'Saving...' : 'Save credentials',
                  ),
                ),
                TextButton(
                  onPressed: _savingWhatsApp
                      ? null
                      : () {
                          _accessToken.clear();
                          setState(() => _showWhatsAppForm = false);
                        },
                  child: const Text('Cancel'),
                ),
              ],
              OutlinedButton(
                onPressed: _hasWhatsAppToken && !_verifyingWhatsApp
                    ? _verifyWhatsApp
                    : null,
                child: Text(
                  _verifyingWhatsApp ? 'Verifying...' : 'Verify connection',
                ),
              ),
              OutlinedButton(
                onPressed: connected && !_submittingWhatsAppTemplates
                    ? _submitWhatsAppTemplates
                    : null,
                child: Text(
                  _submittingWhatsAppTemplates
                      ? 'Submitting...'
                      : 'Submit templates',
                ),
              ),
              OutlinedButton(
                onPressed: connected && !_syncingWhatsAppTemplates
                    ? _syncWhatsAppTemplates
                    : null,
                child: Text(
                  _syncingWhatsAppTemplates
                      ? 'Refreshing...'
                      : 'Refresh template status',
                ),
              ),
              TextButton.icon(
                onPressed:
                    status.$2 != 'Not connected' && !_disconnectingWhatsApp
                    ? _disconnectWhatsApp
                    : null,
                icon: const Icon(Icons.link_off),
                label: Text(
                  _disconnectingWhatsApp ? 'Disconnecting...' : 'Disconnect',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _automationCard(_CommunicationData data) {
    final connected =
        data.email['status']?.toString().toUpperCase() == 'CONNECTED';
    final whatsAppConnected =
        data.whatsapp['status']?.toString().toUpperCase() == 'CONNECTED';
    final selectedOffsets = _offsets;
    final sendHour = _settings['sendHour'] is num
        ? (_settings['sendHour'] as num).toInt()
        : 10;
    return _panel(
      title: 'Automation preferences',
      icon: Icons.notifications_active_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (key, title) in const [
            ('emailWelcomeEnabled', 'Email welcome'),
            ('emailRentInvoiceEnabled', 'Email rent invoice'),
            ('emailRentReminderEnabled', 'Email rent reminders'),
          ])
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(title),
              subtitle: connected
                  ? null
                  : const Text('Available after connection'),
              value: _settings[key] == true,
              onChanged: connected && !_savingSettings
                  ? (value) => setState(() => _settings[key] = value)
                  : null,
            ),
          for (final (key, title, type) in const [
            ('whatsappWelcomeEnabled', 'WhatsApp welcome', 'TENANT_WELCOME'),
            (
              'whatsappRentReminderEnabled',
              'WhatsApp rent reminder',
              'RENT_REMINDER',
            ),
          ])
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(title),
              subtitle: !whatsAppConnected
                  ? const Text('Available after connection')
                  : !_isTemplateApproved(data.whatsapp, type)
                  ? const Text('Waiting for Meta template approval')
                  : null,
              value: _settings[key] == true,
              onChanged:
                  whatsAppConnected &&
                      _isTemplateApproved(data.whatsapp, type) &&
                      !_savingSettings
                  ? (value) => setState(() => _settings[key] = value)
                  : null,
            ),
          for (final title in const [
            'Email payment confirmation',
            'WhatsApp payment confirmation',
          ])
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(title),
              subtitle: const Text('Coming with online payments'),
              value: false,
              onChanged: null,
            ),
          const SizedBox(height: 8),
          Text('Reminder days', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final (offset, label) in const [
                (3, '3 days before'),
                (0, 'On due date'),
                (-2, '2 days after'),
              ])
                FilterChip(
                  label: Text(label),
                  selected: selectedOffsets.contains(offset),
                  onSelected: _savingSettings
                      ? null
                      : (selected) {
                          setState(() {
                            final updated = [..._offsets];
                            if (selected) {
                              if (updated.length < 5) updated.add(offset);
                            } else {
                              updated.remove(offset);
                            }
                            _settings['reminderOffsetsDays'] = updated;
                          });
                        },
                ),
            ],
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: sendHour.clamp(0, 23),
            decoration: const InputDecoration(
              labelText: 'Send hour (India time)',
              border: OutlineInputBorder(),
            ),
            items: [
              for (var hour = 0; hour < 24; hour++)
                DropdownMenuItem(
                  value: hour,
                  child: Text('${hour.toString().padLeft(2, '0')}:00 IST'),
                ),
            ],
            onChanged: _savingSettings
                ? null
                : (value) {
                    if (value != null) {
                      setState(() => _settings['sendHour'] = value);
                    }
                  },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _paymentInstructions,
            minLines: 2,
            maxLines: 4,
            maxLength: 5000,
            decoration: const InputDecoration(
              labelText: 'Payment instructions',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: _savingSettings ? null : _saveSettings,
              child: Text(_savingSettings ? 'Saving...' : 'Save preferences'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _deliveryLog(_CommunicationData data) {
    final canRetry =
        ref.watch(authControllerProvider).session?.can('notifications.retry') ??
        false;
    return _panel(
      title: 'Delivery log',
      icon: Icons.outbox_outlined,
      trailing: Text('${data.logs.total} total'),
      child: Column(
        children: [
          if (data.logs.data.isEmpty)
            const EmptyState(message: 'No email notifications yet.')
          else
            for (final log in data.logs.data) _logTile(log, canRetry),
          if (data.logs.total > data.logs.pageSize)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: 'Previous page',
                  onPressed: _logPage > 1
                      ? () {
                          setState(() {
                            _logPage--;
                            _future = _load();
                          });
                        }
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('${data.logs.page}'),
                IconButton(
                  tooltip: 'Next page',
                  onPressed:
                      data.logs.page * data.logs.pageSize < data.logs.total
                      ? () {
                          setState(() {
                            _logPage++;
                            _future = _load();
                          });
                        }
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _logTile(ApiRecord log, bool canRetry) {
    final tenant = _asRecord(log['tenant']);
    final tenantName = [
      tenant['firstName'],
      tenant['lastName'],
    ].where((part) => part != null && part.toString().isNotEmpty).join(' ');
    final status = log['status']?.toString() ?? 'UNKNOWN';
    final reason = log['failureReason'] ?? log['skipReason'];
    final retryable = status == 'FAILED' || status == 'SKIPPED';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(_humanize(log['type']?.toString() ?? 'Notification')),
        subtitle: Text(
          [
            if (tenantName.isNotEmpty) tenantName,
            _formatTimestamp(log['createdAt']),
            if (reason != null && reason.toString().isNotEmpty)
              reason.toString(),
          ].join(' · '),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AppStatusChip(status: status, label: _humanize(status)),
            if (canRetry && retryable)
              IconButton(
                tooltip: 'Retry notification',
                onPressed: () => _retryNotification(log),
                icon: const Icon(Icons.refresh),
              ),
          ],
        ),
      ),
    );
  }

  Widget _formField(
    String label,
    TextEditingController controller,
    double width, {
    TextInputType? keyboardType,
    bool obscureText = false,
    String? hintText,
    required bool enabled,
  }) => SizedBox(
    width: width,
    child: TextField(
      controller: controller,
      keyboardType: keyboardType,
      obscureText: obscureText,
      enabled: enabled && !_savingEmail,
      decoration: InputDecoration(
        labelText: label,
        hintText: hintText,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  Widget _whatsAppFormField(
    String label,
    TextEditingController controller,
    double width, {
    bool obscureText = false,
    String? hintText,
  }) => SizedBox(
    width: width,
    child: TextField(
      controller: controller,
      obscureText: obscureText,
      enabled: !_savingWhatsApp,
      decoration: InputDecoration(
        labelText: label,
        hintText: hintText,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  Widget _detailLine(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        SizedBox(
          width: 130,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );

  Widget _panel({
    required String title,
    required IconData icon,
    required Widget child,
    Widget? trailing,
  }) => Card(
    color: Colors.white,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: const BorderSide(color: Color(0xFFE6E8F2)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    ),
  );

  Widget _warningBanner(String message) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFFEF0D7),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.warning_amber_outlined, color: Color(0xFFB45309)),
        const SizedBox(width: 8),
        Expanded(child: Text(message)),
      ],
    ),
  );

  List<int> get _offsets {
    final value = _settings['reminderOffsetsDays'];
    if (value is List) {
      return value.whereType<num>().map((item) => item.toInt()).toList();
    }
    return const [3];
  }

  static (String, String) _status(String? value) =>
      switch (value?.toUpperCase()) {
        'CONNECTED' => ('active', 'Connected'),
        'ERROR' => ('failed', 'Error'),
        _ => ('inactive', 'Not connected'),
      };

  static (String, String) _whatsAppStatus(String? value) =>
      switch (value?.toUpperCase()) {
        'CONNECTED' => ('active', 'Connected'),
        'PENDING_VERIFICATION' || 'PENDING' => ('pending', 'Pending'),
        'ERROR' => ('failed', 'Error'),
        _ => ('inactive', 'Not connected'),
      };

  static bool _isTemplateApproved(ApiRecord whatsapp, String type) {
    final templates = whatsapp['templates'];
    if (templates is! List) return false;
    return templates.whereType<Map>().any(
      (template) =>
          template['type']?.toString() == type &&
          template['status']?.toString().toUpperCase() == 'APPROVED',
    );
  }

  static ApiRecord _asRecord(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  static String _humanize(String value) => value
      .split('_')
      .map(
        (part) => part.isEmpty
            ? part
            : '${part[0]}${part.substring(1).toLowerCase()}',
      )
      .join(' ');

  static String _formatTimestamp(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return 'Time unavailable';
    final local = date.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/'
        '${local.month.toString().padLeft(2, '0')}/${local.year} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }
}

class _CommunicationData {
  const _CommunicationData({
    required this.encryptionConfigured,
    required this.email,
    required this.whatsapp,
    required this.settings,
    required this.logs,
  });

  final bool encryptionConfigured;
  final ApiRecord email;
  final ApiRecord whatsapp;
  final ApiRecord settings;
  final ApiPage logs;

  _CommunicationData withEmail(ApiRecord value) => _CommunicationData(
    encryptionConfigured: encryptionConfigured,
    email: value,
    whatsapp: whatsapp,
    settings: settings,
    logs: logs,
  );
}
