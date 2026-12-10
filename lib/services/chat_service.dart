import 'dart:typed_data';

import '../models/chat_models.dart';
import 'api_client.dart';

class ChatService {
  final ApiClient _api;

  ChatService(this._api);

  Future<ConversationModel> getOrCreateConversation({
    required int otherUserId,
    int? bookingId,
  }) async {
    final response = await _api.post(
      '/chat/conversations',
      body: {
        'other_user_id': otherUserId,
        if (bookingId != null) 'booking_id': bookingId,
      },
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return ConversationModel.fromJson(data);
  }

  Future<List<ConversationModel>> listConversations() async {
    final response = await _api.get('/chat/conversations');
    final data = _api.decodeJsonOrThrow(response) as List<dynamic>;
    return data
        .whereType<Map<String, dynamic>>()
        .map(ConversationModel.fromJson)
        .toList();
  }

  Future<List<ChatMessageModel>> listMessages({
    required int conversationId,
    int? afterId,
  }) async {
    final response = await _api.get(
      '/chat/conversations/$conversationId/messages',
      queryParameters: afterId != null ? {'after_id': '$afterId'} : null,
    );
    final data = _api.decodeJsonOrThrow(response) as List<dynamic>;
    return data
        .whereType<Map<String, dynamic>>()
        .map(ChatMessageModel.fromJson)
        .toList();
  }

  Future<ChatMessageModel> sendTextMessage({
    required int conversationId,
    required String text,
  }) async {
    final response = await _api.post(
      '/chat/conversations/$conversationId/messages',
      body: {'text': text},
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return ChatMessageModel.fromJson(data);
  }

  Future<ChatMessageModel> sendVoiceMessage({
    required int conversationId,
    required Uint8List bytes,
    required int durationSec,
    required String contentType,
    String filename = 'voice_note.webm',
  }) async {
    final response = await _api.postMultipart(
      '/chat/conversations/$conversationId/voice',
      fields: {'duration_sec': '$durationSec'},
      fileField: 'file',
      fileBytes: bytes,
      filename: filename,
      contentType: contentType,
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return ChatMessageModel.fromJson(data);
  }

  Future<({Uint8List bytes, String? contentType})> fetchVoiceBytes(
    String audioUrl,
  ) {
    return _api.getBinary(audioUrl);
  }

  Future<int> markConversationRead(int conversationId) async {
    final response = await _api.post('/chat/conversations/$conversationId/read');
    final data = _api.decodeJsonOrThrow(response);
    if (data is Map<String, dynamic> && data['marked_read'] is num) {
      return (data['marked_read'] as num).toInt();
    }
    return 0;
  }
}
