import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/constants/app_colors.dart';
import '../../models/worker_model.dart';
import '../../providers/service_flow_providers.dart';
import '../../services/api_client.dart';
import '../../widgets/app_map.dart';
import '../../widgets/custom_button.dart';

class ServiceRequestScreen extends ConsumerStatefulWidget {
  final WorkerModel worker;

  const ServiceRequestScreen({super.key, required this.worker});

  @override
  ConsumerState<ServiceRequestScreen> createState() =>
      _ServiceRequestScreenState();
}

class _ServiceRequestScreenState extends ConsumerState<ServiceRequestScreen> {
  static const AppLatLng _defaultLocation = AppLatLng(12.9716, 77.5946);

  final _formKey = GlobalKey<FormState>();
  final _addressController = TextEditingController();
  final _problemController = TextEditingController();

  String _selectedDate = 'Tomorrow';
  String _selectedTime = '10:00 AM';
  AppLatLng _selectedLatLng = _defaultLocation;
  bool _capturedGps = false;
  bool _isLocating = false;
  String? _locationNotice;
  bool _consentShared = false;
  bool _isSubmitting = false;
  String? _errorMessage;

  static const List<String> _dateOptions = [
    'Today',
    'Tomorrow',
    'This Weekend',
  ];

  static const List<String> _timeOptions = [
    '09:00 AM',
    '10:00 AM',
    '12:30 PM',
    '03:00 PM',
    '05:30 PM',
  ];

  @override
  void initState() {
    super.initState();
    _captureCustomerLocation(silentIfDenied: true);
  }

  @override
  void dispose() {
    _addressController.dispose();
    _problemController.dispose();
    super.dispose();
  }

  Future<void> _captureCustomerLocation({bool silentIfDenied = false}) async {
    setState(() {
      _isLocating = true;
      if (!silentIfDenied) {
        _locationNotice = null;
      }
    });

    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (!mounted) return;
        setState(() {
          _locationNotice =
              'GPS is off. Tap on the map to drop your pin or enter your address.';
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
          _locationNotice =
              'Location permission denied. Tap the map to drop your service pin or type your address.';
        });
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.medium,
        timeLimit: const Duration(seconds: 5),
      );
      if (!mounted) return;
      setState(() {
        _selectedLatLng = AppLatLng(pos.latitude, pos.longitude);
        _capturedGps = true;
        _locationNotice =
            'Captured GPS (${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)})';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _locationNotice =
            'GPS unavailable. Tap on the map to drop your pin or type your address.';
      });
    } finally {
      if (mounted) {
        setState(() => _isLocating = false);
      }
    }
  }

  Future<void> _submitBooking() async {
    setState(() => _errorMessage = null);

    final workerProfileId = widget.worker.numericId;
    if (widget.worker.isSample || workerProfileId == null) {
      setState(() {
        _errorMessage =
            'This is a sample worker preview. Please choose a registered worker from Explore to create a real booking.';
      });
      return;
    }

    if (!_formKey.currentState!.validate()) {
      return;
    }

    if (!_consentShared) {
      setState(() {
        _errorMessage =
            'Please tick the consent box to share your phone number and location with this worker.';
      });
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      await ref.read(bookingsProvider.notifier).createBooking(
            workerProfileId: workerProfileId,
            serviceType: widget.worker.profession,
            description: _problemController.text.trim(),
            preferredDate: _selectedDate,
            preferredTime: _selectedTime,
            serviceAddress: _addressController.text.trim(),
            customerLat: _selectedLatLng.lat,
            customerLng: _selectedLatLng.lng,
            consentShared: _consentShared,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Service request submitted! Tracking will unlock once accepted.'),
          backgroundColor: AppColors.successColor,
        ),
      );
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = 'Could not submit request: $e');
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.worker;
    return Scaffold(
      appBar: AppBar(title: const Text('Request Service')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: AppColors.primaryColor,
                        child: Text(
                          w.name.isNotEmpty ? w.name[0].toUpperCase() : 'W',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 18,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              w.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            Text(
                              '${w.profession} • Starts at ₹${w.startingPrice.toStringAsFixed(0)}',
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (_errorMessage != null) ...[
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
                      _errorMessage!,
                      style: const TextStyle(color: AppColors.errorColor),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                const Text(
                  'Preferred Date',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: _dateOptions.map((date) {
                    return ChoiceChip(
                      label: Text(date),
                      selected: _selectedDate == date,
                      onSelected: (_) => setState(() => _selectedDate = date),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Preferred Time Slot',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _timeOptions.map((slot) {
                    return ChoiceChip(
                      label: Text(slot),
                      selected: _selectedTime == slot,
                      onSelected: (_) => setState(() => _selectedTime = slot),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 18),
                TextFormField(
                  controller: _addressController,
                  decoration: const InputDecoration(
                    labelText: 'Service Address *',
                    hintText: 'House / Street / Landmark',
                    prefixIcon: Icon(Icons.location_on_outlined),
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Please enter your service address';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.pin_drop_outlined,
                            color: AppColors.primaryColor,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          const Expanded(
                            child: Text(
                              'Service Pin Location',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: _isLocating
                                ? null
                                : () => _captureCustomerLocation(
                                      silentIfDenied: false,
                                    ),
                            icon: _isLocating
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.my_location, size: 16),
                            label: Text(_capturedGps ? 'Refresh GPS' : 'Use GPS'),
                          ),
                        ],
                      ),
                      if (_locationNotice != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            _locationNotice!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: AppMap(
                          height: 180,
                          initialCenter: _selectedLatLng,
                          initialZoom: 15,
                          markers: [
                            AppMapMarker(
                              id: 'customer_pin',
                              position: _selectedLatLng,
                              title: 'Your service location',
                              color: AppMarkerColor.blue,
                            ),
                          ],
                          onTap: (tapped) {
                            setState(() {
                              _selectedLatLng = tapped;
                              _locationNotice =
                                  'Dropped pin at ${tapped.lat.toStringAsFixed(4)}, ${tapped.lng.toStringAsFixed(4)}';
                            });
                          },
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Pin: ${_selectedLatLng.lat.toStringAsFixed(4)}, ${_selectedLatLng.lng.toStringAsFixed(4)} (tap map to adjust)',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _problemController,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Describe the issue *',
                    hintText: 'e.g. Kitchen sink pipe is leaking near valve',
                    alignLabelWithHint: true,
                  ),
                  validator: (val) {
                    if (val == null || val.trim().length < 3) {
                      return 'Please enter at least 3 characters';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                CheckboxListTile(
                  value: _consentShared,
                  contentPadding: EdgeInsets.zero,
                  activeColor: AppColors.primaryColor,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'Your phone number and location will be shared with this worker',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                  onChanged: (checked) {
                    setState(() => _consentShared = checked ?? false);
                  },
                ),
                const SizedBox(height: 16),
                CustomButton(
                  text: 'Confirm Booking Request',
                  isLoading: _isSubmitting,
                  onPressed: _submitBooking,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
