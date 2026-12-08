import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/auth_models.dart';
import 'session_storage.dart';

class _IoSessionStorage implements SessionStorage {
  AuthSession? _memoryFallback;

  Future<File?> _sessionFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}${Platform.pathSeparator}vc_session.json');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<AuthSession?> readSession() async {
    if (_memoryFallback != null) return _memoryFallback;
    try {
      final file = await _sessionFile();
      if (file == null || !await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      return AuthSession.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeSession(AuthSession session) async {
    _memoryFallback = session;
    try {
      final file = await _sessionFile();
      if (file != null) {
        await file.writeAsString(jsonEncode(session.toJson()), flush: true);
      }
    } catch (_) {
      // Keep in-memory session if disk storage is unavailable (e.g., widget tests).
    }
  }

  @override
  Future<void> clearSession() async {
    _memoryFallback = null;
    try {
      final file = await _sessionFile();
      if (file != null && await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}

SessionStorage createPlatformSessionStorage() => _IoSessionStorage();
