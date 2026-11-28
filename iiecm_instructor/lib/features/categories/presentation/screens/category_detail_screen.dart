import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/loading_view.dart';
import '../../../../core/widgets/empty_state_view.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../domain/models/assigned_category.dart';
import '../../../curriculum/presentation/providers/curriculum_provider.dart';
import '../../../curriculum/presentation/screens/course_detail_screen.dart';
import '../../../curriculum/presentation/widgets/add_course_dialog.dart';

class CategoryDetailScreen extends ConsumerWidget {
  final AssignedCategory category;

  const CategoryDetailScreen({super.key, required this.category});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coursesAsync = ref.watch(categoryCoursesProvider(category.id));
    final authState = ref.watch(authNotifierProvider);
    final instructor = authState.asData?.value;
    final bool canManage =
        instructor != null && instructor.assignedCategoryIds.contains(category.id);

    return Scaffold(
      backgroundColor: AppColors.warmOffWhite,
      appBar: AppBar(
        title: Text(category.name),
        actions: [
          if (canManage)
            IconButton(
              icon: const Icon(Icons.add, color: AppColors.primaryNavy),
              tooltip: 'Add Course',
              onPressed: () async {
                final added = await showDialog<bool>(
                  context: context,
                  builder: (_) => AddCourseDialog(category: category),
                );
                if (added == true) {
                  ref.invalidate(categoryCoursesProvider(category.id));
                }
              },
            )
          else
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.warningSoft,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppColors.warning),
              ),
              child: const Text(
                'VIEW ONLY',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: AppColors.warning,
                ),
              ),
            ),
        ],
      ),
      body: coursesAsync.when(
        loading: () => const LoadingView(message: 'Loading courses in category...'),
        error: (err, _) => Center(child: Text('Error loading courses: $err')),
        data: (courses) {
          if (courses.isEmpty) {
            return EmptyStateView(
              icon: Icons.menu_book_rounded,
              title: canManage ? 'No Courses in this Category' : 'No Accessible Courses',
              message: canManage
                  ? 'There are no courses currently registered in ${category.name}. '
                      'Tap below to add a new course module and curriculum.'
                  : 'You are not assigned to teach courses in ${category.name}. '
                      'Please contact an administrator if you require assignment.',
              buttonLabel: canManage ? 'Add First Course' : null,
              onButtonPressed: canManage
                  ? () async {
                      final added = await showDialog<bool>(
                        context: context,
                        builder: (_) => AddCourseDialog(category: category),
                      );
                      if (added == true) {
                        ref.invalidate(categoryCoursesProvider(category.id));
                      }
                    }
                  : null,
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(categoryCoursesProvider(category.id));
            },
            child: ListView.builder(
              padding: const EdgeInsets.all(20),
              itemCount: courses.length,
              itemBuilder: (context, index) {
                final course = courses[index];
                return AppCard(
                  margin: const EdgeInsets.only(bottom: 14),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CourseDetailScreen(course: course),
                      ),
                    );
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              course.title,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primaryNavy,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppColors.forestSoft,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              course.status.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: AppColors.forest,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        course.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const Divider(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '${course.moduleCount} Modules | ${course.durationWeeks} Weeks',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const Row(
                            children: [
                              Text(
                                'Manage Curriculum',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.accentTerracotta,
                                ),
                              ),
                              SizedBox(width: 4),
                              Icon(Icons.arrow_forward, size: 14, color: AppColors.accentTerracotta),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final added = await showDialog<bool>(
            context: context,
            builder: (_) => AddCourseDialog(category: category),
          );
          if (added == true) {
            ref.invalidate(categoryCoursesProvider(category.id));
          }
        },
        backgroundColor: AppColors.primaryNavy,
        foregroundColor: AppColors.white,
        icon: const Icon(Icons.add),
        label: const Text('Add Course'),
      ),
    );
  }
}
