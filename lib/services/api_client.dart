import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../core/config/app_config.dart';
import '../providers/auth_provider.dart';
import 'http_client_factory.dart';

class ApiException implements Exception {
  final String message;
  final int? statusCode;

  const ApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class ApiClient {
  final Ref _ref;
  final http.Client _http;

  ApiClient(this._ref, {http.Client? client})
      : _http = client ?? createAppHttpClient();

  Uri _buildUri(String path, [Map<String, String>? queryParameters]) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final base = Uri.parse('${AppConfig.apiBaseUrl}$normalizedPath');
    if (queryParameters == null || queryParameters.isEmpty) {
      return base;
    }
    return base.replace(queryParameters: queryParameters);
  }

  Future<http.Response> get(
    String path, {
    Map<String, String>? queryParameters,
  }) {
    return _sendWithAuthRetry(
      (headers) => _http.get(
        _buildUri(path, queryParameters),
        headers: headers,
      ),
    );
  }

  Future<http.Response> post(
    String path, {
    Map<String, dynamic>? body,
  }) {
    return _sendWithAuthRetry(
      (headers) => _http.post(
        _buildUri(path),
        headers: headers,
        body: body != null ? jsonEncode(body) : null,
      ),
    );
  }

  Future<http.Response> put(
    String path, {
    Map<String, dynamic>? body,
  }) {
    return _sendWithAuthRetry(
      (headers) => _http.put(
        _buildUri(path),
        headers: headers,
        body: body != null ? jsonEncode(body) : null,
      ),
    );
  }

  Future<http.Response> patch(
    String path, {
    Map<String, dynamic>? body,
  }) {
    return _sendWithAuthRetry(
      (headers) => _http.patch(
        _buildUri(path),
        headers: headers,
        body: body != null ? jsonEncode(body) : null,
      ),
    );
  }

  Future<http.Response> postMultipart(
    String path, {
    required Map<String, String> fields,
    required String fileField,
    required Uint8List fileBytes,
    required String filename,
    required String contentType,
  }) async {
    Future<http.Response> sendAttempt(String? token) async {
      final request = http.MultipartRequest('POST', _buildUri(path));
      if (token != null && token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      request.fields.addAll(fields);
      request.files.add(
        http.MultipartFile.fromBytes(
          fileField,
          fileBytes,
          filename: filename,
          contentType: MediaType.parse(contentType),
        ),
      );
      try {
        final streamed = await _http.send(request);
        return await http.Response.fromStream(streamed);
      } catch (_) {
        throw const ApiException(
          'Could not reach server (${AppConfig.apiBaseUrl}). Please check your connection.',
        );
      }
    }

    final authState = _ref.read(authProvider);
    var response = await sendAttempt(authState.session?.accessToken);
    if (response.statusCode == 401) {
      final refreshToken = authState.session?.refreshToken;
      if (refreshToken != null && refreshToken.isNotEmpty) {
        try {
          await _ref
              .read(authServiceProvider)
              .refreshSession(refreshToken: refreshToken);
          await _ref.read(authProvider.notifier).restoreSession();
          response = await sendAttempt(
            _ref.read(authProvider).session?.accessToken,
          );
        } catch (_) {}
      }
    }
    return response;
  }

  Future<({Uint8List bytes, String? contentType})> getBinary(
    String path,
  ) async {
    final response = await _sendWithAuthRetry(
      (headers) => _http.get(
        _buildUri(path),
        headers: {
          if (headers['Authorization'] != null)
            'Authorization': headers['Authorization']!,
        },
      ),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return (
        bytes: response.bodyBytes,
        contentType: response.headers['content-type'],
      );
    }
    throw ApiException(
      extractErrorMessage(response),
      statusCode: response.statusCode,
    );
  }

  Future<http.Response> _sendWithAuthRetry(
    Future<http.Response> Function(Map<String, String> headers) requestFn,
  ) async {
    final authState = _ref.read(authProvider);
    var accessToken = authState.session?.accessToken;
    var response = await _performRequest(requestFn, accessToken);

    if (response.statusCode == 401) {
      final refreshToken = authState.session?.refreshToken;
      if (refreshToken != null && refreshToken.isNotEmpty) {
        try {
          await _ref
              .read(authServiceProvider)
              .refreshSession(refreshToken: refreshToken);
          await _ref.read(authProvider.notifier).restoreSession();
          accessToken = _ref.read(authProvider).session?.accessToken;
          response = await _performRequest(requestFn, accessToken);
        } catch (_) {
          // Leave the original 401 response intact when refresh fails.
        }
      }
    }
    return response;
  }

  Future<http.Response> _performRequest(
    Future<http.Response> Function(Map<String, String> headers) requestFn,
    String? accessToken,
  ) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (accessToken != null && accessToken.isNotEmpty)
        'Authorization': 'Bearer $accessToken',
    };
    try {
      return await requestFn(headers);
    } catch (e) {
      throw const ApiException(
        'Could not reach server (${AppConfig.apiBaseUrl}). Please check your connection.',
      );
    }
  }

  dynamic decodeJsonOrThrow(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.trim().isEmpty) {
        return null;
      }
      return jsonDecode(response.body);
    }
    throw ApiException(
      extractErrorMessage(response),
      statusCode: response.statusCode,
    );
  }

  String extractErrorMessage(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'];
        if (detail is String && detail.trim().isNotEmpty) {
          return detail;
        }
        if (detail is List && detail.isNotEmpty) {
          final first = detail.first;
          if (first is Map<String, dynamic> && first['msg'] != null) {
            return first['msg'].toString();
          }
          return detail.first.toString();
        }
        final message = decoded['message'];
        if (message is String && message.trim().isNotEmpty) {
          return message;
        }
      }
    } catch (_) {
      // Fallback below when response is non-JSON.
    }
    return 'Request failed with status ${response.statusCode}.';
  }
}
