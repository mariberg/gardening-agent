import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../models/ai_analysis.dart';
import '../../models/plant_photo.dart';
import '../../models/presign_response.dart';
import '../../network/api_client.dart';
import '../../repositories/photo_repository.dart';

class HttpPhotoRepository implements PhotoRepository {
  final ApiClient _client;
  HttpPhotoRepository(this._client);

  @override
  Future<List<PlantPhoto>> getPhotosForPlant(
      String instanceId, {String? tagFilter}) async {
    final q = tagFilter != null ? '?tag=$tagFilter' : '';
    final resp = await _client.get('/api/v1/plants/$instanceId/photos$q');
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return (data['photos'] as List)
        .map((j) => PlantPhoto.fromJson(j as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<PlantPhoto> getPhotoById(String photoId) async {
    final resp = await _client.get('/api/v1/photos/$photoId');
    return PlantPhoto.fromJson(jsonDecode(resp.body) as Map<String, dynamic>);
  }

  @override
  Future<AIAnalysis?> getAnalysisForPhoto(String photoId) async {
    final resp = await _client.get('/api/v1/photos/$photoId');
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final ai = data['ai_analysis'];
    if (ai == null) return null;
    return AIAnalysis.fromJson(ai as Map<String, dynamic>);
  }

  @override
  Future<PresignResponse> presignUpload(
      String instanceId, String actionId, String contentType) async {
    final resp = await _client.post('/api/v1/uploads/presign', body: {
      'instance_id': instanceId,
      'action_id': actionId,
      'content_type': contentType,
    });
    return PresignResponse.fromJson(
        jsonDecode(resp.body) as Map<String, dynamic>);
  }

  @override
  Future<void> uploadToS3(
      String uploadUrl, List<int> bytes, String contentType) async {
    await _client.putRaw(uploadUrl, bytes, contentType);
  }

  @override
  Future<void> triggerPhotoAnalysis(
      String photoId, String instanceId, String actionId) async {
    try {
      await _client.post('/api/v1/agent/analyse-photo', body: {
        'photo_id': photoId,
        'instance_id': instanceId,
        'action_id': actionId,
      });
    } catch (e) {
      debugPrint('[analyse-photo] $e');
    }
  }
}
