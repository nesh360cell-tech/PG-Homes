import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/core/theme/app_theme.dart';
import 'package:hostel_app/features/owner_admin/owner_admin_reports_sections.dart';

void main() {
  testWidgets(
    'reports workspace filters, generates reports, and adapts to width',
    (tester) async {
      final requests = <RequestOptions>[];
      final now = DateTime.now();
      final months = [
        for (var offset = 5; offset >= 0; offset--)
          '${DateTime(now.year, now.month - offset).year}-'
              '${DateTime(now.year, now.month - offset).month.toString().padLeft(2, '0')}',
      ];
      tester.view.physicalSize = const Size(360, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            if (options.path == '/reports/occupancy') {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  data: {
                    'data': [
                      {
                        'propertyId': 'property-a',
                        'propertyName': 'North House',
                        'propertyType': 'MENS_PG',
                        'totalBeds': 10,
                        'activeTenants': 7,
                        'occupiedBeds': 8,
                        'vacantBeds': 2,
                        'occupancyPercent': 80,
                        'previousActiveTenants': 6,
                        'previousOccupancyPercent': 70,
                        'monthlyOccupancy': [
                          for (final month in months)
                            {
                              'month': month,
                              'totalBeds': 10,
                              'occupiedBeds': 8,
                              'activeTenants': 7,
                              'occupancyPercent': 80,
                            },
                        ],
                      },
                    ],
                  },
                ),
              );
              return;
            }
            if (options.path == '/reports/collections') {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  data: {
                    'data': [
                      {
                        'propertyId': 'property-a',
                        'propertyName': 'North House',
                        'propertyType': 'MENS_PG',
                        'invoicedPaise': '1000000',
                        'paidPaise': '800000',
                        'pendingPaise': '100000',
                        'overduePaise': '100000',
                        'previousInvoicedPaise': '900000',
                        'previousPaidPaise': '700000',
                        'previousPendingPaise': '150000',
                        'previousOverduePaise': '50000',
                        'monthlyCollections': [
                          for (final month in months)
                            {
                              'month': month,
                              'invoicedPaise': '200000',
                              'paidPaise': '160000',
                            },
                        ],
                      },
                    ],
                  },
                ),
              );
              return;
            }
            if (options.path == '/reports/runs' && options.method == 'POST') {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  data: {
                    'id': 'run-created',
                    'name': 'Occupancy Report',
                    'type': 'OCCUPANCY',
                    'propertyId': 'property-a',
                    'periodStart': '2026-12-01T00:00:00.000Z',
                    'periodEnd': '2026-12-12T00:00:00.000Z',
                    'generatedAt': '2026-12-12T12:00:00.000Z',
                  },
                ),
              );
              return;
            }
            if (options.path == '/reports/runs') {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  data: {
                    'data': [
                      {
                        'id': 'run-1',
                        'name': 'Monthly Collections',
                        'type': 'FINANCIAL',
                        'property': {'id': 'property-a', 'name': 'North House'},
                        'periodStart': '2026-11-01T00:00:00.000Z',
                        'periodEnd': '2026-11-30T00:00:00.000Z',
                        'generatedAt': '2026-12-01T12:00:00.000Z',
                        'generatedBy': {'name': 'Owner'},
                      },
                    ],
                    'page': 1,
                    'limit': 5,
                    'total': 1,
                  },
                ),
              );
              return;
            }
            if (options.path == '/properties') {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  data: {
                    'data': [
                      {
                        'id': 'property-a',
                        'name': 'North House',
                        'type': 'MENS_PG',
                      },
                      {
                        'id': 'property-b',
                        'name': 'South House',
                        'type': 'WOMENS_PG',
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
              () => _ReportsAuthController(
                AuthState(
                  status: AuthStatus.signedIn,
                  session: AuthSession(
                    userId: 'owner-a',
                    email: 'owner@example.test',
                    name: 'Owner',
                    roleKey: 'owner_admin',
                    roleName: 'Owner',
                    permissions: {
                      'invoice.summary.read',
                      'allocation.read',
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
            theme: AppTheme.lightTheme,
            home: const Scaffold(
              body: ReportsSection(
                propertyId: 'property-a',
                dashboard: false,
                totalProperties: 1,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.text('Reports'), findsOneWidget);
      expect(find.text('Occupancy Rate'), findsOneWidget);
      expect(find.text('Total Tenants'), findsOneWidget);
      expect(find.text('Total Collections'), findsOneWidget);
      expect(find.text('Pending Dues'), findsOneWidget);
      expect(find.text('Revenue & Collections'), findsOneWidget);
      expect(find.text('Bed Occupancy'), findsOneWidget);
      await tester.ensureVisible(find.text('Tenants'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tenants'));
      await tester.pumpAndSettle();
      expect(find.text('Active tenants by property'), findsOneWidget);
      expect(find.text('7'), findsWidgets);

      await tester.tap(find.text('Generate Report'));
      await tester.pumpAndSettle();
      final dialogLayoutError = tester.takeException();
      expect(
        dialogLayoutError,
        isNull,
        reason: 'Generate dialog: $dialogLayoutError',
      );
      expect(find.text('Generate Report'), findsWidgets);
      await tester.tap(find.widgetWithText(FilledButton, 'Generate'));
      await tester.pumpAndSettle();

      final createRequest = requests.singleWhere(
        (request) =>
            request.method == 'POST' && request.path == '/reports/runs',
      );
      final requestBody = createRequest.data as Map<String, Object?>;
      expect(requestBody['name'], 'Tenants Report');
      expect(requestBody['type'], 'TENANTS');
      expect(requestBody['from'], matches(r'^\d{4}-\d{2}-\d{2}$'));
      expect(requestBody['to'], matches(r'^\d{4}-\d{2}-\d{2}$'));
      expect(requestBody['propertyId'], 'property-a');
      await tester.ensureVisible(find.text('Overview'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overview'));
      await tester.pumpAndSettle();
      expect(find.text('Recent Reports'), findsOneWidget);
      expect(find.text('Monthly Collections'), findsOneWidget);
      expect(tester.takeException(), isNull);
      for (final width in [768.0, 1280.0]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpAndSettle();
        expect(find.text('Reports'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );
}

class _ReportsAuthController extends AuthController {
  _ReportsAuthController(this._state);

  final AuthState _state;

  @override
  AuthState build() => _state;
}
