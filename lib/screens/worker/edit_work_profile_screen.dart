import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/constants/app_colors.dart';
import '../../models/worker_profile_model.dart';
import '../../providers/service_flow_providers.dart';
import '../../services/api_client.dart';
import '../../widgets/custom_button.dart';

class EditWorkProfileScreen extends ConsumerStatefulWidget {
  final WorkerProfileModel? existingProfile;

  const EditWorkProfileScreen({
    super.key,
    this.existingProfile,
  });

  @override
  ConsumerState<EditWorkProfileScreen> createState() =>
      _EditWorkProfileScreenState();
}

class _EditWorkProfileScreenState extends ConsumerState<EditWorkProfileScreen> {
  static const List<String> _professions = [
    'Plumber',
    'Electrician',
    'Carpenter',
    'Painter',
    'Mason',
    'Agriculture Specialist',
    'Driver',
    'Mechanic',
    'Other',
  ];

  final _formKey = GlobalKey<FormState>();
  late String _selectedProfession;
  late final TextEditingController _priceController;
  late final TextEditingController _experienceController;
  late final TextEditingController _skillsController;
  late final TextEditingController _languagesController;
  late final TextEditingController _bioController;
  late final TextEditingController _serviceAreaController;

  double _serviceRadiusKm = 5;
  bool _isAvailable = true;
  double? _locationLat;
  double? _locationLng;
  bool _isLocating = false;
  bool _isSaving = false;
  String? _locationNotice;
  String? _serverError;

  @override
  void initState() {
    super.initState();
    final p = widget.existingProfile;
    final initialProf = p?.profession.trim() ?? '';
    _selectedProfession =
        _professions.contains(initialProf) ? initialProf : _professions.first;
    _priceController = TextEditingController(
      text: p != null && p.startingPrice > 0
          ? p.startingPrice.toStringAsFixed(0)
          : '',
    );
    _experienceController = TextEditingController(
      text: p != null ? p.experienceYears.toString() : '0',
    );
    _skillsController = TextEditingController(text: p?.skills ?? '');
    _languagesController = TextEditingController(text: p?.languages ?? '');
    _bioController = TextEditingController(text: p?.bio ?? '');
    _serviceAreaController = TextEditingController(text: p?.serviceArea ?? '');
    _serviceRadiusKm =
        (p?.serviceRadiusKm ?? 5).clamp(1, 50).toDouble();
    _isAvailable = p?.isAvailable ?? true;
    _locationLat = p?.locationLat;
    _locationLng = p?.locationLng;
  }

  @override
  void dispose() {
    _priceController.dispose();
    _experienceController.dispose();
    _skillsController.dispose();
    _languagesController.dispose();
    _bioController.dispose();
    _serviceAreaController.dispose();
    super.dispose();
  }

