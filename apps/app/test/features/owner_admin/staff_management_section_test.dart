import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/owner_admin_staff_section.dart';

void main() {
  testWidgets('staff cards and role tabs use scoped, password-free data', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final requests = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: _responseFor(options),
            ),
          );
        },
      ),
    );

    await tester.pumpWidget(_app(dio, propertyId: 'property-a'));
    await tester.pumpAndSettle();

    expect(find.text('Staff & Roles'), findsOneWidget);
    expect(find.text('Rohan Verma'), findsOneWidget);
    expect(find.text('Property Manager'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('secret-password-hash'), findsNothing);
    expect(requests.first.queryParameters, {
      'propertyId': 'property-a',
      'status': 'ALL',
      'page': 1,
      'limit': 100,
    });
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('Roles (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Roles (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Property Manager'), findsOneWidget);
    expect(find.text('1 permissions · 1 staff · System role'), findsOneWidget);

    for (final width in [768.0, 1280.0]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Staff Members (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Rohan Verma'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('role form hides unheld grants and displays backend rejection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final requests = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.method == 'POST' && options.path == '/staff/roles') {
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response<dynamic>(
                  requestOptions: options,
                  statusCode: 403,
                  data: {
                    'code': 'FORBIDDEN',
                    'message': 'Cannot grant permission(s) the actor does not hold: payment.refund',
                  },
                ),
              ),
            );
            return;
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: _responseFor(options),
            ),
          );
        },
      ),
    );

    await tester.pumpWidget(_app(dio));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create Role'));
    await tester.pumpAndSettle();

    final refundTile = tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, 'Refund'),
    );
    expect(refundTile.onChanged, isNull);
    await tester.ensureVisible(find.widgetWithText(CheckboxListTile, 'Read'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Read'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'Front Desk');
    await tester.enterText(fields.last, 'Role setup');
    await tester.tap(find.widgetWithText(FilledButton, 'Create role'));
    await tester.pumpAndSettle();

    final createRequest = requests.singleWhere(
      (request) => request.method == 'POST' && request.path == '/staff/roles',
    );
    expect(createRequest.data, {
      'name': 'Front Desk',
      'permissions': ['tenant.read'],
      'reason': 'Role setup',
    });
    expect(
      find.text(
        'Cannot grant permission(s) the actor does not hold: payment.refund',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}

Widget _app(Dio dio, {String? propertyId}) => ProviderScope(
  overrides: [
    dioProvider.overrideWithValue(dio),
    authControllerProvider.overrideWith(
      () => _StaffAuthController(
        AuthState(
          status: AuthStatus.signedIn,
          session: AuthSession(
            userId: 'owner-a',
            email: 'owner@example.test',
            name: 'Owner',
            roleKey: 'owner_admin',
            roleName: 'Owner',
            permissions: {
              'staff.manage',
              'role.grant',
              'property.read',
              'tenant.read',
              'export.create',
            },
            propertyIds: const {'property-a'},
            organizationId: 'organization-a',
            membershipId: 'membership-a',
          ),
        ),
      ),
    ),
  ],
  child: MaterialApp(
    home: Scaffold(body: StaffManagementSection(propertyId: propertyId)),
  ),
);

Map<String, Object?> _responseFor(RequestOptions options) {
  if (options.path == '/staff') {
    return {
      'data': [
        {
          'id': 'membership-a',
          'isActive': true,
          'user': {
            'id': 'user-a',
            'name': 'Rohan Verma',
            'email': 'rohan@example.test',
            'phone': '+91 98765 43210',
            'passwordHash': 'secret-password-hash',
          },
          'role': {
            'id': 'role-manager',
            'key': 'manager',
            'name': 'Property Manager',
          },
          'assignments': [
            {
              'propertyId': 'property-a',
              'property': {'name': 'Mens PG'},
            },
          ],
        },
      ],
      'page': 1,
      'limit': 100,
      'total': 1,
    };
  }
  if (options.path == '/staff/roles') {
    return {
      'data': [
        {
          'id': 'role-manager',
          'key': 'manager',
          'name': 'Property Manager',
          'isSystem': true,
          'permissions': [
            {
              'permission': {'key': 'tenant.read'},
            },
          ],
        },
      ],
    };
  }
  if (options.path == '/staff/permissions') {
    return {
      'data': [
        {'key': 'tenant.read', 'description': 'Read tenant records'},
        {'key': 'payment.refund', 'description': 'Issue refunds'},
      ],
    };
  }
  if (options.path == '/properties') {
    return {
      'data': [
        {'id': 'property-a', 'name': 'Mens PG'},
      ],
      'page': 1,
      'limit': 100,
      'total': 1,
    };
  }
  return {'data': <Object?>[], 'page': 1, 'limit': 100, 'total': 0};
}

class _StaffAuthController extends AuthController {
  _StaffAuthController(this._state);

  final AuthState _state;

  @override
  AuthState build() => _state;
}
