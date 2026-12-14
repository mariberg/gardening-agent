import 'package:flutter/material.dart';
import '../../../data/repository_provider.dart';
import '../../../models/plant_instance.dart';
import '../../../models/species.dart';
import '../../../repositories/plant_repository.dart';
import '../../../theme/app_colors.dart';

/// Bottom sheet for adding a plant to the garden: pick a species, give it a
/// nickname and optionally an emoji, location and planting date.
class AddPlantSheet extends StatefulWidget {
  const AddPlantSheet({super.key});

  /// Shows the sheet. Completes with the new plant, or null if dismissed.
  static Future<PlantInstance?> show(BuildContext context) {
    return showModalBottomSheet<PlantInstance>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AddPlantSheet(),
    );
  }

  @override
  State<AddPlantSheet> createState() => _AddPlantSheetState();
}

class _AddPlantSheetState extends State<AddPlantSheet> {
  final _nicknameController = TextEditingController();
  final _emojiController = TextEditingController(text: '🌱');
  final _locationController = TextEditingController();

  Future<List<Species>>? _speciesFuture;
  Species? _species;
  DateTime? _plantedAt;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nicknameController.addListener(_onChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _speciesFuture ??= RepositoryProvider.of<PlantRepository>(
      context,
    ).getSpecies();
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    _emojiController.dispose();
    _locationController.dispose();
    super.dispose();
  }

  void _onChanged() => setState(() {});

  bool get _canSave =>
      !_submitting &&
      _species != null &&
      _nicknameController.text.trim().isNotEmpty;

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _plantedAt ?? now,
      firstDate: DateTime(now.year - 50),
      lastDate: now,
    );
    if (picked != null) setState(() => _plantedAt = picked);
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final repo = RepositoryProvider.of<PlantRepository>(context);
      final created = await repo.createPlant(
        speciesId: _species!.speciesId,
        nickname: _nicknameController.text.trim(),
        emoji: _emojiController.text.trim(),
        gardenLocation: _locationController.text.trim(),
        plantedAt: _plantedAt,
      );
      if (mounted) Navigator.of(context).pop(created);
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Could not add the plant. Please try again.';
        });
      }
    }
  }

  InputDecoration _decoration(String hint) => InputDecoration(
    hintText: hint,
    filled: true,
    fillColor: Colors.grey[50],
    contentPadding: const EdgeInsets.all(14),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: Colors.grey[300]!),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: Colors.grey[300]!),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: AppColors.activeGreen),
    ),
  );

  Widget _buildSpeciesPicker() {
    return FutureBuilder<List<Species>>(
      future: _speciesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Text(
            'Could not load plant types. Please close this and try again.',
            key: const Key('species_error'),
            style: TextStyle(color: Colors.red.shade700, fontSize: 13),
          );
        }
        final species = snapshot.data ?? const <Species>[];
        if (species.isEmpty) {
          return Text(
            'No plant types are available yet.',
            style: TextStyle(color: Colors.grey[600], fontSize: 13),
          );
        }
        return DropdownButtonFormField<Species>(
          key: const Key('species_dropdown'),
          initialValue: _species,
          isExpanded: true,
          decoration: _decoration('Choose a plant type'),
          items: [
            for (final s in species)
              DropdownMenuItem(value: s, child: Text(s.commonName)),
          ],
          onChanged: (s) => setState(() => _species = s),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Add a plant',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppColors.deepGreenText,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 22),
                    color: Colors.grey[600],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _buildSpeciesPicker(),
              const SizedBox(height: 12),
              Row(
                children: [
                  SizedBox(
                    width: 72,
                    child: TextField(
                      key: const Key('plant_emoji_field'),
                      controller: _emojiController,
                      textAlign: TextAlign.center,
                      decoration: _decoration('🌱'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const Key('plant_nickname_field'),
                      controller: _nicknameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: _decoration('Nickname, e.g. Rosie'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('plant_location_field'),
                controller: _locationController,
                textCapitalization: TextCapitalization.sentences,
                decoration: _decoration('Where is it? (optional)'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('plant_date_button'),
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_today_outlined, size: 18),
                label: Text(
                  _plantedAt == null
                      ? 'Planted today (tap to change)'
                      : 'Planted ${_plantedAt!.day}/${_plantedAt!.month}/${_plantedAt!.year}',
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.deepGreenText,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  key: const Key('add_plant_error'),
                  style: TextStyle(color: Colors.red.shade700, fontSize: 13),
                ),
              ],
              const SizedBox(height: 16),
              ElevatedButton(
                key: const Key('add_plant_save_button'),
                onPressed: _canSave ? _save : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.darkGreen,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: Colors.grey[300],
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text(
                        'Add plant',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
