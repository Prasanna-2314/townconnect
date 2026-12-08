import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:village_connect/main.dart';
import 'package:village_connect/models/auth_models.dart';
import 'package:village_connect/models/worker_model.dart';
import 'package:village_connect/providers/auth_provider.dart';
import 'package:village_connect/screens/admin/admin_dashboard_screen.dart';
import 'package:village_connect/screens/auth/choose_verification_method_screen.dart';
import 'package:village_connect/screens/auth/forgot_password_screen.dart';
import 'package:village_connect/screens/auth/reset_password_screen.dart';
import 'package:village_connect/screens/booking/service_request_screen.dart';
import 'package:village_connect/screens/chat/chat_screen.dart';
import 'package:village_connect/screens/customer/customer_home_screen.dart';
import 'package:village_connect/screens/customer/post_requirement_screen.dart';
import 'package:village_connect/screens/maps/map_screen.dart';
import 'package:village_connect/screens/worker/worker_home_screen.dart';
import 'package:village_connect/screens/worker/worker_profile_screen.dart';
import 'package:village_connect/services/auth_service.dart';
import 'package:village_connect/services/session_storage.dart';
import 'package:village_connect/widgets/worker_card.dart';

void main() {
  setUpAll(() {
    HttpOverrides.global = _MockHttpOverrides();
  });

  tearDownAll(() {
    HttpOverrides.global = null;
  });

  void setMobileViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  ProviderScope buildApp(_FakeAuthService fakeService) {
    return ProviderScope(
      overrides: [
        authServiceProvider.overrideWithValue(fakeService),
        authProvider.overrideWith(
          (ref) => AuthNotifier(
            authService: fakeService,
            storage: _MemorySessionStorage(),
            autoRestore: false,
          ),
        ),
      ],
      child: const VillageConnectApp(),
    );
  }

  testWidgets('Unauthenticated private route redirects to LoginScreen',
      (tester) async {
    setMobileViewport(tester);
    final fakeService = _FakeAuthService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(fakeService),
          authProvider.overrideWith(
            (ref) => AuthNotifier(
              authService: fakeService,
              storage: _MemorySessionStorage(),
              autoRestore: false,
            ),
          ),
        ],
        child: const MaterialApp(home: CustomerHomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Welcome to Village Connect'), findsOneWidget);
    expect(find.text('Log In'), findsOneWidget);
  });

  testWidgets('Sign up selects channel, shows masked destination, switches method, verifies, and opens Home', (tester) async {
    setMobileViewport(tester);
    final fakeService = _FakeAuthService();

    await tester.pumpWidget(buildApp(fakeService));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Create Account'));
    await tester.tap(find.text('Create Account'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Alice Doe');
    await tester.enterText(fields.at(1), 'alice@example.com');
    await tester.enterText(fields.at(2), '9876543210');
    await tester.enterText(fields.at(3), 'Password@123');
    await tester.enterText(fields.at(4), 'Password@123');
    await tester.pump();

    await tester.ensureVisible(find.text('Verify by Mobile'));
    await tester.tap(find.text('Verify by Mobile'));
    await tester.pump();

    final submitBtn = find.widgetWithText(ElevatedButton, 'Create Account');
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(find.text('Enter 6-Digit OTP'), findsOneWidget);
    expect(find.textContaining('+91 ******3210'), findsOneWidget);
    expect(find.text('Resend OTP in 60s'), findsOneWidget);

    // Switch channel using "Didn't receive OTP? Try Email"
    await tester.ensureVisible(find.text("Didn't receive OTP? Try Email"));
    await tester.tap(find.text("Didn't receive OTP? Try Email"));
    await tester.pumpAndSettle();

    expect(find.textContaining('a***@example.com'), findsAtLeastNWidgets(1));
    expect(find.textContaining('spam or junk folder'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '123456');
    await tester.tap(find.text('Verify & Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Good morning, Alice Doe'), findsOneWidget);
  });

  testWidgets('Login handles wrong password, unverified channel selection, verified login, and logout', (tester) async {
    setMobileViewport(tester);
    final fakeService = _FakeAuthService();

    await tester.pumpWidget(buildApp(fakeService));
    await tester.pumpAndSettle();

    // Wrong password
    await tester.enterText(
        find.byType(TextFormField).at(0), 'verified@example.com');
    await tester.enterText(find.byType(TextFormField).at(1), 'Wrong@123');
    await tester.ensureVisible(find.text('Log In'));
    await tester.tap(find.text('Log In'));
    await tester.pumpAndSettle();
    expect(find.text('Incorrect password. Please try again.'), findsOneWidget);

    // Unverified user goes to ChooseVerificationMethodScreen
    await tester.enterText(
        find.byType(TextFormField).at(0), 'unverified@example.com');
    await tester.enterText(find.byType(TextFormField).at(1), 'Password@123');
    await tester.tap(find.text('Log In'));
    await tester.pumpAndSettle();

    expect(find.text('Choose Verification Method'), findsOneWidget);
    expect(find.text('u***@example.com'), findsOneWidget);
    expect(find.text('+91 ******3210'), findsOneWidget);

    await tester.tap(find.text('Verify by Mobile Number'));
    await tester.pump();
    await tester.ensureVisible(find.text('Send Verification OTP'));
    await tester.tap(find.text('Send Verification OTP'));
    await tester.pumpAndSettle();

    expect(find.text('Enter 6-Digit OTP'), findsOneWidget);
    expect(find.textContaining('+91 ******3210'), findsOneWidget);

    // Back to Login and log in as verified user (no OTP)
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.byType(TextFormField).at(0), 'verified@example.com');
    await tester.enterText(find.byType(TextFormField).at(1), 'Password@123');
    await tester.ensureVisible(find.text('Log In'));
    await tester.tap(find.text('Log In'));
    await tester.pumpAndSettle();

    expect(find.text('Good morning, Verified User'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.logout));
    await tester.pumpAndSettle();

    expect(find.text('Welcome to Village Connect'), findsOneWidget);
  });

  testWidgets('Forgot password supports channel choice and reset password flow', (tester) async {
    setMobileViewport(tester);
    final fakeService = _FakeAuthService();

    await tester.pumpWidget(buildApp(fakeService));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Forgot Password?'));
    await tester.tap(find.text('Forgot Password?'));
    await tester.pumpAndSettle();

    expect(find.text('Reset Your Password'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'verified@example.com');
    await tester.tap(find.text('Verify by Mobile'));
    await tester.pump();
    await tester.ensureVisible(find.text('Send Reset Code'));
    await tester.tap(find.text('Send Reset Code'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), '654321');
    await tester.tap(find.text('Verify Reset Code'));
    await tester.pumpAndSettle();

    expect(find.text('Create a New Password'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), 'NewPass@456');
    await tester.enterText(find.byType(TextFormField).at(1), 'NewPass@456');
    await tester.ensureVisible(find.text('Update Password'));
    await tester.tap(find.text('Update Password'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome to Village Connect'), findsOneWidget);
  });

  testWidgets('All screens render without overflow on mobile viewport',
      (tester) async {
    setMobileViewport(tester);
    final fakeService = _FakeAuthService();
    final authedNotifier = _PreAuthedNotifier(fakeService);
    final worker = dummyWorkers.first;

    final screens = <Widget>[
      const CustomerHomeScreen(),
      const WorkerHomeScreen(),
      const ChooseVerificationMethodScreen(
        identifier: 'sarah@example.com',
        maskedEmail: 's***@example.com',
        maskedPhone: '+91 ******3210',
      ),
      const ForgotPasswordScreen(),
      const ResetPasswordScreen(resetToken: 'reset-token-demo'),
      const PostRequirementScreen(),
      ServiceRequestScreen(worker: worker),
      WorkerProfileScreen(worker: worker),
      ChatScreen(workerName: worker.name),
      const MapScreen(),
      const AdminDashboardScreen(),
      Scaffold(body: WorkerCard(worker: worker, onTap: () {})),
    ];

    for (final screen in screens) {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(fakeService),
            authProvider.overrideWith((ref) => authedNotifier),
          ],
          child: MaterialApp(home: screen),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}

class _PreAuthedNotifier extends AuthNotifier {
  _PreAuthedNotifier(_FakeAuthService service)
      : super(
            authService: service,
            storage: _MemorySessionStorage(),
            autoRestore: false) {
    state = const AuthState.authenticated(
      AuthSession(
        accessToken: 'access',
        refreshToken: 'refresh',
        expiresIn: 900,
        user: AuthUser(
          id: 1,
          name: 'Sarah',
          email: 'sarah@example.com',
          phone: '+919876543210',
          role: 'Customer',
          isVerified: true,
        ),
      ),
    );
  }
}

class _MemorySessionStorage implements SessionStorage {
  AuthSession? _session;

  @override
  Future<void> clearSession() async => _session = null;

  @override
  Future<AuthSession?> readSession() async => _session;

  @override
  Future<void> writeSession(AuthSession session) async => _session = session;
}

class _FakeAuthService extends AuthService {
  _FakeAuthService() : super(baseUrl: 'http://127.0.0.1:8000');

  String _pendingName = 'Alice Doe';
  String _pendingRole = 'Customer';

  String _mask(String identifier, String channel) {
    if (channel == 'sms') return '+91 ******3210';
    final local = identifier.contains('@') ? identifier.split('@').first : 'u';
    final domain = identifier.contains('@') ? identifier.split('@').last : 'example.com';
    return '${local[0]}***@$domain';
  }

  @override
  Future<OTPChallenge> signUp({
    required String name,
    required String email,
    required String phone,
    required String password,
    required String confirmPassword,
    String channel = 'email',
    String role = 'Customer',
  }) async {
    _pendingName = name.trim();
    _pendingRole = role;
    final cleanEmail = email.trim().toLowerCase();
    final masked = _mask(cleanEmail, channel);
    return OTPChallenge(
      message: 'OTP sent to $masked',
      identifier: cleanEmail,
      channel: channel,
      maskedDestination: masked,
      purpose: 'signup',
      cooldownSeconds: 60,
      expiresInSeconds: 300,
    );
  }

  @override
  Future<OTPChallenge> sendVerificationOtp({
    required String identifier,
    required String channel,
  }) async {
    final masked = _mask(identifier, channel);
    return OTPChallenge(
      message: 'OTP sent to $masked',
      identifier: identifier,
      channel: channel,
      maskedDestination: masked,
      purpose: 'signup',
      cooldownSeconds: 60,
      expiresInSeconds: 300,
    );
  }

  @override
  Future<OTPChallenge> resendOtp({
    required String identifier,
    String purpose = 'signup',
    String? channel,
  }) async {
    final targetChannel = channel ?? 'email';
    final masked = _mask(identifier, targetChannel);
    return OTPChallenge(
      message: 'OTP sent to $masked',
      identifier: identifier,
      channel: targetChannel,
      maskedDestination: masked,
      purpose: purpose,
      cooldownSeconds: 60,
      expiresInSeconds: 300,
    );
  }

  @override
  Future<AuthSession> verifySignUpOtp({
    required String identifier,
    required String otp,
  }) async {
    if (otp != '123456') {
      throw const AuthApiException(statusCode: 400, message: 'Invalid OTP');
    }
    return AuthSession(
      accessToken: 'fake-access',
      refreshToken: 'fake-refresh',
      expiresIn: 900,
      user: AuthUser(
        id: 1,
        name: _pendingName,
        email: identifier,
        phone: '+919876543210',
        role: _pendingRole,
        isVerified: true,
      ),
    );
  }

  @override
  Future<AuthSession> login({
    required String identifier,
    required String password,
    String? deviceInfo,
  }) async {
    if (identifier == 'unverified@example.com') {
      throw const AuthApiException(
        statusCode: 403,
        message: 'Account not verified.',
        code: 'UNVERIFIED_ACCOUNT',
        identifier: 'unverified@example.com',
        maskedEmail: 'u***@example.com',
        maskedPhone: '+91 ******3210',
        preferredChannel: 'email',
      );
    }
    if (identifier != 'verified@example.com') {
      throw const AuthApiException(
        statusCode: 404,
        message: 'Account not found. Please create an account first.',
      );
    }
    if (password != 'Password@123') {
      throw const AuthApiException(
        statusCode: 401,
        message: 'Incorrect password. Please try again.',
      );
    }
    return const AuthSession(
      accessToken: 'fake-access',
      refreshToken: 'fake-refresh',
      expiresIn: 900,
      user: AuthUser(
        id: 2,
        name: 'Verified User',
        email: 'verified@example.com',
        phone: '+919876543210',
        role: 'Customer',
        isVerified: true,
      ),
    );
  }

  @override
  Future<OTPChallenge> forgotPassword({
    required String identifier,
    String channel = 'email',
  }) async {
    final masked = _mask(identifier, channel);
    return OTPChallenge(
      message: 'OTP sent to $masked',
      identifier: identifier,
      channel: channel,
      maskedDestination: masked,
      purpose: 'reset',
      cooldownSeconds: 60,
      expiresInSeconds: 900,
    );
  }

  @override
  Future<VerifyResetOTPResult> verifyResetOtp({
    required String identifier,
    required String otp,
  }) async {
    if (otp != '654321') {
      throw const AuthApiException(statusCode: 400, message: 'Invalid OTP');
    }
    return const VerifyResetOTPResult(
      message: 'Verified.',
      resetToken: 'valid-reset-token-12345',
      expiresInSeconds: 900,
    );
  }

  @override
  Future<String> resetPassword({
    required String resetToken,
    required String newPassword,
    required String confirmPassword,
  }) async {
    return 'Password reset successful. Please log in with your new password.';
  }

  @override
  Future<void> logout({String? accessToken, String? refreshToken}) async {}
}

// Minimal 1x1 transparent PNG so NetworkImage succeeds in headless widget tests.
const List<int> _transparentImage = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

class _MockHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _MockHttpClient();
}

class _MockHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _MockHttpClientRequest();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHttpClientRequest implements HttpClientRequest {
  @override
  final HttpHeaders headers = _MockHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _MockHttpClientResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHttpHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MockHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => _transparentImage.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable(<List<int>>[_transparentImage])
        .listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
