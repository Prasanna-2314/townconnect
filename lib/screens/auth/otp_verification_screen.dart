import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/utils/validators.dart';
import '../../models/auth_models.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/custom_button.dart';
import '../customer/customer_home_screen.dart';
import '../worker/worker_home_screen.dart';
import 'login_screen.dart';

class OtpVerificationScreen extends ConsumerStatefulWidget {
  final String identifier;
  final String channel;
  final String maskedDestination;
  final int initialCooldownSeconds;
  final String? initialInfoMessage;

  const OtpVerificationScreen({
    super.key,
    required this.identifier,
    this.channel = 'email',
    this.maskedDestination = '',
    this.initialCooldownSeconds = 60,
    this.initialInfoMessage,
  });

  @override
  ConsumerState<OtpVerificationScreen> createState() =>
      _OtpVerificationScreenState();
}

class _OtpVerificationScreenState
    extends ConsumerState<OtpVerificationScreen> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _otpController = TextEditingController();

  bool _isVerifying = false;
  bool _isResending = false;
  String? _errorMessage;
  String? _infoMessage;
  late String _currentChannel;
  late String _maskedDestination;
  late int _cooldownSeconds;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _currentChannel = widget.channel;
    _maskedDestination = widget.maskedDestination.isNotEmpty
        ? widget.maskedDestination
        : widget.identifier;
    _cooldownSeconds = widget.initialCooldownSeconds;
    _infoMessage = widget.initialInfoMessage;
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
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

  Future<void> _verifyOtp() async {
    setState(() {
      _errorMessage = null;
      _infoMessage = null;
    });
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _isVerifying = true);
    try {
      final session = await ref.read(authProvider.notifier).verifySignUpOtp(
            identifier: widget.identifier,
            otp: _otpController.text,
          );
      if (!mounted) return;
      final destination = session.user.role == 'Worker'
          ? const WorkerHomeScreen()
          : const CustomerHomeScreen();
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => destination),
        (route) => false,
      );
    } on AuthApiException catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorMessage = 'Verification failed. Please try again.');
    } finally {
      if (mounted) setState(() => _isVerifying = false);
    }
  }

  Future<void> _resendOtp({String? overrideChannel}) async {
    final isSwitch =
        overrideChannel != null && overrideChannel != _currentChannel;
    if (!isSwitch && _cooldownSeconds > 0) return;
    if (_isResending) return;

    setState(() {
      _errorMessage = null;
      _infoMessage = null;
      _isResending = true;
    });

    try {
      final challenge = await ref.read(authProvider.notifier).resendOtp(
            identifier: widget.identifier,
            purpose: 'signup',
            channel: overrideChannel ?? _currentChannel,
          );
      if (!mounted) return;
      setState(() {
        _currentChannel = challenge.channel;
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
      if (mounted) setState(() => _isResending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final alternateChannel = _currentChannel == 'email' ? 'sms' : 'email';
    final alternateLabel = alternateChannel == 'sms'
        ? "Didn't receive OTP? Try Mobile SMS"
        : "Didn't receive OTP? Try Email";

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text('Verify Your Account',
            style: TextStyle(color: Colors.black87)),
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black87),
          onPressed: () {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const LoginScreen()),
            );
          },
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: AppColors.primaryLight.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        _currentChannel == 'email'
                            ? Icons.mark_email_read_outlined
                            : Icons.sms_outlined,
                        size: 30,
                        color: AppColors.primaryColor,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Enter 6-Digit OTP',
                      style:
                          TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'OTP sent to $_maskedDestination. Expires in 5 minutes and is single-use.',
                      style:
                          TextStyle(color: Colors.grey.shade700, fontSize: 14),
                    ),
                    if (_currentChannel == 'email') ...[
                      const SizedBox(height: 8),
                      Text(
                        'If you do not see the email, please check your spam or junk folder.',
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
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      validator: AuthValidators.validateOtp,
                      decoration: const InputDecoration(
                        hintText: '000000',
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 24),
                    CustomButton(
                      text: 'Verify & Continue',
                      onPressed: _verifyOtp,
                      isLoading: _isVerifying,
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: _cooldownSeconds > 0
                          ? Text(
                              'Resend OTP in ${_cooldownSeconds}s',
                              style: TextStyle(
                                  color: Colors.grey.shade700,
                                  fontWeight: FontWeight.w600),
                            )
                          : TextButton(
                              onPressed: _isResending ? null : () => _resendOtp(),
                              child: _isResending
                                  ? const SizedBox(
                                      height: 16,
                                      width: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : const Text(
                                      'Resend OTP',
                                      style: TextStyle(
                                        color: AppColors.primaryColor,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                            ),
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: TextButton(
                        onPressed: _isResending
                            ? null
                            : () => _resendOtp(overrideChannel: alternateChannel),
                        child: Text(
                          alternateLabel,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
