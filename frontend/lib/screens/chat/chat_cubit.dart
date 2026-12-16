import 'package:flutter/foundation.dart';

import '../../models/chat_response.dart';
import '../../network/api_client.dart';
import '../../repositories/action_log_repository.dart';

/// A single message in the local conversation.
class ChatMessage {
  const ChatMessage({
    required this.text,
    required this.isUser,
    this.diagnosisCard,
    this.isError = false,
  });

  final String text;
  final bool isUser;
  final DiagnosisCard? diagnosisCard;

  /// True when this message is an error notice rather than an agent reply.
  final bool isError;
}

/// Manages the local conversation for one chat thread: an action log's thread
/// ([ChatCubit.new]) or the garden-wide one ([ChatCubit.custom]).
///
/// [sendMessage] awaits the repository call, which posts the message and polls
/// until the turn completes. While that future is in flight [isPending] is
/// true (drives the "thinking" indicator) and further sends are ignored.
/// [resetChat] calls the DELETE endpoint and clears the conversation.
///
/// Requirements: 13.2, 13.3
class ChatCubit extends ChangeNotifier {
  ChatCubit(ActionLogRepository repo, String this.actionId)
    : _send = ((message) => repo.chatMessage(actionId, message)),
      _reset = (() => repo.resetChat(actionId));

  /// A cubit for any chat thread: [send] posts a message and returns the reply,
  /// [reset] deletes the thread on the server.
  ChatCubit.custom({
    required Future<ChatResponse> Function(String message) send,
    required Future<void> Function() reset,
  }) : _send = send,
       _reset = reset,
       actionId = null;

  final Future<ChatResponse> Function(String message) _send;
  final Future<void> Function() _reset;

  /// The action log this chat is about, or null for the garden-wide chat.
  final String? actionId;

  final List<ChatMessage> _messages = [];
  bool _isPending = false;
  bool _isResetting = false;
  bool _disposed = false;

  List<ChatMessage> get messages => List.unmodifiable(_messages);

  /// True while a chat turn is in flight.
  bool get isPending => _isPending;

  /// True while a reset request is in flight.
  bool get isResetting => _isResetting;

  /// Sending is blocked while a turn is pending or a reset is running.
  bool get canSend => !_isPending && !_isResetting;

  /// Sends [text] and waits for the agent reply. No-op if blank or busy.
  Future<void> sendMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || !canSend) return;

    _messages.add(ChatMessage(text: trimmed, isUser: true));
    _isPending = true;
    _notify();

    try {
      final response = await _send(trimmed);
      _messages.add(
        ChatMessage(
          text: response.reply,
          isUser: false,
          diagnosisCard: response.diagnosisCard,
        ),
      );
    } on ApiException catch (e) {
      _messages.add(ChatMessage(text: e.message, isUser: false, isError: true));
    } catch (_) {
      _messages.add(
        const ChatMessage(
          text: 'Something went wrong. Please try again.',
          isUser: false,
          isError: true,
        ),
      );
    } finally {
      _isPending = false;
      _notify();
    }
  }

  bool _startedFresh = false;

  /// Makes the server forget any earlier conversation, once.
  ///
  /// The server keeps a chat's history but the app only shows messages from the
  /// current run, so without this a reopened app would show an empty chat to an
  /// assistant that still remembers the last one. Sending is blocked while it
  /// runs. Failures are ignored: the chat still works, it just may remember more
  /// than the screen shows.
  Future<void> ensureFreshSession() async {
    if (_startedFresh) return;
    _startedFresh = true;
    _isResetting = true;
    _notify();
    try {
      await _reset();
    } catch (_) {
      // Not worth interrupting the user for.
    } finally {
      _isResetting = false;
      _notify();
    }
  }

  /// Deletes the server-side chat thread and clears the local conversation.
  /// No-op while a turn is pending or a reset is already running.
  Future<void> resetChat() async {
    if (!canSend) return;

    _isResetting = true;
    _notify();

    try {
      await _reset();
      _messages.clear();
    } on ApiException catch (e) {
      _messages.add(ChatMessage(text: e.message, isUser: false, isError: true));
    } catch (_) {
      _messages.add(
        const ChatMessage(
          text: 'Could not reset the chat. Please try again.',
          isUser: false,
          isError: true,
        ),
      );
    } finally {
      _isResetting = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}
