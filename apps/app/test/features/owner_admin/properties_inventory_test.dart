import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/owner_admin_inventory_sections.dart';

void main() {
  testWidgets(
    'owner can manage a newly created property with empty inventory',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final requests = <RequestOptions>[];
      String? managedPropertyId;
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {
                  'data': [
                    {
                      'id': 'property-new',
                      'name': 'Nehan PG',
                      'address': 'Anna Nagar, Chennai',
                      'type': 'WOMENS_PG',
                      'isActive': true,
                      'floorCount': 0,
                      'roomCount': 0,
                      'bedCount': 0,
                      'occupiedBedCount': 0,
                      'availableBedCount': 0,
                    },
                  ],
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
                      'property.manage',
                      'inventory.request',
                      'inventory.manage',
                    },
                    propertyIds: const {},
                    organizationId: 'organization-a',
                    membershipId: 'membership-a',
                  ),
                ),
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: InventoryManagementSection(
                onPropertySelected: (property) {
                  managedPropertyId = property['id']?.toString();
                },
                onMutation: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Properties & Inventory'), findsOneWidget);
      expect(find.text('Total Properties'), findsOneWidget);
      expect(find.text('Available Beds'), findsOneWidget);
      expect(find.text('Nehan PG'), findsWidgets);
      expect(find.text('0'), findsWidgets);
      expect(find.text("Women's PG"), findsWidgets);
      expect(
        requests.any(
          (request) => request.method == 'GET' && request.path == '/properties',
        ),
        isTrue,
      );
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Manage Inventory'), findsOneWidget);

      await tester.tap(find.text('Add Property').first);
      await tester.pumpAndSettle();
      expect(find.text('Image URL (HTTPS)'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Edit').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, 'Update listing');
      await tester.tap(find.text('Submit request'));
      await tester.pumpAndSettle();
      expect(
        requests.any(
          (request) =>
              request.method == 'POST' &&
              request.path == '/inventory/change-requests' &&
              request.data is Map &&
              (request.data as Map)['entityType'] == 'PROPERTY' &&
              (request.data as Map)['entityId'] == 'property-new' &&
              (request.data as Map)['action'] == 'MODIFY',
        ),
        isTrue,
      );

      await tester.tap(find.text('Manage Inventory'));
      await tester.pumpAndSettle();
      expect(managedPropertyId, 'property-new');
      expect(
        requests.any(
          (request) =>
              request.method == 'GET' &&
              request.path == '/properties/property-new/buildings',
        ),
        isTrue,
      );
      await tester.tap(find.text('Add').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Main Building');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(
        requests.any(
          (request) =>
              request.method == 'POST' &&
              request.path == '/properties/property-new/buildings' &&
              (request.data as Map)['name'] == 'Main Building',
        ),
        isTrue,
      );

      for (final size in [
        const Size(1280, 900),
        const Size(768, 1024),
        const Size(360, 800),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Viewport size: $size');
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
