import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../models/auth_models.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/custom_button.dart';
import 'login_screen.dart';
import 'otp_verification_screen.dart';

class ChooseVerificationMethodScreen extends ConsumerStatefulWidget {
  final String identifier;
  final String maskedEmail;
  final String maskedPhone;
  final String preferredChannel;

  const ChooseVerificationMethodScreen({
    super.key,
    required this.identifier,
    required this.maskedEmail,
    required this.maskedPhone,
    this.preferredChannel = 'email',
  });

  @override
  ConsumerState<ChooseVerificationMethodScreen> createState() =>
      _ChooseVerificationMethodScreenState();
}

class _ChooseVerificationMethodScreenState
    extends ConsumerState<ChooseVerificationMethodScreen> {
  late String _selectedChannel;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _selectedChannel = widget.preferredChannel == 'sms' ? 'sms' : 'email';
  }

  Future<void> _sendOtp() async {
    setState(() {
      _errorMessage = null;
      _isLoading = true;
    });
    try {
      final challenge =
          await ref.read(authProvider.notifier).sendVerificationOtp(
                identifier: widget.identifier,
                channel: _selectedChannel,
              );
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => OtpVerificationScreen(
            identifier: challenge.identifier,
            channel: challenge.channel,
            maskedDestination: challenge.maskedDestination,
            initialCooldownSeconds: challenge.cooldownSeconds,
            initialInfoMessage:
                challenge.fallbackUsed ? challenge.message : null,
          ),
        ),
      );
    } on AuthApiException catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorMessage =
          "We couldn't send the OTP. Please try again or use another method.");
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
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
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Choose Verification Method',
                    style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Your account is not verified yet. Select where you want to receive your 6-digit verification OTP.',
                    style: TextStyle(color: Colors.grey.shade700, fontSize: 14),
                  ),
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
                      child: Text(
                        _errorMessage!,
                        style:
                            TextStyle(color: Colors.red.shade800, fontSize: 13),
                      ),
                    ),
                  ],
                  _ChannelOptionCard(
                    title: 'Verify by Email',
                    subtitle: widget.maskedEmail,
                    icon: Icons.email_outlined,
                    selected: _selectedChannel == 'email',
                    onTap: () => setState(() => _selectedChannel = 'email'),
                  ),
                  const SizedBox(height: 12),
                  _ChannelOptionCard(
                    title: 'Verify by Mobile Number',
                    subtitle: widget.maskedPhone.isNotEmpty
                        ? widget.maskedPhone
                        : 'SMS OTP to your registered mobile',
                    icon: Icons.sms_outlined,
                    selected: _selectedChannel == 'sms',
                    onTap: () => setState(() => _selectedChannel = 'sms'),
                  ),
                  const SizedBox(height: 28),
                  CustomButton(
                    text: 'Send Verification OTP',
                    onPressed: _sendOtp,
                    isLoading: _isLoading,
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

class _ChannelOptionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _ChannelOptionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primaryLight.withValues(alpha: 0.1)
              : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.primaryColor : Colors.grey.shade300,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: selected ? AppColors.primaryColor : Colors.grey.shade700,
              size: 28,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: selected ? AppColors.primaryColor : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
                  ),
                ],
              ),
            ),
            Icon(
              selected ? Icons.check_circle : Icons.radio_button_unchecked,
              color: selected ? AppColors.primaryColor : Colors.grey,
            ),
          ],
        ),
      ),
    );
  }
}
