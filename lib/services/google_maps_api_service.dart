import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/config/app_config.dart';
import '../models/worker_model.dart';
import '../widgets/app_map.dart';

class PlacePrediction {
  final String placeId;
  final String description;
  final String mainText;
  final String secondaryText;

  const PlacePrediction({
    required this.placeId,
    required this.description,
    required this.mainText,
    required this.secondaryText,
  });
}

class PlaceDetailsResult {
  final double lat;
  final double lng;
  final String formattedAddress;

  const PlaceDetailsResult({
    required this.lat,
    required this.lng,
    required this.formattedAddress,
  });
}

class DirectionsRouteResult {
  final List<AppLatLng> points;
  final double distanceKm;
  final String durationText;
  final bool isFallback;

  const DirectionsRouteResult({
    required this.points,
    required this.distanceKm,
    required this.durationText,
    this.isFallback = false,
  });
}

/// Formats distance cleanly so values >= 50m never render as "0.0 km".
String formatDistanceKm(double distanceKm) {
  if (distanceKm < 0.05) {
    return 'Nearby (<50 m)';
  }
  if (distanceKm < 1.0) {
    final meters = (distanceKm * 1000).round();
    final tenthsKm = (distanceKm < 0.1 ? 0.1 : distanceKm).toStringAsFixed(1);
    return '$meters m ($tenthsKm km)';
  }
  return '${distanceKm.toStringAsFixed(1)} km';
}

/// Decodes a Google Encoded Polyline Algorithm Format string into coordinates.
List<AppLatLng> decodeEncodedPolyline(String encoded) {
  final points = <AppLatLng>[];
  var index = 0;
  var lat = 0;
  var lng = 0;

  while (index < encoded.length) {
    var shift = 0;
    var result = 0;
    int byte;
    do {
      byte = encoded.codeUnitAt(index++) - 63;
      result |= (byte & 0x1F) << shift;
      shift += 5;
    } while (byte >= 0x20 && index < encoded.length);
    final dLat = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
    lat += dLat;

    if (index >= encoded.length) break;
    shift = 0;
    result = 0;
    do {
      byte = encoded.codeUnitAt(index++) - 63;
      result |= (byte & 0x1F) << shift;
      shift += 5;
    } while (byte >= 0x20 && index < encoded.length);
    final dLng = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
    lng += dLng;

    points.add(AppLatLng(lat / 1e5, lng / 1e5));
  }
  return points;
}

class GoogleMapsApiService {
  static const Map<String, String> _nominatimHeaders = {
    'User-Agent': 'VillageConnect/1.0',
    'Accept': 'application/json',
  };

  final http.Client _client;

  GoogleMapsApiService({http.Client? client})
      : _client = client ?? http.Client();

  String get _apiKey => AppConfig.googleMapsApiKey.trim();

  bool get hasApiKey => _apiKey.isNotEmpty;

  bool _isNonZeroCoord(double? lat, double? lng) {
    if (lat == null || lng == null || lat.isNaN || lng.isNaN) return false;
    return lat.abs() > 1e-6 || lng.abs() > 1e-6;
  }

  Future<List<PlacePrediction>> autocompletePlaces(String input) async {
    final query = input.trim();
    if (query.length < 2) return const [];

    if (hasApiKey && !kIsWeb) {
      try {
        final uri = Uri.https(
          'maps.googleapis.com',
          '/maps/api/place/autocomplete/json',
          {'input': query, 'key': _apiKey},
        );
        final resp = await _client.get(uri).timeout(const Duration(seconds: 6));
        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          if (data['status'] == 'OK') {
            final preds = (data['predictions'] as List<dynamic>? ?? const []);
            final parsed = preds
                .whereType<Map<String, dynamic>>()
                .map((item) {
                  final fmt =
                      item['structured_formatting'] as Map<String, dynamic>? ??
                          const {};
                  final description = (item['description'] as String?) ?? '';
                  return PlacePrediction(
                    placeId: (item['place_id'] as String?) ?? '',
                    description: description,
                    mainText: (fmt['main_text'] as String?) ?? description,
                    secondaryText: (fmt['secondary_text'] as String?) ?? '',
                  );
                })
                .where((p) => p.placeId.isNotEmpty)
                .take(5)
                .toList();
            if (parsed.isNotEmpty) return parsed;
          }
        }
      } catch (_) {}
    }

