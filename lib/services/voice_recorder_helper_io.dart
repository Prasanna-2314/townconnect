import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'voice_recorder_helper.dart';

Future<({String path, RecordConfig config, String contentType, String filename})>
    prepareVoiceRecordingConfigImpl() async {
  final dir = await getTemporaryDirectory();
  final ts = DateTime.now().millisecondsSinceEpoch;
  final filePath = '${dir.path}${Platform.pathSeparator}vc_voice_$ts.m4a';
  return (
    path: filePath,
    config: const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000),
    contentType: 'audio/mp4',
    filename: 'vc_voice_$ts.m4a',
  );
}

Future<RecordedVoiceClip?> finalizeVoiceRecordingImpl({
  required String? stoppedPath,
  required String contentType,
  required String filename,
}) async {
  if (stoppedPath == null || stoppedPath.isEmpty) return null;
  final file = File(stoppedPath);
  if (!await file.exists()) return null;
  final bytes = Uint8List.fromList(await file.readAsBytes());
  try {
    await file.delete();
  } catch (_) {}
  if (bytes.isEmpty) return null;
  return RecordedVoiceClip(
    bytes: bytes,
    contentType: contentType,
    filename: filename,
  );
}
