import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/app_theme.dart';
import 'providers/auth_provider.dart';
import 'services/maps_loader.dart';
import 'screens/auth/choose_verification_method_screen.dart';
import 'screens/auth/login_screen.dart';
import 'screens/auth/otp_verification_screen.dart';
import 'screens/customer/customer_home_screen.dart';
import 'screens/worker/worker_home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ensureGoogleMapsLoaded();
  runApp(const ProviderScope(child: VillageConnectApp()));
}

class VillageConnectApp extends StatelessWidget {
  const VillageConnectApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VillageConnect',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: const AuthGate(),
    );
  }
}

class AuthGate extends ConsumerWidget {
  const AuthGate({super.key});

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
        if (authState.user?.role == 'Worker') {
          return const WorkerHomeScreen();
        }
        return const CustomerHomeScreen();
    }
  }
}
