import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/core/theme/app_theme.dart';
import 'package:hostel_app/features/owner_admin/complaint_tickets_section.dart';

const _session = AuthSession(
  userId: 'owner-a',
  email: 'owner@example.test',
  name: 'Owner',
  roleKey: 'owner_admin',
  roleName: 'Owner',
  permissions: {
    'complaint.manage',
    'complaint.create',
    'organization.update',
    'export.create',
  },
  propertyIds: {'property-a'},
  organizationId: 'org-a',
  membershipId: 'membership-a',
);

void main() {
  testWidgets(
    'renders complaint tickets at mobile, tablet, and desktop widths',
    (tester) async {
      final requests = <RequestOptions>[];
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            final data = options.path.endsWith('/summary')
                ? {
                    'total': 1,
                    'open': 1,
                    'inProgress': 0,
                    'resolved': 0,
                    'overdue': 0,
                    'slaHours': 48,
                    'categories': [
                      {'category': 'Maintenance', 'count': 1},
                    ],
                    'trend': [
                      {'month': '2026-07', 'count': 0},
                      {'month': '2026-08', 'count': 0},
                      {'month': '2026-09', 'count': 0},
                      {'month': '2026-10', 'count': 0},
                      {'month': '2026-11', 'count': 0},
                      {'month': '2026-12', 'count': 1},
                    ],
                    'resolution': {
                      'resolvedCount': 0,
                      'onTimeCount': 0,
                      'onTimePercent': null,
                      'averageResolutionHours': null,
                      'breaches': 0,
                    },
                  }
                : {
                    'data': [
                      {
                        'id': 'complaint-a',
                        'ticketNumber': 1,
                        'propertyId': 'property-a',
                        'property': {
                          'id': 'property-a',
                          'name': 'Oak Tree Homes',
                        },
                        'subject': 'Bathroom tap is leaking',
                        'description': 'The bathroom tap is leaking.',
                        'category': 'Maintenance',
                        'priority': 'MEDIUM',
                        'status': 'OPEN',
                        'createdAt': '2026-12-12T10:00:00.000Z',
                        'tenant': {
                          'firstName': 'Aanya',
                          'lastName': 'Sharma',
                          'allocations': [
                            {
                              'bed': {
                                'name': 'Bed 1',
                                'room': {'name': 'Room 2'},
                              },
                            },
                          ],
                        },
                        'messages': [
                          {
                            'body': 'The bathroom tap is leaking.',
                            'createdAt': '2026-12-12T10:00:00.000Z',
                            'creator': {'name': 'Aanya Sharma'},
                          },
                        ],
                      },
                    ],
                    'page': 1,
                    'limit': 100,
                    'total': 1,
                    'totalPages': 1,
                  };
            handler.resolve(
              Response<dynamic>(requestOptions: options, data: data),
            );
          },
        ),
      );

      tester.view.physicalSize = const Size(360, 2800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dioProvider.overrideWithValue(dio),
            authControllerProvider.overrideWith(
              () => _TestAuthController(
                const AuthState(status: AuthStatus.signedIn, session: _session),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(
              body: ComplaintTicketsSection(
                properties: [
                  {'id': 'property-a', 'name': 'Oak Tree Homes'},
                ],
                propertyId: 'property-a',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Support Tickets'), findsOneWidget);
      expect(find.text('Bathroom tap is leaking'), findsWidgets);
      expect(find.text('TKT-00001'), findsWidgets);
      expect(
        requests.any(
          (request) =>
              request.path == '/properties/property-a/complaints/summary',
        ),
        isTrue,
      );

      for (final width in [768.0, 1280.0]) {
        tester.view.physicalSize = Size(width, 1200);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );
}

class _TestAuthController extends AuthController {
  _TestAuthController(this._state);

  final AuthState _state;

  @override
  AuthState build() => _state;
}
