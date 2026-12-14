import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/allocation_management_section.dart';
import 'package:hostel_app/shared/widgets/dashboard_widgets.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('allocation tab renders desktop and mobile allocation data', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final data = switch (options.path) {
            '/allocations' => {
              'data': [_allocation],
              'page': 1,
              'limit': 100,
              'total': 1,
            },
            '/properties' => {
              'data': [
                {'id': 'property-a', 'name': 'Womens PG'},
              ],
              'page': 1,
              'limit': 100,
              'total': 1,
            },
            '/tenants' => {
              'data': [
                {
                  'id': 'tenant-123456',
                  'firstName': 'Priya',
                  'lastName': 'Nair',
                  'propertyId': 'property-a',
                },
              ],
              'page': 1,
              'limit': 100,
              'total': 1,
            },
            _ => {'data': [], 'page': 1, 'limit': 100, 'total': 0},
          };
          handler.resolve(
            Response<dynamic>(requestOptions: options, data: data),
          );
        },
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [dioProvider.overrideWithValue(dio)],
        child: const MaterialApp(
          home: Scaffold(
            body: AllocationManagementSection(propertyId: 'property-a'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Allocations'), findsOneWidget);
    expect(find.text('Total Allocations'), findsOneWidget);
    expect(find.text('Priya Nair'), findsOneWidget);
    expect(find.text('TENANT'), findsWidgets);
    expect(find.text('Active'), findsWidgets);

    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    await tester.pumpAndSettle();
    expect(find.text('New Allocation'), findsOneWidget);
    final cards = find.byType(KpiCard);
    expect(cards, findsNWidgets(4));
    final firstCard = tester.getTopLeft(cards.at(0));
    final secondCard = tester.getTopLeft(cards.at(1));
    final thirdCard = tester.getTopLeft(cards.at(2));
    expect(firstCard.dy, secondCard.dy);
    expect(thirdCard.dy, greaterThan(firstCard.dy));
    expect(tester.takeException(), isNull);
  });
}

final Map<String, dynamic> _allocation = {
  'id': 'allocation-a',
  'status': 'ACTIVE',
  'startedAt': '2026-12-10T00:00:00.000Z',
  'endedAt': null,
  'rentAmountPaise': 800000,
  'depositAmountPaise': 500000,
  'tenant': {'id': 'tenant-123456', 'firstName': 'Priya', 'lastName': 'Nair'},
  'bed': {
    'id': 'bed-a',
    'name': 'B',
    'room': {
      'name': '305',
      'capacity': 2,
      'floor': {
        'name': '3rd Floor',
        'building': {'name': 'Main', 'propertyId': 'property-a'},
      },
    },
  },
};
