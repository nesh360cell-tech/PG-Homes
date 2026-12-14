import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

String friendlyErrorMessage(Object error) {
  if (error is! DioException) return error.toString();

  if (kDebugMode) {
    debugPrint(
      'DioException ${error.requestOptions.method} '
      '${error.requestOptions.uri} status=${error.response?.statusCode}: '
      '${error.message}',
    );
  }

  if (error.response == null) {
    return 'Could not reach the server';
  }
  switch (error.response?.statusCode) {
    case 404:
      return "We couldn't find that data";
    case 401:
      return 'Please sign in again';
    case 403:
      return "You don't have access";
    case 400:
    case 409:
    case 422:
      final message = _responseMessage(error.response?.data);
      if (message != null) return message;
      break;
  }
  return 'Something went wrong. Please try again.';
}

String? _responseMessage(Object? data) {
  if (data is Map && data['message'] is String) {
    return data['message'] as String;
  }
  if (data is Map && data['message'] is List) {
    final messages = (data['message'] as List).whereType<String>().toList(
      growable: false,
    );
    if (messages.isNotEmpty) return messages.join(', ');
  }
  return null;
}
