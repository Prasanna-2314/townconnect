import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/constants/app_colors.dart';
import '../../models/booking_model.dart';
import '../../models/worker_model.dart';
import '../../providers/chat_providers.dart';
import '../../providers/service_flow_providers.dart';
import '../../services/api_client.dart';
import '../../widgets/app_map.dart';
import '../../widgets/phone_actions.dart';
import '../chat/chat_screen.dart';

class MapScreen extends ConsumerStatefulWidget {
  final int? bookingId;

  const MapScreen({super.key, this.bookingId});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  static const AppLatLng _bangaloreFallback = AppLatLng(12.9716, 77.5946);

  AppLatLng? _deviceCustomerLatLng;
  String? _locationBanner;
  bool _openingChat = false;

  @override
  void initState() {
    super.initState();
    _resolveDeviceCustomerPosition();
  }

  Future<void> _resolveDeviceCustomerPosition() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (!mounted) return;
        setState(() {
          _locationBanner =
              'GPS is turned off — showing booking / default neighborhood location.';
        });
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (!mounted) return;
        setState(() {
          _locationBanner =
              'Location permission denied — using saved / default neighborhood location.';
        });
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.medium,
        timeLimit: const Duration(seconds: 4),
      );
      if (!mounted) return;
      setState(() {
        _deviceCustomerLatLng = AppLatLng(pos.latitude, pos.longitude);
        _locationBanner = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _locationBanner =
            'Live GPS unavailable — using saved / default neighborhood location.';
      });
    }
  }

  AppLatLng _effectiveCustomerLatLng(BookingTrackingModel tracking) {
    if (tracking.customerLat != null && tracking.customerLng != null) {
      return AppLatLng(tracking.customerLat!, tracking.customerLng!);
    }
    if (_deviceCustomerLatLng != null) {
      return _deviceCustomerLatLng!;
    }
    return _bangaloreFallback;
  }

  AppLatLng? _staticBaseLatLng(BookingTrackingModel tracking) {
    if (tracking.workerBaseLat != null && tracking.workerBaseLng != null) {
      return AppLatLng(tracking.workerBaseLat!, tracking.workerBaseLng!);
    }
    return null;
  }

  AppLatLng? _liveWorkerLatLng(BookingTrackingModel tracking) {
    if (!tracking.isAcceptedOrActive) {
      return null;
    }
    if (tracking.workerLat != null && tracking.workerLng != null) {
      return AppLatLng(tracking.workerLat!, tracking.workerLng!);
    }
    return _staticBaseLatLng(tracking);
  }

  String _etaText(BookingTrackingModel tracking, double? distanceKm) {
    switch (tracking.status) {
      case 'Requested':
        return 'Waiting for the worker to accept';
      case 'Accepted':
        if (distanceKm != null) {
          return 'Accepted • ${distanceKm.toStringAsFixed(2)} km away • Preparing trip';
        }
        return 'Accepted • Preparing to start trip';
      case 'Arrived':
        return 'Arrived at your location';
      case 'Completed':
        return 'Service completed';
      case 'Cancelled':
        return 'Booking cancelled';
      case 'Rejected':
        return 'Booking declined';
      case 'OnTheWay':
        if (distanceKm == null) return 'On the way';
        final minutes = ((distanceKm / 25.0) * 60).ceil().clamp(1, 90);
        return '${distanceKm.toStringAsFixed(2)} km away • ETA ~$minutes min';
      default:
        return tracking.displayStatus;
    }
  }

  Future<void> _openChatWithWorker(BookingTrackingModel tracking) async {
    final workerUserId = tracking.workerUserId;
    if (workerUserId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Worker chat account is unavailable.')),
      );
      return;
    }

    setState(() => _openingChat = true);
    try {
      final conv = await ref
          .read(conversationsProvider.notifier)
          .openOrCreateConversation(
            otherUserId: workerUserId,
            bookingId: tracking.bookingId,
          );
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            conversationId: conv.id,
            otherUserName: tracking.workerName.isEmpty
                ? 'Worker'
                : tracking.workerName,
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
    final bookingId = widget.bookingId;
    if (bookingId == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Track Service')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.map_outlined,
                    size: 56, color: AppColors.textSecondary),
                const SizedBox(height: 12),
                const Text(
                  'No booking selected for live tracking.',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Back'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final trackingAsync = ref.watch(trackingProvider(bookingId));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Live Service Tracking'),
        actions: [
          IconButton(
            tooltip: 'Refresh tracking',
            onPressed: () => ref.invalidate(trackingProvider(bookingId)),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: trackingAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline,
                    size: 48, color: AppColors.errorColor),
                const SizedBox(height: 12),
                Text(
                  err.toString(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.errorColor),
                ),
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: () => ref.invalidate(trackingProvider(bookingId)),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
        data: (tracking) {
          final customerPoint = _effectiveCustomerLatLng(tracking);
          final isRequested = tracking.status == 'Requested';
          final baseWorkerPoint = _staticBaseLatLng(tracking);
          final liveWorkerPoint = _liveWorkerLatLng(tracking);

          final displayedWorkerPoint =
              isRequested ? baseWorkerPoint : liveWorkerPoint;

          final distanceKm = displayedWorkerPoint != null
              ? calculateDistanceKm(
                  customerPoint.lat,
                  customerPoint.lng,
                  displayedWorkerPoint.lat,
                  displayedWorkerPoint.lng,
                )
              : null;

          final markers = <AppMapMarker>[
            AppMapMarker(
              id: 'customer',
              position: customerPoint,
              title: 'Your Location',
              color: AppMarkerColor.blue,
            ),
            if (isRequested && baseWorkerPoint != null)
              AppMapMarker(
                id: 'worker_base',
                position: baseWorkerPoint,
                title: '${tracking.workerName} (Base location)',
                snippet: 'Static profile location',
                color: AppMarkerColor.orange,
                badgeLabel: 'B',
              )
            else if (!isRequested && liveWorkerPoint != null)
              AppMapMarker(
                id: 'worker_live',
                position: liveWorkerPoint,
                title: tracking.workerName,
                snippet: tracking.displayStatus,
                color: AppMarkerColor.green,
                badgeLabel: tracking.workerName.isNotEmpty
                    ? tracking.workerName[0].toUpperCase()
                    : 'W',
              ),
          ];

          final polylines = <AppMapPolyline>[
            if (tracking.isAcceptedOrActive && liveWorkerPoint != null)
              AppMapPolyline(
                id: 'route',
                points: [customerPoint, liveWorkerPoint],
                color: AppColors.primaryColor,
                width: 4.5,
              ),
          ];

          final fitPoints = <AppLatLng>[
            customerPoint,
            if (displayedWorkerPoint != null) displayedWorkerPoint,
          ];

          final workerInitial = tracking.workerName.trim().isNotEmpty
              ? tracking.workerName.trim()[0].toUpperCase()
              : 'W';

          return Column(
            children: [
              if (_locationBanner != null)
                Container(
                  width: double.infinity,
                  color: Colors.amber.shade50,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline,
                          size: 16, color: Colors.orange),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _locationBanner!,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: Stack(
                  children: [
                    AppMap(
                      initialCenter: customerPoint,
                      initialZoom: 13.5,
                      markers: markers,
                      polylines: polylines,
                      fitBoundsPoints: fitPoints,
                      myLocationEnabled: true,
                    ),
                    if (isRequested)
                      Positioned(
                        top: 16,
                        left: 16,
                        right: 16,
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.12),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.hourglass_top, color: Colors.orange),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Waiting for the worker to accept. Showing worker base location only.',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 12,
                      offset: const Offset(0, -4),
                    ),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 22,
                            backgroundColor: AppColors.primaryColor,
                            child: Text(
                              workerInitial,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tracking.workerName.isEmpty
                                      ? 'Assigned Worker'
                                      : tracking.workerName,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  tracking.workerProfession,
                                  style: const TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Chip(
                            label: Text(
                              tracking.displayStatus,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                color: AppColors.primaryDark,
                              ),
                            ),
                            backgroundColor:
                                AppColors.primaryColor.withValues(alpha: 0.12),
                          ),
                        ],
                      ),
                      if ((tracking.workerPhone ?? '').trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        PhoneActionRow(
                          phone: tracking.workerPhone!,
                          contactLabel: tracking.workerName,
                          compact: true,
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Icon(
                            Icons.schedule,
                            size: 16,
                            color: AppColors.primaryColor,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _etaText(tracking, distanceKm),
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (displayedWorkerPoint != null)
                            OutlinedButton.icon(
                              onPressed: () => openGoogleMapsDirections(
                                context,
                                originLat: displayedWorkerPoint.lat,
                                originLng: displayedWorkerPoint.lng,
                                destLat: customerPoint.lat,
                                destLng: customerPoint.lng,
                              ),
                              icon: const Icon(Icons.directions, size: 18),
                              label: const Text('Open in Google Maps'),
                            ),
                          OutlinedButton.icon(
                            onPressed: _openingChat
                                ? null
                                : () => _openChatWithWorker(tracking),
                            icon: _openingChat
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.chat_outlined, size: 18),
                            label: const Text('Chat'),
                          ),
                          ElevatedButton.icon(
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.arrow_back, size: 18),
                            label: const Text('Back'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
