import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';

import '../../core/constants/app_colors.dart';
import '../../models/booking_model.dart';
import '../../models/chat_models.dart';
import '../../models/worker_model.dart';
import '../../models/worker_profile_model.dart';
import '../../providers/auth_provider.dart';
import '../../providers/chat_providers.dart';
import '../../providers/service_flow_providers.dart';
import '../../services/api_client.dart';
import '../../widgets/app_map.dart';
import '../../widgets/auth_guard.dart';
import '../../widgets/phone_actions.dart';
import '../chat/chat_screen.dart';
import 'edit_work_profile_screen.dart';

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
  bool _isSendingLocation = false;
  final Map<int, ({double lat, double lng})> _simulatedPositions = {};

  @override
  void dispose() {
    _locationTimer?.cancel();
    super.dispose();
  }

  void _syncLocationTimer(List<BookingModel> bookings) {
    final hasActiveUnpausedTrip = bookings.any(
      (b) =>
          b.status == 'OnTheWay' && !_pausedSharingBookingIds.contains(b.id),
    );
    if (hasActiveUnpausedTrip && _locationTimer == null) {
      _locationTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _pushLocationForActiveTrips(),
      );
    } else if (!hasActiveUnpausedTrip && _locationTimer != null) {
      _locationTimer?.cancel();
      _locationTimer = null;
    }
  }

  void _stopLiveLocationSharing(int bookingId) {
    setState(() {
      _pausedSharingBookingIds.add(bookingId);
      _locationTimer?.cancel();
      _locationTimer = null;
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

  Future<({double lat, double lng})?> _tryCurrentGpsPosition() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return null;
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return null;
      }
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.medium,
        timeLimit: const Duration(seconds: 3),
      );
      return (lat: pos.latitude, lng: pos.longitude);
    } catch (_) {
      return null;
    }
  }

  ({double lat, double lng}) _nextSimulatedPoint(
    BookingModel booking,
    WorkerProfileModel? profile,
  ) {
    final targetLat = booking.customerLat ?? 12.9716;
    final targetLng = booking.customerLng ?? 77.5946;
    final prev = _simulatedPositions[booking.id];
    final currentLat =
        prev?.lat ?? booking.workerLat ?? profile?.locationLat ?? (targetLat + 0.012);
    final currentLng =
        prev?.lng ?? booking.workerLng ?? profile?.locationLng ?? (targetLng + 0.012);

    // Move ~18% closer each tick so map markers visibly advance without overshooting.
    final nextLat = currentLat + (targetLat - currentLat) * 0.18;
    final nextLng = currentLng + (targetLng - currentLng) * 0.18;
    final next = (lat: nextLat, lng: nextLng);
    _simulatedPositions[booking.id] = next;
    return next;
  }

  Future<void> _pushLocationForActiveTrips({int? onlyBookingId}) async {
    if (!mounted || _isSendingLocation) return;
    final bookings = ref.read(bookingsProvider).valueOrNull ?? const [];
    final profile = ref.read(myWorkerProfileProvider).valueOrNull;
    final activeTrips = bookings.where(
      (b) =>
          b.status == 'OnTheWay' &&
          !_pausedSharingBookingIds.contains(b.id) &&
          (onlyBookingId == null || b.id == onlyBookingId),
    );
    if (activeTrips.isEmpty) return;

    _isSendingLocation = true;
    try {
      final gps = await _tryCurrentGpsPosition();
      for (final booking in activeTrips) {
        final coords = gps ?? _nextSimulatedPoint(booking, profile);
        try {
          await ref.read(bookingsProvider.notifier).pushWorkerLocation(
                bookingId: booking.id,
                workerLat: coords.lat,
                workerLng: coords.lng,
              );
        } catch (_) {
          // Next 5s tick will retry automatically.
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
    setState(() => _updatingBookingIds.add(booking.id));
    try {
      if (status == 'OnTheWay') {
        _pausedSharingBookingIds.remove(booking.id);
      }
      final updated = await ref
          .read(bookingsProvider.notifier)
          .updateStatus(bookingId: booking.id, status: status);
      if (status == 'OnTheWay') {
        await _pushLocationForActiveTrips(onlyBookingId: updated.id);
      } else if (status == 'Arrived' ||
          status == 'Completed' ||
          status == 'Rejected' ||
          status == 'Cancelled') {
        _pausedSharingBookingIds.remove(booking.id);
        _simulatedPositions.remove(booking.id);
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
    final conversationsAsync = ref.watch(conversationsProvider);
    final unreadMessagesCount = ref.watch(unreadCountProvider);
    final bookings = bookingsAsync.valueOrNull ?? const <BookingModel>[];
    _syncLocationTimer(bookings);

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
            _buildEarningsTab(profileAsync.valueOrNull, bookings),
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
                  Text(
                    'Profile completion: $pct%',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (profile.serviceArea.isNotEmpty)
                    Text(
                      '${profile.serviceArea} (${profile.serviceRadiusKm} km)',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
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
              const SizedBox(height: 16),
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
              const Spacer(),
              Text(
                '${booking.preferredDate} • ${booking.preferredTime}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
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
          if (booking.isActiveForContact &&
              (booking.customerPhone ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            PhoneActionRow(
              phone: booking.customerPhone!,
              contactLabel: booking.customerName,
              compact: true,
            ),
          ] else if (!booking.isActiveForContact)
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text(
                'Customer phone & location hidden for closed requests.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
          if (booking.serviceAddress != null &&
              booking.serviceAddress!.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  const Icon(Icons.location_on_outlined,
                      size: 16, color: AppColors.textSecondary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      booking.serviceAddress!,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (booking.isActiveForContact &&
              booking.customerLat != null &&
              booking.customerLng != null) ...[
            _buildStaticCustomerLocationPreview(booking),
            const SizedBox(height: 10),
          ],
          if (booking.status == 'OnTheWay')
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

  Widget _buildEarningsTab(
    WorkerProfileModel? profile,
    List<BookingModel> bookings,
  ) {
    final completed =
        bookings.where((b) => b.status == 'Completed').toList();
    final baseRate = profile?.startingPrice ?? 0;
    final estimatedTotal = completed.length * baseRate;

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
                'Estimated Completed Earnings',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 6),
              Text(
                '₹${estimatedTotal.toStringAsFixed(0)}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 30,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${completed.length} completed job(s) × ₹${baseRate.toStringAsFixed(0)} starting fee',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppColors.primaryDark,
                ),
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Instant bank payout integration coming soon.'),
                    ),
                  );
                },
                icon: const Icon(Icons.account_balance),
                label: const Text('Withdraw Payout'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Completed Jobs History',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        if (completed.isEmpty)
          _buildEmptyStateCard(
            icon: Icons.payments_outlined,
            title: 'No completed jobs yet',
            subtitle: 'Completed service bookings will appear here.',
          )
        else
          ...completed.map(
            (b) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFE8F5E9),
                  child: Icon(Icons.check, color: AppColors.primaryColor),
                ),
                title: Text('${b.serviceType} • ${b.customerName}'),
                subtitle: Text('${b.preferredDate} • ${b.preferredTime}'),
                trailing: Text(
                  '₹${baseRate.toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryColor,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildStaticCustomerLocationPreview(BookingModel booking) {
    final profile = ref.read(myWorkerProfileProvider).valueOrNull;
    final customerLat = booking.customerLat!;
    final customerLng = booking.customerLng!;
    final distanceKm = (profile?.locationLat != null &&
            profile?.locationLng != null)
        ? calculateDistanceKm(
            profile!.locationLat!,
            profile.locationLng!,
            customerLat,
            customerLng,
          )
        : null;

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
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AppMap(
              height: 150,
              initialCenter: AppLatLng(customerLat, customerLng),
              initialZoom: 15.0,
              markers: [
                AppMapMarker(
                  id: 'cust_static_${booking.id}',
                  position: AppLatLng(customerLat, customerLng),
                  title: booking.customerName.isEmpty
                      ? 'Customer location'
                      : booking.customerName,
                  color: AppMarkerColor.blue,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (distanceKm != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'Distance from your saved base: ${distanceKm.toStringAsFixed(1)} km',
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
              OutlinedButton.icon(
                onPressed: () => openGoogleMapsDirections(
                  context,
                  destLat: customerLat,
                  destLng: customerLng,
                ),
                icon: const Icon(Icons.directions, size: 16),
                label: const Text('Open in Google Maps'),
              ),
              if ((booking.customerPhone ?? '').trim().isNotEmpty)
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
                  ? 'Live location sharing stopped'
                  : 'Sharing your live location with the customer',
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
