class PasswordChecks {
  final bool hasMinLength;
  final bool hasUppercase;
  final bool hasLowercase;
  final bool hasDigit;
  final bool hasSpecialChar;

  const PasswordChecks({
    required this.hasMinLength,
    required this.hasUppercase,
    required this.hasLowercase,
    required this.hasDigit,
    required this.hasSpecialChar,
  });

  bool get isValid =>
      hasMinLength &&
      hasUppercase &&
      hasLowercase &&
      hasDigit &&
      hasSpecialChar;
}

class AuthValidators {
  static final RegExp _emailRegex =
      RegExp(r'^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$');
  static final RegExp _phoneCleanRegex = RegExp(r'[\s\-\(\)]+');
  static final RegExp _e164Regex = RegExp(r'^\+[1-9]\d{7,14}$');
  static final RegExp _indiaLocalRegex = RegExp(r'^[6-9]\d{9}$');

  static String? validateName(String? value) {
    final cleaned = (value ?? '').trim();
    if (cleaned.isEmpty) {
      return 'Full name is required.';
    }
    if (cleaned.length < 2) {
      return 'Full name must be at least 2 characters.';
    }
    return null;
  }

  static String? validateEmail(String? value) {
    final cleaned = (value ?? '').trim();
    if (cleaned.isEmpty) {
      return 'Email address is required.';
    }
    if (!_emailRegex.hasMatch(cleaned)) {
      return 'Please enter a valid email address.';
    }
    return null;
  }

  static String normalizePhone(String value) {
    var cleaned = value.trim().replaceAll(_phoneCleanRegex, '');
    if (cleaned.isEmpty) return '';
    if (cleaned.startsWith('+')) return cleaned;
    if (cleaned.startsWith('00')) return '+${cleaned.substring(2)}';
    if (cleaned.startsWith('0') && cleaned.length == 11) {
      cleaned = cleaned.substring(1);
    }
    if (cleaned.length == 10 && RegExp(r'^\d{10}$').hasMatch(cleaned)) {
      return '+91$cleaned';
    }
    if (cleaned.length == 12 &&
        cleaned.startsWith('91') &&
        RegExp(r'^\d{12}$').hasMatch(cleaned)) {
      return '+$cleaned';
    }
    return RegExp(r'^\d+$').hasMatch(cleaned) ? '+$cleaned' : cleaned;
  }

  static String? validatePhone(String? value) {
    final normalized = normalizePhone(value ?? '');
    if (normalized.isEmpty) {
      return 'Phone number is required.';
    }
    if (!_e164Regex.hasMatch(normalized)) {
      return 'Enter a valid phone number (e.g. +91 9876543210).';
    }
    if (normalized.startsWith('+91') &&
        !_indiaLocalRegex.hasMatch(normalized.substring(3))) {
      return 'Enter a valid 10-digit Indian mobile number (+91).';
    }
    return null;
  }

  static String? validateIdentifier(String? value) {
    final cleaned = (value ?? '').trim();
    if (cleaned.isEmpty) {
      return 'Please enter your email or phone number.';
    }
    if (cleaned.contains('@')) {
      return validateEmail(cleaned);
    }
    return validatePhone(cleaned);
  }

  static PasswordChecks checkPassword(String password) {
    return PasswordChecks(
      hasMinLength: password.length >= 8,
      hasUppercase: RegExp(r'[A-Z]').hasMatch(password),
      hasLowercase: RegExp(r'[a-z]').hasMatch(password),
      hasDigit: RegExp(r'\d').hasMatch(password),
      hasSpecialChar: RegExp(r'[^A-Za-z0-9]').hasMatch(password),
    );
  }

  static String? validatePassword(String? value) {
    final password = value ?? '';
    if (password.isEmpty) {
      return 'Password is required.';
    }
    final checks = checkPassword(password);
    if (!checks.hasMinLength) {
      return 'Password must be at least 8 characters long.';
    }
    if (!checks.hasUppercase) {
      return 'Include at least one uppercase letter.';
    }
    if (!checks.hasLowercase) {
      return 'Include at least one lowercase letter.';
    }
    if (!checks.hasDigit) {
      return 'Include at least one number.';
    }
    if (!checks.hasSpecialChar) {
      return 'Include at least one special character.';
    }
    return null;
  }

  static String? validateLoginPassword(String? value) {
    if ((value ?? '').isEmpty) {
      return 'Password is required.';
    }
    return null;
  }

  static String? validateConfirmPassword(String? value, String password) {
    final confirm = value ?? '';
    if (confirm.isEmpty) {
      return 'Please confirm your password.';
    }
    if (confirm != password) {
      return 'Passwords do not match.';
    }
    return null;
  }

  static String? validateOtp(String? value) {
    final cleaned = (value ?? '').trim();
    if (cleaned.isEmpty) {
      return 'Please enter the 6-digit OTP.';
    }
    if (!RegExp(r'^\d{6}$').hasMatch(cleaned)) {
      return 'OTP must be a 6-digit number.';
    }
    return null;
  }
}
