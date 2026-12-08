import 'package:flutter/material.dart';

import '../core/utils/validators.dart';

class PasswordStrengthChecklist extends StatelessWidget {
  final String password;

  const PasswordStrengthChecklist({super.key, required this.password});

  @override
  Widget build(BuildContext context) {
    final checks = AuthValidators.checkPassword(password);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F8FA),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Password must include:',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          _RuleRow(label: 'At least 8 characters', met: checks.hasMinLength),
          _RuleRow(label: 'One uppercase letter (A-Z)', met: checks.hasUppercase),
          _RuleRow(label: 'One lowercase letter (a-z)', met: checks.hasLowercase),
          _RuleRow(label: 'One number (0-9)', met: checks.hasDigit),
          _RuleRow(
              label: 'One special character (!@#\$...)',
              met: checks.hasSpecialChar),
        ],
      ),
    );
  }
}

class _RuleRow extends StatelessWidget {
  final String label;
  final bool met;

  const _RuleRow({required this.label, required this.met});

  @override
  Widget build(BuildContext context) {
    final color = met ? const Color(0xFF18634B) : Colors.grey.shade600;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(
            met ? Icons.check_circle : Icons.radio_button_unchecked,
            size: 15,
            color: color,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: color),
            ),
          ),
        ],
      ),
    );
  }
}
