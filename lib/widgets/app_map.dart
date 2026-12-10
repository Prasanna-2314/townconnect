import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' as fmap;
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:latlong2/latlong.dart' as ll;

import '../core/config/app_config.dart';
import '../core/constants/app_colors.dart';
import '../services/maps_loader.dart';

class AppLatLng {
  final double lat;
  final double lng;

  const AppLatLng(this.lat, this.lng);
}

enum AppMarkerColor { green, blue, red, orange }

class AppMapMarker {
  final String id;
  final AppLatLng position;
  final String title;
  final String? snippet;
  final AppMarkerColor color;
  final String? badgeLabel;
  final VoidCallback? onTap;

  const AppMapMarker({
    required this.id,
    required this.position,
    required this.title,
    this.snippet,
    this.color = AppMarkerColor.green,
    this.badgeLabel,
    this.onTap,
  });
}

class AppMapPolyline {
  final String id;
  final List<AppLatLng> points;
  final Color color;
  final double width;

  const AppMapPolyline({
    required this.id,
    required this.points,
    this.color = AppColors.primaryColor,
    this.width = 4.5,
  });
}

class AppMap extends StatefulWidget {
  final AppLatLng initialCenter;
  final double initialZoom;
  final List<AppMapMarker> markers;
  final List<AppMapPolyline> polylines;
  final List<AppLatLng>? fitBoundsPoints;
  final ValueChanged<AppLatLng>? onTap;
  final bool myLocationEnabled;
  final double? height;

  const AppMap({
    super.key,
    required this.initialCenter,
    this.initialZoom = 14.0,
    this.markers = const [],
    this.polylines = const [],
    this.fitBoundsPoints,
    this.onTap,
    this.myLocationEnabled = false,
    this.height,
  });

  @override
  State<AppMap> createState() => _AppMapState();
}

class _AppMapState extends State<AppMap> {
  gmaps.GoogleMapController? _googleController;
  final fmap.MapController _osmController = fmap.MapController();
  bool _osmReady = false;

  bool get _useOsmFallback =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  bool get _isGoogleKeyMissing {
    if (_useOsmFallback) return false;
    if (AppConfig.googleMapsApiKey.trim().isEmpty) return true;
    if (kIsWeb && !MapsLoaderState.webScriptLoaded) return true;
    return false;
  }

