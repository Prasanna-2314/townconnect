import 'package:http/http.dart' as http;

import 'app_update_downloader.dart';

bool isNoInternetErrorImpl(Object error) => false;

Future<String> downloadApkToFileImpl({
  required String url,
  required http.Client client,
  ApkDownloadProgressCallback? onProgress,
  DownloadCancelToken? cancelToken,
}) async {
  throw const AppUpdateException(
    AppUpdateErrorType.unsupportedPlatform,
    'In-app APK installation is supported on Android devices only.',
  );
}
