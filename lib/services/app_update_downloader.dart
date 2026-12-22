import 'package:http/http.dart' as http;

import 'app_update_downloader_io.dart'
    if (dart.library.js_interop) 'app_update_downloader_web.dart' as impl;

enum AppUpdateErrorType {
  noInternet,
  downloadFailed,
  interrupted,
  cancelled,
  permissionRequired,
  installFailed,
  unsupportedPlatform,
}

class AppUpdateException implements Exception {
  final AppUpdateErrorType type;
  final String message;

  const AppUpdateException(this.type, this.message);

  @override
  String toString() => message;
}

class DownloadCancelToken {
  bool isCancelled = false;

  void cancel() {
    isCancelled = true;
  }
}

typedef ApkDownloadProgressCallback = void Function(
  int receivedBytes,
  int? totalBytes,
);

Future<String> downloadApkToFile({
  required String url,
  required http.Client client,
  ApkDownloadProgressCallback? onProgress,
  DownloadCancelToken? cancelToken,
}) =>
    impl.downloadApkToFileImpl(
      url: url,
      client: client,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

bool isNoInternetError(Object error) => impl.isNoInternetErrorImpl(error);