  Future<void> _captureCurrentLocation() async {
    setState(() {
      _isLocating = true;
      _locationNotice = null;
    });

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        _applyFallbackLocation(
          'Location services are turned off. Used default neighborhood coordinates.',
        );
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _applyFallbackLocation(
          'Location permission denied. Used default neighborhood coordinates.',
        );
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.medium,
        timeLimit: const Duration(seconds: 8),
      );
      if (!mounted) return;
      setState(() {
        _locationLat = pos.latitude;
        _locationLng = pos.longitude;
        _locationNotice =
            'Captured GPS location (${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)})';
      });
    } catch (_) {
      _applyFallbackLocation(
        'Live GPS unavailable on this device. Used default neighborhood coordinates.',
      );
    } finally {
      if (mounted) {
        setState(() => _isLocating = false);
      }
    }
  }

  void _applyFallbackLocation(String message) {
    if (!mounted) return;
    setState(() {
      _locationLat ??= 12.9716;
      _locationLng ??= 77.5946;
      _locationNotice = message;
    });
  }

  Future<void> _saveProfile() async {
    setState(() => _serverError = null);
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final startingPrice = double.parse(_priceController.text.trim());
    final experienceYears =
        int.tryParse(_experienceController.text.trim()) ?? 0;

    setState(() => _isSaving = true);
    try {
      final saved =
          await ref.read(myWorkerProfileProvider.notifier).saveProfile(
                WorkerProfileUpsertInput(
                  profession: _selectedProfession,
                  startingPrice: startingPrice,
                  experienceYears: experienceYears,
                  bio: _bioController.text.trim(),
                  skills: _skillsController.text.trim(),
                  serviceArea: _serviceAreaController.text.trim(),
                  serviceRadiusKm: _serviceRadiusKm.round(),
                  languages: _languagesController.text.trim(),
                  isAvailable: _isAvailable,
                  locationLat: _locationLat,
                  locationLng: _locationLng,
                ),
              );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Work profile saved successfully!'),
          backgroundColor: AppColors.successColor,
        ),
      );
      Navigator.of(context).pop(saved);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _serverError = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _serverError = 'Could not save profile: $e');
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.existingProfile == null
              ? 'Add Work Profile'
              : 'Edit Work Profile',
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_serverError != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.errorColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppColors.errorColor.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      _serverError!,
                      style: const TextStyle(color: AppColors.errorColor),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                DropdownButtonFormField<String>(
                  initialValue: _selectedProfession,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Profession *',
                    prefixIcon: Icon(Icons.work_outline),
                  ),
                  items: _professions
                      .map(
                        (item) => DropdownMenuItem(
                          value: item,
                          child: Text(item),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _selectedProfession = value);
                    }
                  },
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _priceController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Starting Price (₹) *',
                          hintText: 'e.g. 250',
                          prefixIcon: Icon(Icons.currency_rupee),
                        ),
                        validator: (val) {
                          final raw = val?.trim() ?? '';
                          if (raw.isEmpty) {
                            return 'Enter starting price';
                          }
                          final parsed = double.tryParse(raw);
                          if (parsed == null || parsed < 0) {
                            return 'Enter a valid non-negative price';
                          }
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _experienceController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Experience (yrs)',
                          hintText: '0 - 60',
                          prefixIcon: Icon(Icons.timelapse),
                        ),
                        validator: (val) {
                          final raw = val?.trim() ?? '';
                          if (raw.isEmpty) return 'Required';
                          final parsed = int.tryParse(raw);
                          if (parsed == null || parsed < 0 || parsed > 60) {
                            return '0 to 60 yrs';
                          }
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _skillsController,
                  decoration: const InputDecoration(
                    labelText: 'Skills (comma-separated)',
                    hintText: 'e.g. Pipe fitting, Leak repair, Motor pump',
                    prefixIcon: Icon(Icons.build_outlined),
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _languagesController,
                  decoration: const InputDecoration(
                    labelText: 'Languages Spoken',
                    hintText: 'e.g. English, Hindi, Kannada',
                    prefixIcon: Icon(Icons.translate),
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _bioController,
                  maxLength: 500,
                  maxLines: 3,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Short Bio',
                    hintText: 'Describe your work experience and specialties',
                    alignLabelWithHint: true,
                    counterText: '${_bioController.text.length}/500',
                  ),
                  validator: (val) {
                    if ((val?.length ?? 0) > 500) {
                      return 'Bio must be at most 500 characters';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _serviceAreaController,
                  decoration: const InputDecoration(
                    labelText: 'Service Area / Locality',
                    hintText: 'e.g. Indiranagar, MG Road',
                    prefixIcon: Icon(Icons.location_city_outlined),
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Please enter your primary service area';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Service Radius',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '${_serviceRadiusKm.round()} km',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: AppColors.primaryColor,
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        value: _serviceRadiusKm,
                        min: 1,
                        max: 50,
                        divisions: 49,
                        label: '${_serviceRadiusKm.round()} km',
                        activeColor: AppColors.primaryColor,
                        onChanged: (value) {
                          setState(() => _serviceRadiusKm = value);
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.my_location,
                                color: AppColors.primaryColor,
                                size: 20,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Work Location Coordinates',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed:
                                  _isLocating ? null : _captureCurrentLocation,
                              icon: _isLocating
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.gps_fixed, size: 18),
                              label: Text(
                                _isLocating
                                    ? 'Locating...'
                                    : 'Use my current location',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _locationLat != null && _locationLng != null
                            ? 'Lat: ${_locationLat!.toStringAsFixed(4)}, Lng: ${_locationLng!.toStringAsFixed(4)}'
                            : 'No location captured yet (optional).',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      if (_locationNotice != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          _locationNotice!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Available for new job requests'),
                  activeThumbColor: AppColors.primaryColor,
                  value: _isAvailable,
                  onChanged: (val) => setState(() => _isAvailable = val),
                ),
                const SizedBox(height: 20),
                CustomButton(
                  text: 'Save Work Profile',
                  isLoading: _isSaving,
                  onPressed: _saveProfile,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
