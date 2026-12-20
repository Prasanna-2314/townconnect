/// Customer phone numbers and direct call/copy actions are only exposed to
/// the assigned worker while the job is actively accepted / in progress.
bool canShowCustomerPhone(String status) =>
    status == 'Accepted' || status == 'OnTheWay' || status == 'Arrived';

/// Exact work coordinates, address, landmark, and route are only exposed to
/// the assigned worker while the job is accepted / in progress.
bool canShowExactWorkLocation(String status) =>
    status == 'Accepted' || status == 'OnTheWay' || status == 'Arrived';

class JobDestination {
  final double lat;
  final double lng;
  final String? address;
  final String? landmark;

  const JobDestination({
    required this.lat,
    required this.lng,
    this.address,
    this.landmark,
  });
}

bool _isValidNonZeroCoords(double? lat, double? lng) {
  if (lat == null || lng == null || lat.isNaN || lng.isNaN) return false;
  return lat.abs() > 1e-6 || lng.abs() > 1e-6;
}

/// Single shared helper for the job's fixed navigation/distance destination.
/// Uses ONLY job.workLat / job.workLng; never falls back to worker/device location or (0.0, 0.0).
JobDestination? getJobDestination(BookingModel job) {
  if (!_isValidNonZeroCoords(job.workLat, job.workLng)) {
    return null;
  }
  return JobDestination(
    lat: job.workLat!,
    lng: job.workLng!,
    address: job.workAddress,
    landmark: job.workLandmark,
  );
}

/// Shared destination helper for tracking snapshots (uses workLat / workLng only).
JobDestination? getTrackingDestination(BookingTrackingModel tracking) {
  if (!_isValidNonZeroCoords(tracking.workLat, tracking.workLng)) {
    return null;
  }
  return JobDestination(
    lat: tracking.workLat!,
    lng: tracking.workLng!,
    address: tracking.workAddress,
    landmark: tracking.workLandmark,
  );
}

