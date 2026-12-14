import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/dio_provider.dart';
import '../../shared/widgets/friendly_error.dart';
import '../storage/secure_storage_service.dart';
import 'auth_session.dart';

enum AuthStatus { loading, signedOut, signedIn, failed }

class AuthState {
  const AuthState({required this.status, this.session, this.errorMessage});

  final AuthStatus status;
  final AuthSession? session;
  final String? errorMessage;
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

class AuthController extends Notifier<AuthState> {
  static const _accessTokenKey = 'accessToken';
  static const _refreshTokenKey = 'refreshToken';

  @override
  AuthState build() {
    Future<void>.microtask(restoreSession);
    return const AuthState(status: AuthStatus.loading);
  }

  Future<void> restoreSession() async {
    state = const AuthState(status: AuthStatus.loading);
    final storage = ref.read(secureStorageProvider);
    try {
      final accessToken = await storage.read(_accessTokenKey);
      if (accessToken == null) {
        state = const AuthState(status: AuthStatus.signedOut);
        return;
      }
      state = AuthState(
        status: AuthStatus.signedIn,
        session: await _fetchSession(),
      );
    } on DioException catch (error) {
      try {
        final token = await storage.read(_accessTokenKey);
        if (token == null) {
          state = const AuthState(status: AuthStatus.signedOut);
        } else {
          state = AuthState(
            status: AuthStatus.failed,
            errorMessage: authErrorMessage(error),
          );
        }
      } catch (storageError) {
        state = AuthState(
          status: AuthStatus.failed,
          errorMessage: authErrorMessage(storageError),
        );
      }
    } on FormatException catch (error) {
      state = AuthState(status: AuthStatus.failed, errorMessage: error.message);
    } catch (error) {
      state = AuthState(
        status: AuthStatus.failed,
        errorMessage: authErrorMessage(error),
      );
    }
  }

  Future<void> login({required String email, required String password}) async {
    final response = await ref
        .read(dioProvider)
        .post<dynamic>(
          '/auth/login',
          data: {'email': email.trim(), 'password': password},
          options: Options(
            extra: const {'skipAuth': true, 'skipAuthRefresh': true},
          ),
        );
    final tokens = _mapFrom(response.data);
    final accessToken = _requiredString(tokens, 'accessToken');
    final refreshToken = _requiredString(tokens, 'refreshToken');
    final storage = ref.read(secureStorageProvider);
    await storage.write(_accessTokenKey, accessToken);
    await storage.write(_refreshTokenKey, refreshToken);

    try {
      final session = await _fetchSession();
      state = AuthState(status: AuthStatus.signedIn, session: session);
    } catch (_) {
      await _clearTokens();
      state = const AuthState(status: AuthStatus.signedOut);
      rethrow;
    }
  }

  Future<void> ownerSignup({
    required String organizationName,
    required String name,
    required String email,
    required String phone,
    required String password,
  }) async {
    await ref
        .read(dioProvider)
        .post<dynamic>(
          '/auth/owner-signup',
          data: {
            'organizationName': organizationName.trim(),
            'name': name.trim(),
            'email': email.trim(),
            if (phone.trim().isNotEmpty) 'phone': phone.trim(),
            'password': password,
          },
          options: Options(
            extra: const {'skipAuth': true, 'skipAuthRefresh': true},
          ),
        );
  }

  Future<void> verifyEmail({
    required String email,
    required String code,
  }) async {
    await ref
        .read(dioProvider)
        .post<dynamic>(
          '/auth/verify-email',
          data: {'email': email.trim(), 'code': code.trim()},
          options: Options(
            extra: const {'skipAuth': true, 'skipAuthRefresh': true},
          ),
        );
  }

  Future<void> resendVerification(String email) async {
    await ref
        .read(dioProvider)
        .post<dynamic>(
          '/auth/resend-email-verification',
          data: {'email': email.trim()},
          options: Options(
            extra: const {'skipAuth': true, 'skipAuthRefresh': true},
          ),
        );
  }

  Future<void> logout() async {
    final storage = ref.read(secureStorageProvider);
    final refreshToken = await storage.read(_refreshTokenKey);
    try {
      if (refreshToken != null) {
        await ref
            .read(dioProvider)
            .post<dynamic>(
              '/auth/logout',
              data: {'refreshToken': refreshToken},
              options: Options(extra: const {'skipAuthRefresh': true}),
            );
      }
    } finally {
      await _clearTokens();
      state = const AuthState(status: AuthStatus.signedOut);
    }
  }

  Future<AuthSession> _fetchSession() async {
    final response = await ref.read(dioProvider).get<dynamic>('/auth/me');
    return AuthSession.fromJson(_mapFrom(response.data));
  }

  Future<void> _clearTokens() async {
    final storage = ref.read(secureStorageProvider);
    await storage.delete(_accessTokenKey);
    await storage.delete(_refreshTokenKey);
  }

  static Map<String, dynamic> _mapFrom(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw const FormatException('Invalid response from the authentication API');
  }

  static String _requiredString(Map<String, dynamic> json, String field) {
    final value = json[field];
    if (value is String && value.isNotEmpty) return value;
    throw FormatException('Authentication response is missing $field');
  }
}

String authErrorMessage(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map) {
      final message = data['message'];
      if (message is String && message.isNotEmpty) return message;
      if (message is List && message.isNotEmpty) return message.join(', ');
    }
    if (error.response == null) {
      return 'Could not reach the server. Check your connection and try again.';
    }
    return 'Authentication failed (${error.response?.statusCode ?? 'unknown status'}).';
  }
  return friendlyErrorMessage(error);
}
