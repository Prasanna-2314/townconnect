import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/utils/validators.dart';
import '../../models/auth_models.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/custom_textfield.dart';
import '../../widgets/password_strength_checklist.dart';
import 'otp_verification_screen.dart';

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController nameController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController phoneController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController confirmPasswordController =
      TextEditingController();

  String selectedRole = 'Customer';
  String selectedChannel = 'email';
  bool isLoading = false;
  bool obscurePassword = true;
  bool obscureConfirm = true;
  String? errorMessage;

  @override
  void dispose() {
    nameController.dispose();
    emailController.dispose();
    phoneController.dispose();
    passwordController.dispose();
    confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> handleRegister() async {
    setState(() => errorMessage = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => isLoading = true);
    try {
      final challenge = await ref.read(authProvider.notifier).signUp(
            name: nameController.text,
            email: emailController.text,
            phone: phoneController.text,
            password: passwordController.text,
            confirmPassword: confirmPasswordController.text,
            channel: selectedChannel,
            role: selectedRole,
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
      setState(() => errorMessage = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => errorMessage = 'Something went wrong. Please try again.');
    } finally {
      if (mounted) {
        setState(() => isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Form(
                key: _formKey,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Create Account',
                      style:
                          TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Join VillageConnect and verify your account with a one-time code.',
                      style: TextStyle(fontSize: 15, color: Colors.grey),
                    ),
                    const SizedBox(height: 24),
                    if (errorMessage != null) ...[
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
                          errorMessage!,
                          style: TextStyle(
                              color: Colors.red.shade800, fontSize: 13),
                        ),
                      ),
                    ],
                    CustomTextField(
                      label: 'Full Name',
                      hint: 'Enter your full name',
                      controller: nameController,
                      prefixIcon: Icons.person,
                      validator: AuthValidators.validateName,
                      textInputAction: TextInputAction.next,
                    ),
                    CustomTextField(
                      label: 'Email Address',
                      hint: 'you@example.com',
                      controller: emailController,
                      keyboardType: TextInputType.emailAddress,
                      prefixIcon: Icons.email_outlined,
                      validator: AuthValidators.validateEmail,
                      textInputAction: TextInputAction.next,
                    ),
                    CustomTextField(
                      label: 'Phone Number',
                      hint: '+91 9876543210',
                      controller: phoneController,
                      keyboardType: TextInputType.phone,
                      prefixIcon: Icons.phone,
                      validator: AuthValidators.validatePhone,
                      textInputAction: TextInputAction.next,
                    ),
                    CustomTextField(
                      label: 'Password',
                      hint: 'Create a strong password',
                      controller: passwordController,
                      isPassword: obscurePassword,
                      prefixIcon: Icons.lock,
                      validator: AuthValidators.validatePassword,
                      onChanged: (_) => setState(() {}),
                      textInputAction: TextInputAction.next,
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscurePassword
                              ? Icons.visibility
                              : Icons.visibility_off,
                          color: Colors.grey,
                        ),
                        onPressed: () =>
                            setState(() => obscurePassword = !obscurePassword),
                      ),
                    ),
                    PasswordStrengthChecklist(
                        password: passwordController.text),
                    const SizedBox(height: 16),
                    CustomTextField(
                      label: 'Confirm Password',
                      hint: 'Re-enter your password',
                      controller: confirmPasswordController,
                      isPassword: obscureConfirm,
                      prefixIcon: Icons.lock_outline,
                      validator: (val) => AuthValidators.validateConfirmPassword(
                          val, passwordController.text),
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscureConfirm
                              ? Icons.visibility
                              : Icons.visibility_off,
                          color: Colors.grey,
                        ),
                        onPressed: () =>
                            setState(() => obscureConfirm = !obscureConfirm),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Send verification OTP via:',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _SelectionCard(
                            title: 'Verify by Email',
                            icon: Icons.email_outlined,
                            isSelected: selectedChannel == 'email',
                            onTap: () =>
                                setState(() => selectedChannel = 'email'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _SelectionCard(
                            title: 'Verify by Mobile',
                            icon: Icons.sms_outlined,
                            isSelected: selectedChannel == 'sms',
                            onTap: () =>
                                setState(() => selectedChannel = 'sms'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'I am a:',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _SelectionCard(
                            title: 'Customer',
                            icon: Icons.person_search,
                            isSelected: selectedRole == 'Customer',
                            onTap: () =>
                                setState(() => selectedRole = 'Customer'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _SelectionCard(
                            title: 'Worker',
                            icon: Icons.handyman,
                            isSelected: selectedRole == 'Worker',
                            onTap: () =>
                                setState(() => selectedRole = 'Worker'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 28),
                    CustomButton(
                      text: 'Create Account',
                      onPressed: handleRegister,
                      isLoading: isLoading,
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Already have an account? Log In'),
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

class _SelectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  const _SelectionCard({
    required this.title,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? AppColors.primaryLight.withValues(alpha: 0.1)
              : Colors.white,
          border: Border.all(
            color: isSelected ? AppColors.primaryColor : Colors.grey.shade300,
            width: 2,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Icon(icon,
                color: isSelected ? AppColors.primaryColor : Colors.grey,
                size: 28),
            const SizedBox(height: 6),
            Text(
              title,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: isSelected ? AppColors.primaryColor : Colors.grey,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
