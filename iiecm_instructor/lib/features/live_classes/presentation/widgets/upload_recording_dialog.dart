import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/device_media_picker_box.dart';
import '../../../assessments/presentation/providers/instructor_assessments_provider.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../curriculum/data/services/curriculum_storage_service.dart';
import '../../../curriculum/domain/models/curriculum_models.dart';
import '../../../curriculum/presentation/providers/curriculum_provider.dart';
import '../../domain/models/live_class_model.dart';
import '../providers/live_class_provider.dart';

class UploadRecordingDialog extends ConsumerStatefulWidget {
  final LiveClassModel? session;
  final CourseModel? preselectedCourse;

  const UploadRecordingDialog({
    super.key,
    this.session,
    this.preselectedCourse,
  });

  @override
  ConsumerState<UploadRecordingDialog> createState() =>
      _UploadRecordingDialogState();
}

class _UploadRecordingDialogState extends ConsumerState<UploadRecordingDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  final _urlController = TextEditingController();
  late final TextEditingController _durationController;

  String? _selectedCourseId;
  String? _selectedCourseTitle;
  String? _selectedModuleId;
  PickedMediaFile? _selectedFile;
  bool _isLoading = false;
  String _statusMessage = 'Uploading recording...';

  @override
  void initState() {
    super.initState();
    _selectedCourseId =
        widget.preselectedCourse?.id ?? widget.session?.courseId;
    _selectedCourseTitle =
        widget.preselectedCourse?.title ?? widget.session?.courseName;
    _titleController = TextEditingController(
      text: widget.session?.title ?? '',
    );
    _durationController = TextEditingController(
      text: (widget.session?.durationMinutes ?? 60).toString(),
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _urlController.dispose();
    _durationController.dispose();
    super.dispose();
  }

  Future<void> _pickVideoFile() async {
    try {
      final picked = await CurriculumStorageService.pickMedia(
        type: FileType.video,
      );
      if (picked == null || !mounted) return;
      setState(() {
        _selectedFile = picked;
        if (_titleController.text.trim().isEmpty) {
          _titleController.text =
              CurriculumStorageService.cleanTitleFromFileName(picked.name);
        }
      });
      _formKey.currentState?.validate();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.error,
          content: Text('Error selecting video file: $e'),
        ),
      );
    }
  }

  void _clearSelectedFile() {
    setState(() => _selectedFile = null);
  }

  bool _isValidHttpUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.hasScheme &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedCourseId == null || _selectedCourseId!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.error,
          content: Text('Please select a course before uploading.'),
        ),
      );
      return;
    }

    setState(() {
      _isLoading = true;
      _statusMessage = _selectedFile != null
          ? 'Uploading recorded video to storage...'
          : 'Publishing recording...';
    });

    try {
      var recordingUrl = _urlController.text.trim();

      if (_selectedFile != null) {
        recordingUrl = await CurriculumStorageService.uploadMedia(
          bytes: _selectedFile!.bytes,
          filePath: _selectedFile!.path,
          fileName: _selectedFile!.name,
          storageFolder: 'recordings',
        );
      }

      if (mounted) {
        setState(() => _statusMessage = 'Publishing recording under course...');
      }

      final instructor = ref.read(authNotifierProvider).asData?.value;
      final duration = int.tryParse(_durationController.text.trim()) ??
          (widget.session?.durationMinutes ?? 60);

      await ref.read(liveClassRepositoryProvider).uploadCourseRecordedVideo(
            courseId: _selectedCourseId!,
            title: _titleController.text.trim(),
            recordingUrl: recordingUrl,
            sessionId: widget.session?.id,
            targetModuleId: _selectedModuleId,
            durationMinutes: duration,
            uploaderName: instructor?.fullName ??
                widget.session?.instructorName ??
                'Faculty Member',
          );

      ref.invalidate(courseRecordedVideosProvider(_selectedCourseId!));
      ref.invalidate(instructorCourseRecordedVideosProvider);
      ref.invalidate(instructorLiveClassesProvider);
      if (_selectedModuleId != null) {
        ref.invalidate(moduleLessonsProvider(_selectedModuleId!));
      }

      if (!mounted) return;
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.forest,
          content: Text(
            'Recorded video published under "${_selectedCourseTitle ?? "Course"}" for students.',
          ),
        ),
      );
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
    final coursesAsync = ref.watch(instructorAccessibleCoursesProvider);
    final selectedCourseId = _selectedCourseId;
    final modulesAsync = selectedCourseId != null && selectedCourseId.isNotEmpty
        ? ref.watch(courseModulesProvider(selectedCourseId))
        : null;

    return AlertDialog(
      title: Text(
        widget.session != null
            ? 'Upload Live Session Recording'
            : 'Upload Recorded Video',
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.session != null) ...[
                  Text(
                    'Class: ${widget.session!.title}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: AppColors.primaryNavy,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // 1. Course Selection (required BEFORE uploading)
                coursesAsync.when(
                  loading: () => const LinearProgressIndicator(),
                  error: (e, _) => Text(
                    'Error loading courses: $e',
                    style: const TextStyle(fontSize: 12, color: AppColors.error),
                  ),
                  data: (courses) {
                    final list = <CourseModel>[...courses];
                    if (widget.preselectedCourse != null &&
                        !list.any((c) => c.id == widget.preselectedCourse!.id)) {
                      list.insert(0, widget.preselectedCourse!);
                    } else if (widget.session != null &&
                        widget.session!.courseId.isNotEmpty &&
                        !list.any((c) => c.id == widget.session!.courseId)) {
                      list.insert(
                        0,
                        CourseModel(
                          id: widget.session!.courseId,
                          title: widget.session!.courseName,
                          description: '',
                          categoryId: '',
                          categoryName: '',
                        ),
                      );
                    }

                    final currentValid = _selectedCourseId != null &&
                            list.any((c) => c.id == _selectedCourseId)
                        ? _selectedCourseId
                        : null;

                    return DropdownButtonFormField<String>(
                      initialValue: currentValid,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Select Course *',
                        prefixIcon: Icon(Icons.menu_book_rounded),
                      ),
                      items: list
                          .map(
                            (c) => DropdownMenuItem(
                              value: c.id,
                              child: Text(
                                c.categoryName.isNotEmpty
                                    ? '${c.title} (${c.categoryName})'
                                    : c.title,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: _isLoading
                          ? null
                          : (cId) {
                              final matched = list
                                  .where((c) => c.id == cId)
                                  .firstOrNull;
                              setState(() {
                                _selectedCourseId = cId;
                                _selectedCourseTitle = matched?.title;
                                _selectedModuleId = null;
                              });
                            },
                      validator: (v) => (v == null || v.isEmpty)
                          ? 'Please select a course first'
                          : null,
                    );
                  },
                ),
                const SizedBox(height: 12),

                // 2. Recorded Video Title & Duration
                TextFormField(
                  controller: _titleController,
                  enabled: !_isLoading,
                  decoration: const InputDecoration(
                    labelText: 'Recorded Video Title *',
                    hintText: 'e.g. Airway Management Recorded Lecture',
                    prefixIcon: Icon(Icons.title_rounded),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Video title is required'
                      : null,
                ),
                const SizedBox(height: 12),

                // 3. Device Media Upload Picker
                DeviceMediaPickerBox(
                  selectedFile: _selectedFile,
                  onPick: _pickVideoFile,
                  onClear: _clearSelectedFile,
                  enabled: !_isLoading,
                ),
                const SizedBox(height: 12),

                const Row(
                  children: [
                    Expanded(child: Divider()),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        'OR PASTE VIDEO URL',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textMuted,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    Expanded(child: Divider()),
                  ],
                ),
                const SizedBox(height: 12),

                TextFormField(
                  controller: _urlController,
                  enabled: !_isLoading && _selectedFile == null,
                  decoration: InputDecoration(
                    labelText: _selectedFile == null
                        ? 'Recorded Session Video URL *'
                        : 'Video URL (using uploaded device file)',
                    hintText: 'https://...',
                    prefixIcon: const Icon(Icons.video_library),
                  ),
                  validator: (v) {
                    if (_selectedFile != null) return null;
                    final trimmed = v?.trim() ?? '';
                    if (trimmed.isEmpty) {
                      return 'Select a video file or enter a recording URL';
                    }
                    if (!_isValidHttpUrl(trimmed)) {
                      return 'Enter a valid http:// or https:// URL';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),

                TextFormField(
                  controller: _durationController,
                  enabled: !_isLoading,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Duration (Minutes)',
                    suffixText: 'mins',
                    prefixIcon: Icon(Icons.timer_outlined),
                  ),
                ),

                if (modulesAsync != null) ...[
                  const SizedBox(height: 12),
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
                            .map(
                              (m) => DropdownMenuItem(
                                value: m.id,
                                child: Text(
                                  m.title,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: _isLoading
                            ? null
                            : (mId) => setState(() => _selectedModuleId = mId),
                      );
                    },
                  ),
                ],
                const SizedBox(height: 16),

                if (_isLoading) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.primaryNavy.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _statusMessage,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.primaryNavy,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const LinearProgressIndicator(minHeight: 3),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.forestSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.forest.withValues(alpha: 0.2),
                    ),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.verified, color: AppColors.forest, size: 18),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'This recorded video will be published under the selected course Recorded Videos for enrolled students and administrators. '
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
      ),
      actions: [
        TextButton(
          onPressed: _isLoading ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _isLoading ? null : _submit,
          icon: const Icon(Icons.upload, size: 16),
          label: Text(_isLoading ? 'Uploading...' : 'Upload & Finalize'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.primaryNavy),
        ),
      ],
    );
  }
}
