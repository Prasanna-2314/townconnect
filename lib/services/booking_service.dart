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
    required double customerLat,
    required double customerLng,
    String? serviceAddress,
    bool consentShared = true,
  }) async {
    final response = await _api.post(
      '/bookings',
      body: {
        'worker_profile_id': workerProfileId,
        'service_type': serviceType,
        'description': description,
        'preferred_date': preferredDate,
        'preferred_time': preferredTime,
        if (serviceAddress != null && serviceAddress.trim().isNotEmpty)
          'service_address': serviceAddress.trim(),
        'customer_lat': customerLat,
        'customer_lng': customerLng,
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

  Future<BookingTrackingModel> updateWorkerLocation({
    required int bookingId,
    required double workerLat,
    required double workerLng,
  }) async {
    final response = await _api.patch(
      '/bookings/$bookingId/location',
      body: {
        'worker_lat': workerLat,
        'worker_lng': workerLng,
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
