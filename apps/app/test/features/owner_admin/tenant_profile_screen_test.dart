import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/tenant_profile_screen.dart';

void main() {
  testWidgets('records WhatsApp consent and displays its date and source', (
    tester,
  ) async {
    final harness = _Harness();
    await harness.pump(tester);

    await tester.ensureVisible(find.text('WhatsApp notifications consent'));
    expect(
      find.text(
        'Only turn this on if the resident agreed to receive WhatsApp messages',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('Consent date: No consent recorded'),
      findsOneWidget,
    );

    final tileFinder = find.ancestor(
      of: find.text('WhatsApp notifications consent'),
      matching: find.byType(SwitchListTile),
    );
    final tile = tester.widget<SwitchListTile>(tileFinder);
    expect(tile.value, isFalse);
    await tester.tap(tileFinder);
    await tester.pumpAndSettle();

    final request = harness.requests.singleWhere(
      (item) =>
          item.method == 'PATCH' &&
          item.path == '/tenants/tenant-1/communication-preferences',
    );
    expect(request.data['whatsappConsent'], isTrue);
    expect(harness.consented, isTrue);
  });

  testWidgets('shows saved WhatsApp consent date and source', (tester) async {
    final harness = _Harness(consented: true);
    await harness.pump(tester);

    await tester.ensureVisible(find.text('WhatsApp notifications consent'));
    expect(find.textContaining('Source: manual by staff'), findsOneWidget);
    expect(find.textContaining('14/12/2026'), findsOneWidget);
  });
}

class _Harness {
  _Harness({this.consented = false});

  final requests = <RequestOptions>[];
  bool consented;

  Dio get dio {
    final client = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.method == 'PATCH' &&
              options.path == '/tenants/tenant-1/communication-preferences') {
            consented =
                (options.data as Map<String, dynamic>)['whatsappConsent']
                    as bool;
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: const {},
                statusCode: 200,
              ),
            );
            return;
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: _response(options.path),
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
                  roleKey: 'owner_admin',
                  roleName: 'Owner/Admin',
                  permissions: const {'tenant.update', 'notifications.view'},
                  propertyIds: const {'property-1'},
                  organizationId: 'organization-1',
                  membershipId: 'membership-1',
                ),
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: TenantProfileScreen(tenantId: 'tenant-1'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Object _response(String path) {
    if (path == '/tenants/tenant-1') {
      return {
        'id': 'tenant-1',
        'firstName': 'Ada',
        'lastName': 'Lovelace',
        'propertyId': 'property-1',
        'email': 'ada@example.test',
        'phone': '+919876543210',
        'isActive': true,
        'whatsappConsentAt': consented ? '2026-12-14T10:00:00.000Z' : null,
        'whatsappConsentSource': consented ? 'manual_by_staff' : null,
        'emailOptedOutAt': null,
      };
    }
    if (path == '/properties') {
      return {
        'data': [
          {'id': 'property-1', 'name': 'Oak Tree Homes'},
        ],
        'page': 1,
        'limit': 100,
        'total': 1,
      };
    }
    if (path == '/notifications') {
      return {'data': [], 'page': 1, 'limit': 10, 'total': 0};
    }
    return {'data': [], 'page': 1, 'limit': 100, 'total': 0};
  }
}

class _TestAuthController extends AuthController {
  _TestAuthController(this._initialState);

  final AuthState _initialState;

  @override
  AuthState build() => _initialState;
}
