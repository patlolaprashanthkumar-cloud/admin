import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/loading_view.dart';
import '../../../../core/widgets/empty_state_view.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../domain/models/curriculum_models.dart';
import '../providers/curriculum_provider.dart';
import '../widgets/add_module_dialog.dart';
import '../widgets/upload_lesson_dialog.dart';

class CourseDetailScreen extends ConsumerWidget {
  final CourseModel course;

  const CourseDetailScreen({super.key, required this.course});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final modulesAsync = ref.watch(courseModulesProvider(course.id));
    final authState = ref.watch(authNotifierProvider);
    final instructor = authState.asData?.value;
    final bool canEdit = instructor != null &&
        course.categoryId != null &&
        instructor.assignedCategoryIds.contains(course.categoryId);

    return Scaffold(
      backgroundColor: AppColors.warmOffWhite,
      appBar: AppBar(
        title: Text(course.title),
        actions: [
          if (canEdit)
            IconButton(
              icon: const Icon(Icons.add, color: AppColors.primaryNavy),
              tooltip: 'Add Module',
              onPressed: () async {
                final added = await showDialog<bool>(
                  context: context,
                  builder: (_) => AddModuleDialog(
                    courseId: course.id,
                    currentModuleCount: modulesAsync.value?.length ?? 0,
                  ),
                );
                if (added == true) {
                  ref.invalidate(courseModulesProvider(course.id));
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
      body: modulesAsync.when(
        loading: () => const LoadingView(message: 'Loading course modules & curriculum...'),
        error: (err, _) => Center(child: Text('Error loading modules: $err')),
        data: (modules) {
          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(courseModulesProvider(course.id));
            },
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                // Course Header Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppColors.primaryNavy.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              course.categoryName.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primaryNavy,
                              ),
                            ),
                          ),
                          Text(
                            '${course.durationWeeks} Weeks | ${course.format.toUpperCase()}',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        course.title,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.primaryNavy),
                      ),
                      if (course.description.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          course.description,
                          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                        ),
                      ],
                      if (!canEdit) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.warningSoft,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.warning.withValues(alpha: 0.4)),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.lock_outline, size: 16, color: AppColors.warning),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'View-Only Mode: You are not assigned to this course or category. '
                                  'Curriculum modifications are restricted to assigned instructors.',
                                  style: TextStyle(fontSize: 11, color: AppColors.primaryNavy, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Modules Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Curriculum Modules (${modules.length})',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.primaryNavy),
                    ),
                    if (canEdit)
                      TextButton.icon(
                        onPressed: () async {
                          final added = await showDialog<bool>(
                            context: context,
                            builder: (_) => AddModuleDialog(
                              courseId: course.id,
                              currentModuleCount: modules.length,
                            ),
                          );
                          if (added == true) {
                            ref.invalidate(courseModulesProvider(course.id));
                          }
                        },
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Add Module'),
                      ),
                  ],
                ),
                const SizedBox(height: 10),

                if (modules.isEmpty)
                  EmptyStateView(
                    icon: Icons.view_module_rounded,
                    title: 'No Modules in this Course',
                    message: canEdit
                        ? 'Add modules to structure curriculum topics and upload recorded classes.'
                        : 'No curriculum modules are currently uploaded for this course.',
                    buttonLabel: canEdit ? 'Add First Module' : null,
                    onButtonPressed: canEdit
                        ? () async {
                            final added = await showDialog<bool>(
                              context: context,
                              builder: (_) => AddModuleDialog(
                                courseId: course.id,
                                currentModuleCount: 0,
                              ),
                            );
                            if (added == true) {
                              ref.invalidate(courseModulesProvider(course.id));
                            }
                          }
                        : null,
                  )
                else
                  ...modules.map((module) => _buildModuleCard(context, ref, module, canEdit: canEdit)),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildModuleCard(BuildContext context, WidgetRef ref, CourseModuleModel module, {required bool canEdit}) {
    final lessonsAsync = ref.watch(moduleLessonsProvider(module.id));

    return AppCard(
      margin: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  module.title,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.primaryNavy),
                ),
              ),
              if (canEdit)
                OutlinedButton.icon(
                  onPressed: () async {
                    final added = await showDialog<bool>(
                      context: context,
                      builder: (_) => UploadLessonDialog(
                        moduleId: module.id,
                        currentLessonCount: lessonsAsync.value?.length ?? 0,
                      ),
                    );
                    if (added == true) {
                      ref.invalidate(moduleLessonsProvider(module.id));
                    }
                  },
                  icon: const Icon(Icons.upload_file, size: 14),
                  label: const Text('Upload Class', style: TextStyle(fontSize: 11)),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                ),
            ],
          ),
          if (module.description != null && module.description!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(module.description!, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          ],
          const Divider(height: 20),

          // Lessons list
          lessonsAsync.when(
            loading: () => const Padding(padding: EdgeInsets.all(8), child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
            error: (err, _) => Text('Error: $err'),
            data: (lessons) {
              if (lessons.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline, size: 14, color: AppColors.textMuted),
                      const SizedBox(width: 6),
                      Text(
                        canEdit
                            ? 'No classes uploaded yet. Tap Upload Class to attach recordings.'
                            : 'No classes uploaded yet in this module.',
                        style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                      ),
                    ],
                  ),
                );
              }

              return Column(
                children: lessons.map((lesson) {
                  final isRecorded = lesson.isRecordedClass;

                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isRecorded ? AppColors.forestSoft.withValues(alpha: 0.5) : AppColors.warmCream.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isRecorded ? AppColors.forest.withValues(alpha: 0.2) : AppColors.border,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          isRecorded ? Icons.ondemand_video_rounded : Icons.description_outlined,
                          color: isRecorded ? AppColors.forest : AppColors.primaryNavy,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                lesson.title,
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.primaryNavy),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${lesson.durationMinutes} mins | ${isRecorded ? "Recorded Class Video" : lesson.type.toUpperCase()}',
                                style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        if (isRecorded)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppColors.forestSoft,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.lock_rounded, size: 11, color: AppColors.forest),
                                SizedBox(width: 4),
                                Text(
                                  'PERMANENT RECORD',
                                  style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: AppColors.forest),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}
