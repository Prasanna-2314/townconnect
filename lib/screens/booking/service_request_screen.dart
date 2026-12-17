import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../models/worker_model.dart';
import '../../providers/service_flow_providers.dart';
import '../../services/api_client.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/work_location_picker.dart';

class ServiceRequestScreen extends ConsumerStatefulWidget {
  final WorkerModel worker;

  const ServiceRequestScreen({super.key, required this.worker});

  @override
  ConsumerState<ServiceRequestScreen> createState() =>
      _ServiceRequestScreenState();
}

class _ServiceRequestScreenState extends ConsumerState<ServiceRequestScreen> {
  final _formKey = GlobalKey<FormState>();
  final _locationPickerKey = GlobalKey<WorkLocationPickerState>();
  final _problemController = TextEditingController();

  String _selectedDate = 'Tomorrow';
  String _selectedTime = '10:00 AM';
  WorkLocationValue? _selectedWorkLocation;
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
  void dispose() {
    _problemController.dispose();
    super.dispose();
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

    final workLoc = _selectedWorkLocation ??
        await _locationPickerKey.currentState?.ensureFreshCoordinates();
    if (!mounted) return;
    if (workLoc == null ||
        workLoc.address.isEmpty ||
        (workLoc.lat.abs() < 1e-6 && workLoc.lng.abs() < 1e-6)) {
      setState(() {
        _errorMessage = 'Please confirm the work location';
      });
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
            workAddress: workLoc.address,
            workLandmark: workLoc.landmark.isEmpty ? null : workLoc.landmark,
            workLat: workLoc.lat,
            workLng: workLoc.lng,
            consentShared: _consentShared,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Service request submitted! Exact location unlocks once accepted.'),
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
      appBar: AppBar(title: const Text('Request a Job')),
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
                WorkLocationPicker(
                  key: _locationPickerKey,
                  onChanged: (value) {
                    setState(() => _selectedWorkLocation = value);
                  },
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