class BookingModel {
  final int id;
  final int customerId;
  final int workerProfileId;
  final int? workerUserId;
  final String customerName;
  final String? customerPhone;
  final String workerName;
  final String? workerPhone;
  final String workerProfession;
  final double workerRating;
  final double? workerBaseLat;
  final double? workerBaseLng;
  final String serviceType;
  final String description;
  final String preferredDate;
  final String preferredTime;
  final String? serviceAddress;
  final String? workAddress;
  final String? workLandmark;
  final String? workLocality;
  final double? workLat;
  final double? workLng;
  final DateTime? workLocationUpdatedAt;
  final double? approxLat;
  final double? approxLng;
  final double? distanceKm;
  final String status;
  final double? agreedPrice;
  final DateTime? customerConfirmedAt;
  final DateTime? completedAt;
  final String? disputeStatus;
  final String? disputeReason;
  final double? customerLat;
  final double? customerLng;
  final double? workerLat;
  final double? workerLng;
  final double? workerHeading;
  final DateTime? workerLocationUpdatedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  const BookingModel({
    required this.id,
    required this.customerId,
    required this.workerProfileId,
    this.workerUserId,
    required this.customerName,
    this.customerPhone,
    required this.workerName,
    this.workerPhone,
    required this.workerProfession,
    required this.workerRating,
    this.workerBaseLat,
    this.workerBaseLng,
    required this.serviceType,
    required this.description,
    required this.preferredDate,
    required this.preferredTime,
    this.serviceAddress,
    this.workAddress,
    this.workLandmark,
    this.workLocality,
    this.workLat,
    this.workLng,
    this.workLocationUpdatedAt,
    this.approxLat,
    this.approxLng,
    this.distanceKm,
    required this.status,
    this.agreedPrice,
    this.customerConfirmedAt,
    this.completedAt,
    this.disputeStatus,
    this.disputeReason,
    this.customerLat,
    this.customerLng,
    this.workerLat,
    this.workerLng,
    this.workerHeading,
    this.workerLocationUpdatedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory BookingModel.fromJson(Map<String, dynamic> json) {
    final workerLoc = json['worker_location'] as Map<String, dynamic>?;
    return BookingModel(
      id: (json['id'] as num).toInt(),
      customerId: (json['customer_id'] as num).toInt(),
      workerProfileId: (json['worker_profile_id'] as num).toInt(),
      workerUserId: (json['worker_user_id'] as num?)?.toInt(),
      customerName: (json['customer_name'] as String?) ?? '',
      customerPhone: json['customer_phone'] as String?,
      workerName: (json['worker_name'] as String?) ?? '',
      workerPhone: json['worker_phone'] as String?,
      workerProfession: (json['worker_profession'] as String?) ?? '',
      workerRating: (json['worker_rating'] as num?)?.toDouble() ?? 5.0,
      workerBaseLat: (json['worker_base_lat'] as num?)?.toDouble(),
      workerBaseLng: (json['worker_base_lng'] as num?)?.toDouble(),
      serviceType: (json['service_type'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      preferredDate: (json['preferred_date'] as String?) ?? '',
      preferredTime: (json['preferred_time'] as String?) ?? '',
      serviceAddress: json['service_address'] as String?,
      workAddress: (json['work_address'] as String?) ??
          (json['service_address'] as String?),
      workLandmark: json['work_landmark'] as String?,
      workLocality: json['work_locality'] as String?,
      workLat: (json['work_lat'] as num?)?.toDouble(),
      workLng: (json['work_lng'] as num?)?.toDouble(),
      workLocationUpdatedAt: DateTime.tryParse(
          json['work_location_updated_at']?.toString() ?? ''),
      approxLat: (json['approx_lat'] as num?)?.toDouble(),
      approxLng: (json['approx_lng'] as num?)?.toDouble(),
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
      status: (json['status'] as String?) ?? 'Requested',
      agreedPrice: (json['agreed_price'] as num?)?.toDouble(),
      customerConfirmedAt: DateTime.tryParse(
          json['customer_confirmed_at']?.toString() ?? ''),
      completedAt:
          DateTime.tryParse(json['completed_at']?.toString() ?? ''),
      disputeStatus: json['dispute_status'] as String?,
      disputeReason: json['dispute_reason'] as String?,
      customerLat: (json['customer_lat'] as num?)?.toDouble(),
      customerLng: (json['customer_lng'] as num?)?.toDouble(),
      workerLat: (json['worker_lat'] as num?)?.toDouble() ??
          (workerLoc?['lat'] as num?)?.toDouble(),
      workerLng: (json['worker_lng'] as num?)?.toDouble() ??
          (workerLoc?['lng'] as num?)?.toDouble(),
      workerHeading: (json['worker_heading'] as num?)?.toDouble() ??
          (workerLoc?['heading'] as num?)?.toDouble(),
      workerLocationUpdatedAt: DateTime.tryParse(
            json['worker_location_updated_at']?.toString() ?? '',
          ) ??
          DateTime.tryParse(workerLoc?['updated_at']?.toString() ?? ''),
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  double? get effectiveWorkLat => workLat;

  double? get effectiveWorkLng => workLng;

  String? get effectiveWorkAddress => workAddress ?? serviceAddress;

  bool get hasExactWorkLocation => getJobDestination(this) != null;

  bool get hasApproxArea => _isValidNonZeroCoords(approxLat, approxLng);

  bool get isTrackable =>
      status == 'Accepted' || status == 'OnTheWay' || status == 'Arrived';

  bool get isActiveForCustomer => status == 'Requested' || isTrackable;

  bool get isActiveForContact => status == 'Requested' || isTrackable;

  bool get showCustomerPhone => canShowCustomerPhone(status);

  bool get showExactWorkLocation => canShowExactWorkLocation(status);

  String get displayStatus {
    switch (status) {
      case 'OnTheWay':
        return 'On the way';
      default:
        return status;
    }
  }
}

class BookingTrackingModel {
  final int bookingId;
  final String status;
  final int? workerUserId;
  final String workerName;
  final String workerProfession;
  final String? workerPhone;
  final double? workerLat;
  final double? workerLng;
  final double? workerHeading;
  final DateTime? workerLocationUpdatedAt;
  final double? workerBaseLat;
  final double? workerBaseLng;
  final double? customerLat;
  final double? customerLng;
  final double? workLat;
  final double? workLng;
  final String? workAddress;
  final String? workLandmark;
  final String? workLocality;
  final DateTime? workLocationUpdatedAt;
  final double? approxLat;
  final double? approxLng;
  final double? distanceKm;
  final DateTime updatedAt;

  const BookingTrackingModel({
    required this.bookingId,
    required this.status,
    this.workerUserId,
    required this.workerName,
    required this.workerProfession,
    this.workerPhone,
    this.workerLat,
    this.workerLng,
    this.workerHeading,
    this.workerLocationUpdatedAt,
    this.workerBaseLat,
    this.workerBaseLng,
    this.customerLat,
    this.customerLng,
    this.workLat,
    this.workLng,
    this.workAddress,
    this.workLandmark,
    this.workLocality,
    this.workLocationUpdatedAt,
    this.approxLat,
    this.approxLng,
    this.distanceKm,
    required this.updatedAt,
  });

  factory BookingTrackingModel.fromJson(Map<String, dynamic> json) {
    final workerLoc = json['worker_location'] as Map<String, dynamic>?;
    return BookingTrackingModel(
      bookingId: (json['booking_id'] as num).toInt(),
      status: (json['status'] as String?) ?? 'Requested',
      workerUserId: (json['worker_user_id'] as num?)?.toInt(),
      workerName: (json['worker_name'] as String?) ?? '',
      workerProfession: (json['worker_profession'] as String?) ?? '',
      workerPhone: json['worker_phone'] as String?,
      workerLat: (json['worker_lat'] as num?)?.toDouble() ??
          (workerLoc?['lat'] as num?)?.toDouble(),
      workerLng: (json['worker_lng'] as num?)?.toDouble() ??
          (workerLoc?['lng'] as num?)?.toDouble(),
      workerHeading: (json['worker_heading'] as num?)?.toDouble() ??
          (workerLoc?['heading'] as num?)?.toDouble(),
      workerLocationUpdatedAt: DateTime.tryParse(
            json['worker_location_updated_at']?.toString() ?? '',
          ) ??
          DateTime.tryParse(workerLoc?['updated_at']?.toString() ?? ''),
      workerBaseLat: (json['worker_base_lat'] as num?)?.toDouble(),
      workerBaseLng: (json['worker_base_lng'] as num?)?.toDouble(),
      customerLat: (json['customer_lat'] as num?)?.toDouble(),
      customerLng: (json['customer_lng'] as num?)?.toDouble(),
      workLat: (json['work_lat'] as num?)?.toDouble(),
      workLng: (json['work_lng'] as num?)?.toDouble(),
      workAddress: json['work_address'] as String?,
      workLandmark: json['work_landmark'] as String?,
      workLocality: json['work_locality'] as String?,
      workLocationUpdatedAt: DateTime.tryParse(
          json['work_location_updated_at']?.toString() ?? ''),
      approxLat: (json['approx_lat'] as num?)?.toDouble(),
      approxLng: (json['approx_lng'] as num?)?.toDouble(),
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
      updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  double? get effectiveWorkLat => workLat;

  double? get effectiveWorkLng => workLng;

  String get displayStatus {
    switch (status) {
      case 'OnTheWay':
        return 'On the way';
      default:
        return status;
    }
  }

  bool get isAcceptedOrActive =>
      status == 'Accepted' || status == 'OnTheWay' || status == 'Arrived';

  bool get hasLiveLocation =>
      isAcceptedOrActive && _isValidNonZeroCoords(workerLat, workerLng);
}
