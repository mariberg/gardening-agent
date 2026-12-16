import 'dart:async';

import 'package:flutter/material.dart';
import 'package:garden_app/auth/auth_notifier.dart';
import 'package:garden_app/auth/auth_provider.dart';
import 'package:garden_app/auth/cognito_auth_service.dart';
import 'package:garden_app/auth/secure_token_store.dart';
import 'package:garden_app/config/app_config.dart';
import 'package:garden_app/data/http/http_action_log_repository.dart';
import 'package:garden_app/data/http/http_care_instruction_repository.dart';
import 'package:garden_app/data/http/http_dashboard_repository.dart';
import 'package:garden_app/data/http/http_garden_chat_repository.dart';
import 'package:garden_app/data/http/http_photo_repository.dart';
import 'package:garden_app/data/http/http_plant_repository.dart';
import 'package:garden_app/data/http/http_user_repository.dart';
import 'package:garden_app/data/http/http_watering_repository.dart';
import 'package:garden_app/data/repository_provider.dart';
import 'package:garden_app/network/api_client.dart';
import 'package:garden_app/screens/auth/route_guard.dart';
import 'package:garden_app/screens/photo_detail/photo_detail_view.dart';
import 'package:garden_app/screens/plant_detail/plant_detail_screen.dart';
import 'package:garden_app/services/session_service.dart';
import 'package:garden_app/theme/app_colors.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Asserts that API_GATEWAY_URL (and Cognito vars) are set. Runs in debug
  // mode only — intentional per design (Requirement 1.1, 1.2).
  AppConfig.validate();
  debugPrint('API URL: ${AppConfig.apiGatewayUrl}');

  final authNotifier = AuthNotifier();
  final tokenStore = SecureTokenStore();
  final authService = CognitoAuthService(
    notifier: authNotifier,
    tokenStore: tokenStore,
  );

  final apiClient = ApiClient(
    authService: authService,
    baseUrl: AppConfig.apiGatewayUrl,
  );

  runApp(
    AuthProvider(
      notifier: authNotifier,
      authService: authService,
      child: GardenApp(apiClient: apiClient, authService: authService),
    ),
  );

  // Start session restore after runApp so the UI is up and can show the
  // SplashLoadingScreen while tokens are being verified.
  unawaited(authService.restoreSession());
}

// ---------------------------------------------------------------------------
// Lifecycle observer
// ---------------------------------------------------------------------------

/// Resets [SessionService] when the app is backgrounded or terminated so the
/// next foreground launch fires session-open again (Requirement 7.5).
class _LifecycleObserver extends WidgetsBindingObserver {
  final SessionService session;
  _LifecycleObserver(this.session);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached ||
        state == AppLifecycleState.paused) {
      session.reset();
    }
  }
}

// ---------------------------------------------------------------------------
// GardenApp
// ---------------------------------------------------------------------------

class GardenApp extends StatefulWidget {
  const GardenApp({
    super.key,
    required this.apiClient,
    required this.authService,
  });

  final ApiClient apiClient;
  final CognitoAuthService authService;

  @override
  State<GardenApp> createState() => _GardenAppState();
}

class _GardenAppState extends State<GardenApp> {
  late final HttpDashboardRepository _dashboardRepository;
  late final HttpUserRepository _userRepository;
  late final SessionService _sessionService;
  late final _LifecycleObserver _lifecycleObserver;

  @override
  void initState() {
    super.initState();

    _dashboardRepository = HttpDashboardRepository(widget.apiClient);
    _userRepository = HttpUserRepository(widget.apiClient, widget.authService);

    _sessionService = SessionService(
      dashboardRepo: _dashboardRepository,
      userRepo: _userRepository,
    );

    _lifecycleObserver = _LifecycleObserver(_sessionService);
    WidgetsBinding.instance.addObserver(_lifecycleObserver);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_lifecycleObserver);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepositoryProvider(
      plantRepository: HttpPlantRepository(widget.apiClient),
      actionLogRepository: HttpActionLogRepository(widget.apiClient),
      careInstructionRepository:
          HttpCareInstructionRepository(widget.apiClient),
      photoRepository: HttpPhotoRepository(widget.apiClient),
      dashboardRepository: _dashboardRepository,
      userRepository: _userRepository,
      wateringRepository: HttpWateringRepository(widget.apiClient),
      gardenChatRepository: HttpGardenChatRepository(widget.apiClient),
      child: MaterialApp(
        title: 'Garden App',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        home: RouteGuard(sessionService: _sessionService),
        onGenerateRoute: _onGenerateRoute,
      ),
    );
  }

  /// Reads a route argument that may be a plain `String` (the id itself) or a
  /// `Map` containing [key]. Returns null when it is missing, which happens
  /// when the browser reloads on a deep link such as `/plant-detail`: the URL
  /// is restored but the in-memory arguments are gone.
  static String? _routeArg(RouteSettings settings, String key) {
    final args = settings.arguments;
    if (args is String) return args;
    if (args is Map) {
      final value = args[key];
      if (value is String) return value;
    }
    return null;
  }

  Route<dynamic> _homeRoute() => MaterialPageRoute(
        builder: (_) => RouteGuard(sessionService: _sessionService),
        settings: const RouteSettings(name: '/'),
      );

  Route<dynamic>? _onGenerateRoute(RouteSettings settings) {
    switch (settings.name) {
      case '/plant-detail':
        final plantInstanceId = _routeArg(settings, 'plantInstanceId');
        // No id (e.g. after a browser refresh): fall back to the home screen.
        if (plantInstanceId == null) return _homeRoute();
        return MaterialPageRoute(
          builder: (_) => PlantDetailScreen(plantInstanceId: plantInstanceId),
          settings: settings,
        );
      case '/photo-detail':
        final args = settings.arguments;
        final photoId = args is Map ? args['photoId'] : null;
        final plantInstanceId = args is Map ? args['plantInstanceId'] : null;
        if (photoId is! String || plantInstanceId is! String) {
          return _homeRoute();
        }
        return MaterialPageRoute(
          builder: (_) => PhotoDetailView(
            photoId: photoId,
            plantInstanceId: plantInstanceId,
          ),
          settings: settings,
        );
      default:
        return null;
    }
  }
}
