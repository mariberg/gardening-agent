import 'package:flutter/widgets.dart';

import '../repositories/action_log_repository.dart';
import '../repositories/care_instruction_repository.dart';
import '../repositories/photo_repository.dart';
import '../repositories/dashboard_repository.dart';
import '../repositories/garden_chat_repository.dart';
import '../repositories/plant_repository.dart';
import '../repositories/user_repository.dart';
import '../repositories/watering_repository.dart';

/// An [InheritedWidget] that holds all repository instances and makes them
/// available to descendant widgets via [RepositoryProvider.of<T>(context)].
///
/// Wrap this around [MaterialApp] so every screen can access repositories
/// without tight coupling to concrete implementations.
class RepositoryProvider extends InheritedWidget {
  final PlantRepository plantRepository;
  final ActionLogRepository actionLogRepository;
  final CareInstructionRepository careInstructionRepository;
  final PhotoRepository photoRepository;
  final DashboardRepository dashboardRepository;
  final UserRepository userRepository;
  final WateringRepository wateringRepository;

  /// Optional: only the garden chat button needs it, and most screens (and
  /// tests) are built without one. Looking it up without one is an error.
  final GardenChatRepository? gardenChatRepository;

  const RepositoryProvider({
    super.key,
    required this.plantRepository,
    required this.actionLogRepository,
    required this.careInstructionRepository,
    required this.photoRepository,
    required this.dashboardRepository,
    required this.userRepository,
    required this.wateringRepository,
    this.gardenChatRepository,
    required super.child,
  });

  /// Look up a repository by its abstract type from the nearest
  /// [RepositoryProvider] ancestor.
  ///
  /// Usage:
  /// ```dart
  /// final plantRepo = RepositoryProvider.of<PlantRepository>(context);
  /// ```
  static T of<T>(BuildContext context) {
    final provider =
        context.dependOnInheritedWidgetOfExactType<RepositoryProvider>();
    assert(provider != null, 'No RepositoryProvider found in context');

    if (T == PlantRepository) return provider!.plantRepository as T;
    if (T == ActionLogRepository) return provider!.actionLogRepository as T;
    if (T == CareInstructionRepository) {
      return provider!.careInstructionRepository as T;
    }
    if (T == PhotoRepository) return provider!.photoRepository as T;
    if (T == DashboardRepository) return provider!.dashboardRepository as T;
    if (T == UserRepository) return provider!.userRepository as T;
    if (T == WateringRepository) return provider!.wateringRepository as T;
    if (T == GardenChatRepository) {
      final repo = provider!.gardenChatRepository;
      assert(repo != null, 'No GardenChatRepository was provided');
      return repo as T;
    }

    throw ArgumentError('Unknown repository type: $T');
  }

  /// Whether the nearest [RepositoryProvider] has a [GardenChatRepository].
  static bool hasGardenChat(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<RepositoryProvider>()
          ?.gardenChatRepository !=
      null;

  @override
  bool updateShouldNotify(RepositoryProvider oldWidget) =>
      plantRepository != oldWidget.plantRepository ||
      actionLogRepository != oldWidget.actionLogRepository ||
      careInstructionRepository != oldWidget.careInstructionRepository ||
      photoRepository != oldWidget.photoRepository ||
      dashboardRepository != oldWidget.dashboardRepository ||
      userRepository != oldWidget.userRepository ||
      wateringRepository != oldWidget.wateringRepository ||
      gardenChatRepository != oldWidget.gardenChatRepository;
}
