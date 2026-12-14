import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:hostel_app/core/storage/secure_storage_service.dart';
import 'package:hostel_app/main.dart';

void main() {
  testWidgets('signed-out app shows login and owner signup', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageProvider.overrideWith((ref) => _MemorySecureStorage()),
        ],
        child: const HostelApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('Create an owner account'), findsOneWidget);

    await tester.tap(find.text('Create an owner account'));
    await tester.pumpAndSettle();
    expect(find.text('Set up your organization'), findsOneWidget);
  });
}

class _MemorySecureStorage extends SecureStorageService {
  _MemorySecureStorage() : super(const FlutterSecureStorage());

  final _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> delete(String key) async => _values.remove(key);
}
