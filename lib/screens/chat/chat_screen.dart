import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:record/record.dart';

import '../../core/constants/app_colors.dart';
import '../../models/chat_models.dart';
import '../../providers/auth_provider.dart';
import '../../providers/chat_providers.dart';
import '../../services/api_client.dart';
import '../../services/voice_recorder_helper.dart';

class ChatScreen extends ConsumerStatefulWidget {
  final int conversationId;
  final String otherUserName;

  const ChatScreen({
    super.key,
    required this.conversationId,
    required this.otherUserName,
  });

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  static const int _maxVoiceSeconds = 120;

  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  final AudioRecorder _audioRecorder = AudioRecorder();
  final AudioPlayer _audioPlayer = AudioPlayer();

  bool _isSendingText = false;
  bool _isSendingVoice = false;
  bool _isRecording = false;
  int _recordSeconds = 0;
  Timer? _recordTimer;
  String _pendingVoiceMime = 'audio/webm';
  String _pendingVoiceFilename = 'voice_note.webm';

  int? _activeVoiceMsgId;
  int? _loadingVoiceMsgId;
  PlayerState _playerState = PlayerState.stopped;
  Duration _playPosition = Duration.zero;
  Duration _playDuration = Duration.zero;
  final Map<int, ({Uint8List bytes, String? contentType})> _voiceCache = {};

  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<void>? _completeSub;
  int _lastMessageCount = 0;

