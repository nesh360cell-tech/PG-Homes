import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/owner_admin_inventory_sections.dart';

void main() {
  testWidgets('loads all active properties and a single property', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final requests = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.path == '/properties') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {
                  'data': [
                    {'id': 'property-a', 'name': 'Oak House', 'isActive': true},
                    {
                      'id': 'property-b',
                      'name': 'Garden House',
                      'isActive': true,
                    },
                  ],
                  'page': 1,
                  'limit': 100,
                  'total': 2,
                },
              ),
            );
            return;
          }
          if (options.path.startsWith('/properties/') &&
              options.path.endsWith('/empty-beds')) {
            final propertyId = options.path.split('/')[2];
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {
                  'data': [
                    {
                      'id': 'floor-$propertyId',
                      'name': 'Floor 1',
                      'building': {'name': 'Main Building'},
                      'vacantBedCount': 1,
                      'totalBedCount': 1,
                      'occupiedBedCount': 0,
                      'reservedBedCount': 0,
                      'rooms': [
                        {
                          'id': 'room-$propertyId',
                          'name': '101',
                          'capacity': 2,
                          'vacantBedCount': 1,
                          'totalBedCount': 1,
                          'occupiedBedCount': 0,
                          'reservedBedCount': 0,
                          'beds': [
                            {
                              'id': 'bed-$propertyId',
                              'name': 'Bed 1',
                              'status': 'VACANT',
                            },
                          ],
                          'vacantBeds': [
                            {'id': 'bed-$propertyId', 'name': 'Bed 1'},
                          ],
                        },
                      ],
                    },
                  ],
                },
              ),
            );
            return;
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: {'data': <Object?>[]},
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
              AuthState(
                status: AuthStatus.signedIn,
                session: AuthSession(
                  userId: 'owner-a',
                  email: 'owner@example.test',
                  name: 'Owner',
                  roleKey: 'owner_admin',
                  roleName: 'Owner/Admin',
                  permissions: const {'property.read'},
                  propertyIds: const {'property-a', 'property-b'},
                  organizationId: 'organization-a',
                  membershipId: 'membership-a',
                ),
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: EmptyBedsSection(propertyId: null)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Vacant Beds (2)'), findsOneWidget);
    expect(
      requests.where(
        (request) => request.path == '/properties/property-a/empty-beds',
      ),
      isNotEmpty,
    );
    expect(
      requests.where(
        (request) => request.path == '/properties/property-b/empty-beds',
      ),
      isNotEmpty,
    );
    expect(
      requests
          .singleWhere((request) => request.path == '/properties')
          .queryParameters['isActive'],
      true,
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
                  permissions: const {'property.read'},
                  propertyIds: const {'property-a', 'property-b'},
                  organizationId: 'organization-a',
                  membershipId: 'membership-a',
                ),
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: EmptyBedsSection(propertyId: 'property-a')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      requests.where(
        (request) => request.path == '/properties/property-b/empty-beds',
      ),
      isNotEmpty,
      reason: 'The all-properties load must have requested property-b.',
    );
    final propertyBRequests = requests
        .where((request) => request.path == '/properties/property-b/empty-beds')
        .length;
    expect(propertyBRequests, 1);
  });

  testWidgets('filters room sharing and allocates the selected vacant bed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final requests = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.method == 'GET' && options.path == '/properties') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {
                  'data': [
                    {'id': 'property-a', 'name': 'Oak House'},
                  ],
                  'page': 1,
                  'limit': 100,
                  'total': 1,
                },
              ),
            );
            return;
          }
          if (options.method == 'GET' &&
              options.path == '/properties/property-a/empty-beds') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {
                  'data': [
                    {
                      'id': 'floor-a',
                      'name': 'Floor 1',
                      'building': {'name': 'Main Building'},
                      'vacantBedCount': 1,
                      'totalBedCount': 1,
                      'occupiedBedCount': 0,
                      'reservedBedCount': 0,
                      'rooms': [
                        {
                          'id': 'room-a',
                          'name': '101',
                          'capacity': 2,
                          'vacantBedCount': 1,
                          'totalBedCount': 1,
                          'occupiedBedCount': 0,
                          'reservedBedCount': 0,
                          'beds': [
                            {
                              'id': 'bed-a',
                              'name': 'Bed 3',
                              'status': 'VACANT',
                            },
                          ],
                          'vacantBeds': [
                            {'id': 'bed-a', 'name': 'Bed 3'},
                          ],
                        },
                      ],
                    },
                  ],
                },
              ),
            );
            return;
          }
          if (options.method == 'GET' && options.path == '/tenants') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {
                  'data': [
                    {
                      'id': 'tenant-a',
                      'firstName': 'Aanya',
                      'lastName': 'Sharma',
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
              data: {'id': 'allocation-a'},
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
              AuthState(
                status: AuthStatus.signedIn,
                session: AuthSession(
                  userId: 'owner-a',
                  email: 'owner@example.test',
                  name: 'Owner',
                  roleKey: 'owner_admin',
                  roleName: 'Owner/Admin',
                  permissions: const {'property.read', 'allocation.create'},
                  propertyIds: const {'property-a'},
                  organizationId: 'organization-a',
                  membershipId: 'membership-a',
                ),
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: EmptyBedsSection(propertyId: 'property-a')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilterChip, '2-share').first);
    await tester.pumpAndSettle();
    expect(
      requests.any(
        (request) =>
            request.method == 'GET' &&
            request.path == '/properties/property-a/empty-beds' &&
            request.queryParameters['capacity'] == 2,
      ),
      isTrue,
    );
    expect(find.text('Vacant Beds (1)'), findsOneWidget);
    await tester.tap(find.text('Allocate').first);
    await tester.pumpAndSettle();

    expect(find.text('Allocate Bed 3'), findsOneWidget);
    expect(
      requests.any(
        (request) => request.method == 'GET' && request.path == '/tenants',
      ),
      isTrue,
    );

    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aanya Sharma').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allocate').last);
    await tester.pumpAndSettle();

    final allocation = requests.singleWhere(
      (request) => request.method == 'POST' && request.path == '/allocations',
    );
    expect(allocation.data, {'tenantId': 'tenant-a', 'bedId': 'bed-a'});

    for (final width in [768.0, 360.0]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}

class _TestAuthController extends AuthController {
  _TestAuthController(this._initialState);

  final AuthState _initialState;

  @override
  AuthState build() => _initialState;
}
