import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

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

class MapScreen extends ConsumerStatefulWidget {
  final int? bookingId;

  const MapScreen({super.key, this.bookingId});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  bool _openingChat = false;
  DirectionsRouteResult? _routeResult;
  String? _lastRouteKey;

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

  void _maybeFetchRoute(
    AppLatLng? workerPoint,
    JobDestination? workDest,
    bool isAcceptedOrActive,
  ) {
    if (!isAcceptedOrActive || workerPoint == null || workDest == null) {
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
        '${workerPoint.lat.toStringAsFixed(3)},${workerPoint.lng.toStringAsFixed(3)}->'
        '${workDest.lat.toStringAsFixed(3)},${workDest.lng.toStringAsFixed(3)}';
    if (key == _lastRouteKey) return;
    _lastRouteKey = key;

    ref
        .read(googleMapsApiServiceProvider)
        .getDirectionsRoute(
          originLat: workerPoint.lat,
          originLng: workerPoint.lng,
          destLat: workDest.lat,
          destLng: workDest.lng,
        )
        .then((result) {
      if (!mounted) return;
      setState(() => _routeResult = result);
    });
  }

  String _etaText(
    BookingTrackingModel tracking,
    double? distanceKm,
    DirectionsRouteResult? route,
  ) {
    switch (tracking.status) {
      case 'Requested':
        return 'Waiting for the worker to accept';
      case 'Accepted':
        if (route != null) {
          return 'Accepted • ${formatDistanceKm(route.distanceKm)} • ETA ${route.durationText}';
        }
        if (distanceKm != null) {
          return 'Accepted • ${formatDistanceKm(distanceKm)} • Live tracking active';
        }
        return 'Accepted • Live tracking active';
      case 'Arrived':
        return 'Worker arrived at the work location';
      case 'Completed':
        return 'Service completed';
      case 'Cancelled':
        return 'Booking cancelled';
      case 'Rejected':
        return 'Booking declined';
      case 'OnTheWay':
        if (route != null) {
          return '${formatDistanceKm(route.distanceKm)} away • ETA ${route.durationText}';
        }
        if (distanceKm == null) return 'On the way';
        final minutes = ((distanceKm / 25.0) * 60).ceil().clamp(1, 90);
        return '${formatDistanceKm(distanceKm)} away • ETA ~$minutes min';
      default:
        return tracking.displayStatus;
    }
  }

  String _workerLastUpdatedText(BookingTrackingModel tracking) {
    if (!tracking.isAcceptedOrActive) return '';
    final updated = tracking.workerLocationUpdatedAt;
    if (updated == null || !tracking.hasLiveLocation) {
      return 'Worker location is updating...';
    }
    final ageSec = DateTime.now().difference(updated.toLocal()).inSeconds;
    if (ageSec >= 60) {
      return 'Worker location is updating...';
    }
    final timeStr = DateFormat('h:mm:ss a').format(updated.toLocal());
    if (ageSec < 5) {
      return 'Last updated: just now ($timeStr)';
    }
    return 'Last updated: ${ageSec}s ago ($timeStr)';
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
                  'No booking selected for tracking.',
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
        title: const Text('Work Site Tracking'),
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
          final workDest = getTrackingDestination(tracking);
          final workPoint =
              workDest != null ? AppLatLng(workDest.lat, workDest.lng) : null;
          final isRequested = tracking.status == 'Requested';
          final baseWorkerPoint = _staticBaseLatLng(tracking);
          final liveWorkerPoint = _liveWorkerLatLng(tracking);
          final displayedWorkerPoint =
              isRequested ? baseWorkerPoint : liveWorkerPoint;

          _maybeFetchRoute(
            liveWorkerPoint,
            workDest,
            tracking.isAcceptedOrActive,
          );

          final distanceKm = _routeResult?.distanceKm ??
              ((displayedWorkerPoint != null && workPoint != null)
                  ? calculateDistanceKm(
                      workPoint.lat,
                      workPoint.lng,
                      displayedWorkerPoint.lat,
                      displayedWorkerPoint.lng,
                    )
                  : null);

          final markers = <AppMapMarker>[
            if (workPoint != null)
              AppMapMarker(
                id: 'work_location',
                position: workPoint,
                title: 'Work Location',
                snippet: tracking.workAddress,
                color: AppMarkerColor.red,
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

          final routePoints = (_routeResult != null &&
                  _routeResult!.points.length >= 2)
              ? _routeResult!.points
              : [
                  if (liveWorkerPoint != null) liveWorkerPoint,
                  if (workPoint != null) workPoint,
                ];

          final polylines = <AppMapPolyline>[
            if (tracking.isAcceptedOrActive &&
                liveWorkerPoint != null &&
                routePoints.length >= 2)
              AppMapPolyline(
                id: 'route',
                points: routePoints,
                color: AppColors.primaryColor,
                width: 4.5,
              ),
          ];

          final fitPoints = <AppLatLng>[
            if (workPoint != null) workPoint,
            if (displayedWorkerPoint != null) displayedWorkerPoint,
          ];

          final workerInitial = tracking.workerName.trim().isNotEmpty
              ? tracking.workerName.trim()[0].toUpperCase()
              : 'W';
          final lastUpdatedText = _workerLastUpdatedText(tracking);

          return Column(
            children: [
              Expanded(
                child: (AppMap.isMapAvailable && workPoint != null)
                    ? Stack(
                        children: [
                          AppMap(
                            initialCenter: workPoint,
                            initialZoom: 13.5,
                            markers: markers,
                            polylines: polylines,
                            fitBoundsPoints: fitPoints,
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
                                      color:
                                          Colors.black.withValues(alpha: 0.12),
                                      blurRadius: 8,
                                    ),
                                  ],
                                ),
                                child: const Row(
                                  children: [
                                    Icon(Icons.hourglass_top,
                                        color: Colors.orange),
                                    SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Waiting for the worker to accept. Showing worker base location only.',
                                        style: TextStyle(
                                            fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      )
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isRequested
                                    ? Icons.hourglass_top
                                    : Icons.directions_car_outlined,
                                size: 48,
                                color: AppColors.primaryColor,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                isRequested
                                    ? 'Waiting for the worker to accept.'
                                    : _etaText(
                                        tracking,
                                        distanceKm,
                                        _routeResult,
                                      ),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if ((tracking.workAddress ?? '').isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  tracking.workAddress!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 6),
                              const Text(
                                'Use "Open in Google Maps" below for turn-by-turn directions.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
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
                      if ((tracking.workAddress ?? '').trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.work_outline,
                                size: 16, color: AppColors.textSecondary),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                tracking.workLandmark != null &&
                                        tracking.workLandmark!.isNotEmpty
                                    ? '${tracking.workAddress!} (${tracking.workLandmark!})'
                                    : tracking.workAddress!,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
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
                              _etaText(tracking, distanceKm, _routeResult),
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (lastUpdatedText.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          lastUpdatedText,
                          style: TextStyle(
                            fontSize: 12,
                            color: lastUpdatedText.contains('updating')
                                ? Colors.deepOrange
                                : AppColors.textSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: workDest == null
                                ? () {
                                    debugPrint(
                                      'ERROR: Tracking screen missing destination for booking #${tracking.bookingId}',
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Work location not available, contact support',
                                        ),
                                        backgroundColor: AppColors.errorColor,
                                      ),
                                    );
                                  }
                                : () => openGoogleMapsDirections(
                                      context,
                                      destLat: workDest.lat,
                                      destLng: workDest.lng,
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
