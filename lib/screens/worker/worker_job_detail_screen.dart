import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/constants/app_colors.dart';
import '../../models/booking_model.dart';
import '../../models/worker_model.dart';
import '../../providers/chat_providers.dart';
import '../../providers/service_flow_providers.dart';
import '../../services/api_client.dart';
import '../../services/google_maps_api_service.dart';
import '../../widgets/app_map.dart';
import '../../widgets/phone_actions.dart';
import '../chat/chat_screen.dart';
import 'payout_details_screen.dart';

class WorkerJobDetailScreen extends ConsumerStatefulWidget {
  final int bookingId;

  const WorkerJobDetailScreen({super.key, required this.bookingId});

  @override
  ConsumerState<WorkerJobDetailScreen> createState() =>
      _WorkerJobDetailScreenState();
}

class _WorkerJobDetailScreenState extends ConsumerState<WorkerJobDetailScreen> {
  StreamSubscription<Position>? _positionSub;
  Timer? _syncTimer;
  AppLatLng? _workerLivePos;
  double? _workerHeading;
  bool _locationPermissionDenied = false;
  bool _isUpdatingStatus = false;
  bool _openingChat = false;

  DirectionsRouteResult? _routeResult;
  String? _lastRouteKey;
  DateTime? _seenWorkLocUpdatedAt;
  String? _lastKnownAddress;
  String? _lastKnownLandmark;

  @override
  void initState() {
    super.initState();
    _initWorkerLocation();
    _syncTimer = Timer.periodic(
      const Duration(seconds: 7),
      (_) => _refreshAndPushPosition(),
    );
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _syncTimer?.cancel();
    super.dispose();
  }

  LocationSettings _trackingLocationSettings() {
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

  Future<void> _initWorkerLocation() async {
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
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (!mounted) return;
        setState(() => _locationPermissionDenied = true);
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 5),
      );
      if (!mounted) return;
      setState(() {
        _workerLivePos = AppLatLng(pos.latitude, pos.longitude);
        _workerHeading = pos.heading >= 0 ? pos.heading : null;
        _locationPermissionDenied = false;
      });

