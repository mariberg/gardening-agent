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

/// Manages the local conversation for one action log's chat thread.
///
/// [sendMessage] awaits [ActionLogRepository.chatMessage], which posts the
/// message and polls until the turn completes. While that future is in flight
/// [isPending] is true (drives the "thinking" indicator) and further sends are
/// ignored. [resetChat] calls the DELETE endpoint and clears the conversation.
///
/// Requirements: 13.2, 13.3
class ChatCubit extends ChangeNotifier {
  ChatCubit(this._repo, this.actionId);

  final ActionLogRepository _repo;
  final String actionId;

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
      final response = await _repo.chatMessage(actionId, trimmed);
      _messages.add(ChatMessage(
        text: response.reply,
        isUser: false,
        diagnosisCard: response.diagnosisCard,
      ));
    } on ApiException catch (e) {
      _messages.add(ChatMessage(text: e.message, isUser: false, isError: true));
    } catch (_) {
      _messages.add(const ChatMessage(
        text: 'Something went wrong. Please try again.',
        isUser: false,
        isError: true,
      ));
    } finally {
      _isPending = false;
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
      await _repo.resetChat(actionId);
      _messages.clear();
    } on ApiException catch (e) {
      _messages.add(ChatMessage(text: e.message, isUser: false, isError: true));
    } catch (_) {
      _messages.add(const ChatMessage(
        text: 'Could not reset the chat. Please try again.',
        isUser: false,
        isError: true,
      ));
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
