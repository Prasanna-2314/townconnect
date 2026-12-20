import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../models/payment_models.dart';
import '../../models/worker_profile_model.dart';
import '../../providers/auth_provider.dart';
import '../../providers/service_flow_providers.dart';
import '../../services/api_client.dart';

class PayoutDetailsScreen extends ConsumerStatefulWidget {
  final WorkerProfileModel? existingProfile;

  const PayoutDetailsScreen({super.key, this.existingProfile});

  @override
  ConsumerState<PayoutDetailsScreen> createState() =>
      _PayoutDetailsScreenState();
}

class _PayoutDetailsScreenState extends ConsumerState<PayoutDetailsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _fullNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  final _panController = TextEditingController();
  final _accountNumberController = TextEditingController();
  final _ifscController = TextEditingController();
  final _upiController = TextEditingController();

  String _businessType = 'individual';
  bool _useUpi = false;
  bool _isSaving = false;
  bool _obscureAccount = true;
  String? _errorMessage;

  static const _businessTypes = <String, String>{
    'individual': 'Individual',
    'proprietorship': 'Proprietorship',
    'partnership': 'Partnership',
    'private_limited': 'Private Limited',
  };

  @override
  void initState() {
    super.initState();
    final user = ref.read(authProvider).user;
    final profile = widget.existingProfile;
    _fullNameController.text =
        profile?.payoutBeneficiaryName ?? profile?.workerName ?? user?.name ?? '';
    _phoneController.text =
        profile?.workerPhone.isNotEmpty == true
            ? profile!.workerPhone
            : (user?.phone ?? '');
    _emailController.text = user?.email ?? '';
    _businessType = profile?.payoutBusinessType ?? 'individual';
    if (!_businessTypes.containsKey(_businessType)) {
      _businessType = 'individual';
    }
    _ifscController.text = profile?.payoutIfsc ?? '';
    if ((profile?.payoutMethod ?? '') == 'upi' &&
        (profile?.payoutUpiId ?? '').isNotEmpty) {
      _useUpi = true;
      _upiController.text = profile!.payoutUpiId!;
    }
  }

  @override
  void dispose() {
    _fullNameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _panController.dispose();
    _accountNumberController.dispose();
    _ifscController.dispose();
    _upiController.dispose();
    super.dispose();
  }

  String _kycLabel(String status) {
    switch (status) {
      case 'activated':
        return 'Activated';
      case 'under_review':
        return 'Under Review';
      case 'created':
        return 'Created (Pending Verification)';
      case 'needs_clarification':
        return 'Needs Clarification';
      case 'rejected':
        return 'Rejected';
      default:
        return 'Not Submitted';
    }
  }

  Color _kycColor(String status) {
    switch (status) {
      case 'activated':
        return AppColors.successColor;
      case 'under_review':
      case 'created':
        return Colors.orange;
      case 'needs_clarification':
      case 'rejected':
        return AppColors.errorColor;
      default:
        return AppColors.textSecondary;
    }
  }

  Future<void> _submit() async {
    setState(() => _errorMessage = null);
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() => _isSaving = true);
    try {
      final input = PayoutAccountInput(
        fullName: _fullNameController.text,
        phone: _phoneController.text,
        email: _emailController.text,
        pan: _panController.text,
        businessType: _businessType,
        bankAccountNumber: _useUpi ? null : _accountNumberController.text,
        ifscCode: _useUpi ? null : _ifscController.text,
        upiId: _useUpi ? _upiController.text : null,
      );
      final updated = await ref
          .read(myWorkerProfileProvider.notifier)
          .submitPayoutAccount(input);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Payout account saved (KYC: ${_kycLabel(updated.kycStatus)}).',
          ),
          backgroundColor: AppColors.successColor,
        ),
      );
      Navigator.of(context).pop(updated);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = 'Failed to save payout details: $e');
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile =
        ref.watch(myWorkerProfileProvider).valueOrNull ?? widget.existingProfile;
    final kycStatus = profile?.kycStatus ?? 'not_submitted';
    final kycColor = _kycColor(kycStatus);

    return Scaffold(
      backgroundColor: AppColors.backgroundColor,
      appBar: AppBar(title: const Text('Payout Details')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: kycColor.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: kycColor.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.verified_user_outlined,
                          size: 20, color: kycColor),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'KYC Status: ${_kycLabel(kycStatus)}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: kycColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if ((profile?.razorpayAccountId ?? '').isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Linked Account: ${profile!.razorpayAccountId}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                  if ((profile?.payoutAccountLast4 ?? '').isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Saved Bank Account: XXXX${profile!.payoutAccountLast4}'
                      '${(profile.payoutIfsc ?? '').isNotEmpty ? ' • ${profile.payoutIfsc}' : ''}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                  if ((profile?.payoutUpiId ?? '').isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Saved UPI: ${profile!.payoutUpiId}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                  if ((profile?.payoutKycNotes ?? '').isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      profile!.payoutKycNotes!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (_errorMessage != null)
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.errorColor.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.errorColor.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  _errorMessage!,
                  style: const TextStyle(
                    color: AppColors.errorColor,
                    fontSize: 13,
                  ),
                ),
              ),
            TextFormField(
              controller: _fullNameController,
              decoration: const InputDecoration(
                labelText: 'Full Name (as per PAN / Bank)',
                prefixIcon: Icon(Icons.person_outline),
              ),
              textInputAction: TextInputAction.next,
              validator: (val) => (val == null || val.trim().length < 2)
                  ? 'Enter your full legal name'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _phoneController,
              decoration: const InputDecoration(
                labelText: 'Phone Number',
                prefixIcon: Icon(Icons.phone_outlined),
              ),
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              validator: (val) => (val == null || val.trim().length < 8)
                  ? 'Enter a valid phone number'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _emailController,
              decoration: const InputDecoration(
                labelText: 'Email Address',
                prefixIcon: Icon(Icons.email_outlined),
              ),
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              validator: (val) {
                final v = val?.trim() ?? '';
                if (!v.contains('@') || !v.contains('.')) {
                  return 'Enter a valid email address';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _panController,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'PAN Number (e.g. ABCDE1234F)',
                prefixIcon: Icon(Icons.badge_outlined),
              ),
              textInputAction: TextInputAction.next,
              validator: (val) {
                final v = (val ?? '').trim().toUpperCase();
                if (!RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$').hasMatch(v)) {
                  return 'Enter a valid 10-character PAN (e.g. ABCDE1234F)';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _businessType,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Business Type',
                prefixIcon: Icon(Icons.business_outlined),
              ),
              items: _businessTypes.entries
                  .map(
                    (e) => DropdownMenuItem<String>(
                      value: e.key,
                      child: Text(e.value),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                if (val != null) {
                  setState(() => _businessType = val);
                }
              },
            ),
            const SizedBox(height: 18),
            const Text(
              'Settlement Method',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment<bool>(
                  value: false,
                  label: Text('Bank + IFSC'),
                  icon: Icon(Icons.account_balance_outlined),
                ),
                ButtonSegment<bool>(
                  value: true,
                  label: Text('UPI ID'),
                  icon: Icon(Icons.qr_code_2_outlined),
                ),
              ],
              selected: <bool>{_useUpi},
              onSelectionChanged: (selection) {
                setState(() => _useUpi = selection.first);
              },
            ),
            const SizedBox(height: 14),
            if (!_useUpi) ...[
              TextFormField(
                controller: _accountNumberController,
                obscureText: _obscureAccount,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Bank Account Number',
                  helperText:
                      'Full account number is never stored — only last 4 digits are saved.',
                  prefixIcon: const Icon(Icons.account_balance),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureAccount
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                    onPressed: () =>
                        setState(() => _obscureAccount = !_obscureAccount),
                  ),
                ),
                validator: (val) {
                  if (_useUpi) return null;
                  final digits = (val ?? '').trim();
                  if (!RegExp(r'^\d{9,18}$').hasMatch(digits)) {
                    return 'Enter a valid 9 to 18 digit account number';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _ifscController,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'IFSC Code (e.g. HDFC0001234)',
                  prefixIcon: Icon(Icons.pin_outlined),
                ),
                validator: (val) {
                  if (_useUpi) return null;
                  final v = (val ?? '').trim().toUpperCase();
                  if (!RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(v)) {
                    return 'Enter a valid 11-character IFSC code';
                  }
                  return null;
                },
              ),
            ] else ...[
              TextFormField(
                controller: _upiController,
                decoration: const InputDecoration(
                  labelText: 'UPI ID (e.g. name@okicici)',
                  prefixIcon: Icon(Icons.alternate_email),
                ),
                validator: (val) {
                  if (!_useUpi) return null;
                  final v = (val ?? '').trim();
                  if (!RegExp(r'^[a-zA-Z0-9._-]{2,}@[a-zA-Z0-9]{2,}$')
                      .hasMatch(v)) {
                    return 'Enter a valid UPI ID (e.g. name@okaxis)';
                  }
                  return null;
                },
              ),
            ],
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _isSaving ? null : _submit,
              icon: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(
                _isSaving
                    ? 'Submitting Payout KYC...'
                    : 'Save & Verify Payout Account',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
