import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/empty_state_view.dart';
import '../../../../core/widgets/loading_view.dart';
import '../../../assessments/domain/models/instructor_assessment_models.dart';
import '../../../assessments/presentation/providers/instructor_assessments_provider.dart';
import '../../../assessments/presentation/screens/course_task_detail_screen.dart';
import '../../../assessments/presentation/widgets/create_course_task_sheet.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../live_classes/domain/models/course_recorded_video.dart';
import '../../../live_classes/presentation/providers/live_class_provider.dart';
import '../../../live_classes/presentation/widgets/upload_recording_dialog.dart';
import '../../domain/models/curriculum_models.dart';
import '../providers/curriculum_provider.dart';
import '../widgets/add_lesson_sheet.dart';
import '../widgets/add_module_dialog.dart';

/// Institutional Course Curriculum & Module Management Screen for Faculty
///
/// Instructors can view course modules, structured syllabus items,
/// and add new curriculum lessons/learning assets matching the Admin design.
/// In accordance with institutional policy: Instructors can ADD items, but CANNOT DELETE items or modules.
class CourseDetailScreen extends ConsumerStatefulWidget {
  final CourseModel course;

  const CourseDetailScreen({super.key, required this.course});

  @override
  ConsumerState<CourseDetailScreen> createState() => _CourseDetailScreenState();
}

class _CourseDetailScreenState extends ConsumerState<CourseDetailScreen> {
  Color _getTypeColor(String type) {
    switch (type.toLowerCase()) {
      case 'video':
        return AppColors.primaryNavy;
      case 'pdf':
        return const Color(0xFFDC2626);
      case 'image':
        return const Color(0xFF7C3AED);
      case 'file':
      case 'document':
      case 'attachment':
        return const Color(0xFF0284C7);
      case 'reading':
        return const Color(0xFFD97706);
      case 'quiz':
        return const Color(0xFF0D9488);
      case 'assignment':
        return AppColors.accentTerracotta;
      default:
        return AppColors.primaryNavy;
    }
  }

  IconData _getTypeIcon(CourseLessonModel lesson) {
    if (lesson.isVideo) return Icons.play_circle_fill_rounded;
    if (lesson.isPdf) return Icons.picture_as_pdf_rounded;
    if (lesson.isImage) return Icons.image_rounded;
    if (lesson.isFile) return Icons.insert_drive_file_rounded;
    if (lesson.isReading) return Icons.menu_book_rounded;
    if (lesson.isQuiz) return Icons.quiz_outlined;
    if (lesson.isAssignment) return Icons.assignment_outlined;
    return Icons.attachment_rounded;
  }

