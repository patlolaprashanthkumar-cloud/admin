import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/loading_view.dart';
import '../../../assessments/presentation/providers/instructor_assessments_provider.dart';
import '../../../assessments/presentation/screens/instructor_assessments_hub_screen.dart';
import '../../../assessments/presentation/widgets/create_course_task_sheet.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../categories/presentation/providers/instructor_category_provider.dart';
import '../../../live_classes/presentation/providers/live_class_provider.dart';
import '../../../students/presentation/providers/instructor_students_provider.dart';
import '../../../categories/presentation/screens/category_detail_screen.dart';

class InstructorDashboardScreen extends ConsumerWidget {
  const InstructorDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authNotifierProvider);
    final instructor = authState.asData?.value;

    final categoriesAsync = ref.watch(assignedCategoriesProvider);
    final liveClassesAsync = ref.watch(instructorLiveClassesProvider);
    final studentsAsync = ref.watch(enrolledStudentsProvider);

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(assignedCategoriesProvider);
        ref.invalidate(instructorLiveClassesProvider);
        ref.invalidate(enrolledStudentsProvider);
        ref.invalidate(instructorAllAssessmentsProvider);
      },
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // 1. Welcome & Status Banner
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [AppColors.primaryNavy, AppColors.secondaryBlue],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primaryNavy.withValues(alpha: 0.2),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Welcome, Dr. ${instructor?.fullName ?? "Faculty"}',
                        style: const TextStyle(
                          color: AppColors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.accentTerracotta,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'FACULTY ACTIVE',
                        style: TextStyle(
                          color: AppColors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${instructor?.specialization ?? "Emergency Medicine"} | ${instructor?.qualifications ?? "MBBS, MD"}',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (instructor?.bio != null && instructor!.bio!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    instructor.bio!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.white.withValues(alpha: 0.8),
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),

          // 2. Metrics Grid
          Row(
            children: [
              Expanded(
                child: _buildMetricTile(
                  icon: Icons.category_rounded,
                  color: AppColors.primaryNavy,
                  label: 'Categories',
                  value: categoriesAsync.maybeWhen(
                    data: (cats) => cats.length.toString(),
                    orElse: () => '...',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildMetricTile(
                  icon: Icons.people_alt_rounded,
                  color: AppColors.forest,
                  label: 'Enrolled Students',
                  value: studentsAsync.maybeWhen(
                    data: (stus) => stus.length.toString(),
                    orElse: () => '...',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildMetricTile(
                  icon: Icons.video_camera_front_rounded,
                  color: AppColors.accentTerracotta,
                  label: 'Live Sessions',
                  value: liveClassesAsync.maybeWhen(
                    data: (classes) => classes.length.toString(),
                    orElse: () => '...',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildMetricTile(
                  icon: Icons.star_rounded,
                  color: AppColors.warning,
                  label: 'Faculty Rating',
                  value: instructor?.rating.toStringAsFixed(1) ?? '5.0',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Assignments, Assessments & Exams Hub Card
          AppCard(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const InstructorAssessmentsHubScreen(),
                ),
              );
            },
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.accentTerracotta.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.assignment_turned_in_rounded,
                    color: AppColors.accentTerracotta,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Assignments, Assessments & Exams',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14.5,
                          color: AppColors.primaryNavy,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        ref.watch(instructorAllAssessmentsProvider).maybeWhen(
                              data: (items) =>
                                  '${items.length} active/scheduled across your courses',
                              orElse: () =>
                                  'Create course tasks & exams for Admin & students',
                            ),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton.tonal(
                  onPressed: () {
                    CreateCourseTaskSheet.show(context);
                  },
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('+ Add', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // 3. Assigned Categories Section
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Assigned Course Categories',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primaryNavy,
                ),
              ),
              Text(
                'Admin Configured',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primaryNavy.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          categoriesAsync.when(
            loading: () => const LoadingView(message: 'Loading categories...'),
            error: (err, _) => Text('Error: $err'),
            data: (categories) {
              if (categories.isEmpty) {
                return AppCard(
                  child: const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No categories assigned yet. Contact administrator.'),
                    ),
                  ),
                );
              }

              return Column(
                children: categories.map((cat) {
                  return AppCard(
                    margin: const EdgeInsets.only(bottom: 10),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => CategoryDetailScreen(category: cat),
                        ),
                      );
                    },
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: AppColors.primaryNavy.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.school_rounded,
                            color: AppColors.primaryNavy,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                cat.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                  color: AppColors.primaryNavy,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${cat.courseCount} Courses | ${cat.studentCount} Students Enrolled',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 14,
                          color: AppColors.textMuted,
                        ),
                      ],
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 24),

          // 4. Institutional Notice on Curriculum Integrity
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.forestSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.forest.withValues(alpha: 0.2)),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield_outlined, color: AppColors.forest, size: 20),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Institutional Rule: Recorded live classes uploaded to modules are permanent institutional records. Instructors can upload recorded sessions anytime, but cannot edit or delete recorded files.',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.forest,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricTile({
    required IconData icon,
    required Color color,
    required String label,
    required String value,
  }) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(height: 12),
          Text(
            value,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: AppColors.primaryNavy,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
