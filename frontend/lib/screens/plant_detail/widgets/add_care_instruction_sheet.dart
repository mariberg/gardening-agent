import 'package:flutter/material.dart';
import '../../../data/repository_provider.dart';
import '../../../models/care_instruction.dart';
import '../../../models/plant_instance.dart';
import '../../../repositories/care_instruction_repository.dart';
import '../../../theme/app_colors.dart';

/// Bottom sheet for adding your own care instruction for a plant's species.
///
/// Instructions you add are private to your garden.
class AddCareInstructionSheet extends StatefulWidget {
  const AddCareInstructionSheet({super.key, required this.plant});

  final PlantInstance plant;

  /// Shows the sheet. Completes with the saved instruction, or null if the
  /// user dismissed it.
  static Future<CareInstruction?> show(
    BuildContext context, {
    required PlantInstance plant,
  }) {
    return showModalBottomSheet<CareInstruction>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddCareInstructionSheet(plant: plant),
    );
  }

  @override
  State<AddCareInstructionSheet> createState() =>
      _AddCareInstructionSheetState();
}

class _AddCareInstructionSheetState extends State<AddCareInstructionSheet> {
  static const _sourceLabels = {
    SourceType.rhs: 'RHS',
    SourceType.forum: 'Forum',
    SourceType.book: 'Book',
    SourceType.other: 'Other',
  };

  final _titleController = TextEditingController();
  final _bodyController = TextEditingController();
  final _urlController = TextEditingController();
  SourceType _sourceType = SourceType.other;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _titleController.addListener(_onChanged);
    _bodyController.addListener(_onChanged);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  void _onChanged() => setState(() {});

  bool get _canSave =>
      !_submitting &&
      _titleController.text.trim().isNotEmpty &&
      _bodyController.text.trim().isNotEmpty;

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final repo = RepositoryProvider.of<CareInstructionRepository>(context);
      final url = _urlController.text.trim();
      final created = await repo.createInstruction(
        speciesId: widget.plant.speciesId,
        title: _titleController.text.trim(),
        body: _bodyController.text.trim(),
        sourceType: _sourceType,
        sourceUrl: url.isEmpty ? null : url,
      );
      if (mounted) Navigator.of(context).pop(created);
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Could not save the instruction. Please try again.';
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
                  Expanded(
                    child: Text(
                      'Add a care instruction',
                      style: const TextStyle(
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
              Text(
                'For ${widget.plant.speciesCommonName}. Only you can see this.',
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('care_title_field'),
                controller: _titleController,
                textCapitalization: TextCapitalization.sentences,
                decoration: _decoration('Title, e.g. Summer pruning'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('care_body_field'),
                controller: _bodyController,
                minLines: 3,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: _decoration('What should you do?'),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final type in SourceType.values)
                    ChoiceChip(
                      label: Text(_sourceLabels[type]!),
                      selected: _sourceType == type,
                      onSelected: (_) => setState(() => _sourceType = type),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('care_url_field'),
                controller: _urlController,
                keyboardType: TextInputType.url,
                decoration: _decoration('Link (optional)'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  key: const Key('care_error'),
                  style: TextStyle(color: Colors.red.shade700, fontSize: 13),
                ),
              ],
              const SizedBox(height: 16),
              ElevatedButton(
                key: const Key('care_save_button'),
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
                        'Save instruction',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
