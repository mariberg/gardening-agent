import 'package:flutter/material.dart';

/// Full-screen loading indicator displayed while [AuthService.restoreSession]
/// is in progress (Requirements 3.6, 6.5).
class SplashLoadingScreen extends StatelessWidget {
  const SplashLoadingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: CircularProgressIndicator(),
      ),
    );
  }
}
