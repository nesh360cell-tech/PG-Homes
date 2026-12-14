import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/api_config.dart';
import '../storage/secure_storage_service.dart';

final dioProvider = Provider<Dio>((ref) {
  final dio = Dio(
    BaseOptions(
      baseUrl: ApiConfig.apiBaseUrl,
      headers: const {'Accept': 'application/json'},
    ),
  );
  dio.interceptors.add(
    AuthTokenInterceptor(dio, ref.read(secureStorageProvider)),
  );
  ref.onDispose(dio.close);
  return dio;
});

class AuthTokenInterceptor extends Interceptor {
  AuthTokenInterceptor(this._dio, this._storage);

  static const _accessTokenKey = 'accessToken';
  static const _refreshTokenKey = 'refreshToken';

  final Dio _dio;
  final SecureStorageService _storage;
  Future<String?>? _refreshing;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (options.extra['skipAuth'] != true) {
      final accessToken = await _storage.read(_accessTokenKey);
      if (accessToken != null) {
        options.headers['Authorization'] = 'Bearer $accessToken';
      }
    }
    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final request = err.requestOptions;
    if (err.response?.statusCode != 401 ||
        request.extra['authRetried'] == true ||
        request.extra['skipAuth'] == true ||
        request.extra['skipAuthRefresh'] == true) {
      handler.next(err);
      return;
    }

    try {
      final accessToken = await _refreshAccessToken();
      if (accessToken == null) {
        await _clearTokens();
        handler.next(err);
        return;
      }
      request
        ..headers['Authorization'] = 'Bearer $accessToken'
        ..extra['authRetried'] = true;
      handler.resolve(await _dio.fetch<dynamic>(request));
    } on DioException catch (refreshError) {
      if (refreshError.response?.statusCode == 401 ||
          refreshError.response?.statusCode == 400) {
        await _clearTokens();
      }
      handler.next(refreshError);
    } catch (refreshError) {
      handler.reject(
        DioException(
          requestOptions: request,
          error: refreshError,
          message: 'Could not refresh the authentication session',
        ),
      );
    }
  }

  Future<String?> _refreshAccessToken() {
    final current = _refreshing;
    if (current != null) return current;

    final future = _performRefresh();
    _refreshing = future;
    return future.whenComplete(() => _refreshing = null);
  }

  Future<String?> _performRefresh() async {
    final refreshToken = await _storage.read(_refreshTokenKey);
    if (refreshToken == null) return null;

    final response = await _dio.post<dynamic>(
      '/auth/refresh',
      data: {'refreshToken': refreshToken},
      options: Options(extra: const {'skipAuth': true}),
    );
    final data = response.data;
    if (data is! Map) {
      throw const FormatException('Invalid token refresh response');
    }
    final accessToken = data['accessToken'];
    final rotatedRefreshToken = data['refreshToken'];
    if (accessToken is! String || rotatedRefreshToken is! String) {
      throw const FormatException('Token refresh response is incomplete');
    }
    await _storage.write(_accessTokenKey, accessToken);
    await _storage.write(_refreshTokenKey, rotatedRefreshToken);
    return accessToken;
  }

  Future<void> _clearTokens() async {
    await _storage.delete(_accessTokenKey);
    await _storage.delete(_refreshTokenKey);
  }
}
