import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/inventory_change_requests_section.dart';

void main() {
  testWidgets('shows scoped totals, request details, and review controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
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
                {'id': 'property-a', 'name': 'Oak Tree Homes'},
              ],
              'page': 1,
              'limit': 100,
              'total': 1,
            },
            '/inventory/change-requests/summary' => {
              'total': 7,
              'pending': 3,
              'approved': 2,
              'rejected': 2,
              'cancelled': 1,
            },
            '/inventory/change-requests/request-a' => {
              ..._request,
              'currentValues': {
                'name': 'Bed 1',
                'monthlyRentPaise': '620000',
                'isActive': true,
              },
            },
            _ => {
              'data': [_request, _cancelledRequest],
              'page': 1,
              'limit': 20,
              'total': 2,
              'totalPages': 1,
            },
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
                    'inventory.request',
                    'inventory.request.review',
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
          home: Scaffold(body: InventoryChangeRequestsSection(canReview: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Inventory Requests'), findsOneWidget);
    expect(find.text('Total Requests'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    expect(find.text('BED'), findsWidgets);
    expect(find.text('Deleted Property'), findsOneWidget);
    expect(find.text('Cancelled'), findsWidgets);
    expect(find.byTooltip('Approve request'), findsOneWidget);

    await tester.tap(find.byTooltip('View request details').first);
    await tester.pumpAndSettle();
    expect(find.text('Current versus proposed values'), findsOneWidget);
    expect(find.text('620000'), findsOneWidget);
    expect(find.text('780000'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Approve request'));
    await tester.pumpAndSettle();
    expect(find.text('Approval reason'), findsOneWidget);
    await tester.enterText(
      find.byType(TextFormField).last,
      'Reviewed inventory change',
    );
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(
      requests.any(
        (request) =>
            request.method == 'POST' &&
            request.path == '/inventory/change-requests/request-a/approve',
      ),
      isTrue,
    );

    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(find.text('Oak Tree Homes'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}

final Map<String, dynamic> _request = {
  'id': 'request-a',
  'propertyId': 'property-a',
  'property': {'id': 'property-a', 'name': 'Oak Tree Homes'},
  'entityType': 'BED',
  'entityId': 'bed-123',
  'action': 'MODIFY',
  'proposedValues': {
    'name': 'Bed 1',
    'monthlyRentPaise': 780000,
    'isActive': true,
  },
  'reason': 'Rent update',
  'status': 'PENDING',
  'createdAt': '2026-12-10T00:00:00.000Z',
};

final Map<String, dynamic> _cancelledRequest = {
  'id': 'request-cancelled',
  'propertyId': null,
  'property': null,
  'entityType': 'BED',
  'entityId': 'bed-removed',
  'action': 'MODIFY',
  'proposedValues': {'name': 'Bed 2'},
  'reason': 'Correct a bed name',
  'rejectionReason': 'Property was deleted before review',
  'status': 'CANCELLED',
  'createdAt': '2026-12-09T00:00:00.000Z',
};

class _TestAuthController extends AuthController {
  _TestAuthController(this._initialState);

  final AuthState _initialState;

  @override
  AuthState build() => _initialState;
}
