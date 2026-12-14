import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/owner_admin_intake_links.dart';
import 'package:hostel_app/features/owner_admin/owner_admin_inventory_sections.dart';

void main() {
  const session = AuthSession(
    userId: 'owner-a',
    email: 'owner@example.test',
    name: 'Owner',
    roleKey: 'owner_admin',
    roleName: 'Owner/Admin',
    permissions: {
      'property.read',
      'property.manage',
      'intake.read',
      'intake.review',
      'tenant.read',
      'tenant.update',
    },
    propertyIds: {'property-a'},
    organizationId: 'organization-a',
    membershipId: 'membership-a',
  );

  testWidgets('lists property links and saves link edits through the API', (
    tester,
  ) async {
    final requests = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: {
                'id': 'property-a',
                'name': 'Oak Tree Women',
                'googleSheetUrl': options.method == 'PATCH'
                    ? (options.data as Map<String, Object?>)['googleSheetUrl']
                    : 'https://docs.google.com/spreadsheets/d/a',
                'googleFormUrl': 'https://docs.google.com/forms/d/e/a',
              },
            ),
          );
        },
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dioProvider.overrideWithValue(dio),
          authControllerProvider.overrideWith(
            () => _TestAuthController(
              const AuthState(status: AuthStatus.signedIn, session: session),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: PropertyLinksSection(
              properties: [
                {
                  'id': 'property-a',
                  'name': 'Oak Tree Women',
                  'googleSheetUrl': 'https://docs.google.com/spreadsheets/d/a',
                  'googleFormUrl': 'https://docs.google.com/forms/d/e/a',
                },
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Oak Tree Women'), findsOneWidget);
    expect(
      find.text('https://docs.google.com/spreadsheets/d/a'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Edit property links'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).first,
      'https://docs.google.com/spreadsheets/d/updated',
    );
    await tester.enterText(find.byType(TextField).at(2), 'ops@example.test');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final patch = requests.singleWhere((request) => request.method == 'PATCH');
    expect(patch.path, '/properties/property-a/links');
    expect(patch.data, {
      'googleSheetUrl': 'https://docs.google.com/spreadsheets/d/updated',
      'googleFormUrl': 'https://docs.google.com/forms/d/e/a',
      'notificationEmail': 'ops@example.test',
    });
    expect(
      find.text('https://docs.google.com/spreadsheets/d/updated'),
      findsOneWidget,
    );
  });

  testWidgets('syncs a property sheet now and displays its latest result', (
    tester,
  ) async {
    final requests = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: {
                'id': 'property-a',
                'name': 'Oak Tree Women',
                'googleSheetUrl': 'https://docs.google.com/spreadsheets/d/a',
                'intakeLastSyncAt': '2026-12-07T03:00:00.000Z',
                'intakeLastSyncRowCount': 5,
                'intakeLastSyncError': null,
                'importedCount': 2,
              },
            ),
          );
        },
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dioProvider.overrideWithValue(dio),
          authControllerProvider.overrideWith(
            () => _TestAuthController(
              const AuthState(status: AuthStatus.signedIn, session: session),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: PropertyLinksSection(
              properties: [
                {
                  'id': 'property-a',
                  'name': 'Oak Tree Women',
                  'googleSheetUrl': 'https://docs.google.com/spreadsheets/d/a',
                },
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Last sync: Never · 0 rows'), findsOneWidget);

    await tester.tap(find.byTooltip('Sync intake now'));
    await tester.pumpAndSettle();

    final sync = requests.singleWhere((request) => request.method == 'POST');
    expect(sync.path, '/properties/property-a/intake-requests/sync');
    expect(
      find.textContaining('5 rows scanned, 2 new requests'),
      findsOneWidget,
    );
  });

  testWidgets('reviews an intake request and approves it with a vacant bed', (
    tester,
  ) async {
    final requests = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          final data = switch (options.path) {
            '/properties/property-a/intake-requests' => {
              'data': [
                {
                  'id': 'intake-a',
                  'rawData': {
                    'First name': 'Aanya',
                    'Last name': 'Sharma',
                    'Email': 'aanya@example.test',
                    'Phone': '+91 98765 43210',
                    'Date of birth': '2000-01-02',
                    'Expected move-in date': '2026-04-01',
                    'Notes': '',
                  },
                  'validationErrors': [],
                },
              ],
              'page': 1,
              'limit': 20,
              'total': 1,
            },
            '/properties/property-a/empty-beds' => {
              'data': [
                {
                  'name': 'Floor 1',
                  'rooms': [
                    {
                      'name': '101',
                      'vacantBeds': [
                        {'id': 'bed-a', 'name': 'Bed 1'},
                      ],
                    },
                  ],
                },
              ],
            },
            _ => {'id': 'tenant-a', 'status': 'APPROVED'},
          };
          handler.resolve(
            Response<dynamic>(requestOptions: options, data: data),
          );
        },
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dioProvider.overrideWithValue(dio),
          authControllerProvider.overrideWith(
            () => _TestAuthController(
              const AuthState(status: AuthStatus.signedIn, session: session),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: IntakeRequestsSection(propertyId: 'property-a')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('aanya@example.test · +91 98765 43210'), findsOneWidget);
    await tester.tap(find.text('aanya@example.test · +91 98765 43210'));
    await tester.pumpAndSettle();
    expect(find.text('aanya@example.test'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Floor 1 · 101 · Bed 1').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();

    final approval = requests.singleWhere(
      (request) => request.method == 'POST',
    );
    expect(
      approval.path,
      '/properties/property-a/intake-requests/intake-a/approve',
    );
    expect(approval.data, {'bedId': 'bed-a'});
  });

  testWidgets(
    'opens the tenant profile from the list and retains tenant forms',
    (tester) async {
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
            final data = switch (options.path) {
              '/properties' => {
                'data': [
                  {'id': 'property-a', 'name': 'Oak Tree Women'},
                ],
                'page': 1,
                'limit': 100,
                'total': 1,
              },
              '/tenants' => {
                'data': [
                  {
                    'id': 'tenant-a',
                    'propertyId': 'property-a',
                    'firstName': 'Aanya',
                    'lastName': 'Sharma',
                    'email': 'aanya@example.test',
                    'phone': '+91 98765 43210',
                    'isActive': true,
                  },
                  {
                    'id': 'tenant-b',
                    'propertyId': 'property-a',
                    'firstName': 'Meera',
                    'lastName': 'Iyer',
                    'email': 'meera@example.test',
                    'phone': '+91 98765 00106',
                    'isActive': true,
                  },
                  {
                    'id': 'tenant-c',
                    'propertyId': 'property-a',
                    'firstName': 'Kavya',
                    'lastName': 'Sharma',
                    'email': 'kavya@example.test',
                    'phone': '+91 98765 00105',
                    'isActive': true,
                  },
                ],
                'page': 1,
                'limit': 100,
                'total': 1,
              },
              '/tenants/tenant-a' => {
                'id': 'tenant-a',
                'propertyId': 'property-a',
                'firstName': 'Aanya',
                'lastName': 'Sharma',
                'email': 'aanya@example.test',
                'phone': '+91 98765 43210',
                'isActive': true,
              },
              '/tenants/tenant-a/payment-reminder' => {
                'tenantId': 'tenant-a',
                'invoiceId': 'invoice-a',
              },
              '/allocations' => {
                'data': [
                  {
                    'id': 'allocation-a',
                    'status': 'ACTIVE',
                    'startedAt': DateTime.now()
                        .subtract(const Duration(days: 30))
                        .toIso8601String(),
                    'endedAt': null,
                    'tenant': {'id': 'tenant-a', 'propertyId': 'property-a'},
                    'bed': {
                      'id': 'bed-a',
                      'name': 'Bed B',
                      'room': {'id': 'room-a', 'name': '305', 'capacity': 3},
                    },
                  },
                ],
                'page': 1,
                'limit': 100,
                'total': 1,
              },
              '/invoices' => {
                'data': [
                  {
                    'id': 'invoice-a',
                    'tenantId': 'tenant-a',
                    'kind': 'RENT',
                    'status': 'OVERDUE',
                    'totalPaise': '50000',
                    'dueAt': DateTime.now()
                        .subtract(const Duration(days: 2))
                        .toIso8601String(),
                    'createdAt': DateTime.now().toIso8601String(),
                  },
                  {
                    'id': 'invoice-c',
                    'tenantId': 'tenant-c',
                    'kind': 'RENT',
                    'status': 'ISSUED',
                    'dueAt': DateTime(
                      DateTime.now().year,
                      DateTime.now().month,
                      DateTime.now().day + 3,
                    ).toIso8601String(),
                    'createdAt': DateTime.now().toIso8601String(),
                  },
                ],
                'page': 1,
                'limit': 100,
                'total': 2,
              },
              _ => {'data': <Object>[], 'page': 1, 'limit': 100, 'total': 0},
            };
            handler.resolve(
              Response<dynamic>(requestOptions: options, data: data),
            );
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
                    userId: 'owner-a',
                    email: 'owner@example.test',
                    name: 'Owner',
                    roleKey: 'owner_admin',
                    roleName: 'Owner/Admin',
                    permissions: const {
                      'property.read',
                      'tenant.read',
                      'tenant.update',
                      'allocation.read',
                      'invoice.summary.read',
                      'invoice.manage',
                    },
                    propertyIds: const {'property-a'},
                    organizationId: 'organization-a',
                    membershipId: 'membership-a',
                  ),
                ),
              ),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: TenantManagementSection(propertyId: 'property-a'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('aanya@example.test'), findsOneWidget);
      expect(find.text('+91 98765 43210'), findsOneWidget);
      expect(find.text('Room 305 · Bed Bed B · 3-share'), findsOneWidget);
      expect(find.text('Overdue'), findsOneWidget);
      expect(find.text('Rent Paid'), findsOneWidget);
      expect(find.text('Due in 3 days'), findsOneWidget);
      expect(find.text('Rent Active'), findsOneWidget);
      expect(find.text('Rent Due'), findsOneWidget);
      await tester.tap(find.text('View').first);
      await tester.pumpAndSettle();

      expect(find.text('Profile'), findsOneWidget);
      expect(find.text('Aanya Sharma'), findsOneWidget);
      expect(find.text('Active resident'), findsOneWidget);
      expect(find.text('Room 305 · Bed Bed B'), findsOneWidget);
      expect(
        requests.any(
          (request) =>
              request.method == 'GET' && request.path == '/tenants/tenant-a',
        ),
        isTrue,
      );
      await tester.tap(find.text('SEND PAYMENT REMINDER'));
      await tester.pumpAndSettle();
      final reminder = requests.singleWhere(
        (request) =>
            request.method == 'POST' &&
            request.path == '/tenants/tenant-a/payment-reminder',
      );
      expect(reminder.data, {'invoiceId': 'invoice-a'});
      for (final width in [360.0, 768.0, 1280.0]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      tester.view.physicalSize = const Size(1600, 1000);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Tenant'));
      await tester.pumpAndSettle();
      final formFields = find.byType(TextFormField);
      await tester.enterText(formFields.at(0), 'New');
      await tester.enterText(formFields.at(1), 'Tenant');
      await tester.tap(find.text('Add Tenant').last);
      await tester.pumpAndSettle();
      final createRequest = requests.singleWhere(
        (request) => request.method == 'POST' && request.path == '/tenants',
      );
      expect((createRequest.data as Map)['propertyId'], 'property-a');

      await tester.tap(find.text('Edit').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Aanya updated');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final editRequest = requests.singleWhere(
        (request) =>
            request.method == 'PATCH' && request.path == '/tenants/tenant-a',
      );
      expect((editRequest.data as Map).containsKey('propertyId'), isFalse);

      for (final width in [1280.0, 768.0, 360.0]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );
}

class _TestAuthController extends AuthController {
  _TestAuthController(this._initialState);

  final AuthState _initialState;

  @override
  AuthState build() => _initialState;
}
