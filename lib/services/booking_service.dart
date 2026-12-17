import '../models/booking_model.dart';
import 'api_client.dart';

class BookingService {
  final ApiClient _api;

  BookingService(this._api);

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
    final resolvedLat = workLat ?? customerLat;
    final resolvedLng = workLng ?? customerLng;
    final resolvedAddr = (workAddress ?? serviceAddress)?.trim();
    final cleanedLandmark = workLandmark?.trim();

    final response = await _api.post(
      '/bookings',
      body: {
        'worker_profile_id': workerProfileId,
        'service_type': serviceType,
        'description': description,
        'preferred_date': preferredDate,
        'preferred_time': preferredTime,
        if (resolvedAddr != null && resolvedAddr.isNotEmpty) ...{
          'work_address': resolvedAddr,
          'service_address': resolvedAddr,
        },
        if (cleanedLandmark != null && cleanedLandmark.isNotEmpty)
          'work_landmark': cleanedLandmark,
        if (resolvedLat != null) ...{
          'work_lat': resolvedLat,
          'customer_lat': resolvedLat,
        },
        if (resolvedLng != null) ...{
          'work_lng': resolvedLng,
          'customer_lng': resolvedLng,
        },
        'consent_shared': consentShared,
      },
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return BookingModel.fromJson(data);
  }

  Future<List<BookingModel>> getMyBookings() async {
    final response = await _api.get('/bookings/mine');
    final data = _api.decodeJsonOrThrow(response) as List<dynamic>;
    return data
        .whereType<Map<String, dynamic>>()
        .map(BookingModel.fromJson)
        .toList();
  }

  Future<BookingModel> updateStatus({
    required int bookingId,
    required String status,
  }) async {
    final response = await _api.patch(
      '/bookings/$bookingId/status',
      body: {'status': status},
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return BookingModel.fromJson(data);
  }

  Future<BookingModel> updateWorkLocation({
    required int bookingId,
    required double workLat,
    required double workLng,
    required String workAddress,
    String? workLandmark,
  }) async {
    final cleanedLandmark = workLandmark?.trim();
    final response = await _api.patch(
      '/bookings/$bookingId/work-location',
      body: {
        'work_lat': workLat,
        'work_lng': workLng,
        'work_address': workAddress.trim(),
        if (cleanedLandmark != null && cleanedLandmark.isNotEmpty)
          'work_landmark': cleanedLandmark,
      },
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return BookingModel.fromJson(data);
  }

  Future<BookingTrackingModel> updateWorkerLocation({
    required int bookingId,
    required double workerLat,
    required double workerLng,
    double? workerHeading,
  }) async {
    final response = await _api.patch(
      '/bookings/$bookingId/location',
      body: {
        'worker_lat': workerLat,
        'worker_lng': workerLng,
        if (workerHeading != null) 'worker_heading': workerHeading,
      },
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return BookingTrackingModel.fromJson(data);
  }

  Future<BookingTrackingModel> getTracking(int bookingId) async {
    final response = await _api.get('/bookings/$bookingId/tracking');
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return BookingTrackingModel.fromJson(data);
  }
}
