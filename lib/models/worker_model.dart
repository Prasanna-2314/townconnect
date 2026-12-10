import 'dart:math' as math;

class WorkerModel {
  final String id;
  final int? userId;
  final String name;
  final String profession;
  final double rating;
  final int completedJobs;
  final double distance;
  final double startingPrice;
  final bool isAvailable;
  final String imageUrl;
  final double? latitude;
  final double? longitude;
  final String bio;
  final String skills;
  final int experienceYears;
  final String serviceArea;
  final int serviceRadiusKm;
  final String languages;
  final String phone;
  final bool isSample;

  const WorkerModel({
    required this.id,
    this.userId,
    required this.name,
    required this.profession,
    required this.rating,
    required this.completedJobs,
    required this.distance,
    required this.startingPrice,
    required this.isAvailable,
    required this.imageUrl,
    this.latitude,
    this.longitude,
    this.bio = '',
    this.skills = '',
    this.experienceYears = 0,
    this.serviceArea = '',
    this.serviceRadiusKm = 5,
    this.languages = '',
    this.phone = '',
    this.isSample = false,
  });

  int? get numericId => int.tryParse(id);
}

double calculateDistanceKm(
  double lat1,
  double lng1,
  double lat2,
  double lng2,
) {
  const earthRadiusKm = 6371.0;
  final dLat = _degToRad(lat2 - lat1);
  final dLng = _degToRad(lng2 - lng1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_degToRad(lat1)) *
          math.cos(_degToRad(lat2)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusKm * c;
}

double _degToRad(double deg) => deg * (math.pi / 180.0);

final List<WorkerModel> dummyWorkers = [
  const WorkerModel(
    id: 'sample_1',
    name: 'Ramesh Kumar',
    profession: 'Plumber',
    rating: 4.9,
    completedJobs: 142,
    distance: 1.2,
    startingPrice: 250,
    isAvailable: true,
    imageUrl: '',
    latitude: 12.9765,
    longitude: 77.5993,
    bio: 'Specialist in residential plumbing, leak repairs, and tank installation.',
    skills: 'Pipe fitting, Leak repair, Tap replacement',
    experienceYears: 8,
    serviceArea: 'Central Town',
    serviceRadiusKm: 10,
    languages: 'English, Hindi, Kannada',
    phone: '+919876500001',
    isSample: true,
  ),
  const WorkerModel(
    id: 'sample_2',
    name: 'Suresh Nair',
    profession: 'Electrician',
    rating: 4.8,
    completedJobs: 98,
    distance: 2.1,
    startingPrice: 300,
    isAvailable: true,
    imageUrl: '',
    latitude: 12.9682,
    longitude: 77.6012,
    bio: 'Licensed electrician for wiring, MCB panels, fans, and inverter setup.',
    skills: 'House wiring, MCB repair, Inverter setup',
    experienceYears: 6,
    serviceArea: 'Market Road',
    serviceRadiusKm: 12,
    languages: 'English, Malayalam, Hindi',
    phone: '+919876500002',
    isSample: true,
  ),
  const WorkerModel(
    id: 'sample_3',
    name: 'Mahesh Gowda',
    profession: 'Carpenter',
    rating: 4.7,
    completedJobs: 76,
    distance: 3.0,
    startingPrice: 350,
    isAvailable: true,
    imageUrl: '',
    latitude: 12.9810,
    longitude: 77.5880,
    bio: 'Custom furniture assembly, door lock repairs, and wooden fittings.',
    skills: 'Door repair, Wardrobe assembly, Woodwork',
    experienceYears: 9,
    serviceArea: 'Station Road',
    serviceRadiusKm: 15,
    languages: 'Kannada, Hindi',
    phone: '+919876500003',
    isSample: true,
  ),
  const WorkerModel(
    id: 'sample_4',
    name: 'Arvind Patel',
    profession: 'Agriculture Specialist',
    rating: 4.9,
    completedJobs: 64,
    distance: 4.5,
    startingPrice: 400,
    isAvailable: false,
    imageUrl: '',
    latitude: 12.9615,
    longitude: 77.5840,
    bio: 'Drip irrigation setup, pump servicing, and garden maintenance.',
    skills: 'Drip irrigation, Pump repair, Lawn care',
    experienceYears: 11,
    serviceArea: 'Green Valley',
    serviceRadiusKm: 20,
    languages: 'Hindi, Gujarati, English',
    phone: '+919876500004',
    isSample: true,
  ),
];
