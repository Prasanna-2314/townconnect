import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../core/constants/app_colors.dart';
import '../providers/service_flow_providers.dart';
import '../services/google_maps_api_service.dart';
import 'app_map.dart';

class WorkLocationValue {
  final double lat;
  final double lng;
  final String address;
  final String landmark;

  const WorkLocationValue({
    required this.lat,
    required this.lng,
    required this.address,
    required this.landmark,
  });
}

/// Interactive picker for selecting or editing a job's fixed Work Location.
/// - "Use my current location" copies GPS ONCE and reverse-geocodes it into Work Address.
/// - "Confirm address location" forward-geocodes typed Work Address into work_lat/work_lng.
/// - Editing Work Address re-geocodes coordinates automatically (never leaves stale coords).
/// - Never falls back to worker coordinates or (0.0, 0.0).
class WorkLocationPicker extends ConsumerStatefulWidget {
  final double? initialLat;
  final double? initialLng;
  final String? initialAddress;
  final String? initialLandmark;
  final ValueChanged<WorkLocationValue?> onChanged;

  const WorkLocationPicker({
    super.key,
    this.initialLat,
    this.initialLng,
    this.initialAddress,
    this.initialLandmark,
    required this.onChanged,
  });

  @override
  ConsumerState<WorkLocationPicker> createState() => WorkLocationPickerState();
}

class WorkLocationPickerState extends ConsumerState<WorkLocationPicker> {
  static const AppLatLng _defaultViewportCenter = AppLatLng(12.9716, 77.5946);

  final _searchController = TextEditingController();
  late final TextEditingController _addressController;
  late final TextEditingController _landmarkController;

  Timer? _searchDebounce;
  Timer? _addressGeocodeDebounce;
  List<PlacePrediction> _predictions = const [];
  bool _isSearching = false;
  bool _isLocating = false;
  bool _isGeocoding = false;
  bool _suppressAddressListener = false;

  AppLatLng? _pinLatLng;
  bool _coordinatesStale = false;
  String? _statusNotice;
  String? _errorNotice;

  bool _isValidCoord(double? lat, double? lng) {
    if (lat == null || lng == null || lat.isNaN || lng.isNaN) return false;
    return lat.abs() > 1e-6 || lng.abs() > 1e-6;
  }

  @override
  void initState() {
    super.initState();
    _addressController =
        TextEditingController(text: widget.initialAddress ?? '');
    _landmarkController =
        TextEditingController(text: widget.initialLandmark ?? '');

    if (_isValidCoord(widget.initialLat, widget.initialLng)) {
      _pinLatLng = AppLatLng(widget.initialLat!, widget.initialLng!);
    }

    _addressController.addListener(_handleAddressEdited);
    _landmarkController.addListener(_notifyParent);
    if (_pinLatLng != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _notifyParent());
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _addressGeocodeDebounce?.cancel();
    _addressController.removeListener(_handleAddressEdited);
    _landmarkController.removeListener(_notifyParent);
    _searchController.dispose();
    _addressController.dispose();
    _landmarkController.dispose();
    super.dispose();
  }

  void _setAddressProgrammatically(String text) {
    _suppressAddressListener = true;
    _addressController.text = text;
    _suppressAddressListener = false;
  }

