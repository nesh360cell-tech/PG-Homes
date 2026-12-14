import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/auth/auth_controller.dart';

class AccessDeniedScreen extends ConsumerWidget {
  const AccessDeniedScreen({required this.permission, super.key});

  final String? permission;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(authControllerProvider).session;
    return Scaffold(
      appBar: AppBar(title: const Text('Access denied')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 48),
              const SizedBox(height: 12),
              const Text('You do not have permission to open this page.'),
              if (permission != null) Text('Required permission: $permission'),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => context.go(session == null ? '/login' : '/'),
                child: const Text('Continue'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
