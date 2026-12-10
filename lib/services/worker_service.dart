import '../models/worker_profile_model.dart';
import 'api_client.dart';

class WorkerService {
  final ApiClient _api;

  WorkerService(this._api);

  Future<WorkerProfileModel?> getMyProfile() async {
    final response = await _api.get('/workers/me');
    if (response.statusCode == 404) {
      return null;
    }
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return WorkerProfileModel.fromJson(data);
  }

  Future<WorkerProfileModel> upsertMyProfile(
    WorkerProfileUpsertInput input,
  ) async {
    final response = await _api.put('/workers/me', body: input.toJson());
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return WorkerProfileModel.fromJson(data);
  }

  Future<WorkerProfileModel> updateAvailability({
    required bool isAvailable,
    double? locationLat,
    double? locationLng,
  }) async {
    final response = await _api.patch(
      '/workers/me/availability',
      body: {
        'is_available': isAvailable,
        if (locationLat != null) 'location_lat': locationLat,
        if (locationLng != null) 'location_lng': locationLng,
      },
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return WorkerProfileModel.fromJson(data);
  }

  Future<List<WorkerProfileModel>> listWorkers({
    String? category,
    String? search,
    bool? isAvailable,
  }) async {
    final query = <String, String>{};
    if (category != null && category.trim().isNotEmpty) {
      query['category'] = category.trim();
    }
    if (search != null && search.trim().isNotEmpty) {
      query['search'] = search.trim();
    }
    if (isAvailable != null) {
      query['is_available'] = isAvailable.toString();
    }

    final response = await _api.get('/workers/', queryParameters: query);
    final data = _api.decodeJsonOrThrow(response) as List<dynamic>;
    return data
        .whereType<Map<String, dynamic>>()
        .map(WorkerProfileModel.fromJson)
        .toList();
  }
}
