import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/core/theme/app_theme.dart';
import 'package:hostel_app/features/owner_admin/owner_admin_intake_workspace.dart';

const _session = AuthSession(
  userId: 'owner-a',
  email: 'owner@example.test',
  name: 'Owner',
  roleKey: 'owner_admin',
  roleName: 'Owner',
  permissions: {
    'property.read',
    'lead.manage',
    'intake.read',
    'intake.review',
    'allocation.create',
  },
  propertyIds: {'property-a'},
  organizationId: 'org-a',
  membershipId: 'membership-a',
);
const _property = <String, Object?>{
  'id': 'property-a',
  'name': 'Oak Tree Homes',
};

void main() {
  testWidgets(
    'renders responsive Intake workspace and requests scoped records',
    (tester) async {
      final requests = <RequestOptions>[];
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            final data = options.path.endsWith('/summary')
                ? _summary
                : {
                    'data': [
                      {
                        'id': 'lead-a',
                        'kind': 'LEAD',
                        'name': 'Aanya Sharma',
                        'phone': '+91 98765 43210',
                        'email': 'aanya@example.test',
                        'propertyId': 'property-a',
                        'property': {
                          'id': 'property-a',
                          'name': 'Oak Tree Homes',
                        },
                        'requirement': 'Single bed',
                        'source': 'Website',
                        'status': 'NEW',
                        'createdAt': '2026-12-01T10:00:00.000Z',
                      },
                    ],
                    'page': 1,
                    'limit': 100,
                    'total': 1,
                  };
            handler.resolve(
              Response<dynamic>(requestOptions: options, data: data),
            );
          },
        ),
      );

      tester.view.physicalSize = const Size(360, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_app(dio));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Intake'), findsOneWidget);
      expect(find.text('Intake Pipeline'), findsOneWidget);
      expect(find.text('Aanya Sharma'), findsOneWidget);

      for (final width in [768.0, 1280.0]) {
        tester.view.physicalSize = Size(width, 1200);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tester.tap(find.text('Applications (8)'));
      await tester.pumpAndSettle();
      expect(
        requests.any(
          (request) =>
              request.path ==
                  '/properties/property-a/intake-workspace/records' &&
              request.queryParameters['tab'] == 'APPLICATIONS',
        ),
        isTrue,
      );
      expect(
        requests.every(
          (request) =>
              !request.path.contains('/intake-workspace') ||
              request.path.contains('/properties/property-a/'),
        ),
        isTrue,
      );
    },
  );

  testWidgets('adding an enquiry reloads it into the real records list', (
    tester,
  ) async {
    final requests = <RequestOptions>[];
    var created = false;
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.method == 'POST') {
            created = true;
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {'id': 'lead-created'},
              ),
            );
            return;
          }
          final data = options.path.endsWith('/summary')
              ? _summary
              : {
                  'data': created
                      ? [
                          {
                            'id': 'lead-created',
                            'kind': 'LEAD',
                            'name': 'Riya Patel',
                            'phone': '+91 90000 11111',
                            'propertyId': 'property-a',
                            'property': {
                              'id': 'property-a',
                              'name': 'Oak Tree Homes',
                            },
                            'requirement': 'Shared room',
                            'source': 'Website',
                            'status': 'NEW',
                            'createdAt': '2026-12-12T10:00:00.000Z',
                          },
                        ]
                      : <Object?>[],
                  'page': 1,
                  'limit': 100,
                  'total': created ? 1 : 0,
                };
          handler.resolve(
            Response<dynamic>(requestOptions: options, data: data),
          );
        },
      ),
    );
    tester.view.physicalSize = const Size(360, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_app(dio));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Enquiry').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'Riya Patel');
    await tester.enterText(find.byType(TextFormField).at(1), '+91 90000 11111');
    await tester.tap(find.text('Add Enquiry').last);
    await tester.pumpAndSettle();

    expect(
      requests.any(
        (request) =>
            request.method == 'POST' &&
            request.path == '/properties/property-a/leads' &&
            (request.data as Map<String, Object?>)['name'] == 'Riya Patel',
      ),
      isTrue,
    );
    expect(find.text('Riya Patel'), findsOneWidget);
    expect(
      requests.where(
        (request) =>
            request.path == '/properties/property-a/intake-workspace/records',
      ),
      hasLength(2),
    );
  });
}

Widget _app(Dio dio) => ProviderScope(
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
      body: IntakeWorkspaceSection(
        properties: [_property],
        propertyId: 'property-a',
      ),
    ),
  ),
);

const _summary = {
  'enquiries': 7,
  'applications': 8,
  'shortlisted': 2,
  'converted': 1,
  'followUps': 3,
  'trends': {
    'enquiries': {'current': 7, 'previous': 4, 'percentage': 75},
    'applications': {'current': 8, 'previous': 6, 'percentage': 33},
    'shortlisted': {'current': 2, 'previous': 1, 'percentage': 100},
    'converted': {'current': 1, 'previous': 0, 'percentage': null},
    'followUps': {'current': 3, 'previous': 2, 'percentage': 50},
  },
  'pipeline': {
    'enquiries': 7,
    'applications': 8,
    'shortlisted': 2,
    'converted': 1,
  },
  'trend': [
    {'month': '2026-07', 'count': 1},
    {'month': '2026-08', 'count': 1},
    {'month': '2026-09', 'count': 1},
    {'month': '2026-10', 'count': 1},
    {'month': '2026-11', 'count': 1},
    {'month': '2026-12', 'count': 2},
  ],
  'sources': [
    {'source': 'Website', 'count': 7},
  ],
};

class _TestAuthController extends AuthController {
  _TestAuthController(this._state);

  final AuthState _state;

  @override
  AuthState build() => _state;
}
