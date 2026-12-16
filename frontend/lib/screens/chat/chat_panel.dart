import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import 'chat_cubit.dart';

/// The conversation part of a chat screen: the message list, a "thinking"
/// indicator while a turn is pending, and the input row.
///
/// Shared by the per-log chat and the garden-wide chat. It rebuilds whenever
/// [cubit] notifies and scrolls to the newest message.
class ChatPanel extends StatefulWidget {
  const ChatPanel({
    super.key,
    required this.cubit,
    required this.emptyText,
    this.suggestions = const [],
  });

  final ChatCubit cubit;

  /// Shown in the middle of the screen before the first message.
  final String emptyText;

  /// Tappable starter questions shown under [emptyText] before the first
  /// message. Tapping one sends it.
  final List<String> suggestions;

  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.cubit.addListener(_scrollToBottom);
  }

  @override
  void didUpdateWidget(ChatPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cubit != widget.cubit) {
      oldWidget.cubit.removeListener(_scrollToBottom);
      widget.cubit.addListener(_scrollToBottom);
    }
  }

  @override
  void dispose() {
    widget.cubit.removeListener(_scrollToBottom);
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
    final cubit = widget.cubit;
    if (!cubit.canSend) return;
    final text = _controller.text;
    if (text.trim().isEmpty) return;
    _controller.clear();
    cubit.sendMessage(text);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.cubit,
      builder: (context, _) => Column(
        children: [
          Expanded(child: _buildMessages(widget.cubit)),
          _buildInput(widget.cubit),
        ],
      ),
    );
  }

  Widget _buildMessages(ChatCubit cubit) {
    final messages = cubit.messages;
    final showThinking = cubit.isPending;

    if (messages.isEmpty && !showThinking) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.emptyText,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade600),
              ),
              if (widget.suggestions.isNotEmpty) ...[
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < widget.suggestions.length; i++)
                      ActionChip(
                        key: Key('chat_suggestion_$i'),
                        label: Text(widget.suggestions[i]),
                        onPressed: cubit.canSend
                            ? () => cubit.sendMessage(widget.suggestions[i])
                            : null,
                      ),
                  ],
                ),
              ],
            ],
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
        return ChatMessageBubble(message: messages[index]);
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
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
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

/// One message in the conversation: the user's on the right, the assistant's
/// on the left, errors in red.
class ChatMessageBubble extends StatelessWidget {
  const ChatMessageBubble({super.key, required this.message});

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
            SelectableText(
              message.text,
              style: TextStyle(fontSize: 14, color: fg),
            ),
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
              Text(
                card.analysisText,
                style: TextStyle(fontSize: 13, color: fg),
              ),
              for (final action in card.actions)
                Text('• $action', style: TextStyle(fontSize: 13, color: fg)),
            ],
          ],
        ),
      ),
    );
  }
}
