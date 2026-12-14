import 'package:material_ui/material_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_app/core/auth/auth_controller.dart';
import 'package:hostel_app/core/auth/auth_session.dart';
import 'package:hostel_app/core/theme/app_theme.dart';
import 'package:hostel_app/shared/widgets/shared_widgets.dart';

void main() {
  test('friendly API errors hide DioException details', () {
    DioException error(int status) => DioException(
      requestOptions: RequestOptions(path: '/test'),
      response: Response<dynamic>(
        requestOptions: RequestOptions(path: '/test'),
        statusCode: status,
      ),
    );

    expect(friendlyErrorMessage(error(404)), "We couldn't find that data");
    expect(friendlyErrorMessage(error(401)), 'Please sign in again');
    expect(friendlyErrorMessage(error(403)), "You don't have access");
    expect(
      friendlyErrorMessage(
        DioException(
          requestOptions: RequestOptions(path: '/test'),
          type: DioExceptionType.connectionError,
        ),
      ),
      'Could not reach the server',
    );
  });

  testWidgets('responsive scaffold switches navigation by available width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_responsiveScaffold());
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Oak Tree Homes'), findsOneWidget);
    expect(find.text('PROPERTY MANAGEMENT'), findsOneWidget);
    expect(find.text('Mobile property scope'), findsOneWidget);
    expect(find.byTooltip('Sign out'), findsOneWidget);
    expect(find.byType(CurvedHeader), findsOneWidget);
    expect(find.byType(AppBrandHeader), findsOneWidget);
    expect(find.byType(AppBottomNavigation), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('Mobile property scope'),
        matching: find.byKey(const ValueKey('mobile-content-sheet')),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    for (final width in [320.0, 430.0]) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    expect(find.byKey(const ValueKey('workspace-sidebar')), findsNothing);

    tester.view.physicalSize = const Size(768, 800);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace-sidebar')), findsOneWidget);
    expect(find.text('PROPERTY MANAGEMENT'), findsNothing);
    expect(find.text('Mobile property scope'), findsNothing);
    expect(find.text('Desktop property scope'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('workspace-sidebar'))).width,
      76,
    );
    expect(find.byTooltip('Sign out'), findsOneWidget);

    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();
    expect(find.text('Oak Tree Homes'), findsOneWidget);
    expect(find.text('Properties'), findsOneWidget);
    expect(find.byTooltip('Sign out'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('workspace-sidebar'))).width,
      232,
    );
    expect(find.text('WORKSPACE'), findsOneWidget);
  });

  testWidgets('mobile property scope is absent unless explicitly provided', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _responsiveScaffold(showMobilePropertyScope: false),
    );
    expect(find.text('Mobile property scope'), findsNothing);
    expect(find.text('Portfolio overview'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('paginated data table requests the next server page', (
    tester,
  ) async {
    int? requestedPage;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: PaginatedDataTableView(
              columns: const [DataColumn(label: Text('Name'))],
              rows: [
                const DataRow(cells: [DataCell(Text('Room 1'))]),
              ],
              totalItems: 21,
              page: 0,
              pageSize: 10,
              onPageChanged: (page) => requestedPage = page,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('Next page'));
    expect(requestedPage, 1);
    expect(find.text('1–1 of 21'), findsOneWidget);
  });

  testWidgets('paginated table scrollbars use attached axis controllers', (
    tester,
  ) async {
    final columns = [
      for (var index = 0; index < 8; index++)
        DataColumn(label: Text('Column $index')),
    ];
    final rows = [
      for (var row = 0; row < 30; row++)
        DataRow(
          cells: [
            for (var column = 0; column < 8; column++)
              DataCell(Text('Cell $row:$column')),
          ],
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 360,
            child: PaginatedDataTableView(
              columns: columns,
              rows: rows,
              totalItems: rows.length,
              page: 0,
              pageSize: rows.length,
              onPageChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(-700, 0),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(0, -900),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('confirm dialog requires and returns a reason', (tester) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showConfirmWithReasonDialog(
                  context: context,
                  title: 'Confirm move-out',
                  message: 'This action cannot be undone.',
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(find.text('A reason is required'), findsOneWidget);

    await tester.enterText(
      find.byType(TextFormField),
      'Tenant requested move-out',
    );
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(result, 'Tenant requested move-out');
  });

  testWidgets('password visibility toggle keeps the text cursor position', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'secret-password');
    addTearDown(controller.dispose);
    controller.selection = const TextSelection.collapsed(offset: 6);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppTextFormField(
            label: 'Password',
            controller: controller,
            obscureText: true,
          ),
        ),
      ),
    );

    expect(
      tester.widget<EditableText>(find.byType(EditableText)).obscureText,
      isTrue,
    );
    await tester.tap(find.byTooltip('Show password'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).obscureText,
      isFalse,
    );
    expect(controller.selection, const TextSelection.collapsed(offset: 6));

    await tester.tap(find.byTooltip('Hide password'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).obscureText,
      isTrue,
    );
    expect(controller.selection, const TextSelection.collapsed(offset: 6));
  });

  testWidgets('permission gate hides or disables children when denied', (
    tester,
  ) async {
    var pressed = false;
    final session = AuthSession(
      userId: 'user',
      email: 'user@example.test',
      name: 'User',
      roleKey: 'ops',
      roleName: 'Operations',
      permissions: const {'property.manage'},
      propertyIds: const {'property-1'},
      organizationId: 'organization-1',
      membershipId: 'membership-1',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(
            () => _FixedAuthController(
              AuthState(status: AuthStatus.signedIn, session: session),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const PermissionGate(
                  permission: 'property.manage',
                  propertyId: 'property-2',
                  child: Text('Hidden action'),
                ),
                PermissionGate(
                  permission: 'property.manage',
                  propertyId: 'property-2',
                  deniedBehavior: PermissionDeniedBehavior.disable,
                  child: TextButton(
                    onPressed: () => pressed = true,
                    child: const Text('Disabled action'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('Hidden action'), findsNothing);
    expect(find.text('Disabled action'), findsOneWidget);
    await tester.tap(find.text('Disabled action'), warnIfMissed: false);
    expect(pressed, isFalse);
  });
}

Widget _responsiveScaffold({bool showMobilePropertyScope = true}) =>
    ProviderScope(
      overrides: [
        authControllerProvider.overrideWith(
          () => _FixedAuthController(
            AuthState(
              status: AuthStatus.signedIn,
              session: AuthSession(
                userId: 'owner-a',
                email: 'owner@example.test',
                name: 'Demo Owner',
                roleKey: 'owner_admin',
                roleName: 'Owner/Admin',
                permissions: const {'property.read'},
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
        home: ResponsiveScaffold(
          title: 'Workspace',
          actions: [
            IconButton(
              tooltip: 'Sign out',
              onPressed: () {},
              icon: const Icon(Icons.logout),
            ),
          ],
          destinations: const [
            AppNavigationDestination(label: 'Home', icon: Icons.home),
            AppNavigationDestination(
              label: 'Properties',
              icon: Icons.apartment,
            ),
          ],
          mobileDestinations: const [
            AppNavigationDestination(label: 'Home', icon: Icons.home),
            AppNavigationDestination(label: 'Spaces', icon: Icons.apartment),
            AppNavigationDestination(label: 'People', icon: Icons.people),
            AppNavigationDestination(label: 'Billing', icon: Icons.receipt),
            AppNavigationDestination(label: 'More', icon: Icons.more_horiz),
          ],
          propertyScope: const Text('Desktop property scope'),
          mobilePropertyScope: showMobilePropertyScope
              ? const Text('Mobile property scope')
              : null,
          selectedIndex: 0,
          onDestinationSelected: (_) {},
          body: const Center(child: Text('Portfolio overview')),
        ),
      ),
    );

class _FixedAuthController extends AuthController {
  _FixedAuthController(this.initialState);

  final AuthState initialState;

  @override
  AuthState build() => initialState;
}
