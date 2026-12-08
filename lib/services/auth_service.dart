import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/config/app_config.dart';
import '../models/auth_models.dart';
import 'http_client_factory.dart';

class AuthService {
  final String baseUrl;
  final http.Client _client;

  AuthService({
    String? baseUrl,
    http.Client? client,
  })  : baseUrl = baseUrl ?? AppConfig.apiBaseUrl,
        _client = client ?? createAppHttpClient();

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body, {
    String? bearerToken,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (bearerToken != null && bearerToken.isNotEmpty)
        'Authorization': 'Bearer $bearerToken',
    };
    try {
      final response = await _client.post(
        _uri(path),
        headers: headers,
        body: jsonEncode(body),
      );
      return _handleResponse(response);
    } on AuthApiException {
      rethrow;
    } catch (_) {
      throw const AuthApiException(
        statusCode: 0,
        message: 'Unable to reach server. Check your connection and try again.',
      );
    }
  }

  Future<Map<String, dynamic>> _get(
    String path, {
    required String bearerToken,
  }) async {
    try {
      final response = await _client.get(
        _uri(path),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $bearerToken',
        },
      );
      return _handleResponse(response);
    } on AuthApiException {
      rethrow;
    } catch (_) {
      throw const AuthApiException(
        statusCode: 0,
        message: 'Unable to reach server. Check your connection and try again.',
      );
    }
  }

  Map<String, dynamic> _handleResponse(http.Response response) {
    Map<String, dynamic> data = {};
    if (response.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          data = decoded;
        }
      } catch (_) {}
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return data;
    }

    String message = 'Request failed (${response.statusCode}).';
    final detail = data['detail'];
    if (detail is String && detail.isNotEmpty) {
      message = detail;
    } else if (detail is List && detail.isNotEmpty) {
      final first = detail.first;
      if (first is Map<String, dynamic> && first['msg'] is String) {
        message = (first['msg'] as String).replaceFirst('Value error, ', '');
      }
    }

    final retryHeader = response.headers['retry-after'];
    throw AuthApiException(
      statusCode: response.statusCode,
      message: message,
      code: data['code'] as String?,
      identifier: data['identifier'] as String?,
      maskedEmail: data['masked_email'] as String?,
      maskedPhone: data['masked_phone'] as String?,
      preferredChannel: data['preferred_channel'] as String?,
      cooldownSeconds: (data['cooldown_seconds'] as num?)?.toInt(),
      retryAfterSeconds:
          retryHeader != null ? int.tryParse(retryHeader.trim()) : null,
    );
  }

  Future<OTPChallenge> signUp({
    required String name,
    required String email,
    required String phone,
    required String password,
    required String confirmPassword,
    String channel = 'email',
    String role = 'Customer',
  }) async {
    final data = await _post('/auth/signup', {
      'name': name.trim(),
      'email': email.trim(),
      'phone': phone.trim(),
      'password': password,
      'confirm_password': confirmPassword,
      'channel': channel,
      'role': role,
    });
    return OTPChallenge.fromJson(data);
  }

  Future<OTPChallenge> sendVerificationOtp({
    required String identifier,
    required String channel,
  }) async {
    final data = await _post('/auth/send-verification-otp', {
      'identifier': identifier.trim(),
      'channel': channel,
    });
    return OTPChallenge.fromJson(data);
  }

  Future<AuthSession> verifySignUpOtp({
    required String identifier,
    required String otp,
  }) async {
    final data = await _post('/auth/verify-otp', {
      'identifier': identifier.trim(),
      'otp': otp.trim(),
      'purpose': 'signup',
    });
    return AuthSession.fromJson(data);
  }

  Future<OTPChallenge> resendOtp({
    required String identifier,
    String purpose = 'signup',
    String? channel,
  }) async {
    final data = await _post('/auth/resend-otp', {
      'identifier': identifier.trim(),
      'purpose': purpose,
      if (channel != null) 'channel': channel,
    });
    return OTPChallenge.fromJson(data);
  }

  Future<AuthSession> login({
    required String identifier,
    required String password,
    String? deviceInfo,
  }) async {
    final data = await _post('/auth/login', {
      'identifier': identifier.trim(),
      'password': password,
      if (deviceInfo != null) 'device_info': deviceInfo,
    });
    return AuthSession.fromJson(data);
  }

  Future<OTPChallenge> forgotPassword({
    required String identifier,
    String channel = 'email',
  }) async {
    final data = await _post('/auth/forgot-password', {
      'identifier': identifier.trim(),
      'channel': channel,
    });
    return OTPChallenge.fromJson(data);
  }

  Future<VerifyResetOTPResult> verifyResetOtp({
    required String identifier,
    required String otp,
  }) async {
    final data = await _post('/auth/verify-reset-otp', {
      'identifier': identifier.trim(),
      'otp': otp.trim(),
      'purpose': 'reset',
    });
    return VerifyResetOTPResult.fromJson(data);
  }

  Future<String> resetPassword({
    required String resetToken,
    required String newPassword,
    required String confirmPassword,
  }) async {
    final data = await _post('/auth/reset-password', {
      'reset_token': resetToken,
      'new_password': newPassword,
      'confirm_password': confirmPassword,
    });
    return data['message'] as String? ?? 'Password reset successful.';
  }

  Future<AuthSession> refreshSession({String? refreshToken}) async {
    final data = await _post('/auth/refresh', {
      if (refreshToken != null && refreshToken.isNotEmpty)
        'refresh_token': refreshToken,
    });
    return AuthSession.fromJson(data);
  }

  Future<void> logout({
    String? accessToken,
    String? refreshToken,
  }) async {
    try {
      await _post(
        '/auth/logout',
        {
          if (refreshToken != null && refreshToken.isNotEmpty)
            'refresh_token': refreshToken,
        },
        bearerToken: accessToken,
      );
    } catch (_) {}
  }

  Future<AuthUser> getMe(String accessToken) async {
    final data = await _get('/auth/me', bearerToken: accessToken);
    return AuthUser.fromJson(data);
  }
}
