import 'package:http/http.dart' as http;
import 'package:record/record.dart';
import 'package:web/web.dart' as web;

import 'voice_recorder_helper.dart';

Future<({String path, RecordConfig config, String contentType, String filename})>
    prepareVoiceRecordingConfigImpl() async {
  return (
    path: '',
    config: const RecordConfig(encoder: AudioEncoder.opus, bitRate: 64000),
    contentType: 'audio/webm',
    filename: 'voice_note.webm',
  );
}

Future<RecordedVoiceClip?> finalizeVoiceRecordingImpl({
  required String? stoppedPath,
  required String contentType,
  required String filename,
}) async {
  if (stoppedPath == null || stoppedPath.isEmpty) return null;
  try {
    final response = await http.get(Uri.parse(stoppedPath));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return null;
    }
    final bytes = response.bodyBytes;
    if (bytes.isEmpty) return null;
    return RecordedVoiceClip(
      bytes: bytes,
      contentType: contentType,
      filename: filename,
    );
  } finally {
    try {
      web.URL.revokeObjectURL(stoppedPath);
    } catch (_) {}
  }
}
