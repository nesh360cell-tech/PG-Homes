import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/api_records_section.dart';

void main() {
  testWidgets('reloads records after add, edit, delete, and refresh', (
    tester,
  ) async {
    final requests = <RequestOptions>[];
    var listLoads = 0;
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          Object? responseData;
          switch (options.method) {
            case 'GET':
              listLoads++;
              responseData = {
                'data': [
                  {'id': 'record-a', 'name': 'Record $listLoads'},
                ],
                'page': 1,
                'limit': 20,
                'total': 1,
              };
            case 'POST':
              responseData = {'id': 'record-a', 'name': 'Created record'};
            case 'PATCH':
              responseData = {'id': 'record-a', 'name': 'Updated record'};
            default:
              responseData = {'ok': true};
          }
          handler.resolve(
            Response<dynamic>(requestOptions: options, data: responseData),
          );
        },
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dioProvider.overrideWithValue(dio)],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 600,
              child: ApiRecordsSection(
                title: 'Records',
                path: '/records',
                columns: const [(key: 'name', label: 'Name')],
                createFields: const [ApiField(name: 'name', label: 'Name')],
                editFields: const [ApiField(name: 'name', label: 'Name')],
                rowActions: (context, record, reload) => [
                  IconButton(
                    tooltip: 'Delete record',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      await dio.delete<dynamic>('/records/${record['id']}');
                      reload();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(listLoads, 1);

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Created record');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(listLoads, 2);

    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Updated record');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(listLoads, 3);

    await tester.tap(find.byTooltip('Delete record'));
    await tester.pumpAndSettle();
    expect(listLoads, 4);

    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(listLoads, 5);
    expect(requests.where((request) => request.method == 'POST'), hasLength(1));
    expect(
      requests.where((request) => request.method == 'PATCH'),
      hasLength(1),
    );
    expect(
      requests.where((request) => request.method == 'DELETE'),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unpaginated report refresh omits unsupported pagination params',
    (tester) async {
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
                  'data': [
                    {'propertyName': 'Oak Tree'},
                  ],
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
            home: Scaffold(
              body: SizedBox(
                height: 500,
                child: ApiRecordsSection(
                  title: 'Occupancy',
                  path: '/reports/occupancy',
                  paginated: false,
                  query: const {'propertyId': 'property-a'},
                  columns: const [(key: 'propertyName', label: 'Property')],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests.single.queryParameters, {'propertyId': 'property-a'});

      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(requests, hasLength(2));
      expect(requests.last.queryParameters, {'propertyId': 'property-a'});
      expect(tester.takeException(), isNull);
    },
  );
}
