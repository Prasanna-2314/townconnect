import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../core/config/app_config.dart';
import '../models/app_version_model.dart';
import 'api_client.dart';
import 'app_update_downloader.dart';
import 'http_client_factory.dart';

class AppUpdateService {
  static const MethodChannel _channel = MethodChannel(
    'com.example.village_connect/app_updater',
  );

  final http.Client _http;
  final ApiClient? _api;
  final bool? _supportedOverride;

  AppUpdateService({
    http.Client? httpClient,
    ApiClient? apiClient,
    bool? isAndroidOverride,
  })  : _http = httpClient ?? createAppHttpClient(),
        _api = apiClient,
        _supportedOverride = isAndroidOverride;

  bool get isSupportedAndroid =>
      _supportedOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  Future<String> getInstalledVersion() async {
    if (!isSupportedAndroid) {
      return '1.0.0';
    }
    try {
      final result =
          await _channel.invokeMapMethod<String, dynamic>('getAppVersion');
      final versionName = (result?['versionName'] as String?)?.trim();
      if (versionName != null && versionName.isNotEmpty) {
        return versionName;
      }
    } catch (_) {
      // Fallback below if channel is unavailable in a test environment.
    }
    return '1.0.0';
  }

  Future<AppVersionInfo> fetchLatestVersion() async {
    final uri = Uri.parse('${AppConfig.apiBaseUrl}/api/app-version');
    try {
      final response =
          await _http.get(uri).timeout(const Duration(seconds: 8));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AppUpdateException(
          AppUpdateErrorType.downloadFailed,
          'Version check failed with status ${response.statusCode}.',
        );
      }
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      return AppVersionInfo.fromJson(decoded);
    } on AppUpdateException {
      rethrow;
    } on TimeoutException {
      throw const AppUpdateException(
        AppUpdateErrorType.noInternet,
        'Timed out while checking for app updates.',
      );
    } on http.ClientException catch (e) {
      throw AppUpdateException(
        AppUpdateErrorType.noInternet,
        'Unable to reach server: ${e.message}',
      );
    } catch (e) {
      if (isNoInternetError(e)) {
        throw const AppUpdateException(
          AppUpdateErrorType.noInternet,
          'No internet connection.',
        );
      }
      throw AppUpdateException(
        AppUpdateErrorType.downloadFailed,
        'Could not parse app version response: $e',
      );
    }
  }

  Future<VersionCheckResult?> checkForUpdateOnLaunch() async {
    if (!isSupportedAndroid) {
      return null;
    }
    final installed = await getInstalledVersion();
    final remote = await fetchLatestVersion();
    final requirement = evaluateUpdateRequirement(installed, remote);
    if (requirement == UpdateRequirement.none) {
      return null;
    }
    return VersionCheckResult(
      installedVersion: installed,
      remote: remote,
      requirement: requirement,
    );
  }

  Future<AppVersionInfo> updateRemoteVersionConfig(AppVersionInfo info) async {
    final api = _api;
    if (api == null) {
      throw const ApiException('Authenticated API client is not configured.');
    }
    final response = await api.put('/api/app-version', body: info.toJson());
    final data = api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return AppVersionInfo.fromJson(data);
  }

  Future<String> downloadApk({
    required String apkUrl,
    ApkDownloadProgressCallback? onProgress,
    DownloadCancelToken? cancelToken,
  }) {
    if (!isSupportedAndroid) {
      return Future.error(
        const AppUpdateException(
          AppUpdateErrorType.unsupportedPlatform,
          'In-app APK updates are supported only on Android.',
        ),
      );
    }
    return downloadApkToFile(
      url: apkUrl,
      client: _http,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  Future<bool> canRequestPackageInstalls() async {
    if (!isSupportedAndroid) return false;
    try {
      final granted =
          await _channel.invokeMethod<bool>('canRequestPackageInstalls');
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openUnknownSourcesSettings() async {
    if (!isSupportedAndroid) return;
    try {
      await _channel.invokeMethod<bool>('openUnknownSourcesSettings');
    } on PlatformException catch (e) {
      throw AppUpdateException(
        AppUpdateErrorType.installFailed,
        e.message ?? 'Could not open Unknown Sources settings.',
      );
    }
  }

  Future<void> installApk(String filePath) async {
    if (!isSupportedAndroid) {
      throw const AppUpdateException(
        AppUpdateErrorType.unsupportedPlatform,
        'APK installer is only available on Android.',
      );
    }
    try {
      await _channel.invokeMethod<bool>('installApk', {'path': filePath});
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_REQUIRED') {
        throw const AppUpdateException(
          AppUpdateErrorType.permissionRequired,
          'Allow "Install unknown apps" for VillageConnect in Settings to continue.',
        );
      }
      throw AppUpdateException(
        AppUpdateErrorType.installFailed,
        e.message ?? 'Could not launch Android package installer.',
      );
    }
  }
}
