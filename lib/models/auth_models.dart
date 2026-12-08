class AuthUser {
  final int id;
  final String name;
  final String email;
  final String phone;
  final String role;
  final bool isVerified;
  final String preferredVerificationChannel;

  const AuthUser({
    required this.id,
    required this.name,
    required this.email,
    required this.phone,
    required this.role,
    required this.isVerified,
    this.preferredVerificationChannel = 'email',
  });

  factory AuthUser.fromJson(Map<String, dynamic> json) {
    return AuthUser(
      id: (json['id'] as num).toInt(),
      name: json['name'] as String? ?? '',
      email: json['email'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      role: json['role'] as String? ?? 'Customer',
      isVerified: json['is_verified'] as bool? ?? false,
      preferredVerificationChannel:
          json['preferred_verification_channel'] as String? ?? 'email',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'phone': phone,
        'role': role,
        'is_verified': isVerified,
        'preferred_verification_channel': preferredVerificationChannel,
      };
}

class AuthSession {
  final String accessToken;
  final String refreshToken;
  final int expiresIn;
  final AuthUser user;

  const AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
    required this.user,
  });

  factory AuthSession.fromJson(Map<String, dynamic> json) {
    return AuthSession(
      accessToken: json['access_token'] as String? ?? '',
      refreshToken: json['refresh_token'] as String? ?? '',
      expiresIn: (json['expires_in'] as num?)?.toInt() ?? 900,
      user: AuthUser.fromJson(json['user'] as Map<String, dynamic>),
    );
  }

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_in': expiresIn,
        'user': user.toJson(),
      };
}

class OTPChallenge {
  final String message;
  final String identifier;
  final String channel;
  final String maskedDestination;
  final String purpose;
  final int cooldownSeconds;
  final int expiresInSeconds;
  final bool fallbackUsed;

  const OTPChallenge({
    required this.message,
    required this.identifier,
    required this.channel,
    required this.maskedDestination,
    required this.purpose,
    required this.cooldownSeconds,
    required this.expiresInSeconds,
    this.fallbackUsed = false,
  });

  factory OTPChallenge.fromJson(Map<String, dynamic> json) {
    return OTPChallenge(
      message: json['message'] as String? ?? '',
      identifier: json['identifier'] as String? ?? '',
      channel: json['channel'] as String? ?? 'email',
      maskedDestination: json['masked_destination'] as String? ?? '',
      purpose: json['purpose'] as String? ?? 'signup',
      cooldownSeconds: (json['cooldown_seconds'] as num?)?.toInt() ?? 60,
      expiresInSeconds: (json['expires_in_seconds'] as num?)?.toInt() ?? 300,
      fallbackUsed: json['fallback_used'] as bool? ?? false,
    );
  }
}

class VerifyResetOTPResult {
  final String message;
  final String resetToken;
  final int expiresInSeconds;

  const VerifyResetOTPResult({
    required this.message,
    required this.resetToken,
    required this.expiresInSeconds,
  });

  factory VerifyResetOTPResult.fromJson(Map<String, dynamic> json) {
    return VerifyResetOTPResult(
      message: json['message'] as String? ?? '',
      resetToken: json['reset_token'] as String? ?? '',
      expiresInSeconds: (json['expires_in_seconds'] as num?)?.toInt() ?? 900,
    );
  }
}

class AuthApiException implements Exception {
  final int statusCode;
  final String message;
  final String? code;
  final String? identifier;
  final String? maskedEmail;
  final String? maskedPhone;
  final String? preferredChannel;
  final int? cooldownSeconds;
  final int? retryAfterSeconds;

  const AuthApiException({
    required this.statusCode,
    required this.message,
    this.code,
    this.identifier,
    this.maskedEmail,
    this.maskedPhone,
    this.preferredChannel,
    this.cooldownSeconds,
    this.retryAfterSeconds,
  });

  bool get isUnverified => code == 'UNVERIFIED_ACCOUNT';

  @override
  String toString() => message;
}
