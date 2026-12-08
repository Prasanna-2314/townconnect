import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/auth_models.dart';
import '../services/auth_service.dart';
import '../services/session_storage.dart';

enum AuthStatus {
  loading,
  unauthenticated,
  needsChannelSelection,
  needsVerification,
  authenticated,
}

class AuthState {
  final AuthStatus status;
  final AuthSession? session;
  final String? pendingIdentifier;
  final String pendingChannel;
  final String? maskedDestination;
  final String? maskedEmail;
  final String? maskedPhone;
  final int initialCooldownSeconds;

  const AuthState({
    required this.status,
    this.session,
    this.pendingIdentifier,
    this.pendingChannel = 'email',
    this.maskedDestination,
    this.maskedEmail,
    this.maskedPhone,
    this.initialCooldownSeconds = 60,
  });

  const AuthState.loading() : this(status: AuthStatus.loading);

  const AuthState.unauthenticated()
      : this(status: AuthStatus.unauthenticated);

  const AuthState.needsChannelSelection({
    required String identifier,
    required String maskedEmail,
    required String maskedPhone,
    String preferredChannel = 'email',
  }) : this(
          status: AuthStatus.needsChannelSelection,
          pendingIdentifier: identifier,
          pendingChannel: preferredChannel,
          maskedEmail: maskedEmail,
          maskedPhone: maskedPhone,
        );

  const AuthState.needsVerification({
    required String identifier,
    required String channel,
    required String maskedDestination,
    int cooldownSeconds = 60,
  }) : this(
          status: AuthStatus.needsVerification,
          pendingIdentifier: identifier,
          pendingChannel: channel,
          maskedDestination: maskedDestination,
          initialCooldownSeconds: cooldownSeconds,
        );

  const AuthState.authenticated(AuthSession session)
      : this(status: AuthStatus.authenticated, session: session);

  AuthUser? get user => session?.user;
}

class AuthNotifier extends StateNotifier<AuthState> {
  final AuthService _authService;
  final SessionStorage _storage;

  AuthNotifier({
    AuthService? authService,
    SessionStorage? storage,
    bool autoRestore = true,
  })  : _authService = authService ?? AuthService(),
        _storage = storage ?? createSessionStorage(),
        super(autoRestore
            ? const AuthState.loading()
            : const AuthState.unauthenticated()) {
    if (autoRestore) {
      restoreSession();
    }
  }

  Future<void> restoreSession() async {
    state = const AuthState.loading();
    final stored = await _storage.readSession();
    if (stored == null) {
      state = const AuthState.unauthenticated();
      return;
    }

    try {
      final user = await _authService.getMe(stored.accessToken);
      final updated = AuthSession(
        accessToken: stored.accessToken,
        refreshToken: stored.refreshToken,
        expiresIn: stored.expiresIn,
        user: user,
      );
      await _storage.writeSession(updated);
      state = AuthState.authenticated(updated);
    } on AuthApiException catch (e) {
      if (e.statusCode == 401) {
        try {
          final refreshed = await _authService.refreshSession(
            refreshToken: stored.refreshToken,
          );
          await _storage.writeSession(refreshed);
          state = AuthState.authenticated(refreshed);
          return;
        } catch (_) {
          await _storage.clearSession();
          state = const AuthState.unauthenticated();
        }
      } else {
        await _storage.clearSession();
        state = const AuthState.unauthenticated();
      }
    } catch (_) {
      await _storage.clearSession();
      state = const AuthState.unauthenticated();
    }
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
    final challenge = await _authService.signUp(
      name: name,
      email: email,
      phone: phone,
      password: password,
      confirmPassword: confirmPassword,
      channel: channel,
      role: role,
    );
    state = AuthState.needsVerification(
      identifier: challenge.identifier,
      channel: challenge.channel,
      maskedDestination: challenge.maskedDestination,
      cooldownSeconds: challenge.cooldownSeconds,
    );
    return challenge;
  }

  Future<OTPChallenge> sendVerificationOtp({
    required String identifier,
    required String channel,
  }) async {
    final challenge = await _authService.sendVerificationOtp(
      identifier: identifier,
      channel: channel,
    );
    state = AuthState.needsVerification(
      identifier: challenge.identifier,
      channel: challenge.channel,
      maskedDestination: challenge.maskedDestination,
      cooldownSeconds: challenge.cooldownSeconds,
    );
    return challenge;
  }

  Future<AuthSession> verifySignUpOtp({
    required String identifier,
    required String otp,
  }) async {
    final session = await _authService.verifySignUpOtp(
      identifier: identifier,
      otp: otp,
    );
    await _storage.writeSession(session);
    state = AuthState.authenticated(session);
    return session;
  }

  Future<OTPChallenge> resendOtp({
    required String identifier,
    String purpose = 'signup',
    String? channel,
  }) async {
    final challenge = await _authService.resendOtp(
      identifier: identifier,
      purpose: purpose,
      channel: channel,
    );
    if (purpose == 'signup') {
      state = AuthState.needsVerification(
        identifier: challenge.identifier,
        channel: challenge.channel,
        maskedDestination: challenge.maskedDestination,
        cooldownSeconds: challenge.cooldownSeconds,
      );
    }
    return challenge;
  }

  Future<AuthSession> login({
    required String identifier,
    required String password,
  }) async {
    try {
      final session = await _authService.login(
        identifier: identifier,
        password: password,
      );
      await _storage.writeSession(session);
      state = AuthState.authenticated(session);
      return session;
    } on AuthApiException catch (e) {
      if (e.isUnverified) {
        state = AuthState.needsChannelSelection(
          identifier: e.identifier ?? identifier,
          maskedEmail: e.maskedEmail ?? identifier,
          maskedPhone: e.maskedPhone ?? '',
          preferredChannel: e.preferredChannel ?? 'email',
        );
      }
      rethrow;
    }
  }

  Future<OTPChallenge> forgotPassword({
    required String identifier,
    String channel = 'email',
  }) {
    return _authService.forgotPassword(
      identifier: identifier,
      channel: channel,
    );
  }

  Future<VerifyResetOTPResult> verifyResetOtp({
    required String identifier,
    required String otp,
  }) {
    return _authService.verifyResetOtp(identifier: identifier, otp: otp);
  }

  Future<String> resetPassword({
    required String resetToken,
    required String newPassword,
    required String confirmPassword,
  }) async {
    final message = await _authService.resetPassword(
      resetToken: resetToken,
      newPassword: newPassword,
      confirmPassword: confirmPassword,
    );
    await _storage.clearSession();
    state = const AuthState.unauthenticated();
    return message;
  }

  Future<void> logout() async {
    final current = state.session;
    await _authService.logout(
      accessToken: current?.accessToken,
      refreshToken: current?.refreshToken,
    );
    await _storage.clearSession();
    state = const AuthState.unauthenticated();
  }
}

final authServiceProvider = Provider<AuthService>((ref) => AuthService());

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier(authService: ref.watch(authServiceProvider));
});