    // Fallback: OpenStreetMap Nominatim search when no Google key / Web / fallback needed
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'format': 'jsonv2',
        'limit': '5',
        'q': query,
      });
      final resp = await _client
          .get(uri, headers: _nominatimHeaders)
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return const [];
      final list = jsonDecode(resp.body) as List<dynamic>;
      return list.whereType<Map<String, dynamic>>().map((item) {
        final lat = double.tryParse(item['lat']?.toString() ?? '');
        final lon = double.tryParse(item['lon']?.toString() ?? '');
        final desc = (item['display_name'] as String?) ?? '';
        final parts = desc.split(',').map((s) => s.trim()).toList();
        final mainText = parts.isNotEmpty ? parts.first : desc;
        final secondary =
            parts.length > 1 ? parts.sublist(1).join(', ') : '';
        final encodedId = (_isNonZeroCoord(lat, lon) && desc.isNotEmpty)
            ? 'nom:$lat,$lon|$desc'
            : '';
        return PlacePrediction(
          placeId: encodedId,
          description: desc,
          mainText: mainText,
          secondaryText: secondary,
        );
      }).where((p) => p.placeId.isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<PlaceDetailsResult?> getPlaceDetails(String placeId) async {
    final trimmed = placeId.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('nom:')) {
      final rest = trimmed.substring(4);
      final sep = rest.indexOf('|');
      final coordPart = sep >= 0 ? rest.substring(0, sep) : rest;
      final addrPart = sep >= 0 ? rest.substring(sep + 1) : '';
      final coords = coordPart.split(',');
      if (coords.length == 2) {
        final lat = double.tryParse(coords[0]);
        final lng = double.tryParse(coords[1]);
        if (_isNonZeroCoord(lat, lng)) {
          return PlaceDetailsResult(
            lat: lat!,
            lng: lng!,
            formattedAddress: addrPart,
          );
        }
      }
      return null;
    }

    if (!hasApiKey || kIsWeb) return null;
    try {
      final uri = Uri.https(
        'maps.googleapis.com',
        '/maps/api/place/details/json',
        {
          'place_id': trimmed,
          'fields': 'geometry,formatted_address',
          'key': _apiKey,
        },
      );
      final resp = await _client.get(uri).timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['status'] != 'OK') return null;
      final result = data['result'] as Map<String, dynamic>?;
      final loc = (result?['geometry']
          as Map<String, dynamic>?)?['location'] as Map<String, dynamic>?;
      final lat = (loc?['lat'] as num?)?.toDouble();
      final lng = (loc?['lng'] as num?)?.toDouble();
      if (!_isNonZeroCoord(lat, lng)) return null;
      final addr = (result?['formatted_address'] as String?) ?? '';
      return PlaceDetailsResult(lat: lat!, lng: lng!, formattedAddress: addr);
    } catch (_) {
      return null;
    }
  }

  /// Forward geocodes a typed address into exact coordinates using Google Geocoding API
  /// (falling back to OpenStreetMap Nominatim when no Google key is present).
  Future<PlaceDetailsResult?> forwardGeocode(String address) async {
    final query = address.trim();
    if (query.length < 2) return null;

    if (hasApiKey && !kIsWeb) {
      try {
        final uri = Uri.https(
          'maps.googleapis.com',
          '/maps/api/geocode/json',
          {'address': query, 'key': _apiKey},
        );
        final resp = await _client.get(uri).timeout(const Duration(seconds: 6));
        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          if (data['status'] == 'OK') {
            final results = data['results'] as List<dynamic>? ?? const [];
            if (results.isNotEmpty) {
              final first = results.first as Map<String, dynamic>;
              final loc = (first['geometry']
                  as Map<String, dynamic>?)?['location'] as Map<String, dynamic>?;
              final lat = (loc?['lat'] as num?)?.toDouble();
              final lng = (loc?['lng'] as num?)?.toDouble();
              final formatted =
                  (first['formatted_address'] as String?)?.trim() ?? query;
              if (_isNonZeroCoord(lat, lng)) {
                return PlaceDetailsResult(
                  lat: lat!,
                  lng: lng!,
                  formattedAddress: formatted,
                );
              }
            }
          }
        }
      } catch (_) {}
    }

    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'format': 'jsonv2',
        'limit': '1',
        'q': query,
      });
      final resp = await _client
          .get(uri, headers: _nominatimHeaders)
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200) {
        final list = jsonDecode(resp.body) as List<dynamic>;
        if (list.isNotEmpty && list.first is Map<String, dynamic>) {
          final first = list.first as Map<String, dynamic>;
          final lat = double.tryParse(first['lat']?.toString() ?? '');
          final lng = double.tryParse(first['lon']?.toString() ?? '');
          final formatted =
              (first['display_name'] as String?)?.trim() ?? query;
          if (_isNonZeroCoord(lat, lng)) {
            return PlaceDetailsResult(
              lat: lat!,
              lng: lng!,
              formattedAddress: formatted,
            );
          }
        }
      }
    } catch (_) {}
    return null;
  }

  Future<String?> reverseGeocode(double lat, double lng) async {
    if (hasApiKey && !kIsWeb) {
      try {
        final uri = Uri.https(
          'maps.googleapis.com',
          '/maps/api/geocode/json',
          {'latlng': '$lat,$lng', 'key': _apiKey},
        );
        final resp = await _client.get(uri).timeout(const Duration(seconds: 6));
        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          if (data['status'] == 'OK') {
            final results = data['results'] as List<dynamic>? ?? const [];
            if (results.isNotEmpty) {
              final first = results.first as Map<String, dynamic>;
              final formatted = (first['formatted_address'] as String?)?.trim();
              if (formatted != null && formatted.isNotEmpty) return formatted;
            }
          }
        }
      } catch (_) {}
    }

    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': '$lat',
        'lon': '$lng',
      });
      final resp = await _client
          .get(uri, headers: _nominatimHeaders)
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final display = (data['display_name'] as String?)?.trim();
        if (display != null && display.isNotEmpty) return display;
      }
    } catch (_) {}
    return null;
  }

  Future<DirectionsRouteResult> getDirectionsRoute({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
  }) async {
    final fallbackKm =
        calculateDistanceKm(originLat, originLng, destLat, destLng);
    final fallbackMinutes = ((fallbackKm / 25.0) * 60).ceil().clamp(1, 180);
    final fallback = DirectionsRouteResult(
      points: [
        AppLatLng(originLat, originLng),
        AppLatLng(destLat, destLng),
      ],
      distanceKm: fallbackKm,
      durationText: '$fallbackMinutes min',
      isFallback: true,
    );

    if (!hasApiKey || kIsWeb) {
      return fallback;
    }

    try {
      final uri = Uri.https(
        'maps.googleapis.com',
        '/maps/api/directions/json',
        {
          'origin': '$originLat,$originLng',
          'destination': '$destLat,$destLng',
          'mode': 'driving',
          'key': _apiKey,
        },
      );
      final resp = await _client.get(uri).timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return fallback;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['status'] != 'OK') return fallback;
      final routes = data['routes'] as List<dynamic>? ?? const [];
      if (routes.isEmpty) return fallback;

      final route = routes.first as Map<String, dynamic>;
      final legs = route['legs'] as List<dynamic>? ?? const [];
      var distanceKm = fallbackKm;
      var durationText = fallback.durationText;
      if (legs.isNotEmpty) {
        final firstLeg = legs.first as Map<String, dynamic>;
        final distMeters =
            ((firstLeg['distance'] as Map<String, dynamic>?)?['value'] as num?)
                ?.toDouble();
        if (distMeters != null) {
          distanceKm = distMeters / 1000.0;
        }
        final dur =
            ((firstLeg['duration'] as Map<String, dynamic>?)?['text'] as String?)
                ?.trim();
        if (dur != null && dur.isNotEmpty) {
          durationText = dur;
        }
      }

      final overview = (route['overview_polyline']
          as Map<String, dynamic>?)?['points'] as String?;
      final decoded = (overview != null && overview.isNotEmpty)
          ? decodeEncodedPolyline(overview)
          : const <AppLatLng>[];
      return DirectionsRouteResult(
        points: decoded.isNotEmpty ? decoded : fallback.points,
        distanceKm: distanceKm,
        durationText: durationText,
        isFallback: false,
      );
    } catch (_) {
      return fallback;
    }
  }
}
