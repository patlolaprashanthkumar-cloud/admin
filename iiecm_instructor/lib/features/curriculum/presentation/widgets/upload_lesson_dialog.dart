import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../domain/models/curriculum_models.dart';
import '../providers/curriculum_provider.dart';

class UploadLessonDialog extends ConsumerStatefulWidget {
  final String moduleId;
  final int currentLessonCount;

  const UploadLessonDialog({
    super.key,
    required this.moduleId,
    required this.currentLessonCount,
  });

  @override
  ConsumerState<UploadLessonDialog> createState() => _UploadLessonDialogState();
}

class _UploadLessonDialogState extends ConsumerState<UploadLessonDialog> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _urlController = TextEditingController();
  final _durationController = TextEditingController(text: '45');

  String _type = 'video'; // Default to recorded video class
  bool _isLoading = false;

  @override
  void dispose() {
    _titleController.dispose();
    _urlController.dispose();
    _durationController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);

    try {
      final newLesson = CourseLessonModel(
        id: '',
        moduleId: widget.moduleId,
        title: _titleController.text.trim(),
        durationMinutes: int.tryParse(_durationController.text.trim()) ?? 45,
        type: _type,
        orderIndex: widget.currentLessonCount + 1,
        contentUrl: _urlController.text.trim().isNotEmpty ? _urlController.text.trim() : null,
        createdAt: DateTime.now(),
      );

      await ref.read(curriculumRepositoryProvider).uploadLesson(newLesson);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppColors.error, content: Text('Error: $e')),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = _type == 'video';

    return AlertDialog(
      title: Text(isVideo ? 'Upload Recorded Class' : 'Add Curriculum Material'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Material Type'),
                items: const [
                  DropdownMenuItem(value: 'video', child: Text('Recorded Class Video')),
                  DropdownMenuItem(value: 'document', child: Text('Reading Notes / Document')),
                  DropdownMenuItem(value: 'quiz', child: Text('Clinical Assessment / Quiz')),
                ],
                onChanged: (v) => setState(() => _type = v ?? 'video'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _titleController,
                decoration: InputDecoration(
                  labelText: isVideo ? 'Lecture / Topic Title *' : 'Material Title *',
                  hintText: 'e.g. Endotracheal Intubation Video Demonstration',
                ),
                validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _urlController,
                decoration: InputDecoration(
                  labelText: isVideo ? 'Recorded Video URL *' : 'Resource / Document URL',
                  hintText: 'https://...',
                  prefixIcon: Icon(isVideo ? Icons.video_library : Icons.link),
                ),
                validator: (v) {
                  if (isVideo && (v == null || v.trim().isEmpty)) {
                    return 'Video URL is required for recorded classes';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _durationController,
                decoration: const InputDecoration(
                  labelText: 'Duration (Minutes)',
                  suffixText: 'mins',
                ),
                keyboardType: TextInputType.number,
              ),
              if (isVideo) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warningSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.warning.withValues(alpha: 0.3)),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.lock_clock, color: AppColors.warning, size: 18),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Institutional Notice: Recorded class videos cannot be edited or deleted by instructors once uploaded.',
                          style: TextStyle(
                            fontSize: 11,
                            color: Color(0xFF92400E),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isLoading ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _isLoading ? null : _submit,
          icon: Icon(isVideo ? Icons.upload_file : Icons.add, size: 16),
          label: Text(isVideo ? 'Upload Recording' : 'Add Material'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.primaryNavy),
        ),
      ],
    );
  }
}
