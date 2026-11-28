import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../curriculum/presentation/providers/curriculum_provider.dart';
import '../../domain/models/live_class_model.dart';
import '../providers/live_class_provider.dart';

class UploadRecordingDialog extends ConsumerStatefulWidget {
  final LiveClassModel session;

  const UploadRecordingDialog({super.key, required this.session});

  @override
  ConsumerState<UploadRecordingDialog> createState() =>
      _UploadRecordingDialogState();
}

class _UploadRecordingDialogState extends ConsumerState<UploadRecordingDialog> {
  final _formKey = GlobalKey<FormState>();
  final _urlController = TextEditingController();
  String? _selectedModuleId;
  bool _isLoading = false;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);

    try {
      await ref.read(liveClassRepositoryProvider).uploadSessionRecording(
            sessionId: widget.session.id,
            recordingUrl: _urlController.text.trim(),
            targetModuleId: _selectedModuleId,
            sessionTitle: widget.session.title,
            durationMinutes: widget.session.durationMinutes,
          );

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
    final modulesAsync = ref.watch(courseModulesProvider(widget.session.courseId));

    return AlertDialog(
      title: const Text('Upload Live Session Recording'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Class: ${widget.session.title}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.primaryNavy),
              ),
              Text(
                'Course: ${widget.session.courseName}',
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),

              TextFormField(
                controller: _urlController,
                decoration: const InputDecoration(
                  labelText: 'Recorded Session Video URL *',
                  hintText: 'https://...',
                  prefixIcon: Icon(Icons.video_library),
                ),
                validator: (v) => v == null || v.trim().isEmpty ? 'Recording URL required' : null,
              ),
              const SizedBox(height: 14),

              // Module destination selector
              modulesAsync.when(
                loading: () => const LinearProgressIndicator(),
                error: (e, s) => const SizedBox(),
                data: (modules) {
                  if (modules.isEmpty) return const SizedBox();
                  return DropdownButtonFormField<String>(
                    initialValue: _selectedModuleId,
                    decoration: const InputDecoration(
                      labelText: 'Add to Module Curriculum (Optional)',
                      hintText: 'Select curriculum module',
                    ),
                    items: modules
                        .map((m) => DropdownMenuItem(value: m.id, child: Text(m.title, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (mId) => setState(() => _selectedModuleId = mId),
                  );
                },
              ),
              const SizedBox(height: 16),

              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.forestSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.forest.withValues(alpha: 0.2)),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.verified, color: AppColors.forest, size: 18),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'This recorded video will be published to enrolled students and administrators. '
                        'As per institutional rules, recorded classes cannot be edited or deleted once uploaded.',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.forest,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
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
          icon: const Icon(Icons.upload, size: 16),
          label: const Text('Upload & Finalize'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.primaryNavy),
        ),
      ],
    );
  }
}
