import 'package:flutter/material.dart';

import '../../services/session_service.dart';
import '../../theme/app_colors.dart';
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
  final _watering = ValueNotifier<int>(0);
  final _plants = ValueNotifier<int>(0);
  final _profile = ValueNotifier<int>(0);

  @override
  void dispose() {
    _watering.dispose();
    _plants.dispose();
    _profile.dispose();
    super.dispose();
  }

  void _onTabTapped(int index) {
    setState(() => _currentIndex = index);
    switch (index) {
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
      DashboardScreen(sessionService: widget.sessionService),
      WateringScreen(reloadSignal: _watering),
      PlantsScreen(reloadSignal: _plants),
      ProfileScreen(reloadSignal: _profile),
    ];

    return Scaffold(
      body: IndexedStack(index: _currentIndex, children: screens),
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
