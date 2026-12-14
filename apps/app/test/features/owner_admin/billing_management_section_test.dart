import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/owner_admin/owner_admin_billing_operations.dart';

void main() {
  testWidgets(
    'finance without payment.read only loads the permitted invoice tab',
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
                  'data': <Map<String, Object?>>[],
                  'page': 1,
                  'limit': 20,
                  'total': 0,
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
              () => _FinanceAuthController(
                const AuthState(
                  status: AuthStatus.signedIn,
                  session: AuthSession(
                    userId: 'finance-a',
                    email: 'finance@example.test',
                    name: 'Finance',
                    roleKey: 'finance',
                    roleName: 'Finance',
                    permissions: {
                      'invoice.manage',
                      'payment.record',
                      'payment.refund',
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
              body: SizedBox(
                height: 600,
                child: BillingManagementSection(propertyId: 'property-a'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Invoices & Payments'), findsOneWidget);
      expect(find.text('Invoices (0)'), findsOneWidget);
      expect(find.text('Payments'), findsNothing);
      expect(find.text('Refunds'), findsNothing);
      expect(requests, hasLength(1));
      expect(requests.single.path, '/invoices');
      expect(requests.single.queryParameters, {
        'propertyId': 'property-a',
        'page': 1,
        'limit': 20,
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('mobile invoice cards show real balance and record payments', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final requests = <RequestOptions>[];
    final invoice = <String, Object?>{
      'id': 'invoice-a',
      'number': 'INV-001',
      'kind': 'RENT',
      'status': 'ISSUED',
      'totalPaise': '1000000',
      'subtotalPaise': '1000000',
      'taxPaise': '0',
      'dueAt': '2026-12-20T00:00:00.000Z',
      'tenant': {'firstName': 'Asha', 'lastName': 'Patel'},
      'lines': [
        {'description': 'Monthly rent', 'amountPaise': '1000000'},
      ],
      'ledgerEntries': [
        {'amountPaise': '250000', 'direction': 'IN'},
      ],
      'allocation': {
        'bed': {
          'room': {
            'name': 'Room 12',
            'floor': {
              'building': {
                'property': {'name': 'Oak House'},
              },
            },
          },
        },
      },
    };
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.method == 'POST') {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                data: {'id': 'payment-a'},
              ),
            );
            return;
          }
          if (options.path == '/invoices/invoice-a') {
            handler.resolve(
              Response<dynamic>(requestOptions: options, data: invoice),
            );
            return;
          }
          final payment = <String, Object?>{
            'id': 'payment-existing',
            'invoiceId': 'invoice-a',
            'amountPaise': '250000',
            'status': 'PAID',
            'provider': 'bank',
            'paidAt': '2026-12-10T00:00:00.000Z',
            'recordedAt': '2026-12-10T00:00:00.000Z',
            'invoice': {
              'number': 'INV-001',
              'tenant': {'firstName': 'Asha', 'lastName': 'Patel'},
            },
            'ledgerEntries': <Object?>[],
          };
          final data = switch (options.path) {
            '/invoices' => [invoice],
            '/payments' => [payment],
            _ => <Object?>[],
          };
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: {
                'data': data,
                'page': 1,
                'limit': 20,
                'total': data.length,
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
            () => _FinanceAuthController(
              const AuthState(
                status: AuthStatus.signedIn,
                session: AuthSession(
                  userId: 'finance-a',
                  email: 'finance@example.test',
                  name: 'Finance',
                  roleKey: 'finance',
                  roleName: 'Finance',
                  permissions: {
                    'invoice.manage',
                    'payment.read',
                    'payment.record',
                    'payment.refund',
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
            body: BillingManagementSection(propertyId: 'property-a'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('INV-001'), findsOneWidget);
    expect(find.text('Asha Patel'), findsOneWidget);
    expect(find.text('₹10,000.00'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Record payment').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Outstanding balance: ₹7,500.00'), findsOneWidget);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'bank-ref-001');
    expect(tester.takeException(), isNull);
    await tester.enterText(fields.at(1), 'Tenant paid by bank transfer');
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Record payment').last);
    await tester.pumpAndSettle();

    final paymentRequest = requests.singleWhere(
      (request) => request.path == '/payments/record',
    );
    expect(paymentRequest.data, {
      'invoiceId': 'invoice-a',
      'method': 'CASH',
      'referenceNumber': 'bank-ref-001',
      'reason': 'Tenant paid by bank transfer',
    });
    expect(tester.takeException(), isNull);

    for (final width in [768.0, 1280.0]) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpAndSettle();
      expect(find.text('Collection Trend'), findsOneWidget);
      expect(find.text('Payment Status'), findsOneWidget);
      expect(find.text('Invoice No.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('View invoice').first);
    await tester.pumpAndSettle();
    expect(find.text('Invoice details'), findsOneWidget);
    expect(find.text('Invoice items'), findsOneWidget);
    expect(find.text('Monthly rent'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _FinanceAuthController extends AuthController {
  _FinanceAuthController(this._state);

  final AuthState _state;

  @override
  AuthState build() => _state;
}
