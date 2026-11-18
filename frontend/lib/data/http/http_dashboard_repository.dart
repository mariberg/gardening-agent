import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../models/dashboard_summary.dart';
import '../../network/api_client.dart';
import '../../repositories/dashboard_repository.dart';

class HttpDashboardRepository implements DashboardRepository {
  final ApiClient _client;

  HttpDashboardRepository(this._client);

  @override
  Future<DashboardSummary> getDashboardSummary() async {
    final resp = await _client.get('/api/v1/dashboard/summary');
    return DashboardSummary.fromJson(
        jsonDecode(resp.body) as Map<String, dynamic>);
  }

  @override
  Future<void> triggerSessionOpen(String userLocation) async {
    try {
      await _client.post(
        '/api/v1/agent/session-open',
        body: {'user_location': userLocation},
      );
    } catch (e) {
      debugPrint('[session-open] $e');
    }
  }
}