  void _handleAddressEdited() {
    if (_suppressAddressListener) return;
    _addressGeocodeDebounce?.cancel();
    final trimmed = _addressController.text.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _coordinatesStale = false;
        _pinLatLng = null;
      });
      _notifyParent();
      return;
    }

    // Invalidate previous coordinates immediately until re-geocoded.
    setState(() {
      _coordinatesStale = true;
      _errorNotice = null;
    });
    _notifyParent();

    if (trimmed.length >= 4) {
      _addressGeocodeDebounce = Timer(
        const Duration(milliseconds: 800),
        () => confirmTypedAddress(silentIfFailed: true),
      );
    }
  }

  void _notifyParent() {
    final pin = _pinLatLng;
    final addr = _addressController.text.trim();
    if (pin == null ||
        !_isValidCoord(pin.lat, pin.lng) ||
        addr.isEmpty ||
        _coordinatesStale) {
      widget.onChanged(null);
      return;
    }
    widget.onChanged(
      WorkLocationValue(
        lat: pin.lat,
        lng: pin.lng,
        address: addr,
        landmark: _landmarkController.text.trim(),
      ),
    );
  }

  /// Ensures edited or typed address text is forward-geocoded before submit.
  Future<WorkLocationValue?> ensureFreshCoordinates() async {
    final addr = _addressController.text.trim();
    if (addr.isEmpty) return null;
    if (_pinLatLng == null || _coordinatesStale) {
      await confirmTypedAddress(silentIfFailed: false);
    }
    final pin = _pinLatLng;
    if (pin == null ||
        !_isValidCoord(pin.lat, pin.lng) ||
        _coordinatesStale) {
      return null;
    }
    return WorkLocationValue(
      lat: pin.lat,
      lng: pin.lng,
      address: _addressController.text.trim(),
      landmark: _landmarkController.text.trim(),
    );
  }

  /// Forward-geocodes the typed Work Address into work_lat / work_lng and moves the pin.
  Future<void> confirmTypedAddress({bool silentIfFailed = false}) async {
    _addressGeocodeDebounce?.cancel();
    final query = _addressController.text.trim();
    if (query.length < 2) {
      if (!silentIfFailed) {
        setState(() {
          _errorNotice = 'Enter a work address first, then confirm.';
        });
      }
      return;
    }

    setState(() {
      _isGeocoding = true;
      _errorNotice = null;
      _statusNotice = 'Looking up coordinates for "$query"...';
    });

    try {
      final result =
          await ref.read(googleMapsApiServiceProvider).forwardGeocode(query);
      if (!mounted) return;
      if (result != null && _isValidCoord(result.lat, result.lng)) {
        setState(() {
          _pinLatLng = AppLatLng(result.lat, result.lng);
          _coordinatesStale = false;
          _errorNotice = null;
          _statusNotice =
              'Work site confirmed (${result.lat.toStringAsFixed(4)}, ${result.lng.toStringAsFixed(4)})';
        });
        _notifyParent();
      } else {
        setState(() {
          _pinLatLng = null;
          _coordinatesStale = false;
          _statusNotice = null;
          if (!silentIfFailed) {
            _errorNotice =
                'Could not find coordinates for "$query". Refine the address (add area/city) or select a suggestion.';
          }
        });
        _notifyParent();
      }
    } finally {
      if (mounted) {
        setState(() => _isGeocoding = false);
      }
    }
  }

  Future<void> _setPinAndReverseGeocode(
    AppLatLng next, {
    String? knownAddress,
    String? notice,
  }) async {
    if (!_isValidCoord(next.lat, next.lng)) return;
    _addressGeocodeDebounce?.cancel();
    setState(() {
      _pinLatLng = next;
      _coordinatesStale = false;
      _errorNotice = null;
      _statusNotice = notice;
      if (knownAddress != null && knownAddress.trim().isNotEmpty) {
        _setAddressProgrammatically(knownAddress.trim());
      }
    });
    _notifyParent();

    if (knownAddress != null && knownAddress.trim().isNotEmpty) {
      return;
    }

    setState(() => _isGeocoding = true);
    try {
      final geocoded = await ref
          .read(googleMapsApiServiceProvider)
          .reverseGeocode(next.lat, next.lng);
      if (!mounted) return;
      if (geocoded != null && geocoded.trim().isNotEmpty) {
        _setAddressProgrammatically(geocoded.trim());
        setState(() {
          _statusNotice =
              'Pin updated (${next.lat.toStringAsFixed(4)}, ${next.lng.toStringAsFixed(4)})';
        });
      } else {
        if (_addressController.text.trim().isEmpty) {
          _setAddressProgrammatically(
            '${next.lat.toStringAsFixed(5)}, ${next.lng.toStringAsFixed(5)}',
          );
        }
        setState(() {
          _statusNotice =
              'Coordinates updated (${next.lat.toStringAsFixed(4)}, ${next.lng.toStringAsFixed(4)}). Edit the work address below if needed.';
        });
      }
      _notifyParent();
    } finally {
      if (mounted) {
        setState(() => _isGeocoding = false);
      }
    }
  }

  void _onSearchChanged(String raw) {
    _searchDebounce?.cancel();
    final query = raw.trim();
    if (query.length < 2) {
      if (_predictions.isNotEmpty) {
        setState(() => _predictions = const []);
      }
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted) return;
      setState(() => _isSearching = true);
      try {
        final results = await ref
            .read(googleMapsApiServiceProvider)
            .autocompletePlaces(query);
        if (!mounted) return;
        setState(() => _predictions = results);
      } finally {
        if (mounted) {
          setState(() => _isSearching = false);
        }
      }
    });
  }

  Future<void> _selectPrediction(PlacePrediction prediction) async {
    setState(() {
      _isSearching = true;
      _predictions = const [];
      _searchController.text = prediction.description;
    });
    try {
      final details = await ref
          .read(googleMapsApiServiceProvider)
          .getPlaceDetails(prediction.placeId);
      if (!mounted) return;
      if (details != null && _isValidCoord(details.lat, details.lng)) {
        await _setPinAndReverseGeocode(
          AppLatLng(details.lat, details.lng),
          knownAddress: details.formattedAddress.isNotEmpty
              ? details.formattedAddress
              : prediction.description,
          notice:
              'Work location selected from search. Drag the pin to fine-tune.',
        );
      } else {
        setState(() {
          _errorNotice = 'Could not resolve coordinates for selected place.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isSearching = false);
      }
    }
  }

  Future<void> _copyCurrentGpsOnce() async {
    setState(() {
      _isLocating = true;
      _errorNotice = null;
      _statusNotice = null;
    });
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (!mounted) return;
        setState(() {
          _errorNotice =
              'GPS is turned off. Search an address or type Work Address and tap Confirm address location.';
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
          _errorNotice =
              'Location permission denied. Search or type Work Address and tap Confirm address location.';
        });
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 6),
      );
      if (!mounted) return;
      if (!_isValidCoord(pos.latitude, pos.longitude)) {
        setState(() {
          _errorNotice = 'Invalid GPS coordinates received. Please try again.';
        });
        return;
      }
      await _setPinAndReverseGeocode(
        AppLatLng(pos.latitude, pos.longitude),
        notice:
            'Copied current location once (${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)}). Drag pin or edit address if needed.',
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorNotice =
            'Could not read current GPS. Search or type Work Address and tap Confirm address location.';
      });
    } finally {
      if (mounted) {
        setState(() => _isLocating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mapAvailable = AppMap.isMapAvailable;
    final confirmed =
        _pinLatLng != null && !_coordinatesStale && _addressController.text.trim().isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: confirmed
              ? AppColors.primaryColor.withValues(alpha: 0.45)
              : Colors.grey.shade300,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.work_outline,
                color: AppColors.primaryColor,
                size: 18,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Work Location (Fixed Job Site)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
              if (confirmed)
                const Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    'Confirmed',
                    style: TextStyle(fontSize: 11, color: AppColors.primaryDark),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Set the fixed place where the service is needed (never uses live customer tracking).',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _searchController,
            onChanged: _onSearchChanged,
            decoration: InputDecoration(
              labelText: 'Search address or locality',
              hintText: 'Type street, area, or city...',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _isSearching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : (_searchController.text.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _predictions = const []);
                          },
                        )
                      : null),
            ),
          ),
          if (_predictions.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Column(
                children: _predictions.map((p) {
                  return ListTile(
                    dense: true,
                    leading: const Icon(
                      Icons.place_outlined,
                      size: 18,
                      color: AppColors.primaryColor,
                    ),
                    title: Text(p.mainText,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: p.secondaryText.isNotEmpty
                        ? Text(
                            p.secondaryText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          )
                        : null,
                    onTap: () => _selectPrediction(p),
                  );
                }).toList(),
              ),
            ),
          const SizedBox(height: 10),
          TextFormField(
            controller: _addressController,
            decoration: const InputDecoration(
              labelText: 'Work Address *',
              hintText: 'House / Street / Locality / City',
              prefixIcon: Icon(Icons.location_on_outlined),
            ),
            validator: (val) {
              if (val == null || val.trim().isEmpty) {
                return 'Please enter the work address';
              }
              return null;
            },
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: _isLocating ? null : _copyCurrentGpsOnce,
                icon: _isLocating
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.my_location, size: 16),
                label: const Text('Use my current location'),
              ),
              OutlinedButton.icon(
                onPressed: _isGeocoding
                    ? null
                    : () => confirmTypedAddress(silentIfFailed: false),
                icon: _isGeocoding
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check_circle_outline, size: 16),
                label: const Text('Confirm address location'),
              ),
            ],
          ),
          if (_errorNotice != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _errorNotice!,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.errorColor,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          if (_statusNotice != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _statusNotice!,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.primaryDark,
                ),
              ),
            ),
          if (_coordinatesStale && !_isGeocoding)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Address changed — tap "Confirm address location" to update pin coordinates.',
                style: TextStyle(fontSize: 12, color: Colors.deepOrange),
              ),
            ),
          if (mapAvailable && _pinLatLng != null) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: AppMap(
                height: 185,
                initialCenter: _pinLatLng ?? _defaultViewportCenter,
                initialZoom: 15,
                fitBoundsPoints: [_pinLatLng!],
                markers: [
                  AppMapMarker(
                    id: 'work_location_pin',
                    position: _pinLatLng!,
                    title: 'Work Location',
                    snippet: 'Drag pin or tap map to adjust',
                    color: AppMarkerColor.red,
                    draggable: true,
                    onDragEnd: (pos) => _setPinAndReverseGeocode(pos),
                  ),
                ],
                onTap: (tapped) => _setPinAndReverseGeocode(tapped),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Pinned work site: ${_pinLatLng!.lat.toStringAsFixed(4)}, ${_pinLatLng!.lng.toStringAsFixed(4)} (drag pin or tap map to adjust)',
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextFormField(
            controller: _landmarkController,
            decoration: const InputDecoration(
              labelText: 'Landmark / Access Notes (optional)',
              hintText: 'e.g. Near parangipete bus stop, blue gate',
              prefixIcon: Icon(Icons.signpost_outlined),
            ),
          ),
        ],
      ),
    );
  }
}
