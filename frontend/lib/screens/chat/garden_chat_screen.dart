import 'package:flutter/material.dart';

import 'chat_cubit.dart';
import 'chat_panel.dart';

/// Full-screen chat with the garden assistant, about the garden as a whole.
///
/// The [cubit] is owned by the caller (the app shell keeps one for the whole
/// session) so closing and reopening the screen shows the same conversation.
/// The first time the screen opens it asks the server to forget any earlier
/// conversation, so what is on screen matches what the assistant remembers.
class GardenChatScreen extends StatefulWidget {
  const GardenChatScreen({super.key, required this.cubit});

  final ChatCubit cubit;

  /// Starter questions shown before the first message.
  static const suggestions = [
    'What needs watering today?',
    'How is the weather for my plants?',
    'Which of my plants need attention?',
  ];

  /// Pushes the chat screen onto the navigator.
  static Future<void> show(BuildContext context, ChatCubit cubit) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => GardenChatScreen(cubit: cubit)),
    );
  }

  @override
  State<GardenChatScreen> createState() => _GardenChatScreenState();
}

class _GardenChatScreenState extends State<GardenChatScreen> {
  @override
  void initState() {
    super.initState();
    widget.cubit.ensureFreshSession();
  }

  @override
  Widget build(BuildContext context) {
    final cubit = widget.cubit;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Garden assistant'),
        actions: [
          ListenableBuilder(
            listenable: cubit,
            builder: (context, _) => IconButton(
              key: const Key('chat_reset_button'),
              tooltip: 'Start a new conversation',
              icon: const Icon(Icons.refresh),
              onPressed: cubit.canSend ? cubit.resetChat : null,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ChatPanel(
          cubit: cubit,
          emptyText:
              'Ask me anything about your garden. I can check your '
              'plants and the weather, log what you have done, and add new '
              'plants.',
          suggestions: GardenChatScreen.suggestions,
        ),
      ),
    );
  }
}
