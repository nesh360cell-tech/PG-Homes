import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';

enum PermissionDeniedBehavior { hide, disable }

class PermissionGate extends ConsumerWidget {
  const PermissionGate({
    required this.permission,
    required this.child,
    this.propertyId,
    this.deniedBehavior = PermissionDeniedBehavior.hide,
    this.fallback,
    super.key,
  });

  final String permission;
  final String? propertyId;
  final Widget child;
  final PermissionDeniedBehavior deniedBehavior;
  final Widget? fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(authControllerProvider).session;
    if (session?.can(permission, propertyId: propertyId) ?? false) {
      return child;
    }
    if (deniedBehavior == PermissionDeniedBehavior.hide) {
      return fallback ?? const SizedBox.shrink();
    }
    return Semantics(
      enabled: false,
      child: IgnorePointer(child: Opacity(opacity: 0.5, child: child)),
    );
  }
}
