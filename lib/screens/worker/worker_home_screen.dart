import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';

import '../../core/constants/app_colors.dart';
import '../../models/booking_model.dart';
import '../../models/chat_models.dart';
import '../../models/payment_models.dart';
import '../../models/worker_model.dart';
import '../../models/worker_profile_model.dart';
import '../../providers/auth_provider.dart';
import '../../providers/chat_providers.dart';
import '../../providers/service_flow_providers.dart';
import '../../services/api_client.dart';
import '../../services/google_maps_api_service.dart';
import '../../widgets/app_map.dart';
import '../../widgets/auth_guard.dart';
import '../../widgets/phone_actions.dart';
import '../chat/chat_screen.dart';
import 'edit_work_profile_screen.dart';
import 'payout_details_screen.dart';
import 'worker_job_detail_screen.dart';

class WorkerHomeScreen extends ConsumerStatefulWidget {
  const WorkerHomeScreen({super.key});

  @override
  ConsumerState<WorkerHomeScreen> createState() => _WorkerHomeScreenState();
}

class _WorkerHomeScreenState extends ConsumerState<WorkerHomeScreen> {
  int _selectedIndex = 0;
  String _jobsFilter = 'All';
  bool _isUpdatingAvailability = false;
  bool? _optimisticAvailability;
  final Set<int> _updatingBookingIds = <int>{};
  final Set<int> _openingChatCustomerIds = <int>{};
  final Set<int> _pausedSharingBookingIds = <int>{};

  Timer? _locationTimer;
  StreamSubscription<Position>? _positionStreamSub;
  bool _isSendingLocation = false;
  AppLatLng? _workerLivePos;
  double? _workerHeading;
  bool _locationPermissionDenied = false;
  final Map<int, DirectionsRouteResult> _routesByBookingId = {};
  final Map<int, String> _routeKeyByBookingId = {};
  final Map<int, DateTime?> _seenWorkLocUpdates = {};
  final Map<int, String> _lastKnownAddresses = {};

  @override
  void initState() {
    super.initState();
    _resolveWorkerInitialGps();
  }

  @override
  void dispose() {
    _locationTimer?.cancel();
    _positionStreamSub?.cancel();
    super.dispose();
  }

