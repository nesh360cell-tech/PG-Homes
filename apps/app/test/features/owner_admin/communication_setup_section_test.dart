import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/communication_setup_section.dart';

void main() {
  for (final (status, label) in const [
    ('NOT_CONFIGURED', 'Not connected'),
    ('CONNECTED', 'Connected'),
    ('ERROR', 'Error'),
  ]) {
    testWidgets('shows the $label email status', (tester) async {
      final harness = _Harness(status: status);
      await harness.pump(tester);
      expect(find.text(label), findsNWidgets(label == 'Not connected' ? 2 : 1));
    });
  }

  for (final (status, label) in const [
    ('NOT_CONFIGURED', 'Not connected'),
    ('PENDING_VERIFICATION', 'Pending'),
    ('CONNECTED', 'Connected'),
    ('ERROR', 'Error'),
  ]) {
    testWidgets('shows WhatsApp $label status', (tester) async {
      final harness = _Harness(
        status: 'NOT_CONFIGURED',
        whatsappStatus: status,
      );
      await harness.pump(tester);
      expect(find.text(label), findsNWidgets(label == 'Not connected' ? 2 : 1));
    });
  }

  testWidgets('hides the section without integrations.manage', (tester) async {
    final harness = _Harness(
      roleKey: 'manager',
      permissions: const {'notifications.view'},
    );
    await harness.pump(tester);

    expect(find.text('Business Communication Setup'), findsNothing);
    expect(harness.requests, isEmpty);
  });

  testWidgets('password is obscured and cleared after a successful save', (
    tester,
  ) async {
    final harness = _Harness();
    await harness.pump(tester);

    final passwordFinder = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.labelText == 'Password',
    );
    expect(tester.widget<TextField>(passwordFinder).obscureText, isTrue);
    await tester.enterText(passwordFinder, 'smtp-secret');
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(passwordFinder).controller?.text, isEmpty);
    final saveRequest = harness.requests.singleWhere(
      (request) =>
          request.method == 'PUT' &&
          request.path == '/integrations/communications/email',
    );
    expect(saveRequest.data['password'], 'smtp-secret');
  });

  testWidgets('automation switches are disabled until email is connected', (
    tester,
  ) async {
    final harness = _Harness(status: 'NOT_CONFIGURED');
    await harness.pump(tester);

    final tile = tester.widget<SwitchListTile>(
      find
          .ancestor(
            of: find.text('Email welcome'),
            matching: find.byType(SwitchListTile),
          )
          .first,
    );
    expect(tile.onChanged, isNull);
    expect(find.text('Available after connection'), findsNWidgets(5));
  });

  testWidgets('automation switches are enabled after email connects', (
    tester,
  ) async {
    final harness = _Harness(status: 'CONNECTED');
    await harness.pump(tester);

    final tile = tester.widget<SwitchListTile>(
      find
          .ancestor(
            of: find.text('Email welcome'),
            matching: find.byType(SwitchListTile),
          )
          .first,
    );
    expect(tile.onChanged, isNotNull);
  });

  testWidgets('WhatsApp automations wait for connection and approval', (
    tester,
  ) async {
    final disconnected = _Harness(
      status: 'CONNECTED',
      whatsappStatus: 'NOT_CONFIGURED',
    );
    await disconnected.pump(tester);
    var tile = tester.widget<SwitchListTile>(
      find.ancestor(
        of: find.text('WhatsApp welcome'),
        matching: find.byType(SwitchListTile),
      ),
    );
    expect(tile.onChanged, isNull);
    expect(find.text('Available after connection'), findsNWidgets(2));

    await tester.pumpWidget(const SizedBox.shrink());
    final pending = _Harness(
      status: 'CONNECTED',
      whatsappStatus: 'CONNECTED',
      welcomeTemplateStatus: 'PENDING',
      reminderTemplateStatus: 'APPROVED',
    );
    await pending.pump(tester);
    tile = tester.widget<SwitchListTile>(
      find.ancestor(
        of: find.text('WhatsApp welcome'),
        matching: find.byType(SwitchListTile),
      ),
    );
    expect(tile.onChanged, isNull);
    expect(find.text('Waiting for Meta template approval'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    final approved = _Harness(
      status: 'CONNECTED',
      whatsappStatus: 'CONNECTED',
      welcomeTemplateStatus: 'APPROVED',
      reminderTemplateStatus: 'APPROVED',
    );
    await approved.pump(tester);
    tile = tester.widget<SwitchListTile>(
      find.ancestor(
        of: find.text('WhatsApp welcome'),
        matching: find.byType(SwitchListTile),
      ),
    );
    expect(tile.onChanged, isNotNull);
  });

  testWidgets('access token is obscured and cleared after saving', (
    tester,
  ) async {
    final harness = _Harness(whatsappStatus: 'NOT_CONFIGURED');
    await harness.pump(tester);
    await tester.ensureVisible(find.text('Connect WhatsApp Business'));
    await tester.tap(find.text('Connect WhatsApp Business'));
    await tester.pumpAndSettle();

    final tokenFinder = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.labelText == 'Access token',
    );
    expect(tester.widget<TextField>(tokenFinder).obscureText, isTrue);
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == 'WABA ID',
      ),
      '123456789',
    );
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Phone Number ID',
      ),
      '987654321',
    );
    await tester.enterText(tokenFinder, 'meta-secret');
    await tester.ensureVisible(find.text('Save credentials'));
    await tester.tap(find.text('Save credentials'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Connect WhatsApp Business'));
    await tester.tap(find.text('Connect WhatsApp Business'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(tokenFinder).controller?.text, isEmpty);
    final saveRequest = harness.requests.singleWhere(
      (request) =>
          request.method == 'PUT' &&
          request.path == '/integrations/communications/whatsapp',
    );
    expect(saveRequest.data['accessToken'], 'meta-secret');
  });

  testWidgets('verifies WhatsApp credentials without sending a message', (
    tester,
  ) async {
    final harness = _Harness(whatsappStatus: 'CONNECTED');
    await harness.pump(tester);
    await tester.ensureVisible(find.text('Verify connection'));
    await tester.tap(find.text('Verify connection'));
    await tester.pumpAndSettle();

    final verifyRequest = harness.requests.singleWhere(
      (request) =>
          request.method == 'POST' &&
          request.path == '/integrations/communications/whatsapp/test',
    );
    expect(verifyRequest.data, isEmpty);
    expect(
      harness.requests.any((request) => request.path.contains('/messages')),
      isFalse,
    );
  });

  testWidgets('retry is only shown with notifications.retry', (tester) async {
    final allowed = _Harness(
      permissions: const {
        'integrations.manage',
        'notifications.view',
        'notifications.retry',
      },
    );
    await allowed.pump(tester);
    expect(find.byTooltip('Retry notification'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Retry notification'));
    await tester.tap(find.byTooltip('Retry notification'));
    await tester.pumpAndSettle();
    expect(
      allowed.requests.any(
        (request) =>
            request.method == 'POST' &&
            request.path == '/notifications/notification-1/retry',
      ),
      isTrue,
    );

    final denied = _Harness(
      permissions: const {'integrations.manage', 'notifications.view'},
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await denied.pump(tester);
    expect(find.byTooltip('Retry notification'), findsNothing);
  });
}

class _Harness {
  _Harness({
    this.status = 'CONNECTED',
    this.whatsappStatus = 'NOT_CONFIGURED',
    this.welcomeTemplateStatus = 'DRAFT',
    this.reminderTemplateStatus = 'DRAFT',
    this.roleKey = 'owner_admin',
    this.permissions = const {
      'integrations.manage',
      'notifications.view',
      'notifications.retry',
    },
  });

  final String status;
  final String whatsappStatus;
  final String welcomeTemplateStatus;
  final String reminderTemplateStatus;
  final String roleKey;
  final Set<String> permissions;
  final requests = <RequestOptions>[];

  Dio get dio {
    final client = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          final response = _response(options);
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: response,
              statusCode: 200,
            ),
          );
        },
      ),
    );
    return client;
  }

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dioProvider.overrideWithValue(dio),
          authControllerProvider.overrideWith(
            () => _TestAuthController(
              AuthState(
                status: AuthStatus.signedIn,
                session: AuthSession(
                  userId: 'owner-1',
                  email: 'owner@example.test',
                  name: 'Owner',
                  roleKey: roleKey,
                  roleName: roleKey == 'manager' ? 'Manager' : 'Owner/Admin',
                  permissions: permissions,
                  propertyIds: const {},
                  organizationId: 'organization-1',
                  membershipId: 'membership-1',
                ),
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: CommunicationSetupSection()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Object _response(RequestOptions request) {
    if (request.path == '/integrations/communications') {
      return {
        'encryptionConfigured': true,
        'email': {
          'status': status,
          'displayName': 'Oak Tree Homes',
          'fromAddress': 'noreply@example.test',
          'config': {
            'host': 'smtp.example.test',
            'port': 587,
            'secure': false,
            'username': 'smtp-user',
          },
          'hasPassword': true,
          'lastError': status == 'ERROR' ? 'Authentication failed' : null,
        },
        'whatsapp': {
          'status': whatsappStatus,
          'displayName': whatsappStatus == 'CONNECTED'
              ? 'Oak Tree Homes'
              : null,
          'fromAddress': whatsappStatus == 'CONNECTED'
              ? '+91 98765 43210'
              : null,
          'config': {
            'wabaId': '123456789',
            'phoneNumberId': '987654321',
            'apiVersion': 'v21.0',
          },
          'hasAccessToken': whatsappStatus != 'NOT_CONFIGURED',
          'templates': [
            {'type': 'TENANT_WELCOME', 'status': welcomeTemplateStatus},
            {'type': 'RENT_REMINDER', 'status': reminderTemplateStatus},
          ],
        },
      };
    }
    if (request.path == '/notification-settings') {
      return {
        'emailWelcomeEnabled': false,
        'emailRentInvoiceEnabled': false,
        'emailRentReminderEnabled': false,
        'whatsappWelcomeEnabled': false,
        'whatsappRentReminderEnabled': false,
        'reminderOffsetsDays': [3],
        'sendHour': 10,
        'timezone': 'Asia/Kolkata',
        'paymentInstructions': null,
      };
    }
    if (request.path == '/notifications') {
      return {
        'data': [
          {
            'id': 'notification-1',
            'type': 'RENT_INVOICE',
            'status': 'FAILED',
            'createdAt': '2026-12-14T10:00:00.000Z',
            'failureReason': 'Mailbox rejected',
            'tenant': {'firstName': 'Ada', 'lastName': 'Lovelace'},
          },
        ],
        'page': 1,
        'limit': 10,
        'total': 1,
      };
    }
    if (request.path == '/integrations/communications/email') {
      return {'status': status, 'hasPassword': true};
    }
    if (request.path == '/integrations/communications/email/test') {
      return {
        'ok': true,
        'message': 'Test email sent.',
        'integration': {'status': 'CONNECTED'},
      };
    }
    if (request.path == '/notifications/notification-1/retry') return {};
    return {};
  }
}

class _TestAuthController extends AuthController {
  _TestAuthController(this._initialState);

  final AuthState _initialState;

  @override
  AuthState build() => _initialState;
}
