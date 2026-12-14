import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_app/core/network/dio_provider.dart';
import 'package:hostel_app/core/storage/secure_storage_service.dart';

void main() {
  test(
    'refreshes expired access tokens and retries the original request',
    () async {
      final storage = _MemorySecureStorage()
        ..values['accessToken'] = 'expired-access'
        ..values['refreshToken'] = 'old-refresh';
      final adapter = _AuthTestAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://api.example.test/api/v1'))
        ..httpClientAdapter = adapter;
      dio.interceptors.add(AuthTokenInterceptor(dio, storage));
      addTearDown(dio.close);

      final response = await dio.get<Map<String, dynamic>>('/auth/me');

      expect(response.data, {'authenticated': true});
      expect(adapter.refreshCalls, 1);
      expect(adapter.authorizations, [
        'Bearer expired-access',
        null,
        'Bearer fresh-access',
      ]);
      expect(storage.values['accessToken'], 'fresh-access');
      expect(storage.values['refreshToken'], 'fresh-refresh');
    },
  );
}

class _AuthTestAdapter implements HttpClientAdapter {
  final authorizations = <String?>[];
  int refreshCalls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    authorizations.add(options.headers['Authorization'] as String?);
    if (options.path.endsWith('/auth/refresh')) {
      refreshCalls++;
      return _jsonResponse({
        'accessToken': 'fresh-access',
        'refreshToken': 'fresh-refresh',
      });
    }

    if (options.headers['Authorization'] == 'Bearer fresh-access') {
      return _jsonResponse({'authenticated': true});
    }
    return _jsonResponse({'message': 'Unauthorized'}, statusCode: 401);
  }

  @override
  void close({bool force = false}) {}

  ResponseBody _jsonResponse(
    Map<String, Object> body, {
    int statusCode = 200,
  }) => ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

class _MemorySecureStorage extends SecureStorageService {
  _MemorySecureStorage() : super(const FlutterSecureStorage());

  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}