  @override
  void didUpdateWidget(covariant AppMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_boundsChanged(oldWidget.fitBoundsPoints, widget.fitBoundsPoints)) {
      _applyCameraFit();
    }
  }

  @override
  void dispose() {
    _googleController?.dispose();
    super.dispose();
  }

  bool _boundsChanged(List<AppLatLng>? a, List<AppLatLng>? b) {
    if (identical(a, b)) return false;
    if (a == null || b == null || a.length != b.length) return true;
    for (var i = 0; i < a.length; i++) {
      if ((a[i].lat - b[i].lat).abs() > 0.00001 ||
          (a[i].lng - b[i].lng).abs() > 0.00001) {
        return true;
      }
    }
    return false;
  }

  void _applyCameraFit() {
    final pts = widget.fitBoundsPoints;
    if (pts == null || pts.isEmpty) return;

    if (_useOsmFallback) {
      if (!_osmReady || !mounted) return;
      try {
        if (pts.length == 1) {
          _osmController.move(
            ll.LatLng(pts.first.lat, pts.first.lng),
            widget.initialZoom,
          );
          return;
        }
        final osmPts = pts.map((p) => ll.LatLng(p.lat, p.lng)).toList();
        final bounds = fmap.LatLngBounds.fromPoints(osmPts);
        if ((bounds.north - bounds.south).abs() < 0.0003 &&
            (bounds.east - bounds.west).abs() < 0.0003) {
          _osmController.move(osmPts.first, 15.0);
        } else {
          _osmController.fitCamera(
            fmap.CameraFit.bounds(
              bounds: bounds,
              padding: const EdgeInsets.all(64),
              maxZoom: 16.0,
            ),
          );
        }
      } catch (_) {}
      return;
    }

    final controller = _googleController;
    if (controller == null) return;
    try {
      if (pts.length == 1) {
        controller.animateCamera(
          gmaps.CameraUpdate.newLatLngZoom(
            gmaps.LatLng(pts.first.lat, pts.first.lng),
            widget.initialZoom,
          ),
        );
        return;
      }
      var minLat = pts.first.lat;
      var maxLat = pts.first.lat;
      var minLng = pts.first.lng;
      var maxLng = pts.first.lng;
      for (final p in pts) {
        if (p.lat < minLat) minLat = p.lat;
        if (p.lat > maxLat) maxLat = p.lat;
        if (p.lng < minLng) minLng = p.lng;
        if (p.lng > maxLng) maxLng = p.lng;
      }
      if ((maxLat - minLat).abs() < 0.0003 &&
          (maxLng - minLng).abs() < 0.0003) {
        controller.animateCamera(
          gmaps.CameraUpdate.newLatLngZoom(
            gmaps.LatLng(pts.first.lat, pts.first.lng),
            15.0,
          ),
        );
      } else {
        controller.animateCamera(
          gmaps.CameraUpdate.newLatLngBounds(
            gmaps.LatLngBounds(
              southwest: gmaps.LatLng(minLat, minLng),
              northeast: gmaps.LatLng(maxLat, maxLng),
            ),
            64,
          ),
        );
      }
    } catch (_) {}
  }

  double _googleHue(AppMarkerColor color) {
    switch (color) {
      case AppMarkerColor.green:
        return gmaps.BitmapDescriptor.hueGreen;
      case AppMarkerColor.blue:
        return gmaps.BitmapDescriptor.hueAzure;
      case AppMarkerColor.red:
        return gmaps.BitmapDescriptor.hueRed;
      case AppMarkerColor.orange:
        return gmaps.BitmapDescriptor.hueOrange;
    }
  }

  Color _flutterColor(AppMarkerColor color) {
    switch (color) {
      case AppMarkerColor.green:
        return AppColors.primaryColor;
      case AppMarkerColor.blue:
        return Colors.blue;
      case AppMarkerColor.red:
        return AppColors.errorColor;
      case AppMarkerColor.orange:
        return Colors.orange;
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget mapWidget;
    if (_useOsmFallback) {
      mapWidget = _buildOsmMap();
    } else if (_isGoogleKeyMissing) {
      mapWidget = _buildMissingKeyView();
    } else {
      mapWidget = _buildGoogleMap();
    }

    if (widget.height != null) {
      return SizedBox(height: widget.height, child: mapWidget);
    }
    return mapWidget;
  }

  Widget _buildMissingKeyView() {
    final detail = MapsLoaderState.webLoadError ??
        'Run with --dart-define=GOOGLE_MAPS_API_KEY=<your_key> (or set android/secrets.properties for Android).';
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade300),
      ),
      padding: const EdgeInsets.all(16),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.map_outlined,
                size: 40,
                color: AppColors.primaryColor,
              ),
              const SizedBox(height: 8),
              const Text(
                'Google Maps key not configured',
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 6),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              if (widget.markers.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.center,
                  children: widget.markers.map((m) {
                    return ActionChip(
                      avatar: Icon(
                        Icons.location_on,
                        size: 16,
                        color: _flutterColor(m.color),
                      ),
                      label: Text(
                        '${m.title} (${m.position.lat.toStringAsFixed(3)}, ${m.position.lng.toStringAsFixed(3)})',
                        style: const TextStyle(fontSize: 11),
                      ),
                      onPressed: m.onTap,
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGoogleMap() {
    final markers = widget.markers.map((m) {
      return gmaps.Marker(
        markerId: gmaps.MarkerId(m.id),
        position: gmaps.LatLng(m.position.lat, m.position.lng),
        infoWindow: gmaps.InfoWindow(title: m.title, snippet: m.snippet),
        icon: gmaps.BitmapDescriptor.defaultMarkerWithHue(_googleHue(m.color)),
        onTap: m.onTap,
      );
    }).toSet();

    final polylines = widget.polylines.map((p) {
      return gmaps.Polyline(
        polylineId: gmaps.PolylineId(p.id),
        points: p.points.map((pt) => gmaps.LatLng(pt.lat, pt.lng)).toList(),
        color: p.color,
        width: p.width.round(),
      );
    }).toSet();

    return gmaps.GoogleMap(
      initialCameraPosition: gmaps.CameraPosition(
        target: gmaps.LatLng(widget.initialCenter.lat, widget.initialCenter.lng),
        zoom: widget.initialZoom,
      ),
      markers: markers,
      polylines: polylines,
      myLocationEnabled: widget.myLocationEnabled,
      myLocationButtonEnabled: widget.myLocationEnabled,
      onMapCreated: (controller) {
        _googleController = controller;
        _applyCameraFit();
      },
      onTap: widget.onTap == null
          ? null
          : (pos) => widget.onTap!(AppLatLng(pos.latitude, pos.longitude)),
    );
  }

  Widget _buildOsmMap() {
    return fmap.FlutterMap(
      mapController: _osmController,
      options: fmap.MapOptions(
        initialCenter:
            ll.LatLng(widget.initialCenter.lat, widget.initialCenter.lng),
        initialZoom: widget.initialZoom,
        onMapReady: () {
          _osmReady = true;
          _applyCameraFit();
        },
        onTap: widget.onTap == null
            ? null
            : (_, pos) => widget.onTap!(AppLatLng(pos.latitude, pos.longitude)),
      ),
      children: [
        fmap.TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.villageconnect.app',
        ),
        if (widget.polylines.isNotEmpty)
          fmap.PolylineLayer(
            polylines: widget.polylines
                .map(
                  (p) => fmap.Polyline(
                    points:
                        p.points.map((pt) => ll.LatLng(pt.lat, pt.lng)).toList(),
                    strokeWidth: p.width,
                    color: p.color,
                  ),
                )
                .toList(),
          ),
        if (widget.markers.isNotEmpty)
          fmap.MarkerLayer(
            markers: widget.markers.map((m) {
              final markerColor = _flutterColor(m.color);
              return fmap.Marker(
                point: ll.LatLng(m.position.lat, m.position.lng),
                width: 44,
                height: 44,
                child: GestureDetector(
                  onTap: m.onTap,
                  child: Tooltip(
                    message: m.title,
                    child: m.badgeLabel != null && m.badgeLabel!.isNotEmpty
                        ? Container(
                            decoration: BoxDecoration(
                              color: markerColor,
                              shape: BoxShape.circle,
                              border:
                                  Border.all(color: Colors.white, width: 2.5),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              m.badgeLabel!,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          )
                        : Icon(
                            Icons.location_pin,
                            color: markerColor,
                            size: 38,
                          ),
                  ),
                ),
              );
            }).toList(),
          ),
      ],
    );
  }
}
