import '../models/plant_photo.dart';
import '../models/ai_analysis.dart';
import '../models/presign_response.dart';

abstract class PhotoRepository {
  Future<List<PlantPhoto>> getPhotosForPlant(String instanceId, {String? tagFilter});
  Future<PlantPhoto> getPhotoById(String photoId);
  Future<AIAnalysis?> getAnalysisForPhoto(String photoId);

  /// POST /api/v1/uploads/presign
  Future<PresignResponse> presignUpload(
      String instanceId, String actionId, String contentType);

  /// PUT bytes directly to S3 presigned URL (no auth header)
  Future<void> uploadToS3(String uploadUrl, List<int> bytes, String contentType);

  /// POST /api/v1/agent/analyse-photo (fire-and-forget)
  Future<void> triggerPhotoAnalysis(
      String photoId, String instanceId, String actionId);
}
