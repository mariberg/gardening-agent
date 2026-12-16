import 'package:flutter/material.dart';

import '../../data/repository_provider.dart';
import '../../models/action_log_entry.dart';
import '../../repositories/action_log_repository.dart';
import '../../widgets/timeline_entry.dart';
import 'chat_cubit.dart';
import 'chat_panel.dart';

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
      MaterialPageRoute<void>(
        builder: (_) => ActionLogChatScreen(entry: entry),
      ),
    );
  }

  @override
  State<ActionLogChatScreen> createState() => _ActionLogChatScreenState();
}

class _ActionLogChatScreenState extends State<ActionLogChatScreen> {
  ChatCubit? _cubit;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cubit ??= ChatCubit(
      RepositoryProvider.of<ActionLogRepository>(context),
      widget.entry.actionId,
    );
  }

  @override
  void dispose() {
    _cubit?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cubit = _cubit!;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.entry.title ??
              TimelineEntry.actionLabel(widget.entry.actionType),
        ),
        actions: [
          ListenableBuilder(
            listenable: cubit,
            builder: (context, _) => IconButton(
              key: const Key('chat_reset_button'),
              tooltip: 'Reset chat',
              icon: const Icon(Icons.refresh),
              onPressed: cubit.canSend ? cubit.resetChat : null,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ChatPanel(
          cubit: cubit,
          emptyText: 'Ask the garden assistant about this log.',
        ),
      ),
    );
  }
}
