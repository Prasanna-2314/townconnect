class ConversationModel {
  final int id;
  final int customerId;
  final int workerUserId;
  final int? bookingId;
  final int otherUserId;
  final String otherUserName;
  final String otherUserRole;
  final String? lastMessagePreview;
  final String? lastMessageType;
  final DateTime lastMessageAt;
  final int unreadCount;
  final DateTime createdAt;

  const ConversationModel({
    required this.id,
    required this.customerId,
    required this.workerUserId,
    this.bookingId,
    required this.otherUserId,
    required this.otherUserName,
    required this.otherUserRole,
    this.lastMessagePreview,
    this.lastMessageType,
    required this.lastMessageAt,
    required this.unreadCount,
    required this.createdAt,
  });

  factory ConversationModel.fromJson(Map<String, dynamic> json) {
    return ConversationModel(
      id: (json['id'] as num).toInt(),
      customerId: (json['customer_id'] as num).toInt(),
      workerUserId: (json['worker_user_id'] as num).toInt(),
      bookingId: (json['booking_id'] as num?)?.toInt(),
      otherUserId: (json['other_user_id'] as num).toInt(),
      otherUserName: (json['other_user_name'] as String?) ?? '',
      otherUserRole: (json['other_user_role'] as String?) ?? '',
      lastMessagePreview: json['last_message_preview'] as String?,
      lastMessageType: json['last_message_type'] as String?,
      lastMessageAt:
          DateTime.tryParse(json['last_message_at']?.toString() ?? '') ??
              DateTime.now(),
      unreadCount: (json['unread_count'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class ChatMessageModel {
  final int id;
  final int conversationId;
  final int senderId;
  final String type;
  final String? text;
  final String? audioUrl;
  final int? audioDurationSec;
  final DateTime createdAt;
  final DateTime? readAt;

  const ChatMessageModel({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.type,
    this.text,
    this.audioUrl,
    this.audioDurationSec,
    required this.createdAt,
    this.readAt,
  });

  factory ChatMessageModel.fromJson(Map<String, dynamic> json) {
    return ChatMessageModel(
      id: (json['id'] as num).toInt(),
      conversationId: (json['conversation_id'] as num).toInt(),
      senderId: (json['sender_id'] as num).toInt(),
      type: (json['type'] as String?) ?? 'text',
      text: json['text'] as String?,
      audioUrl: json['audio_url'] as String?,
      audioDurationSec: (json['audio_duration_sec'] as num?)?.toInt(),
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      readAt: json['read_at'] != null
          ? DateTime.tryParse(json['read_at'].toString())
          : null,
    );
  }

  bool get isVoice => type == 'voice';
}
