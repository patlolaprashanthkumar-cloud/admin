import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/empty_state_view.dart';
import '../../../../core/widgets/loading_view.dart';
import '../../domain/models/instructor_assessment_models.dart';
import '../providers/instructor_assessments_provider.dart';
import '../widgets/create_course_task_sheet.dart';

class CourseTaskDetailScreen extends ConsumerStatefulWidget {
  final InstructorAssessmentItem item;
  final String courseId;

  const CourseTaskDetailScreen({
    super.key,
    required this.item,
    required this.courseId,
  });

  @override
  ConsumerState<CourseTaskDetailScreen> createState() =>
      _CourseTaskDetailScreenState();
}

class _CourseTaskDetailScreenState extends ConsumerState<CourseTaskDetailScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late String _status;

  @override
  void initState() {
    super.initState();
    _status = widget.item.status;
    _tabController = TabController(
      length: widget.item.isExamOrQuiz ? 2 : 1,
      vsync: this,
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _updateStatus(String newStatus) async {
    try {
      await ref
          .read(instructorAssessmentsRepositoryProvider)
          .updateStatus(widget.item.id, newStatus);
      setState(() => _status = newStatus);
      ref.invalidate(courseAssessmentsProvider(widget.courseId));
      ref.invalidate(instructorAllAssessmentsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Status updated to $newStatus')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppColors.error, content: Text('Error: $e')),
        );
      }
    }
  }

  Future<void> _addQuestion(int nextOrder) async {
    final q = await showAddInstructorQuestionDialog(
      context,
      orderIndex: nextOrder,
    );
    if (q == null) return;
    try {
      await ref
          .read(instructorAssessmentsRepositoryProvider)
          .addQuestion(widget.item.id, q, nextOrder);
      ref.invalidate(assessmentQuestionsProvider(widget.item.id));
      ref.invalidate(courseAssessmentsProvider(widget.courseId));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppColors.forest,
            content: Text('Question added successfully'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppColors.error, content: Text('Error: $e')),
        );
      }
    }
  }

  Future<void> _gradeSubmission(InstructorSubmissionItem sub) async {
    final scoreCtrl = TextEditingController(
      text: sub.score > 0 ? sub.score.toStringAsFixed(0) : '',
    );
    final feedbackCtrl = TextEditingController(text: sub.feedback ?? '');
    final total = widget.item.totalMarks.toDouble();
    final pass = widget.item.passingMarks.toDouble();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Evaluate: ${sub.studentName}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sub.submissionText != null && sub.submissionText!.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: AppColors.warmCream,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  sub.submissionText!,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            TextField(
              controller: scoreCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Score (out of ${widget.item.totalMarks})',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: feedbackCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Instructor Feedback',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final score = double.tryParse(scoreCtrl.text.trim()) ?? 0.0;
              await ref
                  .read(instructorAssessmentsRepositoryProvider)
                  .gradeSubmission(
                    submissionId: sub.id,
                    score: score.clamp(0.0, total),
                    totalMarks: total,
                    passed: score >= pass,
                    existingSubmissionText: sub.submissionText,
                    feedback: feedbackCtrl.text,
                  );
              if (ctx.mounted) Navigator.of(ctx).pop(true);
            },
            style: FilledButton.styleFrom(backgroundColor: AppColors.primaryNavy),
            child: const Text('Save Grade'),
          ),
        ],
      ),
    );

    if (saved == true) {
      ref.invalidate(assessmentSubmissionsProvider(widget.item.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;

    return Scaffold(
      backgroundColor: AppColors.warmOffWhite,
      appBar: AppBar(
        title: Text(item.title),
        actions: [
          PopupMenuButton<String>(
            initialValue: _status,
            onSelected: _updateStatus,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'active', child: Text('Active')),
              PopupMenuItem(value: 'scheduled', child: Text('Scheduled')),
              PopupMenuItem(value: 'draft', child: Text('Draft')),
              PopupMenuItem(value: 'completed', child: Text('Completed')),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Chip(
                label: Text(
                  _status.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryNavy,
                  ),
                ),
                backgroundColor: AppColors.forestSoft,
              ),
            ),
          ),
        ],
        bottom: item.isExamOrQuiz
            ? TabBar(
                controller: _tabController,
                labelColor: AppColors.primaryNavy,
                indicatorColor: AppColors.accentTerracotta,
                tabs: const [
                  Tab(text: 'Questions'),
                  Tab(text: 'Student Attempts'),
                ],
              )
            : null,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.forestSoft,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          item.typeLabel.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primaryNavy,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          item.assignedCourses
                              .map((c) => c.title)
                              .join(', '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (item.description.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      item.description,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        'Total: ${item.totalMarks} pts',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'Pass: ${item.passingMarks} pts',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (item.isExamOrQuiz)
                        Text(
                          'Duration: ${item.durationMinutes} mins',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      if (item.scheduledAt != null)
                        Text(
                          DateFormat('dd MMM yyyy • h:mm a')
                              .format(item.scheduledAt!),
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: item.isExamOrQuiz
                ? TabBarView(
                    controller: _tabController,
                    children: [
                      _buildQuestionsTab(),
                      _buildSubmissionsTab(),
                    ],
                  )
                : _buildSubmissionsTab(),
          ),
        ],
      ),
    );
  }

  Widget _buildQuestionsTab() {
    final questionsAsync = ref.watch(assessmentQuestionsProvider(widget.item.id));
    return questionsAsync.when(
      loading: () => const LoadingView(message: 'Loading questions...'),
      error: (e, _) => Center(child: Text('Error loading questions: $e')),
      data: (questions) {
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Questions (${questions.length})',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryNavy,
                  ),
                ),
                FilledButton.icon(
                  onPressed: () => _addQuestion(questions.length + 1),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add Question'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryNavy,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (questions.isEmpty)
              EmptyStateView(
                icon: Icons.quiz_outlined,
                title: 'No Questions Yet',
                message:
                    'Add MCQ or True/False questions so enrolled students can take this ${widget.item.typeLabel.toLowerCase()}.',
                buttonLabel: 'Add First Question',
                onButtonPressed: () => _addQuestion(1),
              )
            else
              ...questions.map(
                (q) => AppCard(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Q${q.orderIndex}.',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryNavy,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              q.questionText,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                          Text(
                            '${q.marks} pts',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.forest,
                            ),
                          ),
                        ],
                      ),
                      if (q.options.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        ...q.options.map(
                          (o) => Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                Icon(
                                  o.isCorrect
                                      ? Icons.check_circle_rounded
                                      : Icons.circle_outlined,
                                  size: 15,
                                  color: o.isCorrect
                                      ? AppColors.forest
                                      : AppColors.textMuted,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    o.text,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: o.isCorrect
                                          ? FontWeight.w700
                                          : FontWeight.normal,
                                      color: o.isCorrect
                                          ? AppColors.forest
                                          : AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildSubmissionsTab() {
    final subsAsync =
        ref.watch(assessmentSubmissionsProvider(widget.item.id));
    return subsAsync.when(
      loading: () => const LoadingView(message: 'Loading submissions...'),
      error: (e, _) => Center(child: Text('Error loading submissions: $e')),
      data: (subs) {
        if (subs.isEmpty) {
          return const EmptyStateView(
            icon: Icons.inbox_outlined,
            title: 'No Student Submissions Yet',
            message:
                'Student submissions and exam attempts for this course item will appear here.',
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: subs.length,
          itemBuilder: (ctx, idx) {
            final s = subs[idx];
            return AppCard(
              margin: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.studentName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Score: ${s.score.toStringAsFixed(0)}/${s.totalMarks.toStringAsFixed(0)} (${s.percentage.toStringAsFixed(0)}%) • ${s.passed ? "PASSED" : "PENDING/REVIEW"}',
                          style: TextStyle(
                            fontSize: 12,
                            color: s.passed
                                ? AppColors.forest
                                : AppColors.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.item.isAssignmentType)
                    FilledButton.tonal(
                      onPressed: () => _gradeSubmission(s),
                      child: Text(s.isGraded ? 'Update Grade' : 'Grade'),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
