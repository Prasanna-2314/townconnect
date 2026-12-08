import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/utils/validators.dart';
import '../../models/auth_models.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/custom_textfield.dart';
import 'reset_password_screen.dart';

class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _identifierFormKey = GlobalKey<FormState>();
  final _otpFormKey = GlobalKey<FormState>();
  final TextEditingController _identifierController = TextEditingController();
  final TextEditingController _otpController = TextEditingController();

  bool _otpSent = false;
  String _selectedChannel = 'email';
  String _sentIdentifier = '';
  String _maskedDestination = '';
  bool _isLoading = false;
  String? _errorMessage;
  String? _infoMessage;
  int _cooldownSeconds = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _identifierController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    if (_cooldownSeconds <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() => _cooldownSeconds = 0);
      } else {
        setState(() => _cooldownSeconds -= 1);
      }
    });
  }

  Future<void> _sendResetOtp({String? overrideChannel}) async {
    setState(() {
      _errorMessage = null;
      _infoMessage = null;
    });
    if (!_otpSent && !(_identifierFormKey.currentState?.validate() ?? false)) {
      return;
    }

    final targetChannel = overrideChannel ?? _selectedChannel;
    final identifier =
        _otpSent ? _sentIdentifier : _identifierController.text.trim();

    setState(() => _isLoading = true);
    try {
      final challenge = _otpSent
          ? await ref.read(authProvider.notifier).resendOtp(
                identifier: identifier,
                purpose: 'reset',
                channel: targetChannel,
              )
          : await ref.read(authProvider.notifier).forgotPassword(
                identifier: identifier,
                channel: targetChannel,
              );
      if (!mounted) return;
      setState(() {
        _otpSent = true;
        _selectedChannel = challenge.channel;
        _sentIdentifier = challenge.identifier;
        _maskedDestination = challenge.maskedDestination;
        _infoMessage = challenge.message;
        _cooldownSeconds = challenge.cooldownSeconds;
        _otpController.clear();
      });
      _startTimer();
    } on AuthApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        if (e.retryAfterSeconds != null && e.retryAfterSeconds! > 0) {
          _cooldownSeconds = e.retryAfterSeconds!;
          _startTimer();
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorMessage =
          "We couldn't send the OTP. Please try again or use another method.");
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _verifyResetOtp() async {
    setState(() {
      _errorMessage = null;
      _infoMessage = null;
    });
    if (!(_otpFormKey.currentState?.validate() ?? false)) return;

    setState(() => _isLoading = true);
    try {
      final result = await ref.read(authProvider.notifier).verifyResetOtp(
            identifier: _sentIdentifier,
            otp: _otpController.text,
          );
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => ResetPasswordScreen(resetToken: result.resetToken),
        ),
      );
    } on AuthApiException catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorMessage = 'Verification failed. Try again.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final alternateChannel = _selectedChannel == 'email' ? 'sms' : 'email';

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text('Forgot Password',
            style: TextStyle(color: Colors.black87)),
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black87),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Reset Your Password',
                    style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _otpSent
                        ? 'OTP sent to $_maskedDestination (expires in 15 minutes).'
                        : 'Enter your registered email or phone number and choose how to receive your password reset OTP.',
                    style: TextStyle(color: Colors.grey.shade700, fontSize: 14),
                  ),
                  if (_otpSent && _selectedChannel == 'email') ...[
                    const SizedBox(height: 8),
                    Text(
                      'Check your spam or junk folder if you do not see the email.',
                      style: TextStyle(
                          color: Colors.orange.shade800,
                          fontSize: 12,
                          fontWeight: FontWeight.w600),
                    ),
                  ],
                  const SizedBox(height: 24),
                  if (_errorMessage != null) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.red.shade200),
                      ),
                      child: Text(_errorMessage!,
                          style: TextStyle(
                              color: Colors.red.shade800, fontSize: 13)),
                    ),
                  ],
                  if (_infoMessage != null) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: Colors.green.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.green.shade200),
                      ),
                      child: Text(_infoMessage!,
                          style: TextStyle(
                              color: Colors.green.shade800, fontSize: 13)),
                    ),
                  ],
                  if (!_otpSent)
                    Form(
                      key: _identifierFormKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CustomTextField(
                            label: 'Email or Phone Number',
                            hint: 'you@example.com or +91 9876543210',
                            controller: _identifierController,
                            keyboardType: TextInputType.emailAddress,
                            prefixIcon: Icons.person_outline,
                            validator: AuthValidators.validateIdentifier,
                          ),
                          const Text(
                            'Receive reset OTP via:',
                            style: TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: _ResetChannelChip(
                                  label: 'Verify by Email',
                                  icon: Icons.email_outlined,
                                  selected: _selectedChannel == 'email',
                                  onTap: () => setState(
                                      () => _selectedChannel = 'email'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _ResetChannelChip(
                                  label: 'Verify by Mobile',
                                  icon: Icons.sms_outlined,
                                  selected: _selectedChannel == 'sms',
                                  onTap: () =>
                                      setState(() => _selectedChannel = 'sms'),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          CustomButton(
                            text: 'Send Reset Code',
                            onPressed: _sendResetOtp,
                            isLoading: _isLoading,
                          ),
                        ],
                      ),
                    )
                  else
                    Form(
                      key: _otpFormKey,
                      child: Column(
                        children: [
                          TextFormField(
                            controller: _otpController,
                            keyboardType: TextInputType.number,
                            maxLength: 6,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 8,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly
                            ],
                            validator: AuthValidators.validateOtp,
                            decoration: const InputDecoration(
                              hintText: '000000',
                              counterText: '',
                            ),
                          ),
                          const SizedBox(height: 20),
                          CustomButton(
                            text: 'Verify Reset Code',
                            onPressed: _verifyResetOtp,
                            isLoading: _isLoading,
                          ),
                          const SizedBox(height: 16),
                          Center(
                            child: _cooldownSeconds > 0
                                ? Text(
                                    'Resend code in ${_cooldownSeconds}s',
                                    style: TextStyle(
                                        color: Colors.grey.shade700,
                                        fontWeight: FontWeight.w600),
                                  )
                                : TextButton(
                                    onPressed:
                                        _isLoading ? null : () => _sendResetOtp(),
                                    child: const Text(
                                      'Resend Reset Code',
                                      style: TextStyle(
                                        color: AppColors.primaryColor,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                          ),
                          Center(
                            child: TextButton(
                              onPressed: _isLoading
                                  ? null
                                  : () => _sendResetOtp(
                                      overrideChannel: alternateChannel),
                              child: Text(
                                alternateChannel == 'sms'
                                    ? "Didn't receive OTP? Try Mobile SMS"
                                    : "Didn't receive OTP? Try Email",
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ResetChannelChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _ResetChannelChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primaryLight.withValues(alpha: 0.1)
              : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppColors.primaryColor : Colors.grey.shade300,
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          children: [
            Icon(icon,
                color: selected ? AppColors.primaryColor : Colors.grey,
                size: 24),
            const SizedBox(height: 4),
            Text(
              label,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: selected ? AppColors.primaryColor : Colors.grey.shade700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
