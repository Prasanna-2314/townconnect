import 'worker_model.dart';

class WorkerProfileModel {
  final int id;
  final int userId;
  final String workerName;
  final String workerPhone;
  final String profession;
  final String bio;
  final String skills;
  final int experienceYears;
  final String serviceArea;
  final int serviceRadiusKm;
  final String languages;
  final double rating;
  final int completedJobs;
  final double startingPrice;
  final bool isAvailable;
  final double? locationLat;
  final double? locationLng;
  final DateTime? updatedAt;
  final String? razorpayAccountId;
  final String kycStatus;
  final String? payoutMethod;
  final String? payoutAccountLast4;
  final String? payoutIfsc;
  final String? payoutUpiId;
  final String payoutBusinessType;
  final String? payoutBeneficiaryName;
  final String? payoutKycNotes;

  const WorkerProfileModel({
    required this.id,
    required this.userId,
    required this.workerName,
    required this.workerPhone,
    required this.profession,
    required this.bio,
    required this.skills,
    required this.experienceYears,
    required this.serviceArea,
    required this.serviceRadiusKm,
    required this.languages,
    required this.rating,
    required this.completedJobs,
    required this.startingPrice,
    required this.isAvailable,
    this.locationLat,
    this.locationLng,
    this.updatedAt,
    this.razorpayAccountId,
    this.kycStatus = 'not_submitted',
    this.payoutMethod,
    this.payoutAccountLast4,
    this.payoutIfsc,
    this.payoutUpiId,
    this.payoutBusinessType = 'individual',
    this.payoutBeneficiaryName,
    this.payoutKycNotes,
  });

  bool get isKycActivated => kycStatus == 'activated';

  factory WorkerProfileModel.fromJson(Map<String, dynamic> json) {
    return WorkerProfileModel(
      id: (json['id'] as num).toInt(),
      userId: (json['user_id'] as num).toInt(),
      workerName: (json['worker_name'] as String?) ?? '',
      workerPhone: (json['worker_phone'] as String?) ?? '',
      profession: (json['profession'] as String?) ?? '',
      bio: (json['bio'] as String?) ?? '',
      skills: (json['skills'] as String?) ?? '',
      experienceYears: (json['experience_years'] as num?)?.toInt() ?? 0,
      serviceArea: (json['service_area'] as String?) ?? '',
      serviceRadiusKm: (json['service_radius_km'] as num?)?.toInt() ?? 5,
      languages: (json['languages'] as String?) ?? '',
      rating: (json['rating'] as num?)?.toDouble() ?? 5.0,
      completedJobs: (json['completed_jobs'] as num?)?.toInt() ?? 0,
      startingPrice: (json['starting_price'] as num?)?.toDouble() ?? 0.0,
      isAvailable: (json['is_available'] as bool?) ?? false,
      locationLat: (json['location_lat'] as num?)?.toDouble(),
      locationLng: (json['location_lng'] as num?)?.toDouble(),
      updatedAt: json['updated_at'] != null
          ? DateTime.tryParse(json['updated_at'].toString())
          : null,
      razorpayAccountId: json['razorpay_account_id'] as String?,
      kycStatus: (json['kyc_status'] as String?) ?? 'not_submitted',
      payoutMethod: json['payout_method'] as String?,
      payoutAccountLast4: json['payout_account_last4'] as String?,
      payoutIfsc: json['payout_ifsc'] as String?,
      payoutUpiId: json['payout_upi_id'] as String?,
      payoutBusinessType:
          (json['payout_business_type'] as String?) ?? 'individual',
      payoutBeneficiaryName: json['payout_beneficiary_name'] as String?,
      payoutKycNotes: json['payout_kyc_notes'] as String?,
    );
  }

  int get completionPercentage {
    final checks = <bool>[
      profession.trim().isNotEmpty,
      startingPrice > 0,
      experienceYears > 0,
      bio.trim().isNotEmpty,
      skills.trim().isNotEmpty,
      serviceArea.trim().isNotEmpty,
      languages.trim().isNotEmpty,
      locationLat != null && locationLng != null,
    ];
    final done = checks.where((item) => item).length;
    return ((done / checks.length) * 100).round();
  }

  WorkerModel toWorkerModel({double? customerLat, double? customerLng}) {
    var computedDistance = 1.5;
    if (customerLat != null &&
        customerLng != null &&
        locationLat != null &&
        locationLng != null) {
      computedDistance = double.parse(
        calculateDistanceKm(
          customerLat,
          customerLng,
          locationLat!,
          locationLng!,
        ).toStringAsFixed(1),
      );
    }

    return WorkerModel(
      id: id.toString(),
      userId: userId,
      name: workerName.trim().isEmpty ? 'Local Professional' : workerName,
      profession: profession,
      rating: rating,
      completedJobs: completedJobs,
      distance: computedDistance,
      startingPrice: startingPrice,
      isAvailable: isAvailable,
      imageUrl: '',
      latitude: locationLat,
      longitude: locationLng,
      bio: bio,
      skills: skills,
      experienceYears: experienceYears,
      serviceArea: serviceArea,
      serviceRadiusKm: serviceRadiusKm,
      languages: languages,
      phone: workerPhone,
      isSample: false,
    );
  }
}

class WorkerProfileUpsertInput {
  final String profession;
  final double startingPrice;
  final int experienceYears;
  final String bio;
  final String skills;
  final String serviceArea;
  final int serviceRadiusKm;
  final String languages;
  final bool isAvailable;
  final double? locationLat;
  final double? locationLng;

  const WorkerProfileUpsertInput({
    required this.profession,
    required this.startingPrice,
    required this.experienceYears,
    required this.bio,
    required this.skills,
    required this.serviceArea,
    required this.serviceRadiusKm,
    required this.languages,
    required this.isAvailable,
    this.locationLat,
    this.locationLng,
  });

  Map<String, dynamic> toJson() {
    return {
      'profession': profession.trim(),
      'starting_price': startingPrice,
      'experience_years': experienceYears,
      'bio': bio.trim(),
      'skills': skills.trim(),
      'service_area': serviceArea.trim(),
      'service_radius_km': serviceRadiusKm,
      'languages': languages.trim(),
      'is_available': isAvailable,
      if (locationLat != null) 'location_lat': locationLat,
      if (locationLng != null) 'location_lng': locationLng,
    };
  }
}
