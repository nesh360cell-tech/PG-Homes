import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

class AppStatusChip extends StatelessWidget {
  const AppStatusChip({
    required this.status,
    this.label,
    this.color,
    super.key,
  });

  final String status;
  final String? label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final normalizedStatus = status.toLowerCase();
    final (background, foreground) = color == null
        ? switch (normalizedStatus) {
            'active' ||
            'paid' ||
            'resolved' ||
            'completed' ||
            'verified' ||
            'vacant' => (AppColors.successContainer, AppColors.successText),
            'pending' ||
            'issued' ||
            'partially_paid' ||
            'inactive' ||
            'reserved' ||
            'moved out' => (AppColors.warningContainer, AppColors.warningText),
            'overdue' ||
            'failed' ||
            'rejected' ||
            'cancelled' ||
            'occupied' ||
            'delete' => (AppColors.errorContainer, AppColors.errorText),
            'open' || 'modify' || 'application' || 'in_progress' => (
              AppColors.secondaryContainer,
              const Color(0xFF1D4ED8),
            ),
            'transferred' ||
            'ended' => (AppColors.secondaryContainer, const Color(0xFF1D4ED8)),
            'bed' ||
            'level' ||
            'enquiry' => (const Color(0xFFF3E8FF), const Color(0xFF7E22CE)),
            _ => (scheme.secondaryContainer, scheme.onSecondaryContainer),
          }
        : (color, scheme.onSurface);

    return Chip(
      label: Text(
        label ?? status,
        style: TextStyle(
          color: foreground,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
      backgroundColor: background,
      visualDensity: VisualDensity.compact,
      side: BorderSide.none,
    );
  }
}
