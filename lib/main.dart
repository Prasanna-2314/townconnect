import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/app_theme.dart';
import 'providers/auth_provider.dart';
import 'providers/service_flow_providers.dart';
import 'services/maps_loader.dart';
import 'screens/auth/choose_verification_method_screen.dart';
import 'screens/auth/login_screen.dart';
import 'screens/auth/otp_verification_screen.dart';
import 'screens/customer/customer_home_screen.dart';
import 'screens/worker/worker_home_screen.dart';
import 'widgets/app_update_dialog.dart';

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
      home: const AppUpdateGate(child: AuthGate()),
    );
  }
}

class AppUpdateGate extends ConsumerStatefulWidget {
  final Widget child;

  const AppUpdateGate({super.key, required this.child});

  @override
  ConsumerState<AppUpdateGate> createState() => _AppUpdateGateState();
}

class _AppUpdateGateState extends ConsumerState<AppUpdateGate> {
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkOnLaunch());
  }

  Future<void> _checkOnLaunch() async {
    if (_checked || !mounted) return;
    _checked = true;
    try {
      final service = ref.read(appUpdateServiceProvider);
      final result = await service.checkForUpdateOnLaunch();
      if (!mounted || result == null) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: !result.isMandatory,
        builder: (_) => AppUpdateDialog(checkResult: result),
      );
    } catch (_) {
      // Launch check fails gracefully when offline so normal login/usage stays unblocked.
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
