import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/operations_management_section.dart';

void main() {
  testWidgets('mobile complaints create scoped records and reload the list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final requests = <RequestOptions>[];
    var complaintCount = 0;
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.method == 'POST') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {'id': 'complaint-new'},
              ),
            );
            return;
          }
          complaintCount++;
          final record = <String, Object?>{
            'id': 'complaint-a',
            'subject': 'Leaking tap',
            'description': 'Bathroom tap needs repair',
            'status': 'OPEN',
            'createdAt': '2026-12-10T00:00:00.000Z',
          };
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: {
                'data': [record],
                'page': 1,
                'limit': 100,
                'total': 1,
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
            () => _OperationsAuthController(
              const AuthState(
                status: AuthStatus.signedIn,
                session: AuthSession(
                  userId: 'owner-a',
                  email: 'owner@example.test',
                  name: 'Owner',
                  roleKey: 'owner',
                  roleName: 'Owner',
                  permissions: {
                    'complaint.create',
                    'complaint.manage',
                    'visitor.manage',
                    'property.manage',
                    'expense.manage',
                  },
                  propertyIds: {'property-a'},
                  organizationId: 'organization-a',
                  membershipId: 'membership-a',
                ),
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: OperationsManagementSection(propertyId: 'property-a'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Leaking tap'), findsOneWidget);
    expect(find.text('Open'), findsWidgets);
    expect(find.text('Complaints'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(requests.single.path, '/properties/property-a/complaints');
    expect(requests.single.queryParameters, {'page': 1, 'limit': 100});

    await tester.tap(find.text('Add complaint'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'Broken light');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'The hallway light is out',
    );
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    final createRequest = requests.singleWhere(
      (request) => request.method == 'POST',
    );
    expect(createRequest.path, '/properties/property-a/complaints');
    expect(createRequest.data, {
      'subject': 'Broken light',
      'description': 'The hallway light is out',
    });
    expect(complaintCount, 2);
    expect(tester.takeException(), isNull);

    for (final width in [768.0, 1280.0]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpAndSettle();
      expect(find.text('Status'), findsWidgets);
      expect(find.text('Leaking tap'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('visitor check-in requires a reason and reloads after success', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <RequestOptions>[];
    var visitorLoads = 0;
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.method == 'POST') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {'id': 'visitor-a', 'status': 'CHECKED_IN'},
              ),
            );
            return;
          }
          if (options.path.endsWith('/visitors')) {
            visitorLoads++;
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {
                  'data': [
                    {
                      'id': 'visitor-a',
                      'name': 'Rohan Verma',
                      'purpose': 'Family visit',
                      'status': 'EXPECTED',
                      'expectedAt': '2026-12-12T10:00:00.000Z',
                    },
                  ],
                  'page': 1,
                  'limit': 100,
                  'total': 1,
                },
              ),
            );
            return;
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: {'data': [], 'page': 1, 'limit': 100, 'total': 0},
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
            () => _OperationsAuthController(
              const AuthState(
                status: AuthStatus.signedIn,
                session: AuthSession(
                  userId: 'ops-a',
                  email: 'ops@example.test',
                  name: 'Ops',
                  roleKey: 'ops',
                  roleName: 'Operations',
                  permissions: {'complaint.manage', 'visitor.manage'},
                  propertyIds: {'property-a'},
                  organizationId: 'organization-a',
                  membershipId: 'membership-a',
                ),
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: OperationsManagementSection(propertyId: 'property-a'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'initial operations view');
    await tester.tap(find.text('Visitors'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'visitor tab');
    await tester.ensureVisible(find.byTooltip('Check in visitor'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'visible visitor actions');
    await tester.tap(find.byTooltip('Check in visitor'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'reason dialog');

    expect(find.text('A reason is required'), findsNothing);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'required reason error');
    expect(find.text('A reason is required'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).last, 'Verified at desk');
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    final transition = requests.singleWhere(
      (request) => request.method == 'POST',
    );
    expect(
      transition.path,
      '/properties/property-a/visitors/visitor-a/check-in',
    );
    expect(transition.data, {'reason': 'Verified at desk'});
    expect(visitorLoads, 2);
    expect(tester.takeException(), isNull);
  });
}

class _OperationsAuthController extends AuthController {
  _OperationsAuthController(this._state);

  final AuthState _state;

  @override
  AuthState build() => _state;
}
