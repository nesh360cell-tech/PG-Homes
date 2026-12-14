import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/auth/auth_controller.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/screens/access_denied_screen.dart';
import 'features/auth/screens/auth_status_screen.dart';
import 'features/auth/screens/login_screen.dart';
import 'features/auth/screens/owner_signup_screen.dart';
import 'features/auth/screens/verify_email_screen.dart';
import 'features/dashboard/screens/manager_finance_screen.dart';
import 'features/dashboard/screens/ops_staff_screen.dart';
import 'features/dashboard/screens/resident_panel_screen.dart';
import 'features/dashboard/screens/super_admin_panel_screen.dart';
import 'features/public/screens/public_properties_screen.dart';
import 'features/dashboard/screens/role_shell_screen.dart';
import 'features/owner_admin/owner_admin_screen.dart';

void main() {
  runApp(const ProviderScope(child: HostelApp()));
}

class HostelApp extends ConsumerWidget {
  const HostelApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'Oak Tree Homes',
      theme: AppTheme.lightTheme,
      routerConfig: router,
    );
  }
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshListenable = _RouterRefreshListenable();
  ref.listen(authControllerProvider, (previous, next) {
    refreshListenable.refresh();
  });
  final router = GoRouter(
    initialLocation: '/',
    refreshListenable: refreshListenable,
    redirect: (context, state) {
      final authState = ref.read(authControllerProvider);
      final path = state.uri.path;
      final isPublicPath =
          path == '/login' || path == '/signup' || path == '/verify-email';
      final isAnonymousArea = path == '/public';

      if (authState.status == AuthStatus.loading) {
        return isPublicPath || isAnonymousArea || path == '/loading'
            ? null
            : '/loading';
      }
      if (authState.status == AuthStatus.failed) {
        if (isAnonymousArea) return null;
        return path == '/auth-error' ? null : '/auth-error';
      }
      if (authState.status == AuthStatus.signedOut) {
        if (isPublicPath || isAnonymousArea) return null;
        return path == '/login' ? null : '/login';
      }

      final session = authState.session!;
      final home = _roleHome(session.roleKey);
      if (isAnonymousArea) return null;
      if (isPublicPath ||
          path == '/' ||
          path == '/loading' ||
          path == '/auth-error') {
        return home ?? '/access-denied';
      }
      if (path == '/access-denied') return null;

      final rolePath = _rolePaths[session.roleKey];
      if (_rolePaths.containsValue(path)) {
        return path == rolePath ? null : '/access-denied?reason=role';
      }

      final permission = switch (path) {
        '/properties' => 'property.read',
        '/manage-properties' => 'property.manage',
        _ => null,
      };
      if (permission != null &&
          !session.can(
            permission,
            propertyId: state.uri.queryParameters['propertyId'],
          )) {
        return '/access-denied?permission=$permission';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const AuthLoadingScreen(),
      ),
      GoRoute(
        path: '/loading',
        builder: (context, state) => const AuthLoadingScreen(),
      ),
      GoRoute(
        path: '/auth-error',
        builder: (context, state) => const AuthErrorScreen(),
      ),
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(
        path: '/signup',
        builder: (context, state) => const OwnerSignupScreen(),
      ),
      GoRoute(
        path: '/verify-email',
        builder: (context, state) => VerifyEmailScreen(
          email: state.extra is String ? state.extra! as String : '',
        ),
      ),
      for (final entry in _rolePaths.entries)
        GoRoute(
          path: entry.value,
          builder: (context, state) => switch (entry.key) {
            'owner_admin' => const OwnerAdminScreen(),
            'manager' => const ManagerPanelScreen(),
            'finance' => const FinancePanelScreen(),
            'ops' => const OpsStaffScreen(),
            'resident' => const ResidentPanelScreen(),
            'super_admin' => const SuperAdminPanelScreen(),
            _ => RoleShellScreen(roleName: _roleNames[entry.key]!),
          },
        ),
      GoRoute(
        path: '/public',
        builder: (context, state) => const PublicPropertiesScreen(),
      ),
      GoRoute(
        path: '/access-denied',
        builder: (context, state) => AccessDeniedScreen(
          permission: state.uri.queryParameters['permission'],
        ),
      ),
      GoRoute(
        path: '/properties',
        builder: (context, state) =>
            const _PlaceholderPage(title: 'Properties'),
      ),
      GoRoute(
        path: '/manage-properties',
        builder: (context, state) =>
            const _PlaceholderPage(title: 'Manage properties'),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  ref.onDispose(refreshListenable.dispose);
  return router;
});

const _rolePaths = {
  'owner_admin': '/owner',
  'manager': '/manager',
  'finance': '/finance',
  'ops': '/ops',
  'resident': '/resident',
  'super_admin': '/super-admin',
};

const _roleNames = {
  'owner_admin': 'Owner',
  'manager': 'Manager',
  'finance': 'Finance',
  'ops': 'Operations',
  'resident': 'Resident',
  'super_admin': 'Super Admin',
};

String? _roleHome(String roleKey) => _rolePaths[roleKey];

class _RouterRefreshListenable extends ChangeNotifier {
  void refresh() => notifyListeners();
}

class _PlaceholderPage extends StatelessWidget {
  const _PlaceholderPage({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: Center(child: Text('$title data is provided by the API.')),
  );
}
