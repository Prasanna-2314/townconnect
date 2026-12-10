import 'dart:typed_data';

import 'package:record/record.dart';

import 'voice_recorder_helper_io.dart'
    if (dart.library.js_interop) 'voice_recorder_helper_web.dart' as impl;

class RecordedVoiceClip {
  final Uint8List bytes;
  final String contentType;
  final String filename;

  const RecordedVoiceClip({
    required this.bytes,
    required this.contentType,
    required this.filename,
  });
}

Future<({String path, RecordConfig config, String contentType, String filename})>
    prepareVoiceRecordingConfig() => impl.prepareVoiceRecordingConfigImpl();

Future<RecordedVoiceClip?> finalizeVoiceRecording({
  required String? stoppedPath,
  required String contentType,
  required String filename,
}) =>
    impl.finalizeVoiceRecordingImpl(
      stoppedPath: stoppedPath,
      contentType: contentType,
      filename: filename,
    );
