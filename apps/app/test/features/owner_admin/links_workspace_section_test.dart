import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/core/theme/app_theme.dart';
import 'package:hostel_app/features/owner_admin/links_workspace_section.dart';

void main() {
  testWidgets('renders scoped Links workspace with pinned intake links', (
    tester,
  ) async {
    final requests = <RequestOptions>[];
    final link = <String, Object?>{
      'id': 'link-a',
      'propertyId': 'property-a',
      'categoryId': 'category-a',
      'title': 'Tenant Onboarding',
      'type': 'FORM',
      'url': 'https://forms.google.com/onboard',
      'description': 'New tenant form',
      'isFavourite': true,
      'createdAt': '2026-12-10T10:00:00.000Z',
      'property': {'id': 'property-a', 'name': 'North House'},
      'category': {'id': 'category-a', 'name': 'Tenant'},
    };
    final property = <String, Object?>{
      'id': 'property-a',
      'name': 'North House',
      'googleSheetUrl': 'https://docs.google.com/spreadsheets/d/intake',
      'googleFormUrl': 'https://docs.google.com/forms/d/intake',
      'intakeLastSyncAt': '2026-12-12T10:00:00.000Z',
      'intakeLastSyncRowCount': 12,
    };
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          Object? responseData;
          if (options.path == '/links/summary') {
            responseData = {
              'total': 1,
              'forms': 1,
              'sheets': 0,
              'documents': 0,
              'urls': 0,
            };
          } else if (options.path == '/link-categories') {
            responseData = {
              'data': [
                {
                  'id': 'category-a',
                  'name': 'Tenant',
                  '_count': {'links': 1},
                },
              ],
            };
          } else if (options.path == '/links' &&
              options.queryParameters['isFavourite'] == true) {
            responseData = {
              'data': [link],
              'page': 1,
              'limit': 100,
              'total': 1,
            };
          } else if (options.path == '/links') {
            responseData = {
              'data': [link],
              'page': 1,
              'limit': 10,
              'total': 1,
            };
          } else {
            responseData = {'data': <Object?>[]};
          }
          handler.resolve(
            Response<dynamic>(requestOptions: options, data: responseData),
          );
        },
      ),
    );

    tester.view.physicalSize = const Size(360, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dioProvider.overrideWithValue(dio),
          authControllerProvider.overrideWith(
            () => _LinksAuthController(
              const AuthState(
                status: AuthStatus.signedIn,
                session: AuthSession(
                  userId: 'owner-a',
                  email: 'owner@example.test',
                  name: 'Owner',
                  roleKey: 'owner_admin',
                  roleName: 'Owner',
                  permissions: {
                    'property.read',
                    'property.manage',
                    'intake.review',
                  },
                  propertyIds: {'property-a'},
                  organizationId: 'org-a',
                  membershipId: 'membership-a',
                ),
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: LinksWorkspaceSection(
              properties: [property],
              propertyId: 'property-a',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final initialException = tester.takeException();
    expect(initialException, isNull, reason: '$initialException');
    expect(find.text('Links'), findsOneWidget);
    expect(find.text('Total Links'), findsOneWidget);
    expect(find.text('Google Forms'), findsOneWidget);
    expect(find.text('Quick Access'), findsOneWidget);
    expect(find.text('Tenant Onboarding'), findsWidgets);
    expect(find.text('Pinned Property Intake Links'), findsOneWidget);
    expect(find.text('Google Sheet'), findsOneWidget);
    expect(find.byTooltip('Sync intake now'), findsOneWidget);
    expect(find.byTooltip('Link actions'), findsOneWidget);

    for (final width in [768.0, 1280.0]) {
      tester.view.physicalSize = Size(width, 1200);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    expect(
      requests.any(
        (request) =>
            request.path == '/links' &&
            request.queryParameters['propertyId'] == 'property-a',
      ),
      isTrue,
    );
  });
}

class _LinksAuthController extends AuthController {
  _LinksAuthController(this._state);

  final AuthState _state;

  @override
  AuthState build() => _state;
}
