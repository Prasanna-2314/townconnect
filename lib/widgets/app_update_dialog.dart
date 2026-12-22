import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_colors.dart';
import '../models/app_version_model.dart';
import '../providers/service_flow_providers.dart';
import '../services/app_update_downloader.dart';

enum _DialogStage {
  prompt,
  downloading,
  awaitingPermission,
  installing,
}

class AppUpdateDialog extends ConsumerStatefulWidget {
  final VersionCheckResult checkResult;

  const AppUpdateDialog({super.key, required this.checkResult});

  @override
  ConsumerState<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends ConsumerState<AppUpdateDialog>
    with WidgetsBindingObserver {
  _DialogStage _stage = _DialogStage.prompt;
  int _receivedBytes = 0;
  int? _totalBytes;
  String? _downloadedApkPath;
  String? _errorMessage;
  DownloadCancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelToken?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _stage == _DialogStage.awaitingPermission &&
        _downloadedApkPath != null) {
      _checkPermissionAndLaunchInstaller();
    }
  }

  Future<void> _startUpdate() async {
    final apkUrl = widget.checkResult.remote.apkUrl.trim();
    if (apkUrl.isEmpty) {
      setState(() {
        _errorMessage =
            'Update URL is not configured yet. Please contact support.';
      });
      return;
    }

    if (_downloadedApkPath != null) {
      await _checkPermissionAndLaunchInstaller();
      return;
    }

    final token = DownloadCancelToken();
    _cancelToken = token;
    setState(() {
      _stage = _DialogStage.downloading;
      _receivedBytes = 0;
      _totalBytes = null;
      _errorMessage = null;
    });

    try {
      final service = ref.read(appUpdateServiceProvider);
      final path = await service.downloadApk(
        apkUrl: apkUrl,
        cancelToken: token,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            _totalBytes = total;
          });
        },
      );
      if (!mounted) return;
      _downloadedApkPath = path;
      await _checkPermissionAndLaunchInstaller();
    } on AppUpdateException catch (e) {
      if (!mounted) return;
      if (e.type == AppUpdateErrorType.cancelled) {
        if (!widget.checkResult.isMandatory) {
          Navigator.of(context).pop();
        } else {
          setState(() => _stage = _DialogStage.prompt);
        }
        return;
      }
      setState(() {
        _stage = _DialogStage.prompt;
        _errorMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _DialogStage.prompt;
        _errorMessage = 'Could not download update: $e';
      });
    } finally {
      _cancelToken = null;
    }
  }

  Future<void> _checkPermissionAndLaunchInstaller() async {
    final path = _downloadedApkPath;
    if (path == null) return;
    final service = ref.read(appUpdateServiceProvider);

    try {
      final granted = await service.canRequestPackageInstalls();
      if (!mounted) return;
      if (!granted) {
        setState(() {
          _stage = _DialogStage.awaitingPermission;
          _errorMessage = null;
        });
        return;
      }

      setState(() {
        _stage = _DialogStage.installing;
        _errorMessage = null;
      });
      await service.installApk(path);
      if (!mounted) return;
      setState(() {
        _stage = _DialogStage.prompt;
      });
    } on AppUpdateException catch (e) {
      if (!mounted) return;
      if (e.type == AppUpdateErrorType.permissionRequired) {
        setState(() {
          _stage = _DialogStage.awaitingPermission;
          _errorMessage = null;
        });
      } else {
        setState(() {
          _stage = _DialogStage.prompt;
          _errorMessage = e.message;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _DialogStage.prompt;
        _errorMessage = 'Could not launch installer: $e';
      });
    }
  }

  Future<void> _openSettings() async {
    try {
      await ref.read(appUpdateServiceProvider).openUnknownSourcesSettings();
    } on AppUpdateException catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e.message);
    }
  }

  String _formatBytes(int bytes) {
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final remote = widget.checkResult.remote;
    final isMandatory = widget.checkResult.isMandatory;
    final double? progress = (_totalBytes != null && _totalBytes! > 0)
        ? (_receivedBytes / _totalBytes!).clamp(0.0, 1.0)
        : null;

    return PopScope(
      canPop: !isMandatory && _stage != _DialogStage.downloading,
      child: AlertDialog(
        title: Row(
          children: [
            Icon(
              isMandatory
                  ? Icons.system_security_update_warning_rounded
                  : Icons.system_update_rounded,
              color: isMandatory
                  ? AppColors.errorColor
                  : AppColors.primaryColor,
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text('Update available'),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Installed: v${widget.checkResult.installedVersion} → '
                'Latest: v${remote.latestVersion}',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: AppColors.textPrimary,
                ),
              ),
              if (isMandatory) ...[
                const SizedBox(height: 6),
                Text(
                  'Minimum required version is v${remote.minRequiredVersion}. '
                  'Please update to continue using the app.',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.errorColor,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              const Text(
                'What’s new:',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 4),
              Text(
                remote.releaseNotes.isEmpty
                    ? 'Performance improvements and bug fixes.'
                    : remote.releaseNotes,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                ),
              ),
              if (_stage == _DialogStage.downloading) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(value: progress),
                const SizedBox(height: 8),
                Text(
                  progress != null
                      ? 'Downloading APK: ${(progress * 100).round()}% '
                          '(${_formatBytes(_receivedBytes)} / ${_formatBytes(_totalBytes!)})'
                      : 'Downloading APK: ${_formatBytes(_receivedBytes)}...',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
              if (_stage == _DialogStage.awaitingPermission) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: const Text(
                    'Permission needed: tap "Open Settings", enable '
                    '"Allow from this source" for VillageConnect, then return here.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
              if (_stage == _DialogStage.installing) ...[
                const SizedBox(height: 16),
                const Row(
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Opening Android installer...',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.errorColor.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.errorColor.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: const TextStyle(
                      color: AppColors.errorColor,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (_stage == _DialogStage.downloading)
            TextButton(
              onPressed: () {
                _cancelToken?.cancel();
              },
              child: const Text('Cancel'),
            )
          else if (_stage == _DialogStage.awaitingPermission) ...[
            if (!isMandatory)
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Later'),
              ),
            OutlinedButton(
              onPressed: _checkPermissionAndLaunchInstaller,
              child: const Text('I Enabled It'),
            ),
            ElevatedButton(
              onPressed: _openSettings,
              child: const Text('Open Settings'),
            ),
          ] else ...[
            if (!isMandatory)
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Later'),
              ),
            ElevatedButton(
              onPressed:
                  _stage == _DialogStage.installing ? null : _startUpdate,
              child: Text(
                _errorMessage != null
                    ? 'Retry'
                    : (_downloadedApkPath != null ? 'Install now' : 'Update now'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
