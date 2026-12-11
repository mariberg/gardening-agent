import 'package:flutter/material.dart';
import '../../data/repository_provider.dart';
import '../../models/plant_instance.dart';
import '../../repositories/plant_repository.dart';
import '../../theme/app_colors.dart';
import 'tabs/history_tab.dart';
import 'tabs/overview_tab.dart';
import 'tabs/care_tab.dart';
import 'tabs/photos_tab.dart';
import 'widgets/add_care_instruction_sheet.dart';
import 'widgets/log_action_sheet.dart';
import 'widgets/plant_header.dart';

/// The main Plant Detail screen.
///
/// Receives a [plantInstanceId] and displays plant information across four
/// tabs (Overview, History, Photos, Care) beneath a pinned header.
/// A floating action button provides quick access to log care actions.
class PlantDetailScreen extends StatefulWidget {
  const PlantDetailScreen({super.key, required this.plantInstanceId});

  /// The unique identifier of the plant instance to display.
  final String plantInstanceId;

  @override
  State<PlantDetailScreen> createState() => _PlantDetailScreenState();
}

class _PlantDetailScreenState extends State<PlantDetailScreen> {
  late Future<PlantInstance> _plantFuture;

  /// Last successfully loaded plant, shown while a refresh is in flight so the
  /// screen doesn't flash a spinner.
  PlantInstance? _lastPlant;

  /// Bumped after a log is added. The tabs are keyed on it, so each one is
  /// rebuilt and reloads its own data.
  int _refreshCount = 0;

  static const _tabs = <String>['Overview', 'History', 'Photos', 'Care'];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repo = RepositoryProvider.of<PlantRepository>(context);
    _plantFuture = repo.getPlantById(widget.plantInstanceId);
  }

  /// Opens the log sheet and, if a log was created, reloads the plant and all
  /// tabs so the new entry shows up without a manual refresh.
  Future<void> _logAction(PlantInstance plant) async {
    final created = await LogActionSheet.show(context, plant: plant);
    if (created == null || !mounted) return;

    final repo = RepositoryProvider.of<PlantRepository>(context);
    setState(() {
      _refreshCount++;
      _plantFuture = repo.getPlantById(widget.plantInstanceId);
    });
  }

  /// Opens the Add Care Instruction sheet and reloads the tabs if one was saved.
  Future<void> _addInstruction(PlantInstance plant) async {
    final created = await AddCareInstructionSheet.show(context, plant: plant);
    if (created == null || !mounted) return;
    setState(() => _refreshCount++);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: _tabs.length,
      child: FutureBuilder<PlantInstance>(
        future: _plantFuture,
        initialData: _lastPlant,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              snapshot.data == null) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }

          if (snapshot.hasError) {
            return Scaffold(
              body: Center(child: Text('Error: ${snapshot.error}')),
            );
          }

          final plant = snapshot.data!;
          _lastPlant = plant;

          return Scaffold(
            body: NestedScrollView(
              headerSliverBuilder: (context, innerBoxIsScrolled) {
                return [
                  SliverAppBar(
                    pinned: true,
                    expandedHeight: 240,
                    backgroundColor: AppColors.darkGreen,
                    leading: const BackButton(color: Colors.white),
                    flexibleSpace: FlexibleSpaceBar(
                      background: PlantHeader(plant: plant),
                    ),
                    bottom: TabBar(
                      labelColor: AppColors.activeGreen,
                      unselectedLabelColor: Colors.grey,
                      indicatorColor: AppColors.activeGreen,
                      indicatorWeight: 2,
                      indicatorSize: TabBarIndicatorSize.tab,
                      tabs: _tabs.map((t) => Tab(text: t)).toList(),
                    ),
                  ),
                ];
              },
              body: TabBarView(
                children: [
                  OverviewTab(
                    key: ValueKey('overview-$_refreshCount'),
                    plant: plant,
                    onAddInstruction: () => _addInstruction(plant),
                  ),
                  HistoryTab(
                      key: ValueKey('history-$_refreshCount'), plant: plant),
                  PhotosTab(
                      key: ValueKey('photos-$_refreshCount'), plant: plant),
                  CareTab(
                    key: ValueKey('care-$_refreshCount'),
                    plant: plant,
                    onAddInstruction: () => _addInstruction(plant),
                  ),
                ],
              ),
            ),
            floatingActionButton: FloatingActionButton.extended(
              onPressed: () => _logAction(plant),
              backgroundColor: AppColors.darkGreen,
              foregroundColor: Colors.white,
              label: const Text('+ Log action'),
            ),
          );
        },
      ),
    );
  }
}

