import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/constants/app_colors.dart';
import '../models/booking_model.dart';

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

/// Opens turn-by-turn driving navigation in Google Maps with ONLY the destination set,
/// so Google Maps starts from the driver's/worker's live phone location.
Future<void> openGoogleMapsDirections(
  BuildContext context, {
  required double destLat,
  required double destLng,
}) async {
  if ((destLat.abs() < 1e-6 && destLng.abs() < 1e-6) ||
      destLat.isNaN ||
      destLng.isNaN) {
    debugPrint('ERROR: Attempted to open Google Maps with invalid coords ($destLat, $destLng)');
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Work location not available, contact support'),
        backgroundColor: AppColors.errorColor,
      ),
    );
    return;
  }

  final uri = Uri.https('www.google.com', '/maps/dir/', {
    'api': '1',
    'destination': '$destLat,$destLng',
    'travelmode': 'driving',
  });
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

/// Shared worker helper: extracts job.workLat / job.workLng via [getJobDestination]
/// and launches Google Maps to the fixed work site (or reports missing coordinates).
Future<void> openJobInGoogleMaps(
  BuildContext context,
  BookingModel job,
) async {
  final dest = getJobDestination(job);
  if (dest == null) {
    debugPrint(
      'ERROR: Missing or zero work_lat/work_lng for booking #${job.id} (status=${job.status})',
    );
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Work location not available, contact support'),
        backgroundColor: AppColors.errorColor,
      ),
    );
    return;
  }
  await openGoogleMapsDirections(
    context,
    destLat: dest.lat,
    destLng: dest.lng,
  );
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
