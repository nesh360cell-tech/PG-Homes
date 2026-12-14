import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/features/dashboard/screens/manager_finance_screen.dart';

void main() {
  testWidgets(
    'manager Links tab only displays the selected assigned property',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final Object? data;
            if (options.path == '/properties') {
              data = {
                'data': [
                  {
                    'id': 'property-a',
                    'name': 'Assigned property',
                    'googleSheetUrl':
                        'https://docs.google.com/spreadsheets/d/a',
                  },
                  {
                    'id': 'property-b',
                    'name': 'Unassigned property',
                    'googleSheetUrl':
                        'https://docs.google.com/spreadsheets/d/b',
                  },
                ],
                'page': 1,
                'limit': 100,
                'total': 2,
              };
            } else if (options.path == '/links/summary') {
              data = {
                'total': 0,
                'forms': 0,
                'sheets': 0,
                'documents': 0,
                'urls': 0,
              };
            } else if (options.path == '/links') {
              data = {'data': [], 'page': 1, 'limit': 10, 'total': 0};
            } else {
              data = {'data': []};
            }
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
              () => _ManagerAuthController(
                const AuthState(
                  status: AuthStatus.signedIn,
                  session: AuthSession(
                    userId: 'manager-a',
                    email: 'manager@example.test',
                    name: 'Manager',
                    roleKey: 'manager',
                    roleName: 'Manager',
                    permissions: {'property.read'},
                    propertyIds: {'property-a'},
                    organizationId: 'organization-a',
                    membershipId: 'membership-a',
                  ),
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: ManagerPanelScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Links'));
      await tester.pumpAndSettle();

      expect(find.text('Assigned property'), findsWidgets);
      expect(find.text('Unassigned property'), findsNothing);
      expect(
        find.text('https://docs.google.com/spreadsheets/d/a'),
        findsOneWidget,
      );
      expect(
        find.text('https://docs.google.com/spreadsheets/d/b'),
        findsNothing,
      );
    },
  );
}

class _ManagerAuthController extends AuthController {
  _ManagerAuthController(this._state);

  final AuthState _state;

  @override
  AuthState build() => _state;
}
