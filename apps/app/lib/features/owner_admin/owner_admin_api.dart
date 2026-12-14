import 'package:dio/dio.dart';

typedef ApiRecord = Map<String, dynamic>;

class ApiPage {
  const ApiPage({
    required this.data,
    required this.page,
    required this.pageSize,
    required this.total,
  });

  final List<ApiRecord> data;
  final int page;
  final int pageSize;
  final int total;

  factory ApiPage.fromResponse(Object? value) {
    if (value is! Map) {
      throw const FormatException('The API returned an invalid list response.');
    }
    final rawData = value['data'];
    if (rawData is! List || rawData.any((item) => item is! Map)) {
      throw const FormatException('The API returned an invalid list response.');
    }
    final data = rawData
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList(growable: false);
    int number(Object? value, int fallback) =>
        value is num ? value.toInt() : int.tryParse('$value') ?? fallback;
    return ApiPage(
      data: data,
      page: number(value['page'], 1),
      pageSize: number(value['limit'] ?? value['pageSize'], 20),
      total: number(value['total'], data.length),
    );
  }
}

class OwnerAdminApi {
  const OwnerAdminApi(this._dio);

  final Dio _dio;

  Future<ApiPage> getPage(
    String path, {
    int page = 1,
    int limit = 20,
    Map<String, Object?> query = const {},
  }) async {
    final response = await _dio.get<dynamic>(
      path,
      queryParameters: {...query, 'page': page, 'limit': limit}
        ..removeWhere((key, value) => value == null),
    );
    return ApiPage.fromResponse(response.data);
  }

  Future<List<ApiRecord>> getAllPages(
    String path, {
    int limit = 100,
    Map<String, Object?> query = const {},
  }) async {
    final firstPage = await getPage(path, page: 1, limit: limit, query: query);
    final records = [...firstPage.data];
    if (firstPage.pageSize <= 0) {
      throw const FormatException('The API returned an invalid page size.');
    }
    final pageCount =
        (firstPage.total + firstPage.pageSize - 1) ~/ firstPage.pageSize;
    for (var page = 2; page <= pageCount; page++) {
      final result = await getPage(
        path,
        page: page,
        limit: limit,
        query: query,
      );
      records.addAll(result.data);
    }
    return records;
  }

  Future<List<ApiRecord>> getData(
    String path, {
    Map<String, Object?> query = const {},
  }) async {
    final response = await _dio.get<dynamic>(
      path,
      queryParameters: {...query}..removeWhere((key, value) => value == null),
    );
    final value = response.data;
    if (value is! Map || value['data'] is! List) {
      throw const FormatException('The API returned an invalid data response.');
    }
    final data = value['data'] as List;
    if (data.any((item) => item is! Map)) {
      throw const FormatException('The API returned an invalid data response.');
    }
    return data
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList(growable: false);
  }

  Future<ApiRecord> getRecord(
    String path, {
    Map<String, Object?> query = const {},
  }) async {
    final response = await _dio.get<dynamic>(
      path,
      queryParameters: {...query}..removeWhere((key, value) => value == null),
    );
    return _record(response.data);
  }

  Future<ApiRecord> post(String path, Map<String, Object?> data) async {
    final response = await _dio.post<dynamic>(path, data: data);
    return _record(response.data);
  }

  Future<ApiRecord> patch(String path, Map<String, Object?> data) async {
    final response = await _dio.patch<dynamic>(path, data: data);
    return _record(response.data);
  }

  Future<ApiRecord> put(String path, Map<String, Object?> data) async {
    final response = await _dio.put<dynamic>(path, data: data);
    return _record(response.data);
  }

  Future<void> delete(String path, {Object? data}) async {
    await _dio.delete<dynamic>(path, data: data);
  }

  static ApiRecord _record(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw const FormatException('The API returned an invalid record response.');
  }
}
