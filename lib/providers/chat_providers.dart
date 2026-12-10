import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chat_models.dart';
import '../services/chat_service.dart';
import 'auth_provider.dart';
import 'service_flow_providers.dart';

final chatServiceProvider = Provider<ChatService>(
  (ref) => ChatService(ref.watch(apiClientProvider)),
);

class ConversationsNotifier extends AsyncNotifier<List<ConversationModel>> {
  Timer? _pollTimer;

  @override
  Future<List<ConversationModel>> build() async {
    _pollTimer?.cancel();
    final user = ref.watch(authProvider.select((s) => s.user));
    if (user == null) {
      return [];
    }

    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      refreshQuietly();
    });
    ref.onDispose(() {
      _pollTimer?.cancel();
      _pollTimer = null;
    });

    return ref.read(chatServiceProvider).listConversations();
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final user = ref.read(authProvider).user;
      if (user == null) return <ConversationModel>[];
      return ref.read(chatServiceProvider).listConversations();
    });
  }

  Future<void> refreshQuietly() async {
    final user = ref.read(authProvider).user;
    if (user == null) return;
    try {
      final updated = await ref.read(chatServiceProvider).listConversations();
      state = AsyncData(updated);
    } catch (_) {
      // Preserve current conversation list during transient background poll errors.
    }
  }

  Future<ConversationModel> openOrCreateConversation({
    required int otherUserId,
    int? bookingId,
  }) async {
    final conv = await ref.read(chatServiceProvider).getOrCreateConversation(
          otherUserId: otherUserId,
          bookingId: bookingId,
        );
    final current = state.valueOrNull ?? const <ConversationModel>[];
    final exists = current.any((c) => c.id == conv.id);
    if (exists) {
      state = AsyncData([
        for (final c in current)
          if (c.id == conv.id) conv else c,
      ]);
    } else {
      state = AsyncData([conv, ...current]);
    }
    return conv;
  }

  Future<void> markRead(int conversationId) async {
    await ref.read(chatServiceProvider).markConversationRead(conversationId);
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncData([
        for (final c in current)
          if (c.id == conversationId)
            ConversationModel(
              id: c.id,
              customerId: c.customerId,
              workerUserId: c.workerUserId,
              bookingId: c.bookingId,
              otherUserId: c.otherUserId,
              otherUserName: c.otherUserName,
              otherUserRole: c.otherUserRole,
              lastMessagePreview: c.lastMessagePreview,
              lastMessageType: c.lastMessageType,
              lastMessageAt: c.lastMessageAt,
              unreadCount: 0,
              createdAt: c.createdAt,
            )
          else
            c,
      ]);
    }
  }
}

final conversationsProvider =
    AsyncNotifierProvider<ConversationsNotifier, List<ConversationModel>>(
  ConversationsNotifier.new,
);

final unreadCountProvider = Provider<int>((ref) {
  final conversations = ref.watch(conversationsProvider).valueOrNull ?? const [];
  var total = 0;
  for (final c in conversations) {
    total += c.unreadCount;
  }
  return total;
});

class MessagesNotifier
    extends AutoDisposeFamilyAsyncNotifier<List<ChatMessageModel>, int> {
  Timer? _pollTimer;
  bool _isPolling = false;

  @override
  Future<List<ChatMessageModel>> build(int arg) async {
    _pollTimer?.cancel();
    final user = ref.watch(authProvider.select((s) => s.user));
    if (user == null) {
      return [];
    }

    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _pollLatest();
    });
    ref.onDispose(() {
      _pollTimer?.cancel();
      _pollTimer = null;
    });

    final initial =
        await ref.read(chatServiceProvider).listMessages(conversationId: arg);
    await _markReadQuietly();
    return initial;
  }

  Future<void> _markReadQuietly() async {
    try {
      await ref.read(conversationsProvider.notifier).markRead(arg);
    } catch (_) {}
  }

  Future<void> _pollLatest() async {
    if (_isPolling) return;
    _isPolling = true;
    try {
      final latestList =
          await ref.read(chatServiceProvider).listMessages(conversationId: arg);
      final current = state.valueOrNull ?? const <ChatMessageModel>[];
      final myUserId = ref.read(authProvider).user?.id;
      final hadNewFromOther = latestList.length > current.length &&
          latestList.any((m) =>
              m.senderId != myUserId &&
              !current.any((existing) => existing.id == m.id));
      state = AsyncData(latestList);
      if (hadNewFromOther) {
        await _markReadQuietly();
      }
    } catch (_) {
      // Preserve current list on transient poll failure.
    } finally {
      _isPolling = false;
    }
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final msgs =
          await ref.read(chatServiceProvider).listMessages(conversationId: arg);
      await _markReadQuietly();
      return msgs;
    });
  }

  Future<ChatMessageModel> sendText(String text) async {
    final sent = await ref.read(chatServiceProvider).sendTextMessage(
          conversationId: arg,
          text: text,
        );
    final current = state.valueOrNull ?? const <ChatMessageModel>[];
    if (!current.any((m) => m.id == sent.id)) {
      state = AsyncData([...current, sent]);
    }
    ref.read(conversationsProvider.notifier).refreshQuietly();
    return sent;
  }

  Future<ChatMessageModel> sendVoice({
    required Uint8List bytes,
    required int durationSec,
    required String contentType,
    String filename = 'voice_note.webm',
  }) async {
    final sent = await ref.read(chatServiceProvider).sendVoiceMessage(
          conversationId: arg,
          bytes: bytes,
          durationSec: durationSec,
          contentType: contentType,
          filename: filename,
        );
    final current = state.valueOrNull ?? const <ChatMessageModel>[];
    if (!current.any((m) => m.id == sent.id)) {
      state = AsyncData([...current, sent]);
    }
    ref.read(conversationsProvider.notifier).refreshQuietly();
    return sent;
  }
}

final messagesProvider = AsyncNotifierProvider.autoDispose
    .family<MessagesNotifier, List<ChatMessageModel>, int>(
  MessagesNotifier.new,
);