      _positionSub = Geolocator.getPositionStream(
        locationSettings: _trackingLocationSettings(),
      ).listen(
        (pos) {
          if (!mounted) return;
          setState(() {
            _workerLivePos = AppLatLng(pos.latitude, pos.longitude);
            _workerHeading = pos.heading >= 0 ? pos.heading : null;
            _locationPermissionDenied = false;
          });
          _pushLiveIfActive();
        },
        onError: (_) {},
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _locationPermissionDenied = true);
    }
  }

  Future<void> _pushLiveIfActive() async {
    if (!mounted || _workerLivePos == null) return;
    final bookings = ref.read(bookingsProvider).valueOrNull ?? const [];
    final idx = bookings.indexWhere((b) => b.id == widget.bookingId);
    if (idx == -1) return;
    final booking = bookings[idx];
    if (booking.isTrackable) {
      try {
        await ref.read(bookingsProvider.notifier).pushWorkerLocation(
              bookingId: booking.id,
              workerLat: _workerLivePos!.lat,
              workerLng: _workerLivePos!.lng,
              workerHeading: _workerHeading,
            );
      } catch (_) {}
    }
  }

  Future<void> _refreshAndPushPosition() async {
    if (!mounted) return;
    await ref.read(bookingsProvider.notifier).refresh();
    await _pushLiveIfActive();
  }

  void _maybeFetchRoute(AppLatLng? workerOrigin, BookingModel booking) {
    final dest = getJobDestination(booking);
    if (!booking.showExactWorkLocation || workerOrigin == null || dest == null) {
      if (_routeResult != null || _lastRouteKey != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() {
            _routeResult = null;
            _lastRouteKey = null;
          });
        });
      }
      return;
    }

    final key =
        '${workerOrigin.lat.toStringAsFixed(3)},${workerOrigin.lng.toStringAsFixed(3)}->'
        '${dest.lat.toStringAsFixed(3)},${dest.lng.toStringAsFixed(3)}';
    if (key == _lastRouteKey) return;
    _lastRouteKey = key;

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
      setState(() => _routeResult = res);
    });
  }

  Future<void> _updateStatus(BookingModel booking, String status) async {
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
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PayoutDetailsScreen(existingProfile: profile),
          ),
        );
        return;
      }
    }
    setState(() => _isUpdatingStatus = true);
    try {
      await ref
          .read(bookingsProvider.notifier)
          .updateStatus(bookingId: booking.id, status: status);
      if ((status == 'Accepted' || status == 'OnTheWay') &&
          _workerLivePos != null) {
        try {
          await ref.read(bookingsProvider.notifier).pushWorkerLocation(
                bookingId: booking.id,
                workerLat: _workerLivePos!.lat,
                workerLng: _workerLivePos!.lng,
              );
        } catch (_) {}
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Updated job #${booking.id} to $status.'),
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
    } finally {
      if (mounted) {
        setState(() => _isUpdatingStatus = false);
      }
    }
  }

  Future<void> _openChat(BookingModel booking) async {
    setState(() => _openingChat = true);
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
        setState(() => _openingChat = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bookingsAsync = ref.watch(bookingsProvider);
    final profile = ref.watch(myWorkerProfileProvider).valueOrNull;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Job Details'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refreshAndPushPosition,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: bookingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              _lastKnownAddress != null
                  ? 'Connection lost. Last known work address: $_lastKnownAddress'
                  : err.toString(),
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.errorColor),
            ),
          ),
        ),
        data: (bookings) {
          final idx = bookings.indexWhere((b) => b.id == widget.bookingId);
          if (idx == -1) {
            return const Center(child: Text('Booking not found.'));
          }
          final booking = bookings[idx];

          if (booking.showExactWorkLocation &&
              booking.workLocationUpdatedAt != null) {
            if (_seenWorkLocUpdatedAt == null) {
              _seenWorkLocUpdatedAt = booking.workLocationUpdatedAt;
            } else if (booking.workLocationUpdatedAt!
                .isAfter(_seenWorkLocUpdatedAt!)) {
              _seenWorkLocUpdatedAt = booking.workLocationUpdatedAt;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Work location was updated by customer — pin and route refreshed.',
                    ),
                    backgroundColor: Colors.orange,
                  ),
                );
              });
            }
          }

          if (booking.showExactWorkLocation &&
              (booking.effectiveWorkAddress ?? '').trim().isNotEmpty) {
            _lastKnownAddress = booking.effectiveWorkAddress!.trim();
            _lastKnownLandmark = booking.workLandmark?.trim();
          } else if (!booking.isActiveForContact) {
            _lastKnownAddress = null;
            _lastKnownLandmark = null;
          }

          final workerOrigin = _workerLivePos ??
              ((profile?.locationLat != null && profile?.locationLng != null)
                  ? AppLatLng(profile!.locationLat!, profile.locationLng!)
                  : null);

          _maybeFetchRoute(workerOrigin, booking);

          final isPending = booking.status == 'Requested';
          final isExact = booking.showExactWorkLocation;

          final targetLat = isExact
              ? booking.effectiveWorkLat
              : (isPending ? booking.approxLat : null);
          final targetLng = isExact
              ? booking.effectiveWorkLng
              : (isPending ? booking.approxLng : null);

          final computedDistKm = _routeResult?.distanceKm ??
              ((workerOrigin != null && targetLat != null && targetLng != null)
                  ? calculateDistanceKm(
                      workerOrigin.lat,
                      workerOrigin.lng,
                      targetLat,
                      targetLng,
                    )
                  : booking.distanceKm);

          final markers = <AppMapMarker>[
            if (isExact && booking.hasExactWorkLocation)
              AppMapMarker(
                id: 'work_pin_${booking.id}',
                position: AppLatLng(
                  booking.effectiveWorkLat!,
                  booking.effectiveWorkLng!,
                ),
                title: 'Work Location',
                snippet: booking.effectiveWorkAddress,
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
                id: 'approx_area_${booking.id}',
                center: AppLatLng(booking.approxLat!, booking.approxLng!),
                radiusMeters: 500,
              ),
          ];

          final routePoints = (_routeResult != null &&
                  _routeResult!.points.length >= 2)
              ? _routeResult!.points
              : [
                  if (workerOrigin != null) workerOrigin,
                  if (booking.hasExactWorkLocation)
                    AppLatLng(
                      booking.effectiveWorkLat!,
                      booking.effectiveWorkLng!,
                    ),
                ];

          final polylines = <AppMapPolyline>[
            if (isExact && workerOrigin != null && routePoints.length >= 2)
              AppMapPolyline(
                id: 'worker_to_work_${booking.id}',
                points: routePoints,
                color: AppColors.primaryColor,
                width: 4.5,
              ),
          ];

          final fitPoints = <AppLatLng>[
            if (isExact && booking.hasExactWorkLocation)
              AppLatLng(booking.effectiveWorkLat!, booking.effectiveWorkLng!),
            if (isExact && workerOrigin != null) workerOrigin,
            if (isPending && booking.hasApproxArea)
              AppLatLng(booking.approxLat!, booking.approxLng!),
          ];

          final mapCenter = isExact && booking.hasExactWorkLocation
              ? AppLatLng(booking.effectiveWorkLat!, booking.effectiveWorkLng!)
              : (isPending && booking.hasApproxArea
                  ? AppLatLng(booking.approxLat!, booking.approxLng!)
                  : const AppLatLng(12.9716, 77.5946));

          final displayAddr = isExact
              ? (booking.effectiveWorkAddress ?? _lastKnownAddress ?? '')
              : '';
          final displayLandmark = isExact
              ? (booking.workLandmark ?? _lastKnownLandmark ?? '')
              : '';

          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_locationPermissionDenied && booking.isActiveForContact)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.amber.shade200),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.location_off_outlined,
                            size: 18, color: Colors.orange),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            profile?.locationLat != null
                                ? 'Location permission denied. Calculating distance from your saved base location; Open in Google Maps still works.'
                                : 'Location permission denied. Enable GPS for live distance & route, or use Open in Google Maps.',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (isExact && booking.workLocationUpdatedAt != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.orange.shade200),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.edit_location_alt,
                            size: 18, color: Colors.orange),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Work location was updated by the customer.',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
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
                      Row(
                        children: [
                          Chip(label: Text(booking.displayStatus)),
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
                      const SizedBox(height: 8),
                      Text(
                        booking.serviceType,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(booking.description),
                      const Divider(height: 22),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Customer: ${booking.customerName.isEmpty ? 'Customer #${booking.customerId}' : booking.customerName}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Chat',
                            onPressed: _openingChat
                                ? null
                                : () => _openChat(booking),
                            icon: const Icon(
                              Icons.chat_outlined,
                              color: AppColors.primaryColor,
                            ),
                          ),
                        ],
                      ),
                      if (canShowCustomerPhone(booking.status) &&
                          (booking.customerPhone ?? '').trim().isNotEmpty)
                        PhoneActionRow(
                          phone: booking.customerPhone!,
                          contactLabel: booking.customerName,
                        )
                      else if (isPending)
                        const Text(
                          'Phone number is shown after you accept the job',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        )
                      else if (!booking.isActiveForContact)
                        const Text(
                          'Customer phone & location hidden for closed requests.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (booking.isActiveForContact)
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
                        Text(
                          isPending
                              ? 'Approximate Work Area (~500m)'
                              : 'Work Location & Route',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (AppMap.isMapAvailable &&
                            ((isPending && booking.hasApproxArea) ||
                                (isExact && booking.hasExactWorkLocation))) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: AppMap(
                              height: 220,
                              initialCenter: mapCenter,
                              initialZoom: isPending ? 14.2 : 14.8,
                              markers: markers,
                              circles: circles,
                              polylines: polylines,
                              fitBoundsPoints: fitPoints,
                              myLocationEnabled:
                                  isExact && !_locationPermissionDenied,
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        if (isPending) ...[
                          Row(
                            children: [
                              const Icon(
                                Icons.location_searching,
                                size: 16,
                                color: AppColors.primaryColor,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  (booking.workLocality ?? '').isNotEmpty
                                      ? 'Area: ${booking.workLocality}'
                                      : 'Approximate neighborhood only',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w500),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Exact pin, address, landmark & route unlock after you accept.',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ] else if (isExact) ...[
                          if (displayAddr.isNotEmpty)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                  Icons.location_on_outlined,
                                  size: 16,
                                  color: AppColors.primaryColor,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    displayAddr,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                          if (displayLandmark.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                  Icons.signpost_outlined,
                                  size: 16,
                                  color: AppColors.textSecondary,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Landmark: $displayLandmark',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                        if (computedDistKm != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            isExact && _routeResult != null
                                ? 'Distance: ${formatDistanceKm(computedDistKm)} • ETA ${_routeResult!.durationText}'
                                : 'Distance: ~${formatDistanceKm(computedDistKm)}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ],
                        if (booking.isTrackable) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.primaryColor
                                  .withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppColors.primaryColor
                                    .withValues(alpha: 0.3),
                              ),
                            ),
                            child: const Row(
                              children: [
                                Icon(Icons.gps_fixed,
                                    size: 16, color: AppColors.primaryColor),
                                SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Your live location is shared with the customer until the job is completed',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.primaryDark,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (isExact) ...[
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ElevatedButton.icon(
                                onPressed: () =>
                                    openJobInGoogleMaps(context, booking),
                                icon: const Icon(Icons.directions, size: 18),
                                label: const Text('Open in Google Maps'),
                              ),
                              if (canShowCustomerPhone(booking.status) &&
                                  (booking.customerPhone ?? '')
                                      .trim()
                                      .isNotEmpty)
                                OutlinedButton.icon(
                                  onPressed: () => launchPhoneCall(
                                    context,
                                    phone: booking.customerPhone!,
                                    label: booking.customerName,
                                  ),
                                  icon: const Icon(Icons.call, size: 18),
                                  label: const Text('Call customer'),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                const SizedBox(height: 18),
                if (booking.status == 'Requested')
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _isUpdatingStatus
                              ? null
                              : () => _updateStatus(booking, 'Rejected'),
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
                          onPressed: _isUpdatingStatus
                              ? null
                              : () => _updateStatus(booking, 'Accepted'),
                          child: const Text('Accept'),
                        ),
                      ),
                    ],
                  )
                else if (booking.status == 'Accepted')
                  ElevatedButton.icon(
                    onPressed: _isUpdatingStatus
                        ? null
                        : () => _updateStatus(booking, 'OnTheWay'),
                    icon: const Icon(Icons.navigation),
                    label: const Text('Start trip'),
                  )
                else if (booking.status == 'OnTheWay')
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _isUpdatingStatus
                              ? null
                              : () => _updateStatus(booking, 'Arrived'),
                          icon: const Icon(Icons.location_on),
                          label: const Text("I've arrived"),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _isUpdatingStatus
                              ? null
                              : () => _updateStatus(booking, 'Completed'),
                          icon: const Icon(Icons.check),
                          label: const Text('Mark complete'),
                        ),
                      ),
                    ],
                  )
                else if (booking.status == 'Arrived')
                  ElevatedButton.icon(
                    onPressed: _isUpdatingStatus
                        ? null
                        : () => _updateStatus(booking, 'Completed'),
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Mark complete'),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
