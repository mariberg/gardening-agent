import 'package:flutter/material.dart';

import '../../data/repository_provider.dart';
import '../../models/action_log_entry.dart';
import '../../repositories/action_log_repository.dart';
import '../../theme/app_colors.dart';
import '../../widgets/timeline_entry.dart';
import 'chat_cubit.dart';

/// Chat UI for a single action log.
///
/// Shows a "thinking" indicator while a turn is pending, disables sending
/// during that time, and offers a reset action that deletes the chat thread
/// and clears the local conversation. Errors are shown as chat messages.
///
/// Requirements: 13.2, 13.3
class ActionLogChatScreen extends StatefulWidget {
  const ActionLogChatScreen({super.key, required this.entry});

  final ActionLogEntry entry;

  /// Pushes the chat screen onto the navigator.
  static Future<void> show(BuildContext context, ActionLogEntry entry) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ActionLogChatScreen(entry: entry)),
    );
  }

  @override
  State<ActionLogChatScreen> createState() => _ActionLogChatScreenState();
}

class _ActionLogChatScreenState extends State<ActionLogChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  ChatCubit? _cubit;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_cubit == null) {
      final repo = RepositoryProvider.of<ActionLogRepository>(context);
      _cubit = ChatCubit(repo, widget.entry.actionId)
        ..addListener(_scrollToBottom);
    }
  }

  @override
  void dispose() {
    _cubit?.removeListener(_scrollToBottom);
    _cubit?.dispose();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  void _send() {
    final cubit = _cubit!;
    if (!cubit.canSend) return;
    final text = _controller.text;
    if (text.trim().isEmpty) return;
    _controller.clear();
    cubit.sendMessage(text);
  }

  @override
  Widget build(BuildContext context) {
    final cubit = _cubit!;
    return ListenableBuilder(
      listenable: cubit,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: Text(
              widget.entry.title ??
                  TimelineEntry.actionLabel(widget.entry.actionType),
            ),
            actions: [
              IconButton(
                key: const Key('chat_reset_button'),
                tooltip: 'Reset chat',
                icon: const Icon(Icons.refresh),
                onPressed: cubit.canSend ? cubit.resetChat : null,
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                Expanded(child: _buildMessages(cubit)),
                _buildInput(cubit),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMessages(ChatCubit cubit) {
    final messages = cubit.messages;
    final showThinking = cubit.isPending;

    if (messages.isEmpty && !showThinking) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Ask the garden assistant about this log.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade600),
          ),
        ),
      );
    }

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.all(16),
      itemCount: messages.length + (showThinking ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == messages.length) return const ThinkingIndicator();
        return _MessageBubble(message: messages[index]);
      },
    );
  }

  Widget _buildInput(ChatCubit cubit) {
    final canSend = cubit.canSend;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const Key('chat_input'),
              controller: _controller,
              enabled: canSend,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                hintText: 'Type a message...',
                filled: true,
                fillColor: Colors.grey[50],
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide(color: Colors.grey[300]!),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            key: const Key('chat_send_button'),
            tooltip: 'Send',
            icon: const Icon(Icons.send),
            color: AppColors.darkGreen,
            onPressed: canSend ? _send : null,
          ),
        ],
      ),
    );
  }
}

/// "Thinking" indicator shown while a chat turn is pending.
class ThinkingIndicator extends StatelessWidget {
  const ThinkingIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        key: const Key('chat_thinking_indicator'),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.lightGreen,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Text(
              'Thinking...',
              style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;
    if (message.isError) {
      bg = AppColors.redBg;
      fg = AppColors.redText;
    } else if (message.isUser) {
      bg = AppColors.darkGreen;
      fg = Colors.white;
    } else {
      bg = AppColors.lightGreen;
      fg = AppColors.deepGreenText;
    }

    final card = message.diagnosisCard;

    return Align(
      alignment: message.isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.8,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message.text, style: TextStyle(fontSize: 14, color: fg)),
            if (card != null) ...[
              const SizedBox(height: 8),
              Text(
                card.conditionName,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
              const SizedBox(height: 2),
              Text(card.analysisText, style: TextStyle(fontSize: 13, color: fg)),
              for (final action in card.actions)
                Text('• $action', style: TextStyle(fontSize: 13, color: fg)),
            ],
          ],
        ),
      ),
    );
  }
}
