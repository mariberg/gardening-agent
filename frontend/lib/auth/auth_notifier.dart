import 'package:flutter/foundation.dart';
import 'auth_state.dart';

class AuthNotifier extends ChangeNotifier {
  AuthState _state = const AuthState.loading();

  AuthState get state => _state;

  void setState(AuthState newState) {
    if (newState.status == _state.status &&
        newState.errorMessage == _state.errorMessage) {
      return; // deduplicate
    }
    _state = newState;
    notifyListeners();
  }
}
