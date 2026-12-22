import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:village_connect/main.dart';
import 'package:village_connect/models/app_version_model.dart';
import 'package:village_connect/models/auth_models.dart';
import 'package:village_connect/models/booking_model.dart';
import 'package:village_connect/models/chat_models.dart';
import 'package:village_connect/models/payment_models.dart';
import 'package:village_connect/models/worker_model.dart';
import 'package:village_connect/models/worker_profile_model.dart';
import 'package:village_connect/providers/auth_provider.dart';
import 'package:village_connect/providers/chat_providers.dart';
import 'package:village_connect/providers/service_flow_providers.dart';
import 'package:village_connect/screens/admin/admin_dashboard_screen.dart';
import 'package:village_connect/screens/auth/choose_verification_method_screen.dart';
import 'package:village_connect/screens/auth/forgot_password_screen.dart';
import 'package:village_connect/screens/auth/reset_password_screen.dart';
import 'package:village_connect/screens/booking/service_request_screen.dart';
import 'package:village_connect/screens/chat/chat_screen.dart';
import 'package:village_connect/screens/customer/customer_home_screen.dart';
import 'package:village_connect/screens/customer/notifications_screen.dart';
import 'package:village_connect/screens/customer/post_requirement_screen.dart';
import 'package:village_connect/screens/maps/map_screen.dart';
import 'package:village_connect/screens/worker/edit_work_profile_screen.dart';
import 'package:village_connect/screens/worker/payout_details_screen.dart';
import 'package:village_connect/screens/worker/worker_home_screen.dart';
import 'package:village_connect/screens/worker/worker_profile_screen.dart';
import 'package:village_connect/services/api_client.dart';
import 'package:village_connect/services/app_update_downloader.dart';
import 'package:village_connect/services/app_update_service.dart';
import 'package:village_connect/services/auth_service.dart';
import 'package:village_connect/services/booking_service.dart';
import 'package:village_connect/services/chat_service.dart';
import 'package:village_connect/services/google_maps_api_service.dart';
import 'package:village_connect/services/payment_service.dart';
import 'package:village_connect/services/session_storage.dart';
import 'package:village_connect/services/worker_service.dart';
import 'package:village_connect/widgets/app_map.dart';
import 'package:village_connect/widgets/app_update_dialog.dart';
import 'package:village_connect/widgets/worker_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    HttpOverrides.global = _MockHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/geolocator'),
      (MethodCall call) async {
        switch (call.method) {
          case 'isLocationServiceEnabled':
            return false;
          case 'checkPermission':
          case 'requestPermission':
            return 0;
          default:
            return null;
        }
      },
    );
  });

  tearDownAll(() {
    HttpOverrides.global = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/geolocator'),
      null,
    );
  });

  void setMobileViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  ProviderScope buildApp(_FakeAuthService fakeService) {
    final fakeWorkerService = _FakeWorkerService();
    final fakeBookingService = _FakeBookingService();
    final fakeChatService = _FakeChatService();
    return ProviderScope(
      overrides: [
        authServiceProvider.overrideWithValue(fakeService),
        workerServiceProvider.overrideWithValue(fakeWorkerService),
        bookingServiceProvider.overrideWithValue(fakeBookingService),
        chatServiceProvider.overrideWithValue(fakeChatService),
        paymentServiceProvider.overrideWithValue(_FakePaymentService()),
        appUpdateServiceProvider.overrideWithValue(_FakeAppUpdateService()),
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
    await tester.pumpWidget(const SizedBox.shrink());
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

  testWidgets('Customer home tabs, categories, profile, and explore work',
      (tester) async {
    setMobileViewport(tester);
    final fakeService = _FakeAuthService();
    final authedNotifier = _PreAuthedNotifier(fakeService);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(fakeService),
          workerServiceProvider.overrideWithValue(_FakeWorkerService()),
          bookingServiceProvider.overrideWithValue(_FakeBookingService()),
          chatServiceProvider.overrideWithValue(_FakeChatService()),
          paymentServiceProvider.overrideWithValue(_FakePaymentService()),
          authProvider.overrideWith((ref) => authedNotifier),
        ],
        child: const MaterialApp(home: CustomerHomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    Finder navTab(String label) => find.descendant(
          of: find.byType(BottomNavigationBar),
          matching: find.text(label),
        );

    // Tap Explore bottom nav tab
    await tester.tap(navTab('Explore'));
    await tester.pumpAndSettle();
    expect(find.text('Explore Workers'), findsOneWidget);

    // Tap Bookings bottom nav tab
    await tester.tap(navTab('Bookings'));
    await tester.pumpAndSettle();
    expect(find.text('My Bookings'), findsOneWidget);

    // Tap Messages bottom nav tab
    await tester.tap(navTab('Messages'));
    await tester.pumpAndSettle();
    expect(find.text('No messages yet'), findsOneWidget);

    // Tap Profile bottom nav tab
    await tester.tap(navTab('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('My Profile'), findsOneWidget);

    // Return Home and tap Plumbing category -> opens filtered Explore
    await tester.tap(navTab('Home'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Plumbing'));
    await tester.tap(find.text('Plumbing'));
    await tester.pumpAndSettle();
    expect(find.text('Explore Workers'), findsOneWidget);
    expect(find.text('Ramesh Kumar'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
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
      const EditWorkProfileScreen(),
      const PayoutDetailsScreen(),
      const NotificationsScreen(),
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
      ChatScreen(conversationId: 1, otherUserName: worker.name),
      const MapScreen(),
      const AdminDashboardScreen(),
      Scaffold(body: WorkerCard(worker: worker, onTap: () {})),
    ];

    for (final screen in screens) {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(fakeService),
            workerServiceProvider.overrideWithValue(_FakeWorkerService()),
            bookingServiceProvider.overrideWithValue(_FakeBookingService()),
            chatServiceProvider.overrideWithValue(_FakeChatService()),
            paymentServiceProvider.overrideWithValue(_FakePaymentService()),
            appUpdateServiceProvider.overrideWithValue(_FakeAppUpdateService()),
            authProvider.overrideWith((ref) => authedNotifier),
          ],
          child: MaterialApp(home: screen),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Bottom navigation tabs switch to the right page on Customer and Worker homes',
      (tester) async {
    setMobileViewport(tester);
    final fakeService = _FakeAuthService();

    // 1. Customer bottom tabs
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(fakeService),
          workerServiceProvider.overrideWithValue(_FakeWorkerService()),
          bookingServiceProvider.overrideWithValue(_FakeBookingService()),
          chatServiceProvider.overrideWithValue(_FakeChatService()),
          paymentServiceProvider.overrideWithValue(_FakePaymentService()),
          authProvider.overrideWith((ref) => _PreAuthedNotifier(fakeService)),
        ],
        child: const MaterialApp(home: CustomerHomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    Finder customerTab(String label) => find.descendant(
          of: find.byType(BottomNavigationBar),
          matching: find.text(label),
        );

    expect(find.text('Active Requests'), findsOneWidget);

    await tester.tap(customerTab('Explore'));
    await tester.pumpAndSettle();
    expect(find.text('Explore Workers'), findsOneWidget);

    await tester.tap(customerTab('Bookings'));
    await tester.pumpAndSettle();
    expect(find.text('My Bookings'), findsOneWidget);

    await tester.tap(customerTab('Messages'));
    await tester.pumpAndSettle();
    expect(find.text('No messages yet'), findsOneWidget);

    await tester.tap(customerTab('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('My Profile'), findsOneWidget);

    // 2. Worker bottom tabs
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(fakeService),
          workerServiceProvider.overrideWithValue(_FakeWorkerService()),
          bookingServiceProvider.overrideWithValue(_FakeBookingService()),
          chatServiceProvider.overrideWithValue(_FakeChatService()),
          paymentServiceProvider.overrideWithValue(_FakePaymentService()),
          authProvider.overrideWith(
            (ref) => _PreAuthedNotifier(fakeService, role: 'Worker'),
          ),
        ],
        child: const MaterialApp(home: WorkerHomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    Finder workerTab(String label) => find.descendant(
          of: find.byType(BottomNavigationBar),
          matching: find.text(label),
        );

    expect(find.text('Worker Dashboard'), findsOneWidget);

    await tester.tap(workerTab('Jobs'));
    await tester.pumpAndSettle();
    expect(find.text('Job Requests'), findsOneWidget);

    await tester.tap(workerTab('Earnings'));
    await tester.pumpAndSettle();
    expect(find.text('Total Earned (Net Payout)'), findsOneWidget);

    await tester.tap(workerTab('Messages'));
    await tester.pumpAndSettle();
    expect(find.text('No conversations yet'), findsOneWidget);

    await tester.tap(workerTab('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('My Work Profile'), findsAtLeastNWidgets(1));
    expect(find.text('Customers can see this number'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Worker profile shows phone actions and booking screen requires consent',
      (tester) async {
    setMobileViewport(tester);
    final fakeService = _FakeAuthService();
    const worker = WorkerModel(
      id: '7',
      userId: 42,
      name: 'Ramesh Plumber',
      profession: 'Plumber',
      rating: 4.9,
      completedJobs: 15,
      distance: 1.5,
      startingPrice: 300,
      isAvailable: true,
      imageUrl: '',
      latitude: 12.9716,
      longitude: 77.5946,
      phone: '+919876543210',
      isSample: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(fakeService),
          workerServiceProvider.overrideWithValue(_FakeWorkerService()),
          bookingServiceProvider.overrideWithValue(_FakeBookingService()),
          chatServiceProvider.overrideWithValue(_FakeChatService()),
          googleMapsApiServiceProvider.overrideWithValue(_FakeGoogleMapsApiService()),
          authProvider.overrideWith((ref) => _PreAuthedNotifier(fakeService)),
        ],
        child: const MaterialApp(home: WorkerProfileScreen(worker: worker)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('+919876543210'), findsOneWidget);
    expect(find.byIcon(Icons.copy_outlined), findsOneWidget);
    expect(find.byIcon(Icons.call), findsOneWidget);

    await tester.tap(find.text('Request Service'));
    await tester.pumpAndSettle();

    expect(
      find.text('Work Location (Fixed Job Site)'),
      findsOneWidget,
    );
    expect(
      find.text('Your phone number and location will be shared with this worker'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextFormField).at(0), '12 MG Road, Bangalore');
    await tester.enterText(find.byType(TextFormField).at(1), 'Near blue gate');
    await tester.enterText(find.byType(TextFormField).at(2), 'Sink leaking');
    await tester.pump(const Duration(seconds: 1));
    await tester.ensureVisible(find.text('Confirm Booking Request'));
    await tester.tap(find.text('Confirm Booking Request'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('tick the consent box'),
      findsOneWidget,
    );

    // Clear address so coordinates reset and confirm validation blocks without location
    await tester.enterText(find.byType(TextFormField).at(0), '');
    await tester.pump();
    await tester.enterText(find.byType(TextFormField).at(0), 'Unknown Place');
    await tester.ensureVisible(find.text('Confirm Booking Request'));
    await tester.tap(find.text('Confirm Booking Request'));
    await tester.pumpAndSettle();
    expect(find.text('Please confirm the work location'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'Worker job card & details enforce work-location + phone privacy across pending, active, completed and missing Maps key',
      (tester) async {
    expect(canShowCustomerPhone('Requested'), isFalse);
    expect(canShowCustomerPhone('Accepted'), isTrue);
    expect(canShowCustomerPhone('OnTheWay'), isTrue);
    expect(canShowCustomerPhone('Arrived'), isTrue);
    expect(canShowCustomerPhone('Completed'), isFalse);
    expect(canShowCustomerPhone('Cancelled'), isFalse);
    expect(canShowCustomerPhone('Rejected'), isFalse);

    expect(canShowExactWorkLocation('Requested'), isFalse);
    expect(canShowExactWorkLocation('Accepted'), isTrue);
    expect(canShowExactWorkLocation('OnTheWay'), isTrue);
    expect(canShowExactWorkLocation('Arrived'), isTrue);
    expect(canShowExactWorkLocation('Completed'), isFalse);

    expect(formatDistanceKm(0.06), isNot('0.0 km'));
    expect(formatDistanceKm(263.1), '263.1 km');

    final zeroCoordJob = BookingModel(
      id: 1,
      customerId: 2,
      workerProfileId: 1,
      customerName: 'Test',
      workerName: 'Worker',
      workerProfession: 'Plumber',
      workerRating: 5.0,
      serviceType: 'Plumber',
      description: 'Test',
      preferredDate: 'Today',
      preferredTime: '10:00 AM',
      status: 'Accepted',
      workLat: 0.0,
      workLng: 0.0,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    expect(getJobDestination(zeroCoordJob), isNull);

    setMobileViewport(tester);
    final fakeAuth = _FakeAuthService();
    final fakeWorkers = _FakeWorkerService(
      initialProfile: const WorkerProfileModel(
        id: 1,
        userId: 1,
        workerName: 'Sarah',
        workerPhone: '+919876543210',
        profession: 'Painter',
        bio: 'Interior & exterior',
        skills: 'Painting',
        experienceYears: 4,
        serviceArea: 'Mangalore',
        serviceRadiusKm: 15,
        languages: 'English',
        rating: 4.9,
        completedJobs: 10,
        startingPrice: 400,
        isAvailable: true,
        locationLat: 12.9716,
        locationLng: 77.5946,
        kycStatus: 'activated',
      ),
    );
    final statefulBookings = _StatefulBookingService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(fakeAuth),
          workerServiceProvider.overrideWithValue(fakeWorkers),
          bookingServiceProvider.overrideWithValue(statefulBookings),
          chatServiceProvider.overrideWithValue(_FakeChatService()),
          paymentServiceProvider.overrideWithValue(_FakePaymentService()),
          googleMapsApiServiceProvider.overrideWithValue(_FakeGoogleMapsApiService()),
          authProvider.overrideWith(
            (ref) => _PreAuthedNotifier(fakeAuth, role: 'Worker'),
          ),
        ],
        child: const MaterialApp(home: WorkerHomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Navigate to Jobs tab
    await tester.tap(
      find.descendant(
        of: find.byType(BottomNavigationBar),
        matching: find.text('Jobs'),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Requested state: phone, copy, call, exact address, landmark hidden; approx locality & distance visible; no Maps key error box
    expect(find.text('+917676426530'), findsNothing);
    expect(find.text('12 Main Rd, Parangipete, Manglore'), findsNothing);
    expect(find.textContaining('Blue gate'), findsNothing);
    expect(find.byIcon(Icons.copy_outlined), findsNothing);
    expect(find.byIcon(Icons.call), findsNothing);
    expect(find.text('Call customer'), findsNothing);
    expect(find.text('Open in Google Maps'), findsNothing);
    expect(find.text('Area: Manglore'), findsOneWidget);
    expect(find.textContaining('Approximate distance:'), findsOneWidget);
    expect(
      find.text('Phone number is shown after you accept the job'),
      findsOneWidget,
    );
    expect(find.text('Google Maps key not configured'), findsNothing);
    expect(find.textContaining('--dart-define'), findsNothing);
    expect(find.byTooltip('Chat'), findsOneWidget);

    // 2. Accept -> Accepted state: exact work address, landmark, distance, navigation, live-sharing banner, phone & call/copy actions visible immediately
    expect(find.text('Requested'), findsOneWidget);
    await tester.ensureVisible(find.text('Accept'));
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();

    expect(find.text('Accepted'), findsOneWidget);
    expect(find.text('12 Main Rd, Parangipete, Manglore'), findsOneWidget);
    expect(find.textContaining('Blue gate'), findsOneWidget);
    expect(find.text('Open in Google Maps'), findsOneWidget);
    expect(
      find.text(
          'Your live location is shared with the customer until the job is completed'),
      findsOneWidget,
    );
    expect(find.text('+917676426530'), findsOneWidget);
    expect(find.byIcon(Icons.copy_outlined), findsOneWidget);
    expect(find.byIcon(Icons.call), findsAtLeastNWidgets(1));
    expect(find.text('Call customer'), findsOneWidget);
    expect(
      find.text('Phone number is shown after you accept the job'),
      findsNothing,
    );

    // 3. Start trip -> OnTheWay -> I've arrived -> Arrived: exact location, sharing notice & phone stay visible
    await Scrollable.ensureVisible(
      tester.element(find.text('Start trip')),
      alignment: 0.3,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start trip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('On the way'), findsOneWidget);
    expect(find.text('+917676426530'), findsOneWidget);
    expect(find.text('Call customer'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await Scrollable.ensureVisible(
      tester.element(find.text("I've arrived")),
      alignment: 0.3,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text("I've arrived"));
    await tester.pumpAndSettle();
    expect(find.text('Arrived'), findsOneWidget);
    expect(find.text('12 Main Rd, Parangipete, Manglore'), findsOneWidget);
    expect(find.text('+917676426530'), findsOneWidget);
    expect(find.text('Call customer'), findsOneWidget);

    // 4. Mark complete -> Completed: phone, copy, call, exact address, landmark, live-sharing notice & directions disappear immediately
    await Scrollable.ensureVisible(
      tester.element(find.text('Mark complete')),
      alignment: 0.3,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark complete'));
    await tester.pumpAndSettle();

    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('+917676426530'), findsNothing);
    expect(find.text('12 Main Rd, Parangipete, Manglore'), findsNothing);
    expect(find.textContaining('Blue gate'), findsNothing);
    expect(find.text('Open in Google Maps'), findsNothing);
    expect(
      find.text(
          'Your live location is shared with the customer until the job is completed'),
      findsNothing,
    );
    expect(find.byIcon(Icons.copy_outlined), findsNothing);
    expect(find.byIcon(Icons.call), findsNothing);
    expect(find.text('Call customer'), findsNothing);
    expect(
      find.text('Customer phone & location hidden for closed requests.'),
      findsOneWidget,
    );
    expect(find.byTooltip('Chat'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'Worker unverified KYC blocks Accept until PayoutDetails submitted, and Earnings tab renders held/released stats',
      (tester) async {
    setMobileViewport(tester);
    final fakeAuth = _FakeAuthService();
    final fakeWorkers = _FakeWorkerService(
      initialProfile: const WorkerProfileModel(
        id: 1,
        userId: 1,
        workerName: 'Sarah',
        workerPhone: '+919876543210',
        profession: 'Plumber',
        bio: 'Quick repairs',
        skills: 'Pipe fitting',
        experienceYears: 4,
        serviceArea: 'Mangalore',
        serviceRadiusKm: 15,
        languages: 'English',
        rating: 4.9,
        completedJobs: 3,
        startingPrice: 500,
        isAvailable: true,
        kycStatus: 'not_submitted',
      ),
    );
    final statefulBookings = _StatefulBookingService();
    final fakePayments = _FakePaymentService(workerService: fakeWorkers);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(fakeAuth),
          workerServiceProvider.overrideWithValue(fakeWorkers),
          bookingServiceProvider.overrideWithValue(statefulBookings),
          chatServiceProvider.overrideWithValue(_FakeChatService()),
          paymentServiceProvider.overrideWithValue(fakePayments),
          googleMapsApiServiceProvider
              .overrideWithValue(_FakeGoogleMapsApiService()),
          authProvider.overrideWith(
            (ref) => _PreAuthedNotifier(fakeAuth, role: 'Worker'),
          ),
        ],
        child: const MaterialApp(home: WorkerHomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Payout KYC Required (not_submitted)'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(BottomNavigationBar),
        matching: find.text('Jobs'),
      ),
    );
    await tester.pumpAndSettle();

    // Scroll down Jobs tab and tap Accept -> redirects to PayoutDetailsScreen and keeps status Requested
    await tester.drag(
      find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
      const Offset(0, -350),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Accept').first);
    await tester.tap(find.text('Accept').first);
    await tester.pumpAndSettle();

    expect(statefulBookings._status, 'Requested');
    expect(find.text('Payout Details'), findsOneWidget);
    expect(
      find.textContaining('Activate your payout details before accepting jobs'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(3), 'ABCDE1234F');
    await tester.ensureVisible(fields.at(4));
    await tester.enterText(fields.at(4), '123456789012');
    await tester.ensureVisible(fields.at(5));
    await tester.enterText(fields.at(5), 'HDFC0001234');
    await tester.ensureVisible(find.text('Save & Verify Payout Account'));
    await tester.tap(find.text('Save & Verify Payout Account'));
    await tester.pumpAndSettle();

    expect(fakePayments.lastSubmittedInput?.pan, 'ABCDE1234F');
    expect(find.text('Payout KYC Required (not_submitted)'), findsNothing);

    // Switch to Earnings tab and verify held / released / transactions
    await tester.tap(
      find.descendant(
        of: find.byType(BottomNavigationBar),
        matching: find.text('Earnings'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Total Earned (Net Payout)'), findsOneWidget);
    expect(find.text('₹540.00'), findsOneWidget);
    expect(find.text('Pending (Held)'), findsAtLeastNWidgets(1));
    expect(find.text('₹270.00'), findsAtLeastNWidgets(1));
    expect(find.text('Released'), findsAtLeastNWidgets(1));
    expect(find.textContaining('Plumber (#99)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'Customer Bookings tab shows Pay Now, Confirm & Release Payout, and Raise Dispute actions',
      (tester) async {
    setMobileViewport(tester);
    final fakeAuth = _FakeAuthService();
    final statefulBookings = _StatefulBookingService().._status = 'Completed';
    final fakePayments = _FakePaymentService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(fakeAuth),
          workerServiceProvider.overrideWithValue(_FakeWorkerService()),
          bookingServiceProvider.overrideWithValue(statefulBookings),
          chatServiceProvider.overrideWithValue(_FakeChatService()),
          paymentServiceProvider.overrideWithValue(fakePayments),
          authProvider.overrideWith((ref) => _PreAuthedNotifier(fakeAuth)),
        ],
        child: const MaterialApp(home: CustomerHomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(BottomNavigationBar),
        matching: find.text('Bookings'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Payment: Pending (Held) • ₹600'), findsOneWidget);
    expect(find.text('Confirm Release'), findsOneWidget);
    expect(find.text('Raise Dispute'), findsOneWidget);

    await tester.ensureVisible(find.text('Confirm Release'));
    await tester.tap(find.text('Confirm Release'));
    await tester.pumpAndSettle();

    expect(fakePayments.confirmedBookingId, 99);
    expect(find.text('Payment: Released • ₹600'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'App launch shows optional Update available dialog when newer version exists',
      (tester) async {
    expect(
      evaluateUpdateRequirement(
        '1.0.0',
        const AppVersionInfo(
          latestVersion: '1.0.0',
          minRequiredVersion: '1.0.0',
          apkUrl: '',
          releaseNotes: '',
        ),
      ),
      UpdateRequirement.none,
    );
    expect(
      evaluateUpdateRequirement(
        '1.0.0',
        const AppVersionInfo(
          latestVersion: '1.2.0',
          minRequiredVersion: '1.0.0',
          apkUrl: 'https://example.com/v1.2.0.apk',
          releaseNotes: 'Bug fixes',
        ),
      ),
      UpdateRequirement.optional,
    );
    expect(
      evaluateUpdateRequirement(
        '1.0.0',
        const AppVersionInfo(
          latestVersion: '1.2.0',
          minRequiredVersion: '1.1.0',
          apkUrl: 'https://example.com/v1.2.0.apk',
          releaseNotes: 'Security fix',
        ),
      ),
      UpdateRequirement.mandatory,
    );

    setMobileViewport(tester);
    final fakeAuth = _FakeAuthService();
    final fakeUpdater = _FakeAppUpdateService(
      installedVersion: '1.0.0',
      remoteInfo: const AppVersionInfo(
        latestVersion: '1.2.0',
        minRequiredVersion: '1.0.0',
        apkUrl: 'https://example.com/app-v1.2.0.apk',
        releaseNotes: '- Faster booking & route fixes',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(fakeAuth),
          appUpdateServiceProvider.overrideWithValue(fakeUpdater),
          authProvider.overrideWith(
            (ref) => AuthNotifier(
              authService: fakeAuth,
              storage: _MemorySessionStorage(),
              autoRestore: false,
            ),
          ),
        ],
        child: const VillageConnectApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Update available'), findsOneWidget);
    expect(find.textContaining('Faster booking & route fixes'), findsOneWidget);
    expect(find.text('Update now'), findsOneWidget);
    expect(find.text('Later'), findsOneWidget);

    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.text('Update available'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'Mandatory update hides Later, handles download errors & unknown-sources permission, and launches installer',
      (tester) async {
    setMobileViewport(tester);
    final fakeUpdater = _FakeAppUpdateService(
      installedVersion: '1.0.0',
      remoteInfo: const AppVersionInfo(
        latestVersion: '2.0.0',
        minRequiredVersion: '1.5.0',
        apkUrl: 'https://example.com/app-v2.0.0.apk',
        releaseNotes: 'Critical API migration',
      ),
      unknownSourcesGranted: false,
      failDownloadWith: const AppUpdateException(
        AppUpdateErrorType.interrupted,
        'Download was interrupted before completing. Please retry.',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUpdateServiceProvider.overrideWithValue(fakeUpdater),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: AppUpdateDialog(
              checkResult: VersionCheckResult(
                installedVersion: '1.0.0',
                remote: AppVersionInfo(
                  latestVersion: '2.0.0',
                  minRequiredVersion: '1.5.0',
                  apkUrl: 'https://example.com/app-v2.0.0.apk',
                  releaseNotes: 'Critical API migration',
                ),
                requirement: UpdateRequirement.mandatory,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Update available'), findsOneWidget);
    expect(find.text('Later'), findsNothing);
    expect(find.textContaining('Minimum required version is v1.5.0'),
        findsOneWidget);

    // 1. Interrupted download shows friendly error & Retry button
    await tester.tap(find.text('Update now'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Download was interrupted'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    // 2. Retry succeeds download, pauses for unknown-sources permission
    fakeUpdater.failDownloadWith = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('Open Settings'), findsOneWidget);
    expect(find.text('I Enabled It'), findsOneWidget);

    // 3. Grant permission & verify installer launches
    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();
    expect(fakeUpdater.openedSettingsCount, 1);

    fakeUpdater.unknownSourcesGranted = true;
    await tester.tap(find.text('I Enabled It'));
    await tester.pumpAndSettle();

    expect(fakeUpdater.installedApkPath, '/tmp/townconnect_update.apk');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _PreAuthedNotifier extends AuthNotifier {
  _PreAuthedNotifier(_FakeAuthService service, {String role = 'Customer'})
      : super(
            authService: service,
            storage: _MemorySessionStorage(),
            autoRestore: false) {
    state = AuthState.authenticated(
      AuthSession(
        accessToken: 'access',
        refreshToken: 'refresh',
        expiresIn: 900,
        user: AuthUser(
          id: 1,
          name: 'Sarah',
          email: 'sarah@example.com',
          phone: '+919876543210',
          role: role,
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

class _FakeWorkerService implements WorkerService {
  _FakeWorkerService({WorkerProfileModel? initialProfile})
      : _myProfile = initialProfile;

  WorkerProfileModel? _myProfile;

  @override
  Future<WorkerProfileModel?> getMyProfile() async => _myProfile;

  @override
  Future<List<WorkerProfileModel>> listWorkers({
    String? category,
    String? search,
    bool? isAvailable,
  }) async {
    return _myProfile != null ? [_myProfile!] : [];
  }

  @override
  Future<WorkerProfileModel> updateAvailability({
    required bool isAvailable,
    double? locationLat,
    double? locationLng,
  }) async {
    _myProfile ??= const WorkerProfileModel(
      id: 1,
      userId: 1,
      workerName: 'Sarah',
      workerPhone: '+919876543210',
      profession: 'Plumber',
      bio: 'Quick repairs',
      skills: 'Pipe fitting',
      experienceYears: 3,
      serviceArea: 'Central',
      serviceRadiusKm: 5,
      languages: 'English',
      rating: 5.0,
      completedJobs: 0,
      startingPrice: 250,
      isAvailable: true,
      kycStatus: 'activated',
    );
    return _myProfile!;
  }

  @override
  Future<WorkerProfileModel> upsertMyProfile(
      WorkerProfileUpsertInput input) async {
    _myProfile = WorkerProfileModel(
      id: 1,
      userId: 1,
      workerName: 'Sarah',
      workerPhone: '+919876543210',
      profession: input.profession,
      bio: input.bio,
      skills: input.skills,
      experienceYears: input.experienceYears,
      serviceArea: input.serviceArea,
      serviceRadiusKm: input.serviceRadiusKm,
      languages: input.languages,
      rating: 5.0,
      completedJobs: 0,
      startingPrice: input.startingPrice,
      isAvailable: input.isAvailable,
      locationLat: input.locationLat,
      locationLng: input.locationLng,
      kycStatus: _myProfile?.kycStatus ?? 'activated',
    );
    return _myProfile!;
  }
}

class _FakePaymentService implements PaymentService {
  final _FakeWorkerService? workerService;
  PayoutAccountInput? lastSubmittedInput;
  int? confirmedBookingId;
  int? disputedBookingId;
  PaymentModel _bookingPayment = PaymentModel(
    id: 501,
    bookingId: 99,
    customerId: 2,
    workerProfileId: 1,
    serviceType: 'Plumber',
    customerName: 'Prasanna Madhav Naik',
    workerName: 'Sarah',
    amountPaise: 60000,
    commissionPaise: 6000,
    workerAmountPaise: 54000,
    currency: 'INR',
    status: 'held',
    razorpayOrderId: 'order_test_99',
    razorpayPaymentId: 'pay_test_99',
    transferId: 'trf_test_99',
    transferStatus: 'created',
    onHold: true,
    paidAt: DateTime(2026, 1, 1, 10, 0),
    createdAt: DateTime(2026, 1, 1, 10, 0),
    updatedAt: DateTime(2026, 1, 1, 10, 0),
  );

  _FakePaymentService({this.workerService});

  @override
  Future<WorkerProfileModel> submitPayoutAccount(
    PayoutAccountInput input,
  ) async {
    lastSubmittedInput = input;
    final current = workerService?._myProfile;
    final updated = WorkerProfileModel(
      id: current?.id ?? 1,
      userId: current?.userId ?? 1,
      workerName: current?.workerName ?? 'Sarah',
      workerPhone: current?.workerPhone ?? '+919876543210',
      profession: current?.profession ?? 'Plumber',
      bio: current?.bio ?? '',
      skills: current?.skills ?? '',
      experienceYears: current?.experienceYears ?? 3,
      serviceArea: current?.serviceArea ?? 'Mangalore',
      serviceRadiusKm: current?.serviceRadiusKm ?? 10,
      languages: current?.languages ?? 'English',
      rating: current?.rating ?? 4.9,
      completedJobs: current?.completedJobs ?? 0,
      startingPrice: current?.startingPrice ?? 500,
      isAvailable: current?.isAvailable ?? true,
      razorpayAccountId: 'acc_test_1',
      kycStatus: 'activated',
      payoutMethod: (input.upiId ?? '').isNotEmpty ? 'upi' : 'bank',
      payoutAccountLast4: (input.bankAccountNumber ?? '').length >= 4
          ? input.bankAccountNumber!
              .substring(input.bankAccountNumber!.length - 4)
          : null,
      payoutIfsc: input.ifscCode,
      payoutUpiId: input.upiId,
      payoutBusinessType: input.businessType,
      payoutBeneficiaryName: input.fullName,
    );
    if (workerService != null) {
      workerService!._myProfile = updated;
    }
    return updated;
  }

  @override
  Future<WorkerEarningsModel> getWorkerEarnings() async {
    final heldTx = _bookingPayment;
    final releasedTx = PaymentModel(
      id: 502,
      bookingId: 100,
      customerId: 2,
      workerProfileId: 1,
      serviceType: 'Plumber',
      customerName: 'Prasanna Madhav Naik',
      workerName: 'Sarah',
      amountPaise: 30000,
      commissionPaise: 3000,
      workerAmountPaise: 27000,
      currency: 'INR',
      status: 'released',
      razorpayOrderId: 'order_test_100',
      razorpayPaymentId: 'pay_test_100',
      transferId: 'trf_test_100',
      transferStatus: 'processed',
      onHold: false,
      paidAt: DateTime(2026, 1, 2, 11, 0),
      releasedAt: DateTime(2026, 1, 2, 12, 0),
      createdAt: DateTime(2026, 1, 2, 11, 0),
      updatedAt: DateTime(2026, 1, 2, 12, 0),
    );
    return WorkerEarningsModel(
      kycStatus: workerService?._myProfile?.kycStatus ?? 'activated',
      razorpayAccountId: 'acc_test_1',
      payoutAccountLast4: '9012',
      totalEarnedPaise: 54000,
      pendingHeldPaise: 27000,
      releasedPaise: 27000,
      totalCommissionPaise: 9000,
      transactions: [heldTx, releasedTx],
    );
  }

  @override
  Future<JobPayOrderModel> createJobPayOrder(
    int bookingId, {
    double? amountInr,
  }) async {
    return JobPayOrderModel(
      paymentId: 501,
      bookingId: bookingId,
      orderId: 'order_test_$bookingId',
      amountPaise: 60000,
      commissionPaise: 6000,
      workerAmountPaise: 54000,
      currency: 'INR',
      keyId: 'rzp_test_dummy',
    );
  }

  @override
  Future<PaymentModel> verifyPayment({
    required String orderId,
    required String paymentId,
    required String signature,
  }) async {
    return _bookingPayment;
  }

  @override
  Future<PaymentModel?> getJobPayment(int bookingId) async =>
      bookingId == 99 ? _bookingPayment : null;

  @override
  Future<PaymentModel> confirmJobCompletion(int bookingId) async {
    confirmedBookingId = bookingId;
    _bookingPayment = PaymentModel(
      id: _bookingPayment.id,
      bookingId: _bookingPayment.bookingId,
      customerId: _bookingPayment.customerId,
      workerProfileId: _bookingPayment.workerProfileId,
      serviceType: _bookingPayment.serviceType,
      customerName: _bookingPayment.customerName,
      workerName: _bookingPayment.workerName,
      amountPaise: _bookingPayment.amountPaise,
      commissionPaise: _bookingPayment.commissionPaise,
      workerAmountPaise: _bookingPayment.workerAmountPaise,
      currency: _bookingPayment.currency,
      status: 'released',
      razorpayOrderId: _bookingPayment.razorpayOrderId,
      razorpayPaymentId: _bookingPayment.razorpayPaymentId,
      transferId: _bookingPayment.transferId,
      transferStatus: 'processed',
      onHold: false,
      paidAt: _bookingPayment.paidAt,
      releasedAt: DateTime(2026, 1, 1, 12, 0),
      createdAt: _bookingPayment.createdAt,
      updatedAt: DateTime(2026, 1, 1, 12, 0),
    );
    return _bookingPayment;
  }

  @override
  Future<PaymentModel> disputeJob(int bookingId, String reason) async {
    disputedBookingId = bookingId;
    return _bookingPayment;
  }
}

class _FakeBookingService implements BookingService {
  @override
  Future<BookingModel> createBooking({
    required int workerProfileId,
    required String serviceType,
    required String description,
    required String preferredDate,
    required String preferredTime,
    double? workLat,
    double? workLng,
    String? workAddress,
    String? workLandmark,
    double? customerLat,
    double? customerLng,
    String? serviceAddress,
    bool consentShared = true,
  }) async {
    throw const ApiException('Not implemented in stub');
  }

  @override
  Future<BookingModel> updateWorkLocation({
    required int bookingId,
    required double workLat,
    required double workLng,
    required String workAddress,
    String? workLandmark,
  }) async {
    throw const ApiException('Not implemented in stub');
  }

  @override
  Future<List<BookingModel>> getMyBookings() async => [];

  @override
  Future<BookingTrackingModel> getTracking(int bookingId) async {
    return BookingTrackingModel(
      bookingId: bookingId,
      status: 'OnTheWay',
      workerName: 'Ramesh',
      workerProfession: 'Plumber',
      workerPhone: '+919876543210',
      workerLat: 12.976,
      workerLng: 77.599,
      workLat: 12.9716,
      workLng: 77.5946,
      workAddress: '12 MG Road, Bangalore',
      customerLat: 12.9716,
      customerLng: 77.5946,
      updatedAt: DateTime(2026),
    );
  }

  @override
  Future<BookingModel> updateStatus({
    required int bookingId,
    required String status,
  }) async {
    throw const ApiException('Not implemented in stub');
  }

  @override
  Future<BookingTrackingModel> updateWorkerLocation({
    required int bookingId,
    required double workerLat,
    required double workerLng,
    double? workerHeading,
  }) async {
    return getTracking(bookingId);
  }
}

class _FakeGoogleMapsApiService extends GoogleMapsApiService {
  @override
  Future<PlaceDetailsResult?> forwardGeocode(String address) async {
    final clean = address.trim().toLowerCase();
    if (clean.contains('unknown')) return null;
    if (clean.contains('padil')) {
      return const PlaceDetailsResult(
        lat: 12.8741,
        lng: 74.8853,
        formattedAddress: 'Padil, Mangalore, Karnataka',
      );
    }
    return PlaceDetailsResult(
      lat: 12.9716,
      lng: 77.5946,
      formattedAddress: address.trim(),
    );
  }

  @override
  Future<String?> reverseGeocode(double lat, double lng) async =>
      '12 MG Road, Bangalore';

  @override
  Future<DirectionsRouteResult> getDirectionsRoute({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
  }) async {
    final km = calculateDistanceKm(originLat, originLng, destLat, destLng);
    return DirectionsRouteResult(
      points: [AppLatLng(originLat, originLng), AppLatLng(destLat, destLng)],
      distanceKm: km,
      durationText: '${((km / 25.0) * 60).ceil().clamp(1, 180)} min',
      isFallback: true,
    );
  }
}

class _StatefulBookingService extends _FakeBookingService {
  String _status = 'Requested';

  BookingModel _current() {
    final isPending = _status == 'Requested';
    final isExact =
        _status == 'Accepted' || _status == 'OnTheWay' || _status == 'Arrived';
    final isOpen = isPending || isExact;
    return BookingModel(
      id: 99,
      customerId: 2,
      workerProfileId: 1,
      workerUserId: 1,
      customerName: 'Prasanna Madhav Naik',
      customerPhone: isExact ? '+917676426530' : null,
      workerName: 'Sarah',
      workerProfession: 'Painter',
      workerRating: 4.9,
      serviceType: 'Painter',
      description: 'painting',
      preferredDate: 'Tomorrow',
      preferredTime: '10:00 AM',
      serviceAddress: isExact ? '12 Main Rd, Parangipete, Manglore' : null,
      workAddress: isExact ? '12 Main Rd, Parangipete, Manglore' : null,
      workLandmark: isExact ? 'Blue gate' : null,
      workLocality: isOpen ? 'Manglore' : null,
      workLat: isExact ? 12.8700 : null,
      workLng: isExact ? 74.9300 : null,
      approxLat: isOpen ? 12.8725 : null,
      approxLng: isOpen ? 74.9325 : null,
      distanceKm: isOpen ? 263.1 : null,
      status: _status,
      customerLat: isExact ? 12.8700 : null,
      customerLng: isExact ? 74.9300 : null,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
  }

  @override
  Future<List<BookingModel>> getMyBookings() async => [_current()];

  @override
  Future<BookingModel> updateStatus({
    required int bookingId,
    required String status,
  }) async {
    _status = status;
    return _current();
  }
}

class _FakeChatService implements ChatService {
  final List<ChatMessageModel> _messages = [];

  @override
  Future<({Uint8List bytes, String? contentType})> fetchVoiceBytes(
      String audioUrl) async {
    return (bytes: Uint8List(0), contentType: 'audio/webm');
  }

  @override
  Future<ConversationModel> getOrCreateConversation({
    required int otherUserId,
    int? bookingId,
  }) async {
    return ConversationModel(
      id: 1,
      customerId: 1,
      workerUserId: otherUserId,
      bookingId: bookingId,
      otherUserId: otherUserId,
      otherUserName: 'Ramesh Plumber',
      otherUserRole: 'Worker',
      lastMessageAt: DateTime(2026),
      unreadCount: 0,
      createdAt: DateTime(2026),
    );
  }

  @override
  Future<List<ConversationModel>> listConversations() async => [];

  @override
  Future<List<ChatMessageModel>> listMessages({
    required int conversationId,
    int? afterId,
  }) async {
    return _messages;
  }

  @override
  Future<int> markConversationRead(int conversationId) async => 0;

  @override
  Future<ChatMessageModel> sendTextMessage({
    required int conversationId,
    required String text,
  }) async {
    final msg = ChatMessageModel(
      id: _messages.length + 1,
      conversationId: conversationId,
      senderId: 1,
      type: 'text',
      text: text,
      createdAt: DateTime(2026),
    );
    _messages.add(msg);
    return msg;
  }

  @override
  Future<ChatMessageModel> sendVoiceMessage({
    required int conversationId,
    required Uint8List bytes,
    required int durationSec,
    required String contentType,
    String filename = 'voice_note.webm',
  }) async {
    final msg = ChatMessageModel(
      id: _messages.length + 1,
      conversationId: conversationId,
      senderId: 1,
      type: 'voice',
      audioUrl: '/chat/voice/${_messages.length + 1}',
      audioDurationSec: durationSec,
      createdAt: DateTime(2026),
    );
    _messages.add(msg);
    return msg;
  }
}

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

class _FakeAppUpdateService extends AppUpdateService {
  final String installedVersion;
  AppVersionInfo remoteInfo;
  bool unknownSourcesGranted;
  AppUpdateException? failDownloadWith;
  int openedSettingsCount = 0;
  String? installedApkPath;

  _FakeAppUpdateService({
    this.installedVersion = '1.0.0',
    this.remoteInfo = const AppVersionInfo(
      latestVersion: '1.0.0',
      minRequiredVersion: '1.0.0',
      apkUrl: '',
      releaseNotes: '',
    ),
    this.unknownSourcesGranted = true,
    this.failDownloadWith,
  }) : super(isAndroidOverride: true);

  @override
  Future<String> getInstalledVersion() async => installedVersion;

  @override
  Future<AppVersionInfo> fetchLatestVersion() async => remoteInfo;

  @override
  Future<AppVersionInfo> updateRemoteVersionConfig(AppVersionInfo info) async {
    remoteInfo = info;
    return info;
  }

  @override
  Future<String> downloadApk({
    required String apkUrl,
    ApkDownloadProgressCallback? onProgress,
    DownloadCancelToken? cancelToken,
  }) async {
    if (failDownloadWith != null) {
      onProgress?.call(512, 2048);
      throw failDownloadWith!;
    }
    onProgress?.call(1024, 2048);
    onProgress?.call(2048, 2048);
    return '/tmp/townconnect_update.apk';
  }

  @override
  Future<bool> canRequestPackageInstalls() async => unknownSourcesGranted;

  @override
  Future<void> openUnknownSourcesSettings() async {
    openedSettingsCount += 1;
  }

  @override
  Future<void> installApk(String filePath) async {
    installedApkPath = filePath;
  }
}
