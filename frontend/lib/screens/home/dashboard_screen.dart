import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/repository_provider.dart';
import '../../models/action_log_entry.dart';
import '../../models/dashboard_summary.dart';
import '../../models/plant_instance.dart';
import '../../repositories/action_log_repository.dart';
import '../../repositories/dashboard_repository.dart';
import '../../repositories/plant_repository.dart';
import '../../services/session_service.dart';
import 'home_cubit.dart';
import 'widgets/add_plant_sheet.dart';
import 'widgets/alert_card.dart';
import 'widgets/dashboard_header.dart';
import 'widgets/plant_grid.dart';
import 'widgets/plants_section_header.dart';

/// The Home tab content — a scrollable dashboard displaying the garden overview.
///
/// Fetches plant and action-log data directly, and delegates dashboard-summary
/// fetching (including AI-summary polling) to [HomeCubit].
///
/// Fires the session-open AI trigger exactly once per session via [SessionService]
/// (Requirement 7.5).
///
/// Shows a loading indicator while plants load, an error message if the plant
/// repository throws, and silently hides the alert card if the action log
/// repository throws.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.sessionService,
    this.reloadSignal,
  });

  final SessionService sessionService;

  /// When this notifies (the Home tab was selected, or the chat was closed), the
  /// plants, issues and AI summary are fetched again. Other screens and the chat
  /// can change the garden, and this tab is built once and kept alive.
  final Listenable? reloadSignal;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  bool _isLoading = true;
  String? _error;

  List<PlantInstance> _plants = [];
  List<ActionLogEntry> _unresolvedIssues = [];

  late HomeCubit _homeCubit;

  @override
  void initState() {
    super.initState();
    widget.reloadSignal?.addListener(_reload);
    // Schedule data fetch after the first frame so context is available.
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadData());
  }

  @override
  void didUpdateWidget(DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadSignal != widget.reloadSignal) {
      oldWidget.reloadSignal?.removeListener(_reload);
      widget.reloadSignal?.addListener(_reload);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Initialise HomeCubit lazily so RepositoryProvider is accessible.
    // _isLoading guard ensures we don't recreate on every rebuild.
    if (_isLoading) {
      final dashboardRepo = RepositoryProvider.of<DashboardRepository>(context);
      _homeCubit = HomeCubit(dashboardRepo);
      _homeCubit.addListener(_onCubitChanged);
    }
  }

  void _onCubitChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.reloadSignal?.removeListener(_reload);
    _homeCubit
      ..removeListener(_onCubitChanged)
      ..dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final plantRepo = RepositoryProvider.of<PlantRepository>(context);
    final actionLogRepo = RepositoryProvider.of<ActionLogRepository>(context);

    // Fire session-open once per session (Requirement 7.5). Fire-and-forget,
    // but remember whether it fired: if so a fresher summary is being generated
    // and the cached one shown first should be replaced when it arrives.
    final sessionOpenFired = widget.sessionService.triggerIfNeeded();

    try {
      final plants = await plantRepo.getAllPlants();

      // Action log is non-critical — silently hide alert on failure.
      List<ActionLogEntry> issues = [];
      try {
        issues = await actionLogRepo.getUnresolvedIssues();
      } catch (e) {
        debugPrint('ActionLogRepository error (non-critical): $e');
      }

      if (!mounted) return;
      setState(() {
        _plants = plants;
        _unresolvedIssues = issues;
        _isLoading = false;
      });

      // Start dashboard-summary fetch + polling via the cubit.
      unawaited(_loadSummary(sessionOpenFired));
    } catch (e) {
      // PlantRepository failure is critical — show error.
      if (!mounted) return;
      setState(() {
        _error = 'Unable to load plants. Please try again later.';
        _isLoading = false;
      });
    }
  }

  Future<void> _loadSummary(Future<bool> sessionOpenFired) async {
    final fired = await sessionOpenFired;
    if (!mounted) return;
    await _homeCubit.loadDashboard(expectUpdate: fired);
  }

  /// Fetches the plants, issues and summary again without a spinner, keeping
  /// what is on screen if a fetch fails. The backend marks the summary as
  /// refreshing when the garden changed since it was generated, and the cubit
  /// then keeps polling until the new one arrives.
  Future<void> _reload() async {
    // The first load (or its retry) is still in charge.
    if (_isLoading || _error != null || !mounted) return;
    final plantRepo = RepositoryProvider.of<PlantRepository>(context);
    final actionLogRepo = RepositoryProvider.of<ActionLogRepository>(context);
    try {
      final plants = await plantRepo.getAllPlants();
      var issues = _unresolvedIssues;
      try {
        issues = await actionLogRepo.getUnresolvedIssues();
      } catch (e) {
        debugPrint('ActionLogRepository error (non-critical): $e');
      }
      if (!mounted) return;
      setState(() {
        _plants = plants;
        _unresolvedIssues = issues;
      });
    } catch (e) {
      debugPrint('Could not reload the dashboard: $e');
    }
    if (mounted) unawaited(_homeCubit.loadDashboard());
  }

  /// Opens the Add plant sheet and reloads the plant list if one was added.
  Future<void> _addPlant() async {
    final created = await AddPlantSheet.show(context);
    if (created == null || !mounted) return;
    try {
      final plants = await RepositoryProvider.of<PlantRepository>(
        context,
      ).getAllPlants();
      if (mounted) setState(() => _plants = plants);
    } catch (e) {
      debugPrint('Could not refresh plants after adding one: $e');
    }
    // The backend started a new summary when the plant was saved: pick it up.
    if (mounted) unawaited(_homeCubit.loadDashboard());
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, color: Colors.red),
            ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: () {
                setState(() {
                  _isLoading = true;
                  _error = null;
                });
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => _loadData(),
                );
              },
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    final cubitState = _homeCubit.state;

    // Determine which summary (and which text) to show.
    DashboardSummary summary;
    if (cubitState is HomeLoaded) {
      summary = cubitState.summary;
    } else {
      summary = const DashboardSummary.empty();
    }

    // For fallback / exception-exhausted case, override the summary text.
    final bool showFallback =
        cubitState is HomeSummaryFallback ||
        (cubitState is HomeLoaded && cubitState.summaryFallback);
    if (showFallback) {
      summary = DashboardSummary(
        aiSummaryText:
            'Your garden summary is being prepared — check back in a moment.',
        weatherChips: summary.weatherChips,
        generatedAt: summary.generatedAt,
      );
    }

    // Determine the most recent unresolved issue (sorted descending by date).
    ActionLogEntry? mostRecentIssue;
    String? issueNickname;
    if (_unresolvedIssues.isNotEmpty) {
      final sorted = List<ActionLogEntry>.from(_unresolvedIssues)
        ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
      mostRecentIssue = sorted.first;

      // Look up the plant nickname for the issue.
      final matchingPlant = _plants.where(
        (p) => p.instanceId == mostRecentIssue!.instanceId,
      );
      issueNickname = matchingPlant.isNotEmpty
          ? matchingPlant.first.nickname
          : 'Unknown';
    }

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DashboardHeader(
            summary: summary,
            refreshing:
                cubitState is HomeLoaded && cubitState.summaryRefreshing,
          ),
          if (mostRecentIssue != null)
            AlertCard(entry: mostRecentIssue, plantNickname: issueNickname!),
          const SizedBox(height: 16),
          PlantsSectionHeader(count: _plants.length, onAdd: _addPlant),
          const SizedBox(height: 12),
          PlantGrid(plants: _plants, onReturned: _reload),
          // Room for the floating chat button so it never covers the last row.
          const SizedBox(height: 88),
        ],
      ),
    );
  }
}
