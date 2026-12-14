import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/core/theme/app_theme.dart';
import 'package:hostel_app/features/owner_admin/audit_log_section.dart';

void main() {
  testWidgets('renders responsive, read-only audit activities and details', (
    tester,
  ) async {
    final requests = <RequestOptions>[];
    tester.view.physicalSize = const Size(360, 2800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.path == '/audit-events/summary') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {
                  'totalActivities': 1,
                  'uniqueUsers': 1,
                  'successful': 1,
                  'failed': 0,
                  'filters': {
                    'users': [
                      {'id': 'user-a', 'name': 'Nehan Reddy'},
                    ],
                    'actions': ['tenant.created'],
                    'modules': ['Tenant'],
                    'properties': [
                      {'id': 'property-a', 'name': 'North House'},
                    ],
                  },
                },
              ),
            );
            return;
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: {
                'data': options.queryParameters['status'] == 'FAILED'
                    ? <Object?>[]
                    : [
                        {
                          'id': 'event-a',
                          'actorUserId': 'user-a',
                          'actor': {'name': 'Nehan Reddy'},
                          'action': 'tenant.created',
                          'entityType': 'Tenant',
                          'entityId': 'tenant-a',
                          'property': {
                            'id': 'property-a',
                            'name': 'North House',
                          },
                          'createdAt': '2026-12-12T10:20:00.000Z',
                          'metadata': {'ip': '203.0.113.4'},
                          'status': 'SUCCESS',
                        },
                      ],
                'page': 1,
                'limit': 10,
                'total': options.queryParameters['status'] == 'FAILED' ? 0 : 1,
                'totalPages': 1,
              },
            ),
          );
        },
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dioProvider.overrideWithValue(dio)],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: AuditLogSection(propertyId: null)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Audit Log'), findsOneWidget);
    expect(find.text('Total Activities'), findsOneWidget);
    expect(find.text('Nehan Reddy'), findsWidgets);
    expect(find.text('Create'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);

    await tester.tap(find.text('Tenant (tenant-a)'));
    await tester.pumpAndSettle();
    expect(find.text('Activity details'), findsOneWidget);
    expect(find.text('203.0.113.4'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Failed (0)'));
    await tester.pumpAndSettle();
    expect(
      requests.any(
        (request) =>
            request.path == '/audit-events' &&
            request.queryParameters['status'] == 'FAILED',
      ),
      isTrue,
    );

    for (final width in [768.0, 1280.0]) {
      tester.view.physicalSize = Size(width, 1200);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
