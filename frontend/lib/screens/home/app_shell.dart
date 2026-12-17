import 'package:flutter/material.dart';

import '../../data/repository_provider.dart';
import '../../repositories/garden_chat_repository.dart';
import '../../services/session_service.dart';
import '../../theme/app_colors.dart';
import '../chat/chat_cubit.dart';
import '../chat/garden_chat_screen.dart';
import '../plants/plants_screen.dart';
import '../profile/profile_screen.dart';
import '../watering/watering_screen.dart';
import 'dashboard_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.sessionService});

  final SessionService sessionService;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _currentIndex = 0;

  /// One signal per tab. The tabs live in an [IndexedStack], so they are built
  /// once and keep their state; without a signal they would show whatever they
  /// loaded at start-up (for example no plants) after the data has changed on
  /// another tab. Bumping a tab's signal makes it reload.
  final _home = ValueNotifier<int>(0);
  final _watering = ValueNotifier<int>(0);
  final _plants = ValueNotifier<int>(0);
  final _profile = ValueNotifier<int>(0);

  /// The garden chat conversation. It lives as long as the shell so that
  /// closing and reopening the chat shows the same messages.
  ChatCubit? _gardenChat;

  ChatCubit _gardenChatCubit() {
    return _gardenChat ??= () {
      final repo = RepositoryProvider.of<GardenChatRepository>(context);
      return ChatCubit.custom(send: repo.sendMessage, reset: repo.resetChat);
    }();
  }

  /// Opens the garden chat. The assistant can add plants and log actions, so
  /// Home reloads once the chat is closed.
  Future<void> _openGardenChat() async {
    await GardenChatScreen.show(context, _gardenChatCubit());
    if (mounted) _home.value++;
  }

  /// Whether this app was built with a garden chat. The chat button is only
  /// shown when it was.
  bool get _hasGardenChat => RepositoryProvider.hasGardenChat(context);

  @override
  void dispose() {
    _gardenChat?.dispose();
    _home.dispose();
    _watering.dispose();
    _plants.dispose();
    _profile.dispose();
    super.dispose();
  }

  void _onTabTapped(int index) {
    setState(() => _currentIndex = index);
    switch (index) {
      case 0:
        _home.value++;
      case 1:
        _watering.value++;
      case 2:
        _plants.value++;
      case 3:
        _profile.value++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final screens = <Widget>[
      DashboardScreen(
        sessionService: widget.sessionService,
        reloadSignal: _home,
      ),
      WateringScreen(reloadSignal: _watering),
      PlantsScreen(reloadSignal: _plants),
      ProfileScreen(reloadSignal: _profile),
    ];

    return Scaffold(
      body: IndexedStack(index: _currentIndex, children: screens),
      // The chat button floats above the bottom bar on the Home tab only.
      floatingActionButton: _currentIndex == 0 && _hasGardenChat
          ? FloatingActionButton(
              key: const Key('garden_chat_fab'),
              tooltip: 'Ask the garden assistant',
              backgroundColor: AppColors.darkGreen,
              foregroundColor: Colors.white,
              onPressed: _openGardenChat,
              child: const Icon(Icons.chat_bubble_outline),
            )
          : null,
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: _onTabTapped,
        type: BottomNavigationBarType.fixed,
        selectedItemColor: AppColors.activeGreen,
        unselectedItemColor: Colors.grey,
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
          BottomNavigationBarItem(icon: Icon(Icons.water_drop), label: 'Water'),
          BottomNavigationBarItem(icon: Icon(Icons.eco), label: 'Plants'),
          BottomNavigationBarItem(icon: Icon(Icons.person), label: 'Profile'),
        ],
      ),
    );
  }
}
