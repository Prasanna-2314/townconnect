import '../models/auth_models.dart';
import 'session_storage_io.dart'
    if (dart.library.js_interop) 'session_storage_web.dart' as impl;

abstract class SessionStorage {
  Future<AuthSession?> readSession();
  Future<void> writeSession(AuthSession session);
  Future<void> clearSession();
}

SessionStorage createSessionStorage() => impl.createPlatformSessionStorage();
