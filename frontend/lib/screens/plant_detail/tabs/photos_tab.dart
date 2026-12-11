import 'package:flutter/material.dart';
import '../../../models/plant_instance.dart';

/// The Photos tab. Photo upload and analysis are not implemented in the
/// backend yet, so this shows a "Coming soon" placeholder.
///
/// The earlier photo grid (filter chips, month sections and the photo detail
/// view) is kept in version control and can be restored once the backend
/// supports photos.
class PhotosTab extends StatelessWidget {
  const PhotosTab({super.key, required this.plant});

  final PlantInstance plant;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.photo_camera_outlined,
                size: 48, color: Colors.grey.shade400),
            const SizedBox(height: 12),
            Text(
              'Photos coming soon',
              key: const Key('photos_coming_soon'),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Colors.grey.shade700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Soon you will be able to add photos of your plant and get AI '
              'analysis of how it is doing.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
            ),
          ],
        ),
      ),
    );
  }
}
