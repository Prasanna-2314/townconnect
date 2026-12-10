import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/constants/app_colors.dart';

Future<void> launchPhoneCall(
  BuildContext context, {
  required String phone,
  required String label,
}) async {
  final cleaned = phone.trim();
  if (cleaned.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Phone number for $label is unavailable.')),
    );
    return;
  }
  final uri = Uri(scheme: 'tel', path: cleaned);
  try {
    final ok = await launchUrl(uri);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Call $label at $cleaned')),
      );
    }
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Call $label at $cleaned')),
    );
  }
}

Future<void> copyPhoneNumber(BuildContext context, String phone) async {
  final cleaned = phone.trim();
  if (cleaned.isEmpty) return;
  await Clipboard.setData(ClipboardData(text: cleaned));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('Copied $cleaned')),
  );
}

Future<void> openGoogleMapsDirections(
  BuildContext context, {
  required double destLat,
  required double destLng,
  double? originLat,
  double? originLng,
}) async {
  final params = <String, String>{
    'api': '1',
    'destination': '$destLat,$destLng',
    if (originLat != null && originLng != null)
      'origin': '$originLat,$originLng',
  };
  final uri = Uri.https('www.google.com', '/maps/dir/', params);
  try {
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Open directions: $uri')),
      );
    }
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Open directions: $uri')),
    );
  }
}

class PhoneActionRow extends StatelessWidget {
  final String phone;
  final String contactLabel;
  final bool compact;

  const PhoneActionRow({
    super.key,
    required this.phone,
    required this.contactLabel,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final cleaned = phone.trim();
    if (cleaned.isEmpty) {
      return const SizedBox.shrink();
    }

    return Row(
      children: [
        const Icon(Icons.phone_outlined, size: 16, color: AppColors.primaryColor),
        const SizedBox(width: 6),
        Expanded(
          child: SelectableText(
            cleaned,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: compact ? 13 : 14,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Copy phone',
          visualDensity: VisualDensity.compact,
          onPressed: () => copyPhoneNumber(context, cleaned),
          icon: const Icon(Icons.copy_outlined, size: 18),
        ),
        IconButton(
          tooltip: 'Call $contactLabel',
          visualDensity: VisualDensity.compact,
          onPressed: () => launchPhoneCall(
            context,
            phone: cleaned,
            label: contactLabel,
          ),
          icon: const Icon(Icons.call, size: 18, color: AppColors.primaryColor),
        ),
      ],
    );
  }
}
