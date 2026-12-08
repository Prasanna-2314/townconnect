import 'dart:convert';

import 'package:web/web.dart' as web;

import '../models/auth_models.dart';
import 'session_storage.dart';

class _WebSessionStorage implements SessionStorage {
  static const String _storageKey = 'vc_auth_session';

  @override
  Future<AuthSession?> readSession() async {
    try {
      final raw = web.window.localStorage.getItem(_storageKey);
      if (raw == null || raw.isEmpty) return null;
      return AuthSession.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeSession(AuthSession session) async {
    try {
      // On Web, refresh tokens are stored in HttpOnly cookies; omit refreshToken from localStorage.
      final sanitized = {
        'access_token': session.accessToken,
        'refresh_token': '',
        'expires_in': session.expiresIn,
        'user': session.user.toJson(),
      };
      web.window.localStorage.setItem(_storageKey, jsonEncode(sanitized));
    } catch (_) {}
  }

  @override
  Future<void> clearSession() async {
    try {
      web.window.localStorage.removeItem(_storageKey);
    } catch (_) {}
  }
}

SessionStorage createPlatformSessionStorage() => _WebSessionStorage();
