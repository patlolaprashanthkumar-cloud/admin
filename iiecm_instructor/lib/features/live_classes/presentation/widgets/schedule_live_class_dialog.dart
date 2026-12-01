import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../categories/presentation/providers/instructor_category_provider.dart';
import '../../../curriculum/presentation/providers/curriculum_provider.dart';
import '../../../curriculum/domain/models/curriculum_models.dart';
import '../../domain/models/live_class_model.dart';
import '../providers/live_class_provider.dart';

class ScheduleLiveClassDialog extends ConsumerStatefulWidget {
  const ScheduleLiveClassDialog({super.key});

  @override
  ConsumerState<ScheduleLiveClassDialog> createState() =>
      _ScheduleLiveClassDialogState();
}

class _ScheduleLiveClassDialogState extends ConsumerState<ScheduleLiveClassDialog> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _linkController = TextEditingController();
  final _durationController = TextEditingController(text: '60');

  String? _selectedCategoryId;
  CourseModel? _selectedCourse;
  DateTime _scheduledDate = DateTime.now().add(const Duration(days: 1, hours: 2));
  TimeOfDay _scheduledTime = const TimeOfDay(hour: 10, minute: 0);
  bool _isLoading = false;

  @override
  void dispose() {
    _titleController.dispose();
    _linkController.dispose();
    _durationController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedCourse == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a course for this live session')),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final instructor = ref.read(authNotifierProvider).asData?.value;
      final fullDateTime = DateTime(
        _scheduledDate.year,
        _scheduledDate.month,
        _scheduledDate.day,
        _scheduledTime.hour,
        _scheduledTime.minute,
      );

      final newSession = LiveClassModel(
        id: '',
        title: _titleController.text.trim(),
        courseId: _selectedCourse!.id,
        courseName: _selectedCourse!.title,
        instructorId: instructor?.id ?? '',
        instructorName: instructor?.fullName ?? 'Faculty Member',
        scheduledAt: fullDateTime,
        durationMinutes: int.tryParse(_durationController.text.trim()) ?? 60,
        meetingLink: _linkController.text.trim(),
        status: 'upcoming',
      );

      await ref.read(liveClassRepositoryProvider).scheduleLiveClass(newSession);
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
    final categoriesAsync = ref.watch(assignedCategoriesProvider);
    final hasCategories = categoriesAsync.value?.isNotEmpty ?? false;

    return AlertDialog(
      title: const Text('Schedule Live Class Session'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!hasCategories && categoriesAsync.hasValue) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: AppColors.warningSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.warning.withValues(alpha: 0.4)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: AppColors.warning, size: 20),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'No course categories have been assigned to your faculty profile. '
                          'Contact the institution administrator to assign course categories before scheduling live sessions.',
                          style: TextStyle(fontSize: 12, color: AppColors.primaryNavy, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              TextFormField(
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: 'Session Topic / Title *',
                  hintText: 'e.g. Critical Care Ultrasound Masterclass',
                ),
                validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
              ),
              const SizedBox(height: 12),

              // Category dropdown
              categoriesAsync.when(
                loading: () => const LinearProgressIndicator(),
                error: (e, s) => const SizedBox(),
                data: (cats) {
                  if (cats.isEmpty) {
                    return const SizedBox();
                  }
                  return DropdownButtonFormField<String>(
                    initialValue: _selectedCategoryId,
                    decoration: const InputDecoration(labelText: 'Category *'),
                    items: cats.map((c) => DropdownMenuItem(value: c.id, child: Text(c.name))).toList(),
                    onChanged: (catId) {
                      setState(() {
                        _selectedCategoryId = catId;
                        _selectedCourse = null;
                      });
                    },
                    validator: (v) => v == null ? 'Select category' : null,
                  );
                },
              ),
              const SizedBox(height: 12),

              // Courses in category dropdown
              if (_selectedCategoryId != null)
                Consumer(
                  builder: (context, ref, _) {
                    final coursesAsync = ref.watch(categoryCoursesProvider(_selectedCategoryId!));
                    return coursesAsync.when(
                      loading: () => const LinearProgressIndicator(),
                      error: (e, s) => const SizedBox(),
                      data: (courses) {
                        return DropdownButtonFormField<CourseModel>(
                          initialValue: _selectedCourse,
                          decoration: const InputDecoration(labelText: 'Course *'),
                          items: courses.map((c) => DropdownMenuItem(value: c, child: Text(c.title))).toList(),
                          onChanged: (c) => setState(() => _selectedCourse = c),
                          validator: (v) => v == null ? 'Select course' : null,
                        );
                      },
                    );
                  },
                ),
              const SizedBox(height: 12),

              TextFormField(
                controller: _linkController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Class Link *',
                  hintText: 'https://zoom.us/j/... or Google Meet link',
                  prefixIcon: Icon(Icons.link),
                ),
                validator: (v) {
                  final text = v?.trim() ?? '';
                  if (text.isEmpty) {
                    return 'Class link is required';
                  }
                  final uri = Uri.tryParse(text);
                  if (uri == null ||
                      !(uri.scheme == 'http' || uri.scheme == 'https') ||
                      uri.host.isEmpty) {
                    return 'Enter a valid class link (e.g. https://...)';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _scheduledDate,
                          firstDate: DateTime.now(),
                          lastDate: DateTime.now().add(const Duration(days: 365)),
                        );
                        if (picked != null) setState(() => _scheduledDate = picked);
                      },
                      icon: const Icon(Icons.calendar_today, size: 14),
                      label: Text(DateFormat('dd MMM').format(_scheduledDate), style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await showTimePicker(
                          context: context,
                          initialTime: _scheduledTime,
                        );
                        if (picked != null) setState(() => _scheduledTime = picked);
                      },
                      icon: const Icon(Icons.access_time, size: 14),
                      label: Text(_scheduledTime.format(context), style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                ],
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
        FilledButton(
          onPressed: (_isLoading || !hasCategories) ? null : _submit,
          style: FilledButton.styleFrom(backgroundColor: AppColors.primaryNavy),
          child: _isLoading
              ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('Schedule Session'),
        ),
      ],
    );
  }
}
