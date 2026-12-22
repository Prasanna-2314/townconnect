import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../models/app_version_model.dart';
import '../../providers/service_flow_providers.dart';
import '../../services/api_client.dart';

class AdminDashboardScreen extends ConsumerStatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  ConsumerState<AdminDashboardScreen> createState() =>
      _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends ConsumerState<AdminDashboardScreen> {
  final _versionFormKey = GlobalKey<FormState>();
  final _latestVersionController = TextEditingController(text: '1.0.0');
  final _minRequiredController = TextEditingController(text: '1.0.0');
  final _apkUrlController = TextEditingController();
  final _releaseNotesController = TextEditingController();
  bool _savingVersion = false;

  final List<Map<String, String>> _pendingWorkers = [
    {
      'name': 'Worker 1',
      'profession': 'Plumber',
      'status': 'Awaiting verification',
    },
    {
      'name': 'Worker 2',
      'profession': 'Electrician',
      'status': 'Awaiting verification',
    },
    {
      'name': 'Worker 3',
      'profession': 'Carpenter',
      'status': 'Awaiting verification',
    },
  ];

  @override
  void initState() {
    super.initState();
    _loadCurrentVersionConfig();
  }

  @override
  void dispose() {
    _latestVersionController.dispose();
    _minRequiredController.dispose();
    _apkUrlController.dispose();
    _releaseNotesController.dispose();
    super.dispose();
  }

  Future<void> _loadCurrentVersionConfig() async {
    try {
      final info =
          await ref.read(appUpdateServiceProvider).fetchLatestVersion();
      if (!mounted) return;
      _latestVersionController.text = info.latestVersion;
      _minRequiredController.text = info.minRequiredVersion;
      _apkUrlController.text = info.apkUrl;
      _releaseNotesController.text = info.releaseNotes;
    } catch (_) {
      // Non-fatal in offline/test environments.
    }
  }

  Future<void> _publishVersionConfig() async {
    if (!_versionFormKey.currentState!.validate()) return;
    setState(() => _savingVersion = true);
    try {
      final saved = await ref
          .read(appUpdateServiceProvider)
          .updateRemoteVersionConfig(
            AppVersionInfo(
              latestVersion: _latestVersionController.text.trim(),
              minRequiredVersion: _minRequiredController.text.trim(),
              apkUrl: _apkUrlController.text.trim(),
              releaseNotes: _releaseNotesController.text.trim(),
            ),
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Published v${saved.latestVersion} (min v${saved.minRequiredVersion}).',
          ),
          backgroundColor: AppColors.successColor,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not update version config: $e'),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _savingVersion = false);
      }
    }
  }

  void _updateVerification(int index, String decision) {
    final name = _pendingWorkers[index]['name']!;
    setState(() {
      _pendingWorkers[index]['status'] = decision;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$name marked as $decision.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pendingCount = _pendingWorkers
        .where((w) => w['status'] == 'Awaiting verification')
        .length;

    return Scaffold(
      appBar: AppBar(title: const Text('Admin Dashboard')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Platform Overview',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _buildStatCard(
                  'Pending Approvals',
                  '$pendingCount',
                  Colors.orange,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildStatCard(
                  'Active Jobs',
                  '45',
                  AppColors.primaryColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          const Text(
            'App Update Config',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _versionFormKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _latestVersionController,
                            decoration: const InputDecoration(
                              labelText: 'Latest Version',
                              hintText: '1.1.0',
                            ),
                            validator: (val) =>
                                RegExp(r'^\d+\.\d+\.\d+$').hasMatch(
                                        (val ?? '').trim())
                                    ? null
                                    : 'Use x.y.z',
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _minRequiredController,
                            decoration: const InputDecoration(
                              labelText: 'Min Required',
                              hintText: '1.0.0',
                            ),
                            validator: (val) =>
                                RegExp(r'^\d+\.\d+\.\d+$').hasMatch(
                                        (val ?? '').trim())
                                    ? null
                                    : 'Use x.y.z',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _apkUrlController,
                      decoration: const InputDecoration(
                        labelText: 'APK Download URL',
                        hintText: 'https://.../app-release.apk',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _releaseNotesController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Release Notes',
                        hintText: 'What changed in this build...',
                      ),
                    ),
                    const SizedBox(height: 14),
                    ElevatedButton.icon(
                      onPressed:
                          _savingVersion ? null : _publishVersionConfig,
                      icon: _savingVersion
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.publish_outlined),
                      label: Text(
                        _savingVersion ? 'Publishing...' : 'Publish Update Config',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Pending Verifications',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          ...List.generate(_pendingWorkers.length, (index) {
            final worker = _pendingWorkers[index];
            final status = worker['status']!;
            final isPending = status == 'Awaiting verification';
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.person)),
                title: Text('${worker['name']} - ${worker['profession']}'),
                subtitle: Text(status),
                trailing: isPending
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Approve',
                            icon: const Icon(
                              Icons.check_circle,
                              color: Colors.green,
                            ),
                            onPressed: () =>
                                _updateVerification(index, 'Verified'),
                          ),
                          IconButton(
                            tooltip: 'Reject',
                            icon: const Icon(
                              Icons.cancel,
                              color: Colors.red,
                            ),
                            onPressed: () =>
                                _updateVerification(index, 'Rejected'),
                          ),
                        ],
                      )
                    : Chip(
                        label: Text(
                          status,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildStatCard(String title, String val, Color color) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            val,
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            title,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