  LocationSettings _buildTrackingSettings() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 20,
        intervalDuration: const Duration(seconds: 6),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'VillageConnect Live Location',
          notificationText:
              'Your live location is shared with the customer until the job is completed',
          enableWakeLock: true,
        ),
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 20,
    );
  }

  Future<void> _resolveWorkerInitialGps() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (!mounted) return;
        setState(() => _locationPermissionDenied = true);
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        if (!mounted) return;
        setState(() => _locationPermissionDenied = true);
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 4),
      );
      if (!mounted) return;
      setState(() {
        _workerLivePos = AppLatLng(pos.latitude, pos.longitude);
        _workerHeading = pos.heading >= 0 ? pos.heading : null;
        _locationPermissionDenied = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _locationPermissionDenied = true);
    }
  }

  void _syncLocationTimer(List<BookingModel> bookings) {
    final hasActiveUnpausedTrip = bookings.any(
      (b) => b.isTrackable && !_pausedSharingBookingIds.contains(b.id),
    );
    if (hasActiveUnpausedTrip) {
      _locationTimer ??= Timer.periodic(
        const Duration(seconds: 7),
        (_) => _pushLocationForActiveTrips(),
      );
      if (_positionStreamSub == null && !_locationPermissionDenied) {
        try {
          _positionStreamSub = Geolocator.getPositionStream(
            locationSettings: _buildTrackingSettings(),
          ).listen(
            (pos) {
              if (!mounted) return;
              setState(() {
                _workerLivePos = AppLatLng(pos.latitude, pos.longitude);
                _workerHeading = pos.heading >= 0 ? pos.heading : null;
                _locationPermissionDenied = false;
              });
              _pushLocationForActiveTrips();
            },
            onError: (_) {},
          );
        } catch (_) {}
      }
    } else {
      _locationTimer?.cancel();
      _locationTimer = null;
      _positionStreamSub?.cancel();
      _positionStreamSub = null;
    }
  }

  void _stopLiveLocationSharing(int bookingId) {
    setState(() {
      _pausedSharingBookingIds.add(bookingId);
      _locationTimer?.cancel();
      _locationTimer = null;
      _positionStreamSub?.cancel();
      _positionStreamSub = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Stopped sharing live location.')),
    );
  }

  void _resumeLiveLocationSharing(int bookingId) {
    setState(() {
      _pausedSharingBookingIds.remove(bookingId);
    });
    _pushLocationForActiveTrips(onlyBookingId: bookingId);
  }

  Future<({double lat, double lng, double? heading})?>
      _tryCurrentGpsPosition() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return null;
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return null;
      }
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 4),
      );
      return (
        lat: pos.latitude,
        lng: pos.longitude,
        heading: pos.heading >= 0 ? pos.heading : null,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _pushLocationForActiveTrips({int? onlyBookingId}) async {
    if (!mounted || _isSendingLocation) return;
    final bookings = ref.read(bookingsProvider).valueOrNull ?? const [];
    final activeTrips = bookings.where(
      (b) =>
          b.isTrackable &&
          !_pausedSharingBookingIds.contains(b.id) &&
          (onlyBookingId == null || b.id == onlyBookingId),
    );
    if (activeTrips.isEmpty) return;

    _isSendingLocation = true;
    try {
      final gps = await _tryCurrentGpsPosition();
      if (gps != null && mounted) {
        setState(() {
          _workerLivePos = AppLatLng(gps.lat, gps.lng);
          _workerHeading = gps.heading;
          _locationPermissionDenied = false;
        });
      }
      final coords = gps ??
          (_workerLivePos != null
              ? (
                  lat: _workerLivePos!.lat,
                  lng: _workerLivePos!.lng,
                  heading: _workerHeading,
                )
              : null);
      if (coords == null) return;

      for (final booking in activeTrips) {
        try {
          await ref.read(bookingsProvider.notifier).pushWorkerLocation(
                bookingId: booking.id,
                workerLat: coords.lat,
                workerLng: coords.lng,
                workerHeading: coords.heading,
              );
        } catch (_) {
          // Next tick will retry automatically.
        }
      }
    } finally {
      _isSendingLocation = false;
    }
  }

  Future<void> _openEditProfile(WorkerProfileModel? currentProfile) async {
    await Navigator.of(context).push<WorkerProfileModel>(
      MaterialPageRoute(
        builder: (_) => EditWorkProfileScreen(existingProfile: currentProfile),
      ),
    );
  }

  Future<void> _openPayoutDetails(WorkerProfileModel? currentProfile) async {
    await Navigator.of(context).push<WorkerProfileModel>(
      MaterialPageRoute(
        builder: (_) => PayoutDetailsScreen(existingProfile: currentProfile),
      ),
    );
  }

  Future<void> _toggleAvailability(
    bool newValue,
    WorkerProfileModel? profile,
  ) async {
    if (profile == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please create your work profile before going online.'),
        ),
      );
      await _openEditProfile(null);
      return;
    }

    final previousValue = profile.isAvailable;
    setState(() {
      _isUpdatingAvailability = true;
      _optimisticAvailability = newValue;
    });

    try {
      final gps = newValue ? await _tryCurrentGpsPosition() : null;
      await ref.read(myWorkerProfileProvider.notifier).setAvailability(
            isAvailable: newValue,
            locationLat: gps?.lat ?? profile.locationLat,
            locationLng: gps?.lng ?? profile.locationLng,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            newValue
                ? 'You are now online and visible to customers.'
                : 'You are now offline for new leads.',
          ),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _optimisticAvailability = previousValue);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _optimisticAvailability = previousValue);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to update availability: $e'),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isUpdatingAvailability = false;
          _optimisticAvailability = null;
        });
      }
    }
  }

  Future<void> _updateBookingStatus(BookingModel booking, String status) async {
    if (status == 'Accepted') {
      final profile = ref.read(myWorkerProfileProvider).valueOrNull;
      if (profile == null || !profile.isKycActivated) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              profile == null
                  ? 'Please set up your work profile and payout KYC before accepting jobs.'
                  : 'Payout KYC is "${profile.kycStatus}". Activate your payout details before accepting jobs.',
            ),
            backgroundColor: AppColors.errorColor,
          ),
        );
        await _openPayoutDetails(profile);
        return;
      }
    }
    setState(() => _updatingBookingIds.add(booking.id));
    try {
      if (status == 'Accepted' || status == 'OnTheWay') {
        _pausedSharingBookingIds.remove(booking.id);
      }
      final updated = await ref
          .read(bookingsProvider.notifier)
          .updateStatus(bookingId: booking.id, status: status);
      if (status == 'Accepted' || status == 'OnTheWay') {
        await _pushLocationForActiveTrips(onlyBookingId: updated.id);
      } else if (status == 'Completed' ||
          status == 'Rejected' ||
          status == 'Cancelled') {
        _pausedSharingBookingIds.remove(booking.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Booking #${booking.id} updated to ${updated.displayStatus}.'),
          backgroundColor: AppColors.successColor,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not update booking: $e'),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _updatingBookingIds.remove(booking.id));
      }
    }
  }

  Future<void> _callCustomer(String phone, String customerName) async {
    await launchPhoneCall(
      context,
      phone: phone,
      label: customerName.isEmpty ? 'Customer' : customerName,
    );
  }

  Future<void> _openChatWithCustomer(BookingModel booking) async {
    setState(() => _openingChatCustomerIds.add(booking.customerId));
    try {
      final conv = await ref
          .read(conversationsProvider.notifier)
          .openOrCreateConversation(
            otherUserId: booking.customerId,
            bookingId: booking.id,
          );
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            conversationId: conv.id,
            otherUserName: booking.customerName.isEmpty
                ? 'Customer #${booking.customerId}'
                : booking.customerName,
          ),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _openingChatCustomerIds.remove(booking.customerId));
      }
    }
  }

  Future<void> _refreshAll() async {
    ref.invalidate(workerEarningsProvider);
    await Future.wait([
      ref.read(myWorkerProfileProvider.notifier).refresh(),
      ref.read(bookingsProvider.notifier).refresh(),
      ref.read(conversationsProvider.notifier).refreshQuietly(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;
    final profileAsync = ref.watch(myWorkerProfileProvider);
    final bookingsAsync = ref.watch(bookingsProvider);
    final earningsAsync = ref.watch(workerEarningsProvider);
    final conversationsAsync = ref.watch(conversationsProvider);
    final unreadMessagesCount = ref.watch(unreadCountProvider);
    final bookings = bookingsAsync.valueOrNull ?? const <BookingModel>[];
    _syncLocationTimer(bookings);
    for (final b in bookings) {
      if (b.showExactWorkLocation && b.workLocationUpdatedAt != null) {
        final prev = _seenWorkLocUpdates[b.id];
        if (!_seenWorkLocUpdates.containsKey(b.id)) {
          _seenWorkLocUpdates[b.id] = b.workLocationUpdatedAt;
        } else if (prev == null || b.workLocationUpdatedAt!.isAfter(prev)) {
          _seenWorkLocUpdates[b.id] = b.workLocationUpdatedAt;
          _routeKeyByBookingId.remove(b.id);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Work location updated for job #${b.id}. Pin and route refreshed.',
                ),
                backgroundColor: Colors.orange,
              ),
            );
          });
        }
      }
    }

    final pendingCount =
        bookings.where((b) => b.status == 'Requested').length;

    return AuthGuard(
      child: Scaffold(
        backgroundColor: AppColors.backgroundColor,
        appBar: AppBar(
          title: Text(_appBarTitle()),
          automaticallyImplyLeading: false,
          actions: [
            IconButton(
              tooltip: 'Refresh',
              onPressed: _refreshAll,
              icon: const Icon(Icons.refresh),
            ),
            Stack(
              children: [
                IconButton(
                  tooltip: 'Notifications',
                  icon: const Icon(Icons.notifications_none),
                  onPressed: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          pendingCount > 0
                              ? 'You have $pendingCount pending job request(s).'
                              : 'No new notifications right now.',
                        ),
                      ),
                    );
                  },
                ),
                if (pendingCount > 0)
                  Positioned(
                    right: 10,
                    top: 10,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Colors.red,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
            IconButton(
              tooltip: 'Logout',
              icon: const Icon(Icons.logout),
              onPressed: () => ref.read(authProvider.notifier).logout(),
            ),
          ],
        ),
        body: IndexedStack(
          index: _selectedIndex,
          children: [
            _buildDashboardTab(user?.name ?? 'Worker', profileAsync, bookingsAsync),
            _buildJobsTab(bookingsAsync),
            _buildEarningsTab(profileAsync.valueOrNull, earningsAsync),
            _buildMessagesTab(conversationsAsync),
            _buildProfileTab(user?.name ?? 'Worker', user?.email ?? '',
                user?.phone ?? '', profileAsync),
          ],
        ),
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _selectedIndex,
          onTap: (index) => setState(() => _selectedIndex = index),
          type: BottomNavigationBarType.fixed,
          selectedItemColor: AppColors.primaryColor,
          unselectedItemColor: AppColors.textSecondary,
          items: [
            const BottomNavigationBarItem(
              icon: Icon(Icons.dashboard),
              label: 'Dashboard',
            ),
            BottomNavigationBarItem(
              icon: Badge(
                isLabelVisible: pendingCount > 0,
                label: Text('$pendingCount'),
                child: const Icon(Icons.assignment),
              ),
              label: 'Jobs',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.account_balance_wallet),
              label: 'Earnings',
            ),
            BottomNavigationBarItem(
              icon: Badge(
                isLabelVisible: unreadMessagesCount > 0,
                label: Text('$unreadMessagesCount'),
                child: const Icon(Icons.chat_bubble_outline),
              ),
              label: 'Messages',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.person),
              label: 'Profile',
            ),
          ],
        ),
      ),
    );
  }

  String _appBarTitle() {
    switch (_selectedIndex) {
      case 0:
        return 'Worker Dashboard';
      case 1:
        return 'Job Requests';
      case 2:
        return 'Earnings';
      case 3:
        return 'Messages';
      case 4:
        return 'My Work Profile';
      default:
        return 'Worker Dashboard';
    }
  }

  Widget _buildDashboardTab(
    String workerName,
    AsyncValue<WorkerProfileModel?> profileAsync,
    AsyncValue<List<BookingModel>> bookingsAsync,
  ) {
    final profile = profileAsync.valueOrNull;
    final isAvailable =
        _optimisticAvailability ?? profile?.isAvailable ?? false;
    final bookings = bookingsAsync.valueOrNull ?? const <BookingModel>[];
    final actionableBookings = bookings
        .where(
          (b) =>
              b.status == 'Requested' ||
              b.status == 'Accepted' ||
              b.status == 'OnTheWay' ||
              b.status == 'Arrived',
        )
        .toList();
    final completedCount =
        profile?.completedJobs ?? bookings.where((b) => b.status == 'Completed').length;

    return RefreshIndicator(
      onRefresh: _refreshAll,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Hello, $workerName 👋',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            'Manage your availability, profile, and active service requests',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 16),

          // Availability Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isAvailable ? AppColors.primaryColor : Colors.grey.shade700,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isAvailable
                            ? 'You are Online for Leads'
                            : 'You are Offline',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isAvailable
                            ? 'Customers nearby can find & book you'
                            : 'Toggle ON to accept new job requests',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_isUpdatingAvailability)
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    ),
                  ),
                Switch(
                  value: isAvailable,
                  onChanged: _isUpdatingAvailability
                      ? null
                      : (val) => _toggleAvailability(val, profile),
                  activeThumbColor: Colors.white,
                  activeTrackColor: Colors.green.shade300,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // My Work Profile Card
          _buildWorkProfileSummaryCard(profileAsync),
          if (profile == null || !profile.isKycActivated) ...[
            const SizedBox(height: 12),
            _buildKycStatusBanner(profile),
          ],
          const SizedBox(height: 20),

          // Stats Grid
          Row(
            children: [
              Expanded(
                child: _buildStatCard(
                  'Completed Jobs',
                  '$completedCount',
                  Icons.check_circle_outline,
                  AppColors.primaryColor,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildStatCard(
                  'Rating',
                  '${(profile?.rating ?? 5.0).toStringAsFixed(1)} ★',
                  Icons.star_outline,
                  Colors.orange,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Job Requests & Active Trips',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _selectedIndex = 1),
                child: const Text('View all'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          bookingsAsync.when(
            loading: () => const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              ),
            ),
            error: (err, _) => _buildErrorCard(
              err.toString(),
              onRetry: () => ref.read(bookingsProvider.notifier).refresh(),
            ),
            data: (_) {
              if (actionableBookings.isEmpty) {
                return _buildEmptyStateCard(
                  icon: Icons.inbox_outlined,
                  title: 'No active job requests',
                  subtitle:
                      'New requests from customers will appear here. Keep your work profile updated!',
                );
              }
              return Column(
                children: actionableBookings
                    .map((booking) => _buildBookingCard(booking))
                    .toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildWorkProfileSummaryCard(
    AsyncValue<WorkerProfileModel?> profileAsync,
  ) {
    return profileAsync.when(
      loading: () => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surfaceColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: const Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'Loading your work profile...',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      error: (err, _) => _buildErrorCard(
        err.toString(),
        onRetry: () => ref.read(myWorkerProfileProvider.notifier).refresh(),
      ),
      data: (profile) {
        if (profile == null) {
          return Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.orange.shade50,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.orange.shade200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.work_outline, color: Colors.orange),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'My Work Profile',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Add your working details to start getting jobs',
                  style: TextStyle(color: AppColors.textPrimary),
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: () => _openEditProfile(null),
                  icon: const Icon(Icons.add),
                  label: const Text('Add Work Details'),
                ),
              ],
            ),
          );
        }

        final pct = profile.completionPercentage;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.surfaceColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'My Work Profile',
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${profile.profession} • ₹${profile.startingPrice.toStringAsFixed(0)} starting',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _openEditProfile(profile),
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('Edit'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      'Profile completion: $pct%',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (profile.serviceArea.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '${profile.serviceArea} (${profile.serviceRadiusKm} km)',
                        textAlign: TextAlign.end,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: pct / 100,
                  minHeight: 7,
                  backgroundColor: Colors.grey.shade200,
                  color: AppColors.primaryColor,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildJobsTab(AsyncValue<List<BookingModel>> bookingsAsync) {
    final filterOptions = ['All', 'Pending', 'Active', 'History'];
    final profile = ref.watch(myWorkerProfileProvider).valueOrNull;
    return bookingsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: _buildErrorCard(
            err.toString(),
            onRetry: () => ref.read(bookingsProvider.notifier).refresh(),
          ),
        ),
      ),
      data: (bookings) {
        final filtered = bookings.where((b) {
          switch (_jobsFilter) {
            case 'Pending':
              return b.status == 'Requested';
            case 'Active':
              return b.status == 'Accepted' ||
                  b.status == 'OnTheWay' ||
                  b.status == 'Arrived';
            case 'History':
              return b.status == 'Completed' ||
                  b.status == 'Cancelled' ||
                  b.status == 'Rejected';
            default:
              return true;
          }
        }).toList();

        return RefreshIndicator(
          onRefresh: () => ref.read(bookingsProvider.notifier).refresh(),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: filterOptions.map((option) {
                    final selected = _jobsFilter == option;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(option),
                        selected: selected,
                        onSelected: (_) => setState(() => _jobsFilter = option),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 12),
              if (profile == null || !profile.isKycActivated)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _buildKycStatusBanner(profile),
                ),
              if (_locationPermissionDenied)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.amber.shade200),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.location_off_outlined,
                          size: 16, color: Colors.orange),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Location permission denied — calculating distance from your saved base. Open in Google Maps still works.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              if (filtered.isEmpty)
                _buildEmptyStateCard(
                  icon: Icons.assignment_outlined,
                  title: 'No $_jobsFilter jobs',
                  subtitle: 'Pull down to refresh job requests.',
                )
              else
                ...filtered.map(_buildBookingCard),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBookingCard(BookingModel booking) {
    final isBusy = _updatingBookingIds.contains(booking.id);
    Color badgeColor;
    switch (booking.status) {
      case 'Accepted':
        badgeColor = Colors.blue;
        break;
      case 'OnTheWay':
        badgeColor = AppColors.primaryColor;
        break;
      case 'Arrived':
        badgeColor = Colors.teal;
        break;
      case 'Completed':
        badgeColor = AppColors.successColor;
        break;
      case 'Cancelled':
      case 'Rejected':
        badgeColor = AppColors.errorColor;
        break;
      default:
        badgeColor = Colors.orange;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  booking.displayStatus,
                  style: TextStyle(
                    color: badgeColor,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${booking.preferredDate} • ${booking.preferredTime}',
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            booking.serviceType,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text(
            booking.description,
            style: const TextStyle(fontSize: 14, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.person_outline,
                  size: 16, color: AppColors.textSecondary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  booking.customerName.isEmpty
                      ? 'Customer #${booking.customerId}'
                      : booking.customerName,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
              IconButton(
                tooltip: 'Chat',
                onPressed: _openingChatCustomerIds.contains(booking.customerId)
                    ? null
                    : () => _openChatWithCustomer(booking),
                icon: _openingChatCustomerIds.contains(booking.customerId)
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.chat_outlined,
                        size: 20, color: AppColors.primaryColor),
              ),
            ],
          ),
          if (canShowCustomerPhone(booking.status) &&
              (booking.customerPhone ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            PhoneActionRow(
              phone: booking.customerPhone!,
              contactLabel: booking.customerName,
              compact: true,
            ),
          ] else if (booking.status == 'Requested')
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text(
                'Phone number is shown after you accept the job',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            )
          else if (!booking.isActiveForContact)
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text(
                'Customer phone & location hidden for closed requests.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
          if (booking.showExactWorkLocation &&
              (booking.effectiveWorkAddress ?? '').trim().isNotEmpty) ...[
            Builder(
              builder: (_) {
                _lastKnownAddresses[booking.id] =
                    booking.effectiveWorkAddress!.trim();
                return const SizedBox.shrink();
              },
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.location_on_outlined,
                      size: 16, color: AppColors.primaryColor),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      booking.effectiveWorkAddress!,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if ((booking.workLandmark ?? '').trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8, left: 22),
                child: Text(
                  'Landmark: ${booking.workLandmark!}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              )
            else
              const SizedBox(height: 4),
            if (booking.workLocationUpdatedAt != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.orange.shade200),
                  ),
                  child: const Text(
                    'Work location updated by customer',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Colors.deepOrange,
                    ),
                  ),
                ),
              ),
          ] else if (booking.status == 'Requested') ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  const Icon(Icons.location_searching,
                      size: 16, color: AppColors.textSecondary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      (booking.workLocality ?? '').trim().isNotEmpty
                          ? 'Area: ${booking.workLocality}'
                          : 'Approximate neighborhood only',
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Exact pin, address & landmark unlock after you accept.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
          ],
          if (booking.isActiveForContact &&
              (booking.showExactWorkLocation ||
                  (booking.status == 'Requested' && booking.hasApproxArea) ||
                  booking.distanceKm != null)) ...[
            _buildStaticCustomerLocationPreview(booking),
            const SizedBox(height: 10),
          ],
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => WorkerJobDetailScreen(bookingId: booking.id),
                  ),
                );
              },
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('Job Details & Route'),
            ),
          ),
          if (booking.isTrackable)
            _buildLiveSharingBanner(booking.id),
          if (booking.status == 'Requested') ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: isBusy
                        ? null
                        : () => _updateBookingStatus(booking, 'Rejected'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.errorColor,
                      side: const BorderSide(color: AppColors.errorColor),
                    ),
                    child: const Text('Reject'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: isBusy
                        ? null
                        : () => _updateBookingStatus(booking, 'Accepted'),
                    child: isBusy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Accept'),
                  ),
                ),
              ],
            ),
          ] else if (booking.status == 'Accepted') ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: isBusy
                    ? null
                    : () => _updateBookingStatus(booking, 'OnTheWay'),
                icon: const Icon(Icons.navigation),
                label: const Text('Start trip'),
              ),
            ),
          ] else if (booking.status == 'OnTheWay') ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: isBusy
                        ? null
                        : () => _updateBookingStatus(booking, 'Arrived'),
                    icon: const Icon(Icons.location_on),
                    label: const Text("I've arrived"),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: isBusy
                        ? null
                        : () => _updateBookingStatus(booking, 'Completed'),
                    icon: const Icon(Icons.check),
                    label: const Text('Mark complete'),
                  ),
                ),
              ],
            ),
          ] else if (booking.status == 'Arrived') ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: isBusy
                    ? null
                    : () => _updateBookingStatus(booking, 'Completed'),
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Mark complete'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildKycStatusBanner(WorkerProfileModel? profile) {
    final status = profile?.kycStatus ?? 'not_submitted';
    String subtitle;
    switch (status) {
      case 'created':
      case 'under_review':
        subtitle =
            'Your Razorpay linked payout account is $status. You can accept jobs once KYC is activated.';
        break;
      case 'needs_clarification':
      case 'rejected':
        subtitle = (profile?.payoutKycNotes ?? '').isNotEmpty
            ? profile!.payoutKycNotes!
            : 'Payout KYC needs attention before you can accept jobs.';
        break;
      default:
        subtitle =
            'Add your PAN and bank/UPI payout details to accept jobs and receive split payments.';
        break;
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.amber.shade300),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.account_balance_outlined,
              color: Colors.deepOrange, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Payout KYC Required ($status)',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => _openPayoutDetails(profile),
                  child: Text(
                    status == 'not_submitted'
                        ? 'Add Payout Details'
                        : 'View Payout Details',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEarningsTab(
    WorkerProfileModel? profile,
    AsyncValue<WorkerEarningsModel?> earningsAsync,
  ) {
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(workerEarningsProvider);
        await ref.read(workerEarningsProvider.future);
      },
      child: earningsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => ListView(
          padding: const EdgeInsets.all(20),
          children: [
            _buildErrorCard(
              err.toString(),
              onRetry: () => ref.invalidate(workerEarningsProvider),
            ),
          ],
        ),
        data: (earnings) {
          final totalEarned = earnings?.totalEarnedInr ?? 0;
          final pendingHeld = earnings?.pendingHeldInr ?? 0;
          final released = earnings?.releasedInr ?? 0;
          final transactions = earnings?.transactions ?? const <PaymentModel>[];
          final kycStatus =
              earnings?.kycStatus ?? profile?.kycStatus ?? 'not_submitted';
          final last4 =
              earnings?.payoutAccountLast4 ?? profile?.payoutAccountLast4;

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.primaryColor,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Total Earned (Net Payout)',
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '₹${totalEarned.toStringAsFixed(2)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 30,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'KYC: $kycStatus'
                      '${(last4 ?? '').isNotEmpty ? ' • Bank XXXX$last4' : ''}',
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Pending (Held)',
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '₹${pendingHeld.toStringAsFixed(2)}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Released',
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '₹${released.toStringAsFixed(2)}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.primaryDark,
                      ),
                      onPressed: () => _openPayoutDetails(profile),
                      icon: const Icon(Icons.account_balance),
                      label: const Text('Payout Account Details'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Payout Transactions',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              if (transactions.isEmpty)
                _buildEmptyStateCard(
                  icon: Icons.payments_outlined,
                  title: 'No payout transactions yet',
                  subtitle:
                      'Customer payments and split settlements will appear here.',
                )
              else
                ...transactions.map((tx) {
                  final txDate = DateFormat('dd MMM yyyy, hh:mm a')
                      .format((tx.paidAt ?? tx.createdAt).toLocal());
                  final jobTitle = (tx.serviceType ?? '').isNotEmpty
                      ? '${tx.serviceType} (#${tx.bookingId})'
                      : 'Job #${tx.bookingId}';
                  final statusColor = tx.status == 'released'
                      ? AppColors.successColor
                      : (tx.status == 'refunded' || tx.status == 'failed')
                          ? AppColors.errorColor
                          : Colors.orange;
                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  jobTitle,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: statusColor.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  tx.displayStatus,
                                  style: TextStyle(
                                    color: statusColor,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Paid: ₹${tx.amountInr.toStringAsFixed(2)} • '
                            'Commission: ₹${tx.commissionInr.toStringAsFixed(2)} • '
                            'Your Payout: ₹${tx.workerAmountInr.toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            txDate,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
            ],
          );
        },
      ),
    );
  }

  void _maybeFetchRouteForCard(
    BookingModel booking,
    AppLatLng? workerOrigin,
  ) {
    final dest = getJobDestination(booking);
    if (!booking.showExactWorkLocation || workerOrigin == null || dest == null) {
      return;
    }
    final key =
        '${workerOrigin.lat.toStringAsFixed(3)},${workerOrigin.lng.toStringAsFixed(3)}->'
        '${dest.lat.toStringAsFixed(3)},${dest.lng.toStringAsFixed(3)}';
    if (_routeKeyByBookingId[booking.id] == key) return;
    _routeKeyByBookingId[booking.id] = key;

    ref
        .read(googleMapsApiServiceProvider)
        .getDirectionsRoute(
          originLat: workerOrigin.lat,
          originLng: workerOrigin.lng,
          destLat: dest.lat,
          destLng: dest.lng,
        )
        .then((res) {
      if (!mounted) return;
      setState(() => _routesByBookingId[booking.id] = res);
    });
  }

  Widget _buildStaticCustomerLocationPreview(BookingModel booking) {
    final profile = ref.read(myWorkerProfileProvider).valueOrNull;
    final workerOrigin = _workerLivePos ??
        ((profile?.locationLat != null && profile?.locationLng != null)
            ? AppLatLng(profile!.locationLat!, profile.locationLng!)
            : null);

    final isPending = booking.status == 'Requested';
    final isExact = booking.showExactWorkLocation;
    final dest = isExact ? getJobDestination(booking) : null;
    final targetLat = dest?.lat ?? (isPending ? booking.approxLat : null);
    final targetLng = dest?.lng ?? (isPending ? booking.approxLng : null);

    if (isExact) {
      _maybeFetchRouteForCard(booking, workerOrigin);
    }

    final route = isExact ? _routesByBookingId[booking.id] : null;
    final distanceKm = route?.distanceKm ??
        ((workerOrigin != null && targetLat != null && targetLng != null)
            ? calculateDistanceKm(
                workerOrigin.lat,
                workerOrigin.lng,
                targetLat,
                targetLng,
              )
            : booking.distanceKm);

    final hasMapCoords = dest != null || (isPending && booking.hasApproxArea);
    final mapCenter = (targetLat != null && targetLng != null)
        ? AppLatLng(targetLat, targetLng)
        : const AppLatLng(12.9716, 77.5946);

    final markers = <AppMapMarker>[
      if (dest != null)
        AppMapMarker(
          id: 'work_pin_${booking.id}',
          position: AppLatLng(dest.lat, dest.lng),
          title: 'Work Location',
          snippet: dest.address ?? _lastKnownAddresses[booking.id],
          color: AppMarkerColor.red,
        ),
      if (isExact && workerOrigin != null)
        AppMapMarker(
          id: 'worker_pos_${booking.id}',
          position: workerOrigin,
          title: 'Your Location',
          color: AppMarkerColor.green,
          badgeLabel: 'Y',
        ),
    ];

    final circles = <AppMapCircle>[
      if (isPending && booking.hasApproxArea)
        AppMapCircle(
          id: 'approx_${booking.id}',
          center: AppLatLng(booking.approxLat!, booking.approxLng!),
          radiusMeters: 500,
        ),
    ];

    final routePoints = (route != null && route.points.length >= 2)
        ? route.points
        : [
            if (workerOrigin != null) workerOrigin,
            if (dest != null) AppLatLng(dest.lat, dest.lng),
          ];

    final polylines = <AppMapPolyline>[
      if (isExact && workerOrigin != null && routePoints.length >= 2)
        AppMapPolyline(
          id: 'route_${booking.id}',
          points: routePoints,
          color: AppColors.primaryColor,
          width: 4.0,
        ),
    ];

    final fitPoints = <AppLatLng>[
      if (dest != null) AppLatLng(dest.lat, dest.lng),
      if (isExact && workerOrigin != null) workerOrigin,
      if (isPending && booking.hasApproxArea)
        AppLatLng(booking.approxLat!, booking.approxLng!),
    ];

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.backgroundColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (AppMap.isMapAvailable && hasMapCoords) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: AppMap(
                height: 155,
                initialCenter: mapCenter,
                initialZoom: isPending ? 14.0 : 14.5,
                markers: markers,
                circles: circles,
                polylines: polylines,
                fitBoundsPoints: fitPoints,
                myLocationEnabled: isExact && !_locationPermissionDenied,
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (distanceKm != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                isExact && route != null
                    ? 'Distance: ${formatDistanceKm(distanceKm)} • ETA ${route.durationText}'
                    : (isPending
                        ? 'Approximate distance: ~${formatDistanceKm(distanceKm)}'
                        : 'Distance: ${formatDistanceKm(distanceKm)}'),
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (isExact)
                OutlinedButton.icon(
                  onPressed: () => openJobInGoogleMaps(context, booking),
                  icon: const Icon(Icons.directions, size: 16),
                  label: const Text('Open in Google Maps'),
                ),
              if (canShowCustomerPhone(booking.status) &&
                  (booking.customerPhone ?? '').trim().isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => _callCustomer(
                    booking.customerPhone!,
                    booking.customerName,
                  ),
                  icon: const Icon(Icons.call, size: 16),
                  label: const Text('Call customer'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveSharingBanner(int bookingId) {
    final isPaused = _pausedSharingBookingIds.contains(bookingId);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isPaused
            ? Colors.amber.shade50
            : AppColors.primaryColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isPaused
              ? Colors.amber.shade300
              : AppColors.primaryColor.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: [
          Icon(
            isPaused ? Icons.pause_circle_outline : Icons.gps_fixed,
            size: 16,
            color: isPaused ? Colors.orange : AppColors.primaryColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isPaused
                  ? 'Live location sharing paused'
                  : 'Your live location is shared with the customer until the job is completed',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isPaused ? Colors.orange.shade900 : AppColors.primaryDark,
              ),
            ),
          ),
          TextButton(
            onPressed: () => isPaused
                ? _resumeLiveLocationSharing(bookingId)
                : _stopLiveLocationSharing(bookingId),
            child: Text(isPaused ? 'Resume' : 'Stop'),
          ),
        ],
      ),
    );
  }

  Widget _buildMessagesTab(
    AsyncValue<List<ConversationModel>> conversationsAsync,
  ) {
    return RefreshIndicator(
      onRefresh: () => ref.read(conversationsProvider.notifier).refresh(),
      child: conversationsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => ListView(
          padding: const EdgeInsets.all(20),
          children: [
            _buildErrorCard(
              err.toString(),
              onRetry: () =>
                  ref.read(conversationsProvider.notifier).refresh(),
            ),
          ],
        ),
        data: (conversations) {
          if (conversations.isEmpty) {
            return ListView(
              padding: const EdgeInsets.all(24),
              children: [
                const SizedBox(height: 60),
                _buildEmptyStateCard(
                  icon: Icons.chat_bubble_outline,
                  title: 'No conversations yet',
                  subtitle:
                      'Customer chats appear once someone messages or books you.',
                ),
              ],
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.all(20),
            itemCount: conversations.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final conv = conversations[index];
              final name = conv.otherUserName.isEmpty
                  ? 'Customer #${conv.otherUserId}'
                  : conv.otherUserName;
              final timeStr =
                  DateFormat('h:mm a').format(conv.lastMessageAt.toLocal());
              return ListTile(
                tileColor: AppColors.surfaceColor,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: Colors.grey.shade200),
                ),
                leading: CircleAvatar(
                  backgroundColor: AppColors.primaryLight.withValues(alpha: 0.2),
                  child: Text(
                    name.substring(0, 1).toUpperCase(),
                    style: const TextStyle(
                      color: AppColors.primaryDark,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      timeStr,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                subtitle: Text(
                  conv.lastMessagePreview ?? 'Tap to view chat',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: conv.unreadCount > 0
                    ? CircleAvatar(
                        radius: 12,
                        backgroundColor: AppColors.primaryColor,
                        child: Text(
                          '${conv.unreadCount}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      )
                    : const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ChatScreen(
                        conversationId: conv.id,
                        otherUserName: name,
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildProfileTab(
    String name,
    String email,
    String phone,
    AsyncValue<WorkerProfileModel?> profileAsync,
  ) {
    final profile = profileAsync.valueOrNull;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: AppColors.surfaceColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: AppColors.primaryColor,
                child: Text(
                  name.isNotEmpty ? name[0].toUpperCase() : 'W',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (email.isNotEmpty) Text(email),
                    if (phone.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        phone,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      const Text(
                        'Customers can see this number',
                        style: TextStyle(
                          color: AppColors.primaryDark,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Chip(label: Text('Worker')),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildWorkProfileSummaryCard(profileAsync),
        if (profile != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surfaceColor,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _profileDetailRow(
                  'Experience',
                  '${profile.experienceYears} years',
                ),
                _profileDetailRow(
                  'Skills',
                  profile.skills.isEmpty ? 'Not added' : profile.skills,
                ),
                _profileDetailRow(
                  'Languages',
                  profile.languages.isEmpty ? 'Not added' : profile.languages,
                ),
                _profileDetailRow(
                  'Bio',
                  profile.bio.isEmpty ? 'No bio added yet' : profile.bio,
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        ListTile(
          tileColor: AppColors.surfaceColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.grey.shade200),
          ),
          leading: const Icon(Icons.edit_outlined, color: AppColors.primaryColor),
          title: Text(
            profile == null ? 'Create Work Profile' : 'Edit Work Profile',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openEditProfile(profile),
        ),
        const SizedBox(height: 10),
        ListTile(
          tileColor: AppColors.surfaceColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.grey.shade200),
          ),
          leading: const Icon(
            Icons.account_balance_outlined,
            color: AppColors.primaryColor,
          ),
          title: const Text('Payout Details'),
          subtitle: Text(
            profile?.isKycActivated == true
                ? 'KYC Activated'
                    '${(profile?.payoutAccountLast4 ?? '').isNotEmpty ? ' • XXXX${profile!.payoutAccountLast4}' : ''}'
                : 'KYC: ${profile?.kycStatus ?? 'not_submitted'}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openPayoutDetails(profile),
        ),
        const SizedBox(height: 10),
        ListTile(
          tileColor: AppColors.surfaceColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.grey.shade200),
          ),
          leading: const Icon(Icons.help_outline, color: AppColors.textSecondary),
          title: const Text('Help & Support'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Worker help center coming soon.')),
            );
          },
        ),
        const SizedBox(height: 18),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.errorColor,
            foregroundColor: Colors.white,
          ),
          onPressed: () => ref.read(authProvider.notifier).logout(),
          icon: const Icon(Icons.logout),
          label: const Text('Logout'),
        ),
      ],
    );
  }

  Widget _profileDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(value, style: const TextStyle(fontSize: 14)),
        ],
      ),
    );
  }

  Widget _buildStatCard(
    String title,
    String value,
    IconData icon,
    Color color,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 26),
          const SizedBox(height: 10),
          Text(
            value,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text(
            title,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyStateCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        children: [
          Icon(icon, size: 42, color: AppColors.textSecondary),
          const SizedBox(height: 10),
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorCard(String message, {required VoidCallback onRetry}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.errorColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.errorColor.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Text(
            message,
            style: const TextStyle(color: AppColors.errorColor),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: onRetry,
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}
