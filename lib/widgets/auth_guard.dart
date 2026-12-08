import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../screens/auth/choose_verification_method_screen.dart';
import '../screens/auth/login_screen.dart';
import '../screens/auth/otp_verification_screen.dart';

/// Protects private routes and redirects unauthenticated or unverified users.
class AuthGuard extends ConsumerWidget {
  final Widget child;

  const AuthGuard({super.key, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);

    switch (authState.status) {
      case AuthStatus.loading:
        return const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        );
      case AuthStatus.unauthenticated:
        return const LoginScreen();
      case AuthStatus.needsChannelSelection:
        return ChooseVerificationMethodScreen(
          identifier: authState.pendingIdentifier ?? '',
          maskedEmail: authState.maskedEmail ?? '',
          maskedPhone: authState.maskedPhone ?? '',
          preferredChannel: authState.pendingChannel,
        );
      case AuthStatus.needsVerification:
        return OtpVerificationScreen(
          identifier: authState.pendingIdentifier ?? '',
          channel: authState.pendingChannel,
          maskedDestination: authState.maskedDestination ?? '',
          initialCooldownSeconds: authState.initialCooldownSeconds,
        );
      case AuthStatus.authenticated:
        return child;
    }
  }
}