  void _showImagePreviewDialog(CourseLessonModel lesson) {
    if (lesson.contentUrl == null || lesson.contentUrl!.isEmpty) return;

    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 720),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.border,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF7C3AED).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.image_rounded,
                        color: Color(0xFF7C3AED),
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        lesson.cleanDisplayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                          color: isDark ? Colors.white : AppColors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => Navigator.of(ctx).pop(),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: isDark ? AppColors.darkBorder : AppColors.borderSubtle,
              ),

              // Image Viewer with Zoom & Pan
              Flexible(
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(16),
                  ),
                  child: InteractiveViewer(
                    panEnabled: true,
                    minScale: 0.8,
                    maxScale: 4.0,
                    child: Image.network(
                      lesson.contentUrl!,
                      fit: BoxFit.contain,
                      loadingBuilder: (ctx, child, progress) {
                        if (progress == null) return child;
                        return Container(
                          height: 300,
                          color: isDark
                              ? AppColors.darkBackground
                              : Colors.grey.shade100,
                          child: const Center(
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF7C3AED),
                            ),
                          ),
                        );
                      },
                      errorBuilder: (_, _, _) => Container(
                        height: 240,
                        padding: const EdgeInsets.all(24),
                        child: const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.broken_image_rounded,
                                size: 40,
                                color: Colors.grey,
                              ),
                              SizedBox(height: 8),
                              Text(
                                'Unable to render image from provided URL',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // Footer URL with Copy Link
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        lesson.cleanFileName ?? lesson.contentUrl!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark
                              ? AppColors.darkTextSecondary
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        side: BorderSide(
                          color: isDark
                              ? AppColors.darkBorder
                              : AppColors.border,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: lesson.contentUrl!),
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Image link copied to clipboard'),
                            duration: Duration(seconds: 1),
                          ),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 14),
                      label: const Text(
                        'Copy Link',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showContentDetailsDialog(CourseLessonModel lesson) {
    final typeColor = _getTypeColor(lesson.type);
    final hasUrl =
        lesson.contentUrl != null && lesson.contentUrl!.trim().isNotEmpty;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final isDark = Theme.of(context).brightness == Brightness.dark;

        return Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.white,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(20),
            ),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.border,
            ),
          ),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkBorder
                        : AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: typeColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: typeColor.withValues(alpha: 0.2),
                      ),
                    ),
                    child: Icon(
                      _getTypeIcon(lesson),
                      color: typeColor,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          lesson.cleanDisplayTitle,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: isDark
                                ? Colors.white
                                : AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: typeColor.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                lesson.typeDisplayLabel.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: typeColor,
                                ),
                              ),
                            ),
                            if (lesson.durationMinutes > 0) ...[
                              const SizedBox(width: 8),
                              Icon(
                                Icons.timer_outlined,
                                size: 12,
                                color: isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.textSecondary,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                '${lesson.durationMinutes} mins',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isDark
                                      ? AppColors.darkTextSecondary
                                      : AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Divider(
                height: 1,
                color: isDark ? AppColors.darkBorder : AppColors.borderSubtle,
              ),
              const SizedBox(height: 16),

              if (hasUrl) ...[
                Text(
                  'Content / Storage Link',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkBackground
                        : AppColors.warmCreamLight,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.border,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.link_rounded,
                        size: 16,
                        color: isDark
                            ? AppColors.terracottaLight
                            : AppColors.primaryNavy,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          lesson.contentUrl!,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark
                                ? AppColors.darkTextPrimary
                                : AppColors.textPrimary,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        tooltip: 'Copy link',
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(text: lesson.contentUrl!),
                          );
                          Navigator.of(ctx).pop();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Content link copied to clipboard'),
                              duration: Duration(seconds: 1),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ] else ...[
                Text(
                  'No direct URL or file attached to this curriculum item.',
                  style: TextStyle(
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.textSecondary,
                  ),
                ),
              ],

              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        side: BorderSide(
                          color: isDark
                              ? AppColors.darkBorder
                              : AppColors.border,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Close'),
                    ),
                  ),
                  if (hasUrl) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: typeColor,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(text: lesson.contentUrl!),
                          );
                          Navigator.of(ctx).pop();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Link copied to clipboard'),
                              duration: Duration(seconds: 1),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text(
                          'Copy Link',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSmallCountPill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  Widget _buildLessonLeading(CourseLessonModel lesson, bool isDark) {
    final typeColor = _getTypeColor(lesson.type);

    if (lesson.isVideo && lesson.videoThumbnailUrl != null) {
      return Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: isDark
              ? AppColors.darkBackground
              : Colors.grey.shade200,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.border,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.network(
                lesson.videoThumbnailUrl!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  color: AppColors.primaryNavy.withValues(alpha: 0.15),
                  child: Icon(
                    Icons.play_circle_outline,
                    color: typeColor,
                    size: 24,
                  ),
                ),
              ),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.5),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 14,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (lesson.isImage &&
        lesson.contentUrl != null &&
        lesson.contentUrl!.isNotEmpty) {
      return Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: isDark
              ? AppColors.darkBackground
              : Colors.grey.shade200,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.border,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.network(
                lesson.contentUrl!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  color: const Color(0xFF7C3AED).withValues(alpha: 0.15),
                  child: const Icon(
                    Icons.image_outlined,
                    color: Color(0xFF7C3AED),
                    size: 24,
                  ),
                ),
              ),
              Positioned(
                bottom: 2,
                right: 2,
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Icon(
                    Icons.zoom_in_rounded,
                    color: Colors.white,
                    size: 11,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: typeColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: typeColor.withValues(alpha: 0.2)),
      ),
      child: Icon(_getTypeIcon(lesson), color: typeColor, size: 22),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final modulesAsync = ref.watch(courseModulesProvider(widget.course.id));
    final authState = ref.watch(authNotifierProvider);
    final instructor = authState.asData?.value;
    final bool canEdit = instructor != null &&
        widget.course.categoryId != null &&
        instructor.assignedCategoryIds.contains(widget.course.categoryId);

    return Scaffold(
      backgroundColor: isDark
          ? AppColors.darkBackground
          : AppColors.warmOffWhite,
      appBar: AppBar(
        title: Text(widget.course.title),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh Curriculum',
            onPressed: () {
              ref.invalidate(courseModulesProvider(widget.course.id));
            },
          ),
          if (canEdit)
            IconButton(
              icon: const Icon(Icons.create_new_folder_rounded, color: AppColors.primaryNavy),
              tooltip: 'Add Module',
              onPressed: () async {
                final added = await showDialog<bool>(
                  context: context,
                  builder: (_) => AddModuleDialog(
                    courseId: widget.course.id,
                    currentModuleCount: modulesAsync.value?.length ?? 0,
                  ),
                );
                if (added == true) {
                  ref.invalidate(courseModulesProvider(widget.course.id));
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
        loading: () => const LoadingView(
          message: 'Loading course modules & curriculum...',
        ),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Error loading modules: $err'),
          ),
        ),
        data: (modules) {
          return RefreshIndicator(
            color: AppColors.primaryNavy,
            onRefresh: () async {
              ref.invalidate(courseModulesProvider(widget.course.id));
              ref.invalidate(courseAssessmentsProvider(widget.course.id));
              ref.invalidate(courseRecordedVideosProvider(widget.course.id));
            },
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                // Course Header Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: isDark ? AppColors.darkSurface : AppColors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isDark ? AppColors.darkBorder : AppColors.border,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.primaryNavy.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                widget.course.categoryName.toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.primaryNavy,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${widget.course.durationWeeks} Weeks | ${widget.course.format.toUpperCase()}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? AppColors.darkTextSecondary
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        widget.course.title,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: isDark
                              ? Colors.white
                              : AppColors.primaryNavy,
                        ),
                      ),
                      if (widget.course.description.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          widget.course.description,
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark
                                ? AppColors.darkTextSecondary
                                : AppColors.textSecondary,
                          ),
                        ),
                      ],
                      if (!canEdit) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.warningSoft,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: AppColors.warning.withValues(alpha: 0.4),
                            ),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.lock_outline,
                                size: 16,
                                color: AppColors.warning,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'View-Only Mode: You are not assigned to this course or category. '
                                  'Curriculum modifications are restricted to assigned instructors.',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: AppColors.primaryNavy,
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
                const SizedBox(height: 20),

                // Modules Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Curriculum Modules (${modules.length})',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: isDark
                              ? Colors.white
                              : AppColors.primaryNavy,
                        ),
                      ),
                    ),
                    if (canEdit)
                      TextButton.icon(
                        onPressed: () async {
                          final added = await showDialog<bool>(
                            context: context,
                            builder: (_) => AddModuleDialog(
                              courseId: widget.course.id,
                              currentModuleCount: modules.length,
                            ),
                          );
                          if (added == true) {
                            ref.invalidate(
                              courseModulesProvider(widget.course.id),
                            );
                          }
                        },
                        icon: const Icon(Icons.create_new_folder_rounded, size: 16),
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
                        ? 'Add modules to structure curriculum topics and attach learning assets.'
                        : 'No curriculum modules are currently uploaded for this course.',
                    buttonLabel: canEdit ? 'Add First Module' : null,
                    onButtonPressed: canEdit
                        ? () async {
                            final added = await showDialog<bool>(
                              context: context,
                              builder: (_) => AddModuleDialog(
                                courseId: widget.course.id,
                                currentModuleCount: 0,
                              ),
                            );
                            if (added == true) {
                              ref.invalidate(
                                courseModulesProvider(widget.course.id),
                              );
                            }
                          }
                        : null,
                  )
                else
                  ...modules.map(
                    (module) => _buildModuleCard(
                      context,
                      ref,
                      module,
                      canEdit: canEdit,
                      isDark: isDark,
                    ),
                  ),
                const SizedBox(height: 20),
                _buildRecordedVideosSection(
                  context,
                  ref,
                  canEdit: canEdit,
                  isDark: isDark,
                ),
                const SizedBox(height: 20),
                _buildCourseTasksSection(
                  context,
                  ref,
                  canEdit: canEdit,
                  isDark: isDark,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildRecordedVideosSection(
    BuildContext context,
    WidgetRef ref, {
    required bool canEdit,
    required bool isDark,
  }) {
    final videosAsync = ref.watch(courseRecordedVideosProvider(widget.course.id));
    final videos = videosAsync.value ?? const <CourseRecordedVideo>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Recorded Videos (${videos.length})',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : AppColors.primaryNavy,
                ),
              ),
            ),
            if (canEdit)
              TextButton.icon(
                onPressed: () async {
                  await showDialog<bool>(
                    context: context,
                    builder: (_) =>
                        UploadRecordingDialog(preselectedCourse: widget.course),
                  );
                },
                icon: const Icon(Icons.video_call_rounded, size: 17),
                label: const Text('Upload Video'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        videosAsync.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => Text(
            'Unable to load recorded videos: $e',
            style: const TextStyle(fontSize: 12, color: AppColors.error),
          ),
          data: (items) {
            if (items.isEmpty) {
              return AppCard(
                color: isDark ? AppColors.darkSurface : AppColors.white,
                child: Row(
                  children: [
                    const Icon(
                      Icons.ondemand_video_rounded,
                      color: AppColors.textMuted,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        canEdit
                            ? 'No recorded videos uploaded for this course yet. Tap "Upload Video" to publish one for enrolled students.'
                            : 'No recorded videos uploaded for this course yet.',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? AppColors.darkTextSecondary
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }

            return Column(
              children: items.map((video) {
                return AppCard(
                  margin: const EdgeInsets.only(bottom: 10),
                  color: isDark ? AppColors.darkSurface : AppColors.white,
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.forestSoft,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.play_circle_fill_rounded,
                          size: 20,
                          color: AppColors.primaryNavy,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              video.title,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? Colors.white
                                    : AppColors.primaryNavy,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${video.durationMinutes > 0 ? "${video.durationMinutes} mins • " : ""}Uploaded by ${video.uploaderName}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copy Video URL',
                        icon: const Icon(Icons.copy_rounded, size: 17),
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(text: video.videoUrl),
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Video URL copied to clipboard'),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }

  Widget _buildCourseTasksSection(
    BuildContext context,
    WidgetRef ref, {
    required bool canEdit,
    required bool isDark,
  }) {
    final tasksAsync = ref.watch(courseAssessmentsProvider(widget.course.id));
    final tasks = tasksAsync.value ?? const <InstructorAssessmentItem>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Assignments & Assessments (${tasks.length})',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : AppColors.primaryNavy,
                ),
              ),
            ),
            if (canEdit)
              TextButton.icon(
                onPressed: () async {
                  await CreateCourseTaskSheet.show(
                    context,
                    preselectedCourse: widget.course,
                  );
                },
                icon: const Icon(Icons.add_circle_outline_rounded, size: 16),
                label: const Text('Add Task'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        tasksAsync.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => Text(
            'Unable to load course assessments: $e',
            style: const TextStyle(fontSize: 12, color: AppColors.error),
          ),
          data: (items) {
            if (items.isEmpty) {
              return AppCard(
                color: isDark ? AppColors.darkSurface : AppColors.white,
                child: Row(
                  children: [
                    const Icon(
                      Icons.assignment_outlined,
                      color: AppColors.textMuted,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        canEdit
                            ? 'No assignments or assessments linked to this course yet. Tap "Add Task" to publish one for Admin and enrolled students.'
                            : 'No assignments or assessments are linked to this course yet.',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? AppColors.darkTextSecondary
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }

            return Column(
              children: items.map((item) {
                return AppCard(
                  margin: const EdgeInsets.only(bottom: 10),
                  color: isDark ? AppColors.darkSurface : AppColors.white,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => CourseTaskDetailScreen(
                          item: item,
                          courseId: widget.course.id,
                        ),
                      ),
                    );
                  },
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: item.isAssignmentType
                              ? AppColors.accentTerracotta
                                  .withValues(alpha: 0.14)
                              : AppColors.forestSoft,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          item.isAssignmentType
                              ? Icons.assignment_rounded
                              : Icons.quiz_rounded,
                          size: 18,
                          color: item.isAssignmentType
                              ? AppColors.accentTerracotta
                              : AppColors.primaryNavy,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? Colors.white
                                    : AppColors.primaryNavy,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${item.typeLabel} • ${item.status.toUpperCase()} • ${item.totalMarks} marks',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: AppColors.textMuted,
                      ),
                    ],
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }

  Widget _buildModuleCard(
    BuildContext context,
    WidgetRef ref,
    CourseModuleModel module, {
    required bool canEdit,
    required bool isDark,
  }) {
    final lessonsAsync = ref.watch(moduleLessonsProvider(module.id));

    return AppCard(
      margin: const EdgeInsets.only(bottom: 16),
      color: isDark ? AppColors.darkSurface : AppColors.white,
      border: Border.all(
        color: isDark ? AppColors.darkBorder : AppColors.border,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Module Header Row with "Add Item" button (NO DELETE)
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3.5,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.darkSurfaceElevated
                      : AppColors.forestSoft,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: AppColors.primaryNavy.withValues(alpha: 0.18),
                  ),
                ),
                child: Text(
                  'MODULE ${module.orderIndex}',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryNavy,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  module.title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : AppColors.primaryNavy,
                  ),
                ),
              ),
              if (canEdit)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.primaryNavy,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                  ),
                  onPressed: () async {
                    final currentCount = lessonsAsync.value?.length ?? 0;
                    final added = await AddLessonSheet.show(
                      context,
                      moduleId: module.id,
                      nextOrderIndex: currentCount + 1,
                    );
                    if (added == true) {
                      ref.invalidate(moduleLessonsProvider(module.id));
                    }
                  },
                  icon: const Icon(
                    Icons.add_circle_outline_rounded,
                    size: 15,
                  ),
                  label: const Text(
                    'Add Item',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),

          if (module.description != null &&
              module.description!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              module.description!,
              style: TextStyle(
                fontSize: 12,
                color: isDark
                    ? AppColors.darkTextSecondary
                    : AppColors.textSecondary,
              ),
            ),
          ],

          const SizedBox(height: 10),

          // Summary Metrics Row
          lessonsAsync.maybeWhen(
            data: (lessons) {
              final totalDuration = lessons.fold<int>(
                0,
                (sum, l) => sum + l.durationMinutes,
              );
              final videoCount = lessons.where((l) => l.isVideo).length;
              final pdfCount = lessons.where((l) => l.isPdf).length;
              final imageCount = lessons.where((l) => l.isImage).length;
              final fileCount = lessons.where((l) => l.isFile).length;

              return Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${lessons.length} Items • $totalDuration Mins',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isDark
                          ? AppColors.darkTextSecondary
                          : AppColors.textSecondary,
                    ),
                  ),
                  if (videoCount > 0)
                    _buildSmallCountPill(
                      '$videoCount Videos',
                      AppColors.primaryNavy,
                    ),
                  if (pdfCount > 0)
                    _buildSmallCountPill(
                      '$pdfCount PDFs',
                      const Color(0xFFDC2626),
                    ),
                  if (imageCount > 0)
                    _buildSmallCountPill(
                      '$imageCount Images',
                      const Color(0xFF7C3AED),
                    ),
                  if (fileCount > 0)
                    _buildSmallCountPill(
                      '$fileCount Files',
                      const Color(0xFF0284C7),
                    ),
                ],
              );
            },
            orElse: () => const SizedBox.shrink(),
          ),

          const SizedBox(height: 8),
          Divider(
            height: 1,
            color: isDark ? AppColors.darkBorder : AppColors.borderSubtle,
          ),
          const SizedBox(height: 10),

          // Lessons list (View & Add only - STRICTLY NO DELETION)
          lessonsAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(12),
              child: Center(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.primaryNavy,
                ),
              ),
            ),
            error: (err, _) => Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                'Error: $err',
                style: const TextStyle(fontSize: 12, color: AppColors.error),
              ),
            ),
            data: (lessons) {
              if (lessons.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 14,
                            color: isDark
                                ? AppColors.darkTextSecondary
                                : AppColors.textMuted,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            canEdit
                                ? 'No items in this module yet.'
                                : 'No items uploaded in this module.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: isDark
                                  ? AppColors.darkTextSecondary
                                  : AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                      if (canEdit)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.primaryNavy,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                          ),
                          onPressed: () async {
                            final added = await AddLessonSheet.show(
                              context,
                              moduleId: module.id,
                              nextOrderIndex: 1,
                            );
                            if (added == true) {
                              ref.invalidate(
                                moduleLessonsProvider(module.id),
                              );
                            }
                          },
                          icon: const Icon(
                            Icons.add_circle_outline_rounded,
                            size: 14,
                          ),
                          label: const Text(
                            'Add Item',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              }

              return ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: lessons.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, lIdx) {
                  final lesson = lessons[lIdx];
                  final typeColor = _getTypeColor(lesson.type);

                  return Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        if (lesson.isImage) {
                          _showImagePreviewDialog(lesson);
                        } else {
                          _showContentDetailsDialog(lesson);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppColors.darkSurfaceElevated
                              : AppColors.warmCreamLight,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isDark
                                ? AppColors.darkBorder
                                : AppColors.border,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            // Dynamic Thumbnail or Graphic
                            _buildLessonLeading(lesson, isDark),

                            const SizedBox(width: 12),

                            // Title & Metadata
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    lesson.cleanDisplayTitle,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: isDark
                                          ? Colors.white
                                          : AppColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: typeColor.withValues(
                                            alpha: 0.12,
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          lesson.typeDisplayLabel.toUpperCase(),
                                          style: TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w800,
                                            color: typeColor,
                                          ),
                                        ),
                                      ),
                                      if (lesson.durationMinutes > 0) ...[
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.timer_outlined,
                                              size: 11,
                                              color: isDark
                                                  ? AppColors.darkTextSecondary
                                                  : AppColors.textSecondary,
                                            ),
                                            const SizedBox(width: 2),
                                            Text(
                                              '${lesson.durationMinutes}m',
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                color: isDark
                                                    ? AppColors.darkTextSecondary
                                                    : AppColors.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                      if (lesson.contentUrl != null &&
                                          lesson.contentUrl!.isNotEmpty) ...[
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              lesson.isImage
                                                  ? Icons.zoom_in_rounded
                                                  : Icons.link_rounded,
                                              size: 11,
                                              color: typeColor,
                                            ),
                                            const SizedBox(width: 2),
                                            ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                maxWidth: 140,
                                              ),
                                              child: Text(
                                                lesson.isImage
                                                    ? 'Preview'
                                                    : (lesson.cleanFileName ??
                                                        'Link'),
                                                maxLines: 1,
                                                overflow:
                                                    TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: typeColor,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                      if (lesson.isRecordedClass) ...[
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.forestSoft,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.lock_rounded,
                                                size: 9,
                                                color: AppColors.forest,
                                              ),
                                              SizedBox(width: 3),
                                              Text(
                                                'RECORDED',
                                                style: TextStyle(
                                                  fontSize: 8.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: AppColors.forest,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),

                            // Trailing Action Menu (View & Copy only - STRICTLY NO DELETION)
                            PopupMenuButton<String>(
                              icon: Icon(
                                Icons.more_vert_rounded,
                                size: 16,
                                color: isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.textSecondary,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              onSelected: (val) {
                                if (val == 'view') {
                                  if (lesson.isImage) {
                                    _showImagePreviewDialog(lesson);
                                  } else {
                                    _showContentDetailsDialog(lesson);
                                  }
                                } else if (val == 'copy_link') {
                                  if (lesson.contentUrl != null) {
                                    Clipboard.setData(
                                      ClipboardData(text: lesson.contentUrl!),
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content:
                                            Text('Link copied to clipboard'),
                                        duration: Duration(seconds: 1),
                                      ),
                                    );
                                  }
                                }
                              },
                              itemBuilder: (ctx) => [
                                PopupMenuItem(
                                  value: 'view',
                                  child: Row(
                                    children: [
                                      Icon(
                                        lesson.isImage
                                            ? Icons.zoom_in_rounded
                                            : Icons.visibility_outlined,
                                        size: 16,
                                        color: typeColor,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        lesson.isImage
                                            ? 'View Full Image'
                                            : 'View Content',
                                      ),
                                    ],
                                  ),
                                ),
                                if (lesson.contentUrl != null &&
                                    lesson.contentUrl!.isNotEmpty)
                                  const PopupMenuItem(
                                    value: 'copy_link',
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.copy_rounded,
                                          size: 16,
                                        ),
                                        SizedBox(width: 8),
                                        Text('Copy Link'),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}
