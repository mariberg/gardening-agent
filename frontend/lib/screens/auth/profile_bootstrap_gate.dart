import 'package:flutter/material.dart';
import '../../auth/auth_provider.dart';
import '../../auth/pending_location_store.dart';
import '../../data/repository_provider.dart';
import '../../models/user_profile.dart';
import '../../repositories/user_repository.dart';

/// Shown between sign-in and the app. Calls `POST /api/v1/users/me` once so a
/// brand-new account gets its profile and garden before any other request. For
/// existing users the call just returns their profile, so it is safe every time.
///
/// If the sign-up form left a garden location waiting in the
/// [PendingLocationStore], it is sent to the backend (`PATCH /api/v1/users/me`)
/// once the garden exists, so weather works from the first session.
class ProfileBootstrapGate extends StatefulWidget {
  const ProfileBootstrapGate({
    super.key,
    required this.child,
    this.pendingLocationStore,
  });

  final Widget child;

  /// Defaults to secure storage; tests pass an in-memory store.
  final PendingLocationStore? pendingLocationStore;

  @override
  State<ProfileBootstrapGate> createState() => _ProfileBootstrapGateState();
}

class _ProfileBootstrapGateState extends State<ProfileBootstrapGate> {
  bool _ready = false;
  bool _failed = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _bootstrap();
    }
  }

  Future<void> _bootstrap() async {
    setState(() {
      _failed = false;
    });
    try {
      final repo = RepositoryProvider.of<UserRepository>(context);
      final profile = await repo.ensureProfile();
      await _applyPendingLocation(repo, profile);
      if (mounted) setState(() => _ready = true);
    } catch (e) {
      debugPrint('[profile-bootstrap] failed: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Sends the location chosen at sign-up, if there is one. A failure here
  /// does not block the app: the location stays stored and is retried on the
  /// next sign-in.
  Future<void> _applyPendingLocation(
    UserRepository repo,
    UserProfile profile,
  ) async {
    if (profile.email.isEmpty) return;
    final store = widget.pendingLocationStore ?? SecurePendingLocationStore();
    try {
      final pending = await store.read(profile.email);
      if (pending == null) return;
      // Never overwrite a location the garden already has.
      if (profile.location.isEmpty) {
        await repo.updateLocation(pending);
      }
      await store.clear(profile.email);
    } catch (e) {
      debugPrint('[profile-bootstrap] could not apply location: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return widget.child;

    return Scaffold(
      body: Center(
        child: _failed
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'We could not set up your account. Please try again.',
                      key: Key('bootstrap_error'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      key: const Key('bootstrap_retry_button'),
                      onPressed: _bootstrap,
                      child: const Text('Retry'),
                    ),
                    TextButton(
                      onPressed: () =>
                          AuthProvider.serviceOf(context).signOut(),
                      child: const Text('Sign out'),
                    ),
                  ],
                ),
              )
            : const CircularProgressIndicator(),
      ),
    );
  }
}
