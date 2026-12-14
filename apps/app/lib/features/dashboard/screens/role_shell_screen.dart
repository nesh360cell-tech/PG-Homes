import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/auth/auth_controller.dart';

class RoleShellScreen extends ConsumerWidget {
  const RoleShellScreen({required this.roleName, super.key});

  final String roleName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(authControllerProvider).session!;
    return Scaffold(
      appBar: AppBar(
        title: Text('$roleName workspace'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            onPressed: () async {
              try {
                await ref.read(authControllerProvider.notifier).logout();
              } catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Signed out locally; server logout failed: $error',
                      ),
                    ),
                  );
                }
              }
            },
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Hello, ${session.name}',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text('${session.roleName} · ${session.email}'),
                const SizedBox(height: 20),
                if (session.can('property.read'))
                  OutlinedButton.icon(
                    onPressed: () => context.go('/properties'),
                    icon: const Icon(Icons.apartment),
                    label: const Text('Properties'),
                  ),
                if (session.can('property.manage'))
                  OutlinedButton.icon(
                    onPressed: () => context.go('/manage-properties'),
                    icon: const Icon(Icons.settings),
                    label: const Text('Manage properties'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
