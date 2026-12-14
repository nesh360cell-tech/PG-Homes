import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_app/features/owner_admin/owner_admin_api.dart';

void main() {
  group('ApiPage.fromResponse', () {
    test('parses limit-based list responses', () {
      final page = ApiPage.fromResponse({
        'data': [
          {'id': 'invoice-1'},
        ],
        'page': 2,
        'limit': 20,
        'total': 41,
      });

      expect(page.data.single['id'], 'invoice-1');
      expect(page.page, 2);
      expect(page.pageSize, 20);
      expect(page.total, 41);
    });

    test('parses pageSize-based invoice responses', () {
      final page = ApiPage.fromResponse({
        'data': <Map<String, Object?>>[],
        'page': 1,
        'pageSize': 25,
        'total': 0,
      });

      expect(page.pageSize, 25);
      expect(page.total, 0);
    });

    test('rejects malformed or non-record list data', () {
      expect(
        () => ApiPage.fromResponse({'data': 'not a list'}),
        throwsFormatException,
      );
      expect(
        () => ApiPage.fromResponse({
          'data': ['not a record'],
        }),
        throwsFormatException,
      );
    });
  });
}
