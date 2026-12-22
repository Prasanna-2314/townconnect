import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'app_update_downloader.dart';

bool isNoInternetErrorImpl(Object error) => error is SocketException;

Future<String> downloadApkToFileImpl({
  required String url,
  required http.Client client,
  ApkDownloadProgressCallback? onProgress,
  DownloadCancelToken? cancelToken,
}) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null ||
      !(uri.isScheme('http') || uri.isScheme('https')) ||
      uri.host.isEmpty) {
    throw const AppUpdateException(
      AppUpdateErrorType.downloadFailed,
      'Invalid APK download URL configured on server.',
    );
  }

  final tempDir = await getTemporaryDirectory();
  final targetFile = File('${tempDir.path}${Platform.pathSeparator}townconnect_update.apk');
  if (await targetFile.exists()) {
    await targetFile.delete();
  }

  http.StreamedResponse response;
  try {
    final request = http.Request('GET', uri);
    response = await client.send(request).timeout(const Duration(seconds: 25));
  } on SocketException {
    throw const AppUpdateException(
      AppUpdateErrorType.noInternet,
      'No internet connection. Please check your Wi-Fi or mobile data and retry.',
    );
  } on TimeoutException {
    throw const AppUpdateException(
      AppUpdateErrorType.noInternet,
      'Connection timed out while contacting the update server.',
    );
  } on http.ClientException catch (e) {
    throw AppUpdateException(
      AppUpdateErrorType.noInternet,
      'Could not connect to update server: ${e.message}',
    );
  }

  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw AppUpdateException(
      AppUpdateErrorType.downloadFailed,
      'APK download failed with server status ${response.statusCode}.',
    );
  }

  final totalBytes =
      (response.contentLength != null && response.contentLength! > 0)
          ? response.contentLength
          : null;
  var receivedBytes = 0;
  var checkedHeader = false;
  IOSink? sink;

  Future<void> deletePartialFile() async {
    try {
      await sink?.close();
    } catch (_) {}
    sink = null;
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
  }

  try {
    sink = targetFile.openWrite();
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 30),
    )) {
      if (cancelToken?.isCancelled == true) {
        await deletePartialFile();
        throw const AppUpdateException(
          AppUpdateErrorType.cancelled,
          'Update download was cancelled.',
        );
      }
      if (chunk.isEmpty) continue;
      if (!checkedHeader) {
        checkedHeader = true;
        if (chunk.length >= 2 && (chunk[0] != 0x50 || chunk[1] != 0x4B)) {
          await deletePartialFile();
          throw const AppUpdateException(
            AppUpdateErrorType.downloadFailed,
            'Downloaded file is not a valid Android APK package.',
          );
        }
      }
      sink!.add(chunk);
      receivedBytes += chunk.length;
      onProgress?.call(receivedBytes, totalBytes);
    }

    await sink!.flush();
    await sink!.close();
    sink = null;

    if (receivedBytes == 0 ||
        (totalBytes != null && receivedBytes < totalBytes)) {
      await deletePartialFile();
      throw const AppUpdateException(
        AppUpdateErrorType.interrupted,
        'Download was interrupted before completing. Please retry.',
      );
    }

    return targetFile.path;
  } on AppUpdateException {
    rethrow;
  } on SocketException {
    await deletePartialFile();
    throw const AppUpdateException(
      AppUpdateErrorType.interrupted,
      'Connection dropped during download. Check your network and retry.',
    );
  } on TimeoutException {
    await deletePartialFile();
    throw const AppUpdateException(
      AppUpdateErrorType.interrupted,
      'Download timed out before finishing. Please retry.',
    );
  } on http.ClientException {
    await deletePartialFile();
    throw const AppUpdateException(
      AppUpdateErrorType.interrupted,
      'Download was interrupted. Please retry.',
    );
  } catch (e) {
    await deletePartialFile();
    throw AppUpdateException(
      AppUpdateErrorType.downloadFailed,
      'Download failed: $e',
    );
  }
}
