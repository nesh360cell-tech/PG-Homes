import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_app/core/theme/app_colors.dart';
import 'package:hostel_app/core/theme/app_theme.dart';

void main() {
  test('light workspace theme follows the shared color tokens', () {
    final theme = AppTheme.lightTheme;

    expect(theme.brightness, Brightness.light);
    expect(theme.scaffoldBackgroundColor, AppColors.background);
    expect(theme.textTheme.bodyMedium?.fontFamily, 'Plus Jakarta Sans');
    expect(theme.colorScheme.primary, const Color(0xFFFD417F));
  });
}
