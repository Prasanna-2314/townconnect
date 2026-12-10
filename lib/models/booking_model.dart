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
  final String status;
  final double? customerLat;
  final double? customerLng;
  final double? workerLat;
  final double? workerLng;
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
    required this.status,
    this.customerLat,
    this.customerLng,
    this.workerLat,
    this.workerLng,
    required this.createdAt,
    required this.updatedAt,
  });

  factory BookingModel.fromJson(Map<String, dynamic> json) {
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
      status: (json['status'] as String?) ?? 'Requested',
      customerLat: (json['customer_lat'] as num?)?.toDouble(),
      customerLng: (json['customer_lng'] as num?)?.toDouble(),
      workerLat: (json['worker_lat'] as num?)?.toDouble(),
      workerLng: (json['worker_lng'] as num?)?.toDouble(),
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  bool get isTrackable =>
      status == 'Accepted' || status == 'OnTheWay' || status == 'Arrived';

  bool get isActiveForCustomer => status == 'Requested' || isTrackable;

  bool get isActiveForContact => status == 'Requested' || isTrackable;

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
  final double? workerBaseLat;
  final double? workerBaseLng;
  final double? customerLat;
  final double? customerLng;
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
    this.workerBaseLat,
    this.workerBaseLng,
    this.customerLat,
    this.customerLng,
    required this.updatedAt,
  });

  factory BookingTrackingModel.fromJson(Map<String, dynamic> json) {
    return BookingTrackingModel(
      bookingId: (json['booking_id'] as num).toInt(),
      status: (json['status'] as String?) ?? 'Requested',
      workerUserId: (json['worker_user_id'] as num?)?.toInt(),
      workerName: (json['worker_name'] as String?) ?? '',
      workerProfession: (json['worker_profession'] as String?) ?? '',
      workerPhone: json['worker_phone'] as String?,
      workerLat: (json['worker_lat'] as num?)?.toDouble(),
      workerLng: (json['worker_lng'] as num?)?.toDouble(),
      workerBaseLat: (json['worker_base_lat'] as num?)?.toDouble(),
      workerBaseLng: (json['worker_base_lng'] as num?)?.toDouble(),
      customerLat: (json['customer_lat'] as num?)?.toDouble(),
      customerLng: (json['customer_lng'] as num?)?.toDouble(),
      updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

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
      isAcceptedOrActive && workerLat != null && workerLng != null;
}
