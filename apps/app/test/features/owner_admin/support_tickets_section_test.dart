import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/support_tickets_section.dart';

void main() {
  testWidgets('lists organization tickets and submits replies to the API', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final requests = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.method == 'GET') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {
                  'data': [
                    {
                      'id': 'ticket-1',
                      'subject': 'Cannot access invoices',
                      'status': 'OPEN',
                      'priority': 'NORMAL',
                      'updatedAt': '2026-11-28T10:00:00.000Z',
                      'messages': [
                        {
                          'body': 'Please help.',
                          'creator': {'name': 'Owner'},
                        },
                      ],
                    },
                  ],
                  'page': 1,
                  'limit': 20,
                  'total': 1,
                },
              ),
            );
            return;
          }
          handler.resolve(Response<dynamic>(requestOptions: options, data: {}));
        },
      ),
    );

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
                  roleKey: 'owner_admin',
                  roleName: 'Owner/Admin',
                  permissions: const {
                    'support.ticket.read',
                    'support.ticket.create',
                    'support.ticket.reply',
                  },
                  propertyIds: const {},
                  organizationId: 'organization-1',
                  membershipId: 'membership-1',
                ),
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: OrganizationSupportTicketsSection()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cannot access invoices'), findsOneWidget);
    expect(
      requests.any(
        (request) =>
            request.method == 'GET' && request.path == '/support-tickets',
      ),
      isTrue,
    );

    await tester.tap(find.byTooltip('Reply'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'I still need help.');
    await tester.tap(find.text('Send reply'));
    await tester.pumpAndSettle();

    final reply = requests.singleWhere((request) => request.method == 'POST');
    expect(reply.path, '/support-tickets/ticket-1/messages');
    expect(reply.data, {'body': 'I still need help.'});
  });
}

class _TestAuthController extends AuthController {
  _TestAuthController(this._initialState);

  final AuthState _initialState;

  @override
  AuthState build() => _initialState;
}