  @override
  void initState() {
    super.initState();
    _audioPlayer.setVolume(1.0).catchError((_) {});
    _playerStateSub = _audioPlayer.onPlayerStateChanged.listen((state) {
      if (!mounted) return;
      setState(() => _playerState = state);
    });
    _positionSub = _audioPlayer.onPositionChanged.listen((pos) {
      if (!mounted) return;
      setState(() => _playPosition = pos);
    });
    _durationSub = _audioPlayer.onDurationChanged.listen((dur) {
      if (!mounted) return;
      setState(() => _playDuration = dur);
    });
    _completeSub = _audioPlayer.onPlayerComplete.listen((_) {
      if (!mounted) return;
      setState(() {
        _playerState = PlayerState.stopped;
        _playPosition = Duration.zero;
      });
    });
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _playerStateSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _completeSub?.cancel();
    _messageController.dispose();
    _scrollController.dispose();
    _audioRecorder.dispose().catchError((_) {});
    _audioPlayer.dispose().catchError((_) {});
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _sendTextMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _isSendingText) return;
    if (text.length > 1000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Message cannot exceed 1000 characters.')),
      );
      return;
    }

    setState(() => _isSendingText = true);
    try {
      await ref
          .read(messagesProvider(widget.conversationId).notifier)
          .sendText(text);
      if (!mounted) return;
      _messageController.clear();
      _scrollToBottom();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to send message: $e'),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSendingText = false);
      }
    }
  }

  Future<void> _startVoiceRecording() async {
    if (_isRecording || _isSendingVoice) return;
    try {
      final hasPerm = await _audioRecorder.hasPermission();
      if (!hasPerm) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Microphone permission denied. Allow microphone access to record voice messages.',
            ),
            backgroundColor: AppColors.errorColor,
          ),
        );
        return;
      }

      // Pause any active playback before recording.
      if (_playerState == PlayerState.playing) {
        await _audioPlayer.stop();
      }

      final prep = await prepareVoiceRecordingConfig();
      _pendingVoiceMime = prep.contentType;
      _pendingVoiceFilename = prep.filename;

      await _audioRecorder.start(prep.config, path: prep.path);
      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _recordSeconds = 0;
      });

      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        setState(() => _recordSeconds += 1);
        if (_recordSeconds >= _maxVoiceSeconds) {
          _sendVoiceRecording();
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isRecording = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Microphone unavailable on this device or browser ($e).',
          ),
          backgroundColor: AppColors.errorColor,
        ),
      );
    }
  }

  Future<void> _cancelVoiceRecording() async {
    _recordTimer?.cancel();
    _recordTimer = null;
    try {
      await _audioRecorder.stop();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _isRecording = false;
      _recordSeconds = 0;
    });
  }

  Future<void> _sendVoiceRecording() async {
    if (!_isRecording || _isSendingVoice) return;
    _recordTimer?.cancel();
    _recordTimer = null;

    final duration = _recordSeconds.clamp(1, _maxVoiceSeconds);
    setState(() {
      _isRecording = false;
      _isSendingVoice = true;
    });

    try {
      final stoppedPath = await _audioRecorder.stop();
      final clip = await finalizeVoiceRecording(
        stoppedPath: stoppedPath,
        contentType: _pendingVoiceMime,
        filename: _pendingVoiceFilename,
      );
      if (clip == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No audio captured. Please try recording again.'),
          ),
        );
        return;
      }

      await ref
          .read(messagesProvider(widget.conversationId).notifier)
          .sendVoice(
            bytes: clip.bytes,
            durationSec: duration,
            contentType: clip.contentType,
            filename: clip.filename,
          );
      if (!mounted) return;
      _scrollToBottom();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not send voice note: $e'),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSendingVoice = false;
          _recordSeconds = 0;
        });
      }
    }
  }

  Future<void> _togglePlayVoice(ChatMessageModel msg) async {
    if (msg.audioUrl == null || msg.audioUrl!.isEmpty) return;

    try {
      if (_activeVoiceMsgId == msg.id &&
          _playerState == PlayerState.playing) {
        await _audioPlayer.pause();
        return;
      }
      if (_activeVoiceMsgId == msg.id &&
          _playerState == PlayerState.paused) {
        await _audioPlayer.setVolume(1.0);
        await _audioPlayer.resume();
        return;
      }

      // Ensure only one voice message plays at a time.
      await _audioPlayer.stop();
      if (!mounted) return;
      setState(() {
        _activeVoiceMsgId = msg.id;
        _loadingVoiceMsgId = msg.id;
        _playPosition = Duration.zero;
        _playDuration = Duration(seconds: msg.audioDurationSec ?? 1);
      });

      final cached = _voiceCache[msg.id];
      final fetched = cached ??
          await ref.read(chatServiceProvider).fetchVoiceBytes(msg.audioUrl!);
      _voiceCache[msg.id] = fetched;

      await _audioPlayer.setVolume(1.0);
      await _audioPlayer.play(
        BytesSource(fetched.bytes, mimeType: fetched.contentType),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not play voice message: $e'),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _loadingVoiceMsgId = null);
      }
    }
  }

  String _formatSeconds(int totalSeconds) {
    final safe = totalSeconds < 0 ? 0 : totalSeconds;
    final mins = safe ~/ 60;
    final secs = safe % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final myUserId = ref.watch(authProvider).user?.id;
    final messagesAsync = ref.watch(messagesProvider(widget.conversationId));

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: Colors.white24,
              child: Text(
                widget.otherUserName.isNotEmpty
                    ? widget.otherUserName[0].toUpperCase()
                    : 'C',
                style: const TextStyle(color: Colors.white),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                widget.otherUserName,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh messages',
            onPressed: () => ref
                .read(messagesProvider(widget.conversationId).notifier)
                .refresh(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: messagesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        err.toString(),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.errorColor),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: () => ref
                            .read(messagesProvider(widget.conversationId)
                                .notifier)
                            .refresh(),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (messages) {
                if (messages.length != _lastMessageCount) {
                  _lastMessageCount = messages.length;
                  _scrollToBottom();
                }

                if (messages.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.chat_bubble_outline,
                            size: 56,
                            color: Colors.grey.shade400,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Start chatting with ${widget.otherUserName}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Send a text or hold/tap the mic to send a voice message.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(16),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final msg = messages[index];
                    final isMe = msg.senderId == myUserId;
                    return _buildMessageBubble(msg, isMe);
                  },
                );
              },
            ),
          ),
          _buildComposer(),
        ],
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessageModel msg, bool isMe) {
    final timeStr = DateFormat('h:mm a').format(msg.createdAt.toLocal());
    final bgColor = isMe ? AppColors.primaryColor : Colors.white;
    final fgColor = isMe ? Colors.white : AppColors.textPrimary;

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isMe ? 16 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 16),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (msg.isVoice)
              _buildVoiceBubbleContent(msg, isMe, fgColor)
            else
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  msg.text ?? '',
                  style: TextStyle(color: fgColor, fontSize: 15),
                ),
              ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  timeStr,
                  style: TextStyle(
                    fontSize: 10,
                    color: isMe ? Colors.white70 : AppColors.textSecondary,
                  ),
                ),
                if (isMe) ...[
                  const SizedBox(width: 4),
                  Icon(
                    msg.readAt != null ? Icons.done_all : Icons.done,
                    size: 14,
                    color: msg.readAt != null
                        ? Colors.lightBlueAccent
                        : Colors.white70,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVoiceBubbleContent(
    ChatMessageModel msg,
    bool isMe,
    Color fgColor,
  ) {
    final isCurrent = _activeVoiceMsgId == msg.id;
    final isPlaying = isCurrent && _playerState == PlayerState.playing;
    final isLoading = _loadingVoiceMsgId == msg.id;
    final totalSec = msg.audioDurationSec ?? 1;
    final effectiveDurSec = isCurrent && _playDuration.inSeconds > 0
        ? _playDuration.inSeconds
        : totalSec;
    final progress = isCurrent && effectiveDurSec > 0
        ? (_playPosition.inMilliseconds / (effectiveDurSec * 1000))
            .clamp(0.0, 1.0)
        : 0.0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: isLoading ? null : () => _togglePlayVoice(msg),
          borderRadius: BorderRadius.circular(24),
          child: CircleAvatar(
            radius: 22,
            backgroundColor: isMe
                ? Colors.white.withValues(alpha: 0.22)
                : AppColors.primaryColor.withValues(alpha: 0.14),
            child: isLoading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: fgColor,
                    ),
                  )
                : Icon(
                    isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 28,
                    color: isMe ? Colors.white : AppColors.primaryColor,
                  ),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 140),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    backgroundColor: isMe
                        ? Colors.white24
                        : AppColors.primaryColor.withValues(alpha: 0.15),
                    color: isMe ? Colors.white : AppColors.primaryColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isCurrent && _playPosition.inSeconds > 0
                      ? '${_formatSeconds(_playPosition.inSeconds)} / ${_formatSeconds(effectiveDurSec)}'
                      : _formatSeconds(totalSec),
                  style: TextStyle(
                    fontSize: 11,
                    color: isMe ? Colors.white70 : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildComposer() {
    if (_isRecording) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.red.shade50,
          border: Border(top: BorderSide(color: Colors.red.shade200)),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              const Icon(Icons.fiber_manual_record, color: Colors.red, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Recording ${_formatSeconds(_recordSeconds)} / 2:00',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.red,
                  ),
                ),
              ),
              TextButton(
                onPressed: _cancelVoiceRecording,
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 6),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryColor,
                ),
                onPressed: _sendVoiceRecording,
                icon: const Icon(Icons.send, size: 16),
                label: const Text('Send'),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 8,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            IconButton(
              tooltip: 'Record voice message',
              onPressed: _isSendingVoice ? null : _startVoiceRecording,
              icon: _isSendingVoice
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.mic, color: AppColors.primaryColor),
            ),
            Expanded(
              child: TextField(
                controller: _messageController,
                maxLength: 1000,
                decoration: InputDecoration(
                  hintText: 'Type a message...',
                  counterText: '',
                  filled: true,
                  fillColor: AppColors.backgroundColor,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                ),
                onSubmitted: (_) => _sendTextMessage(),
              ),
            ),
            const SizedBox(width: 6),
            CircleAvatar(
              backgroundColor: AppColors.primaryColor,
              child: IconButton(
                tooltip: 'Send',
                icon: _isSendingText
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.send, color: Colors.white, size: 20),
                onPressed: _isSendingText ? null : _sendTextMessage,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
