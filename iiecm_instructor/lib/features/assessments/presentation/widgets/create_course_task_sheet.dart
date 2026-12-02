import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/device_media_picker_box.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../curriculum/data/services/curriculum_storage_service.dart';
import '../../../curriculum/domain/models/curriculum_models.dart';
import '../../domain/models/instructor_assessment_models.dart';
import '../providers/instructor_assessments_provider.dart';

class CreateCourseTaskSheet extends ConsumerStatefulWidget {
  final CourseModel? preselectedCourse;
  final String initialType;

  const CreateCourseTaskSheet({
    super.key,
    this.preselectedCourse,
    this.initialType = 'assignment',
  });

  static Future<bool?> show(
    BuildContext context, {
    CourseModel? preselectedCourse,
    String initialType = 'assignment',
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CreateCourseTaskSheet(
        preselectedCourse: preselectedCourse,
        initialType: initialType,
      ),
    );
  }

  @override
  ConsumerState<CreateCourseTaskSheet> createState() =>
      _CreateCourseTaskSheetState();
}

class _CreateCourseTaskSheetState
    extends ConsumerState<CreateCourseTaskSheet> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  final _totalMarksController = TextEditingController(text: '100');
  final _passingMarksController = TextEditingController(text: '40');
  final _durationController = TextEditingController(text: '60');

  CourseModel? _selectedCourse;
  late String _type;
  String _status = 'active';
  DateTime _targetDate = DateTime.now().add(const Duration(days: 7));
  TimeOfDay _targetTime = const TimeOfDay(hour: 23, minute: 59);
  final List<InstructorQuestion> _draftQuestions = [];
  PickedMediaFile? _selectedAttachment;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _selectedCourse = widget.preselectedCourse;
    _type = (widget.initialType == 'mcq' ||
            widget.initialType == 'quiz' ||
            widget.initialType == 'exam')
        ? 'mcq'
        : 'assignment';
    if (_isExamLike) {
      _targetDate = DateTime.now().add(const Duration(days: 3));
      _targetTime = const TimeOfDay(hour: 10, minute: 0);
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _totalMarksController.dispose();
    _passingMarksController.dispose();
    _durationController.dispose();
    super.dispose();
  }

  bool get _isExamLike =>
      _type == 'mcq' || _type == 'quiz' || _type == 'exam';

  DateTime get _combinedDateTime => DateTime(
        _targetDate.year,
        _targetDate.month,
        _targetDate.day,
        _targetTime.hour,
        _targetTime.minute,
      );

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _targetDate,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() => _targetDate = picked);
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _targetTime,
    );
    if (picked != null && mounted) {
      setState(() => _targetTime = picked);
    }
  }

  Future<void> _showAddInlineQuestionDialog() async {
    final q = await showDialog<InstructorQuestion>(
      context: context,
      builder: (_) => _QuickQuestionDialog(
        orderIndex: _draftQuestions.length + 1,
      ),
    );
    if (q != null && mounted) {
      setState(() => _draftQuestions.add(q));
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedCourse == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.error,
          content: Text('Please select a course first.'),
        ),
      );
      return;
    }

    final total = int.tryParse(_totalMarksController.text.trim()) ?? 100;
    final passing = int.tryParse(_passingMarksController.text.trim()) ?? 40;
    if (passing > total) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.error,
          content: Text('Passing marks cannot exceed total marks.'),
        ),
      );
      return;
    }

    final duration = _isExamLike
        ? (int.tryParse(_durationController.text.trim()) ?? 60)
        : 1440;

    setState(() => _isSubmitting = true);

    try {
      final instructor = ref.read(authNotifierProvider).asData?.value;
      final createdBy = instructor != null
          ? 'Instructor: ${instructor.fullName}'
          : 'Instructor';

      String? attachmentUrl;
      String? attachmentName;
      if (_selectedAttachment != null) {
        attachmentUrl = await CurriculumStorageService.uploadMedia(
          bytes: _selectedAttachment!.bytes,
          filePath: _selectedAttachment!.path,
          fileName: _selectedAttachment!.name,
          storageFolder: 'assessments',
        );
        attachmentName =
            CurriculumStorageService.cleanFileName(_selectedAttachment!.name);
      }

      final item = InstructorAssessmentItem(
        id: '',
        title: _titleController.text.trim(),
        description: _descController.text.trim(),
        type: _type,
        totalMarks: total,
        passingMarks: passing,
        durationMinutes: duration,
        status: _status,
        scheduledAt: _combinedDateTime,
        createdBy: createdBy,
        createdAt: DateTime.now(),
        attachmentUrl: attachmentUrl,
        attachmentName: attachmentName,
      );

      final course = _selectedCourse!;
      await ref
          .read(instructorAssessmentsRepositoryProvider)
          .createCourseAssessment(
            item: item,
            courseId: course.id,
            courseTitle: course.title,
            initialQuestions: _isExamLike ? _draftQuestions : const [],
          );

      ref.invalidate(courseAssessmentsProvider(course.id));
      ref.invalidate(instructorAllAssessmentsProvider);

      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.forest,
          content: Text(
            '${item.typeLabel} added to "${course.title}" for Admin & enrolled students.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.error,
          content: Text('Error creating item: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final coursesAsync = ref.watch(instructorAccessibleCoursesProvider);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      margin: const EdgeInsets.only(top: 48),
      decoration: const BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primaryNavy.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.assignment_add,
                      color: AppColors.primaryNavy,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Add Course Assignment / Assessment',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primaryNavy,
                          ),
                        ),
                        Text(
                          'Visible to Admin & enrolled students under the selected course',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _isSubmitting
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const Divider(height: 20),

              // 1. Course Selector
              coursesAsync.when(
                loading: () => const LinearProgressIndicator(),
                error: (e, _) => Text(
                  'Error loading courses: $e',
                  style: const TextStyle(color: AppColors.error, fontSize: 12),
                ),
                data: (courses) {
                  if (courses.isEmpty && widget.preselectedCourse == null) {
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.warningSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'No courses are currently available in your assigned categories. Ask Admin to assign categories first.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.primaryNavy,
                        ),
                      ),
                    );
                  }

                  final items = <CourseModel>[...courses];
                  if (widget.preselectedCourse != null &&
                      !items.any((c) => c.id == widget.preselectedCourse!.id)) {
                    items.insert(0, widget.preselectedCourse!);
                  }

                  final selectedMatch = _selectedCourse == null
                      ? null
                      : items
                          .where((c) => c.id == _selectedCourse!.id)
                          .firstOrNull;

                  return DropdownButtonFormField<String>(
                    initialValue: selectedMatch?.id,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Select Course *',
                      prefixIcon: Icon(Icons.menu_book_rounded),
                    ),
                    items: items
                        .map(
                          (c) => DropdownMenuItem(
                            value: c.id,
                            child: Text(
                              '${c.title} (${c.categoryName})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: _isSubmitting
                        ? null
                        : (courseId) {
                            setState(() {
                              _selectedCourse = items
                                  .where((c) => c.id == courseId)
                                  .firstOrNull;
                            });
                          },
                    validator: (v) => (v == null || v.isEmpty)
                        ? 'Please select a course'
                        : null,
                  );
                },
              ),
              const SizedBox(height: 14),

              // 2. Category / Type & Status
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: DropdownButtonFormField<String>(
                      initialValue: _type,
                      decoration: const InputDecoration(
                        labelText: 'Item Type *',
                        prefixIcon: Icon(Icons.category_outlined),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'assignment',
                          child: Text('Assignment'),
                        ),
                        DropdownMenuItem(
                          value: 'mcq',
                          child: Text('Assessment'),
                        ),
                      ],
                      onChanged: _isSubmitting
                          ? null
                          : (val) {
                              if (val != null) setState(() => _type = val);
                            },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<String>(
                      initialValue: _status,
                      decoration: const InputDecoration(
                        labelText: 'Status',
                      ),
                      items: const [
                        DropdownMenuItem(value: 'active', child: Text('Active')),
                        DropdownMenuItem(
                          value: 'scheduled',
                          child: Text('Scheduled'),
                        ),
                        DropdownMenuItem(value: 'draft', child: Text('Draft')),
                      ],
                      onChanged: _isSubmitting
                          ? null
                          : (val) {
                              if (val != null) setState(() => _status = val);
                            },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // 3. Title
              TextFormField(
                controller: _titleController,
                enabled: !_isSubmitting,
                decoration: InputDecoration(
                  labelText: _isExamLike
                      ? 'Assessment Title *'
                      : 'Assignment Title *',
                  hintText: _isExamLike
                      ? 'e.g. Module 2 Clinical Assessment'
                      : 'e.g. Airway Case Analysis Assignment',
                  prefixIcon: const Icon(Icons.title_rounded),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Title is required' : null,
              ),
              const SizedBox(height: 14),

              // 4. Instructions / Description
              TextFormField(
                controller: _descController,
                enabled: !_isSubmitting,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: 'Instructions / Syllabus',
                  hintText: _isExamLike
                      ? 'Assessment guidelines, topics covered, and attempt instructions...'
                      : 'Deliverables, clinical case instructions, and submission requirements...',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 14),

              // Optional PDF / Document / Media Attachment
              const Text(
                'Attachment (Optional PDF, Document, or Media)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              DeviceMediaPickerBox(
                selectedFile: _selectedAttachment,
                enabled: !_isSubmitting,
                emptyTitle: 'Attach PDF, Document, or Media',
                emptySubtitle: 'PDF, DOC, PPT, TXT, Image, Audio or Video file',
                buttonLabel: 'Browse File',
                emptyIcon: Icons.upload_file_rounded,
                onPick: () async {
                  final picked = await CurriculumStorageService.pickMedia(
                    type: FileType.custom,
                    allowedExtensions: const [
                      'pdf',
                      'doc',
                      'docx',
                      'ppt',
                      'pptx',
                      'xls',
                      'xlsx',
                      'txt',
                      'jpg',
                      'jpeg',
                      'png',
                      'webp',
                      'mp4',
                      'mov',
                      'webm',
                      'mp3',
                      'm4a',
                    ],
                  );
                  if (picked != null && mounted) {
                    setState(() => _selectedAttachment = picked);
                  }
                },
                onClear: () => setState(() => _selectedAttachment = null),
              ),
              const SizedBox(height: 14),

              // 5. Marks & Duration
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _totalMarksController,
                      enabled: !_isSubmitting,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Total Marks *',
                      ),
                      validator: (v) {
                        final n = int.tryParse(v?.trim() ?? '');
                        if (n == null || n <= 0) return 'Invalid';
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _passingMarksController,
                      enabled: !_isSubmitting,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Pass Marks *',
                      ),
                      validator: (v) {
                        final n = int.tryParse(v?.trim() ?? '');
                        if (n == null || n < 0) return 'Invalid';
                        return null;
                      },
                    ),
                  ),
                  if (_isExamLike) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        controller: _durationController,
                        enabled: !_isSubmitting,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Mins *',
                        ),
                        validator: (v) {
                          final n = int.tryParse(v?.trim() ?? '');
                          if (n == null || n <= 0) return 'Invalid';
                          return null;
                        },
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),

              // 6. Due / Schedule Date & Time
              Text(
                _isExamLike ? 'Scheduled Start Date & Time' : 'Submission Deadline',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isSubmitting ? null : _pickDate,
                      icon: const Icon(Icons.calendar_today, size: 15),
                      label: Text(DateFormat('dd MMM yyyy').format(_targetDate)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isSubmitting ? null : _pickTime,
                      icon: const Icon(Icons.access_time, size: 15),
                      label: Text(_targetTime.format(context)),
                    ),
                  ),
                ],
              ),

              // 7. Quick Questions Builder (for MCQ / Quiz / Exam)
              if (_isExamLike) ...[
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Questions (${_draftQuestions.length})',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryNavy,
                      ),
                    ),
                    TextButton.icon(
                      onPressed:
                          _isSubmitting ? null : _showAddInlineQuestionDialog,
                      icon: const Icon(Icons.add_circle_outline, size: 16),
                      label: const Text('Add Question'),
                    ),
                  ],
                ),
                if (_draftQuestions.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.warmCream,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'You can add questions right now or after creating the assessment/exam.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  )
                else
                  ..._draftQuestions.asMap().entries.map((entry) {
                    final idx = entry.key;
                    final q = entry.value;
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        radius: 12,
                        backgroundColor: AppColors.forestSoft,
                        child: Text(
                          '${idx + 1}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primaryNavy,
                          ),
                        ),
                      ),
                      title: Text(
                        q.questionText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '${q.options.length} options • ${q.marks} marks',
                        style: const TextStyle(fontSize: 11),
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: _isSubmitting
                            ? null
                            : () => setState(() => _draftQuestions.removeAt(idx)),
                      ),
                    );
                  }),
              ],

              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _isSubmitting ? null : _submit,
                  icon: const Icon(Icons.publish_rounded, size: 18),
                  label: Text(
                    _isSubmitting ? 'Publishing...' : 'Publish to Course',
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryNavy,
                    padding: const EdgeInsets.symmetric(vertical: 14),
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

class _QuickQuestionDialog extends StatefulWidget {
  final int orderIndex;

  const _QuickQuestionDialog({required this.orderIndex});

  @override
  State<_QuickQuestionDialog> createState() => _QuickQuestionDialogState();
}

class _QuickQuestionDialogState extends State<_QuickQuestionDialog> {
  final _formKey = GlobalKey<FormState>();
  final _questionCtrl = TextEditingController();
  final _marksCtrl = TextEditingController(text: '2');
  final List<TextEditingController> _optionCtrls = [
    TextEditingController(),
    TextEditingController(),
    TextEditingController(),
    TextEditingController(),
  ];
  String _type = 'mcq';
  int _correctIndex = 0;

  @override
  void dispose() {
    _questionCtrl.dispose();
    _marksCtrl.dispose();
    for (final c in _optionCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final options = <InstructorQuestionOption>[];
    if (_type == 'true_false') {
      options.add(
        InstructorQuestionOption(
          id: 'opt_true',
          text: 'True',
          isCorrect: _correctIndex == 0,
        ),
      );
      options.add(
        InstructorQuestionOption(
          id: 'opt_false',
          text: 'False',
          isCorrect: _correctIndex == 1,
        ),
      );
    } else {
      for (var i = 0; i < _optionCtrls.length; i++) {
        final txt = _optionCtrls[i].text.trim();
        if (txt.isEmpty) continue;
        options.add(
          InstructorQuestionOption(
            id: 'opt_$i',
            text: txt,
            isCorrect: _correctIndex == i,
          ),
        );
      }
      if (options.length < 2) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Provide at least 2 options.')),
        );
        return;
      }
      if (!options.any((o) => o.isCorrect)) {
        options[0] = InstructorQuestionOption(
          id: options[0].id,
          text: options[0].text,
          isCorrect: true,
        );
      }
    }

    Navigator.of(context).pop(
      InstructorQuestion(
        id: '',
        questionText: _questionCtrl.text.trim(),
        options: options,
        marks: int.tryParse(_marksCtrl.text.trim()) ?? 1,
        type: _type,
        orderIndex: widget.orderIndex,
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Add Question #${widget.orderIndex}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<String>(
                        initialValue: _type,
                        decoration: const InputDecoration(labelText: 'Type'),
                        items: const [
                          DropdownMenuItem(value: 'mcq', child: Text('MCQ')),
                          DropdownMenuItem(
                            value: 'true_false',
                            child: Text('True / False'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() {
                              _type = v;
                              _correctIndex = 0;
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        controller: _marksCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Marks'),
                        validator: (v) =>
                            (int.tryParse(v ?? '') ?? 0) <= 0 ? 'Invalid' : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _questionCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Question Prompt *',
                  ),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? 'Required' : null,
                ),
                const SizedBox(height: 12),
                if (_type == 'true_false') ...[
                  const Text(
                    'Select Correct Answer:',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  RadioGroup<int>(
                    groupValue: _correctIndex,
                    onChanged: (v) => setState(() => _correctIndex = v ?? 0),
                    child: const Column(
                      children: [
                        RadioListTile<int>(
                          dense: true,
                          value: 0,
                          title: Text('True'),
                        ),
                        RadioListTile<int>(
                          dense: true,
                          value: 1,
                          title: Text('False'),
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  const Text(
                    'Options (select the radio button for the correct answer):',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  RadioGroup<int>(
                    groupValue: _correctIndex,
                    onChanged: (v) => setState(() => _correctIndex = v ?? 0),
                    child: Column(
                      children: List.generate(
                        _optionCtrls.length,
                        (i) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              Radio<int>(value: i),
                              Expanded(
                                child: TextFormField(
                                  controller: _optionCtrls[i],
                                  decoration: InputDecoration(
                                    labelText: 'Option ${String.fromCharCode(65 + i)}${i < 2 ? " *" : ""}',
                                    isDense: true,
                                  ),
                                  validator: (v) => i < 2 &&
                                          (v == null || v.trim().isEmpty)
                                      ? 'Required'
                                      : null,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          style: FilledButton.styleFrom(backgroundColor: AppColors.primaryNavy),
          child: const Text('Add Question'),
        ),
      ],
    );
  }
}

Future<InstructorQuestion?> showAddInstructorQuestionDialog(
  BuildContext context, {
  required int orderIndex,
}) {
  return showDialog<InstructorQuestion>(
    context: context,
    builder: (_) => _QuickQuestionDialog(orderIndex: orderIndex),
  );
}
