import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/empty_state_view.dart';
import '../../../../core/widgets/loading_view.dart';
import '../../../curriculum/domain/models/curriculum_models.dart';
import '../../domain/models/instructor_assessment_models.dart';
import '../providers/instructor_assessments_provider.dart';
import '../widgets/create_course_task_sheet.dart';
import 'course_task_detail_screen.dart';

class InstructorAssessmentsHubScreen extends ConsumerStatefulWidget {
  const InstructorAssessmentsHubScreen({super.key});

  @override
  ConsumerState<InstructorAssessmentsHubScreen> createState() =>
      _InstructorAssessmentsHubScreenState();
}

class _InstructorAssessmentsHubScreenState
    extends ConsumerState<InstructorAssessmentsHubScreen> {
  String _selectedCourseId = 'all';
  String _typeFilter = 'all';

  @override
  Widget build(BuildContext context) {
    final coursesAsync = ref.watch(instructorAccessibleCoursesProvider);
    final itemsAsync = ref.watch(instructorAllAssessmentsProvider);

    final courses = coursesAsync.value ?? const <CourseModel>[];
    final selectedCourse = _selectedCourseId == 'all'
        ? null
        : courses.where((c) => c.id == _selectedCourseId).firstOrNull;

    return Scaffold(
      backgroundColor: AppColors.warmOffWhite,
      appBar: AppBar(
        title: const Text('Assignments & Assessments'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              ref.invalidate(instructorAccessibleCoursesProvider);
              ref.invalidate(instructorAllAssessmentsProvider);
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.primaryNavy,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Assignment / Assessment'),
        onPressed: () async {
          final added = await CreateCourseTaskSheet.show(
            context,
            preselectedCourse: selectedCourse,
          );
          if (added == true) {
            ref.invalidate(instructorAllAssessmentsProvider);
          }
        },
      ),
      body: Column(
        children: [
          // Course Selector & Type Filter Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _selectedCourseId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Filter by Course',
                    prefixIcon: Icon(Icons.menu_book_rounded),
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: 'all',
                      child: Text('All Assigned Courses'),
                    ),
                    ...courses.map(
                      (c) => DropdownMenuItem(
                        value: c.id,
                        child: Text(c.title, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ],
                  onChanged: (v) =>
                      setState(() => _selectedCourseId = v ?? 'all'),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _filterChip('all', 'All'),
                      const SizedBox(width: 8),
                      _filterChip('assignment', 'Assignments'),
                      const SizedBox(width: 8),
                      _filterChip('assessment', 'Assessments'),
                    ],
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: itemsAsync.when(
              loading: () =>
                  const LoadingView(message: 'Loading course assessments...'),
              error: (e, _) =>
                  Center(child: Text('Error loading assessments: $e')),
              data: (items) {
                final filtered = items.where((item) {
                  final matchesCourse = _selectedCourseId == 'all' ||
                      item.assignedCourses
                          .any((c) => c.id == _selectedCourseId);
                  if (!matchesCourse) return false;

                  switch (_typeFilter) {
                    case 'assignment':
                      return item.isAssignmentType;
                    case 'assessment':
                      return item.isExamOrQuiz;
                    default:
                      return true;
                  }
                }).toList();

                if (filtered.isEmpty) {
                  return EmptyStateView(
                    icon: Icons.assignment_outlined,
                    title: 'No Course Tasks Found',
                    message:
                        'Create assignments or assessments by selecting a course so Admin and enrolled students can access them.',
                    buttonLabel: 'Add Assignment / Assessment',
                    onButtonPressed: () async {
                      final added = await CreateCourseTaskSheet.show(
                        context,
                        preselectedCourse: selectedCourse,
                      );
                      if (added == true) {
                        ref.invalidate(instructorAllAssessmentsProvider);
                      }
                    },
                  );
                }

                return RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(instructorAllAssessmentsProvider);
                  },
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    itemCount: filtered.length,
                    itemBuilder: (ctx, idx) => _buildTaskCard(filtered[idx]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String value, String label) {
    final selected = _typeFilter == value;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => setState(() => _typeFilter = value),
      selectedColor: AppColors.primaryNavy,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: selected ? Colors.white : AppColors.textPrimary,
      ),
    );
  }

  Widget _buildTaskCard(InstructorAssessmentItem item) {
    final courseNames = item.assignedCourses.map((c) => c.title).join(', ');
    final firstCourseId =
        item.assignedCourses.isNotEmpty ? item.assignedCourses.first.id : '';

    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => CourseTaskDetailScreen(
              item: item,
              courseId: firstCourseId,
            ),
          ),
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: item.isAssignmentType
                      ? AppColors.accentTerracotta.withValues(alpha: 0.14)
                      : AppColors.forestSoft,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  item.typeLabel.toUpperCase(),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: item.isAssignmentType
                        ? AppColors.accentTerracotta
                        : AppColors.primaryNavy,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.warmCream,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  item.status.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '${item.totalMarks} marks',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryNavy,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            item.title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppColors.primaryNavy,
            ),
          ),
          if (courseNames.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Course: $courseNames',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              if (item.isExamOrQuiz) ...[
                Text(
                  '${item.questionCount} questions • ${item.durationMinutes} mins',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Text(
                '${item.submissionCount} ${item.isAssignmentType ? "submissions" : "attempts"}',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.forest,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (item.scheduledAt != null)
                Text(
                  DateFormat('dd MMM').format(item.scheduledAt!),
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textMuted,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
