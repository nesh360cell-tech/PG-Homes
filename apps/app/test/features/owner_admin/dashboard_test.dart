import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/theme/app_theme.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/owner_admin_reports_sections.dart';

void main() {
  testWidgets(
    'dashboard loads scoped date reports at desktop and mobile widths',
    (tester) async {
      final requests = <RequestOptions>[];
      final now = DateTime.now();
      final monthlyCollections = [
        for (var offset = 5; offset >= 0; offset--)
          {
            'month':
                '${DateTime(now.year, now.month - offset).year}-'
                '${DateTime(now.year, now.month - offset).month.toString().padLeft(2, '0')}',
            'paidPaise': '100000',
          },
      ];
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            final isOccupancy = options.path.endsWith('/occupancy');
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {
                  'data': [
                    if (isOccupancy)
                      {
                        'propertyId': 'property-a',
                        'propertyName': 'North House',
                        'totalBeds': 12,
                        'activeTenants': 7,
                        'occupiedBeds': 8,
                        'vacantBeds': 4,
                        'occupancyPercent': 66.67,
                      }
                    else
                      {
                        'propertyId': 'property-a',
                        'propertyName': 'North House',
                        'paidPaise': '1234567890',
                        'pendingPaise': '2652000',
                        'overduePaise': '29696400',
                        'monthlyCollections': monthlyCollections,
                      },
                  ],
                },
              ),
            );
          },
        ),
      );

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [dioProvider.overrideWithValue(dio)],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: const ReportsSection(
                propertyId: 'property-a',
                dashboard: true,
                totalProperties: 1,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Portfolio overview'), findsOneWidget);
      expect(find.text('Active tenants'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('₹1,23,45,678.90'), findsNWidgets(2));
      expect(find.text('Vacant beds'), findsOneWidget);
      expect(find.textContaining(' – '), findsOneWidget);
      expect(requests, hasLength(2));
      for (final request in requests) {
        expect(request.queryParameters['propertyId'], 'property-a');
        expect(request.queryParameters['from'], matches(r'^\d{4}-\d{2}-01$'));
        expect(request.queryParameters['to'], matches(r'^\d{4}-\d{2}-\d{2}$'));
      }

      await tester.tap(find.byIcon(Icons.calendar_today_outlined));
      await tester.pumpAndSettle();
      expect(find.byType(DateRangePickerDialog), findsOneWidget);
      await tester.tap(find.text('3').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('6').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(requests, hasLength(4));
      expect(
        requests[2].queryParameters['from'],
        matches(r'^\d{4}-\d{2}-\d{2}$'),
      );
      expect(
        requests[2].queryParameters['to'],
        matches(r'^\d{4}-\d{2}-\d{2}$'),
      );
      expect(
        requests[2].queryParameters['from'],
        isNot(requests.first.queryParameters['from']),
      );

      await tester.scrollUntilVisible(
        find.text('Property breakdown'),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byType(DataTable), findsNothing);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
      await tester.pumpAndSettle();

      for (final width in [768.0, 1280.0]) {
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpAndSettle();
        expect(find.text('Portfolio overview'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      await tester.scrollUntilVisible(
        find.text('Property breakdown'),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Occupancy'), findsOneWidget);
      expect(find.text('Collections'), findsOneWidget);
      expect(find.text('Beds'), findsOneWidget);
      expect(find.text('Monthly collection trend'), findsOneWidget);
      final table = tester.widget<DataTable>(find.byType(DataTable));
      expect(
        table.columns.map((column) => (column.label as Text).data),
        contains('Occupancy %'),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Collections'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DataTable>(find.byType(DataTable))
            .columns
            .map((column) => (column.label as Text).data),
        contains('Collected'),
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Beds'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DataTable>(find.byType(DataTable))
            .columns
            .map((column) => (column.label as Text).data),
        contains('Occupied beds'),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
