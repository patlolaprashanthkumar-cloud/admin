import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/responsive_layout.dart';
import '../../../assessments/presentation/providers/assessment_provider.dart';
import '../../../assessments/presentation/widgets/create_assessment_sheet.dart';
import '../../../assignments/presentation/providers/assignment_provider.dart';
import '../../../assignments/presentation/widgets/create_assignment_sheet.dart';
import '../../domain/models/course_lesson.dart';
import '../../domain/models/course_module.dart';
import '../providers/courses_provider.dart';
import '../widgets/add_lesson_sheet.dart';
import '../widgets/add_module_sheet.dart';

/// Institutional Course Curriculum & Syllabus Management Screen
///
/// Features executive syllabus hierarchy, structured modular cards,
/// multi-format lesson rows (Video, PDF, Clinical Images, Attachments),
/// and streamlined curriculum creation sheets matching the IIECM Modern Academic design.
class CourseCurriculumScreen extends ConsumerStatefulWidget {
  final String courseId;

  const CourseCurriculumScreen({super.key, required this.courseId});

  @override
  ConsumerState<CourseCurriculumScreen> createState() =>
      _CourseCurriculumScreenState();
}

class _CourseCurriculumScreenState
    extends ConsumerState<CourseCurriculumScreen> {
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
        return AppColors.accentOrange;
      default:
        return AppColors.primaryNavy;
    }
  }

  IconData _getTypeIcon(CourseLesson lesson) {
    if (lesson.isVideo) return Icons.play_circle_fill_rounded;
    if (lesson.isPdf) return Icons.picture_as_pdf_rounded;
    if (lesson.isImage) return Icons.image_rounded;
    if (lesson.isFile) return Icons.insert_drive_file_rounded;
    if (lesson.isReading) return Icons.menu_book_rounded;
    if (lesson.isQuiz) return Icons.quiz_outlined;
    if (lesson.isAssignment) return Icons.assignment_outlined;
    return Icons.attachment_rounded;
  }

  void _showImagePreviewDialog(CourseLesson lesson) {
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
            color: isDark ? AppColors.darkSurface : AppColors.cardWhite,
            borderRadius: BorderRadius.circular(AppConstants.radiusMedium),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.borderNeutral,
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
                    bottom: Radius.circular(AppConstants.radiusMedium),
                  ),
                  child: InteractiveViewer(
                    panEnabled: true,
                    minScale: 0.8,
                    maxScale: 4.0,
                    child: Image.network(
                      lesson.contentUrl!,
                      fit: BoxFit.contain,
                      loadingBuilder: (c, child, progress) {
                        if (progress == null) return child;
                        return const Center(
                          child: Padding(
                            padding: EdgeInsets.all(40),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.primaryNavy,
                            ),
                          ),
                        );
                      },
                      errorBuilder: (_, _, _) => Padding(
                        padding: const EdgeInsets.all(32),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.broken_image_rounded,
                                size: 36,
                                color: isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.textMuted,
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Failed to load image preview. Check network or image URL.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // Action Toolbar
              Padding(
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
                              : AppColors.borderNeutral,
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

  void _showContentDetailsDialog(CourseLesson lesson) {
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
            color: isDark ? AppColors.darkSurface : AppColors.cardWhite,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppConstants.radiusLarge),
            ),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.borderNeutral,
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
                        : AppColors.dividerColor,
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
                        : AppColors.surfaceWarmWhite,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.borderNeutral,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.link_rounded,
                        size: 16,
                        color: isDark
                            ? AppColors.accentOrangeLight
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
                              : AppColors.borderNeutral,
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
                          'Copy URL',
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

  void _confirmDeleteModule(CourseModule module) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.cardWhite,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Module?',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: isDark ? Colors.white : AppColors.textPrimary,
          ),
        ),
        content: Text(
          'Are you sure you want to delete "${module.title}" and all its content items?',
          style: TextStyle(
            fontSize: 13,
            color: isDark
                ? AppColors.darkTextSecondary
                : AppColors.textSecondary,
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              side: BorderSide(
                color: isDark ? AppColors.darkBorder : AppColors.borderNeutral,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final repo = ref.read(courseRepositoryProvider);
              await repo.deleteModule(module.id);
              ref.invalidate(courseModulesProvider(widget.courseId));
            },
            child: const Text(
              'Delete',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteLesson(CourseLesson lesson) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.cardWhite,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Item?',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: isDark ? Colors.white : AppColors.textPrimary,
          ),
        ),
        content: Text(
          'Are you sure you want to delete "${lesson.title}"?',
          style: TextStyle(
            fontSize: 13,
            color: isDark
                ? AppColors.darkTextSecondary
                : AppColors.textSecondary,
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              side: BorderSide(
                color: isDark ? AppColors.darkBorder : AppColors.borderNeutral,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final repo = ref.read(courseRepositoryProvider);
              await repo.deleteLesson(lesson.id);
              ref.invalidate(courseModulesProvider(widget.courseId));
            },
            child: const Text(
              'Delete',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLessonLeading(CourseLesson lesson, bool isDark) {
    final typeColor = _getTypeColor(lesson.type);

    // 1. YouTube Video Thumbnail
    if (lesson.isVideo && lesson.videoThumbnailUrl != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 82,
          height: 52,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.network(
                lesson.videoThumbnailUrl!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  color: typeColor.withValues(alpha: 0.1),
                  child: Icon(Icons.play_circle_outline, color: typeColor),
                ),
              ),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 2. Clinical Image Thumbnail
    if (lesson.isImage &&
        lesson.contentUrl != null &&
        lesson.contentUrl!.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 82,
          height: 52,
          child: Image.network(
            lesson.contentUrl!,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Container(
              color: typeColor.withValues(alpha: 0.12),
              child: Icon(
                Icons.broken_image_rounded,
                color: typeColor,
                size: 22,
              ),
            ),
          ),
        ),
      );
    }

    // 3. PDF Document Card
    if (lesson.isPdf) {
      return Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: const Color(0xFFDC2626).withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: const Color(0xFFDC2626).withValues(alpha: 0.28),
          ),
        ),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.picture_as_pdf_rounded,
              color: Color(0xFFDC2626),
              size: 20,
            ),
            SizedBox(height: 2),
            Text(
              'PDF',
              style: TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w900,
                color: Color(0xFFDC2626),
                letterSpacing: 0.5,
              ),
            ),
          ],
        ),
      );
    }

    // 4. File Attachment Card
    if (lesson.isFile) {
      final ext = lesson.fileExtension?.toUpperCase() ?? 'FILE';
      return Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: const Color(0xFF0284C7).withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: const Color(0xFF0284C7).withValues(alpha: 0.28),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.insert_drive_file_rounded,
              color: Color(0xFF0284C7),
              size: 20,
            ),
            const SizedBox(height: 2),
            Text(
              ext.length > 4 ? ext.substring(0, 4) : ext,
              style: const TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w900,
                color: Color(0xFF0284C7),
              ),
            ),
          ],
        ),
      );
    }

    // 5. Default Type Icon Card
    return Container(
      width: 50,
      height: 50,
      decoration: BoxDecoration(
        color: typeColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: typeColor.withValues(alpha: 0.2)),
      ),
      child: Icon(_getTypeIcon(lesson), color: typeColor, size: 22),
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final courseAsync = ref.watch(courseDetailProvider(widget.courseId));
    final modulesAsync = ref.watch(courseModulesProvider(widget.courseId));

    return Scaffold(
      backgroundColor: isDark
          ? AppColors.darkBackground
          : AppColors.backgroundWarmOffWhite,
      appBar: AppBar(
        backgroundColor: isDark
            ? AppColors.darkSurface
            : AppColors.backgroundWarmOffWhite,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.darkSurfaceContainerLow
                    : AppColors.forestSoft,
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppColors.primaryNavy.withValues(alpha: 0.15),
                  width: 1.2,
                ),
              ),
              child: const Center(
                child: Icon(
                  Icons.layers_rounded,
                  color: AppColors.primaryNavy,
                  size: 20,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          'Course Curriculum & Content',
                          style: TextStyle(
                            color: isDark
                                ? Colors.white
                                : AppColors.textPrimary,
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      modulesAsync.maybeWhen(
                        data: (modules) => modules.isNotEmpty
                            ? Container(
                                margin: const EdgeInsets.only(left: 8),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryNavy.withValues(
                                    alpha: isDark ? 0.3 : 0.08,
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '${modules.length} Modules',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: isDark
                                        ? AppColors.accentOrangeLight
                                        : AppColors.primaryNavy,
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(),
                        orElse: () => const SizedBox.shrink(),
                      ),
                    ],
                  ),
                  Text(
                    'Syllabus Structure · Learning Assets',
                    style: TextStyle(
                      color: isDark
                          ? AppColors.darkTextSecondary
                          : AppColors.textSecondary,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh',
            color: isDark ? AppColors.darkTextPrimary : AppColors.textPrimary,
            onPressed: () =>
                ref.invalidate(courseModulesProvider(widget.courseId)),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.primaryNavy,
        foregroundColor: Colors.white,
        elevation: 3,
        icon: const Icon(Icons.create_new_folder_rounded, size: 20),
        label: const Text(
          'Add Module',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        onPressed: () {
          modulesAsync.whenData((modules) {
            AddModuleSheet.show(
              context,
              courseId: widget.courseId,
              nextOrderIndex: modules.length + 1,
            ).then((added) {
              if (added == true) {
                ref.invalidate(courseModulesProvider(widget.courseId));
              }
            });
          });
        },
      ),
      body: SafeArea(
        child: ResponsiveLayout(
          child: RefreshIndicator(
            color: AppColors.primaryNavy,
            onRefresh: () async {
              ref.invalidate(courseModulesProvider(widget.courseId));
              ref.invalidate(courseLinkedTasksProvider(widget.courseId));
              ref.invalidate(courseRecordedVideosProvider(widget.courseId));
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              children: [
                // Course Header Card
                courseAsync.when(
                  loading: () => const SizedBox.shrink(),
                  error: (_, _) => const SizedBox.shrink(),
                  data: (course) {
                    if (course == null) return const SizedBox.shrink();

                    final totalItems = modulesAsync.maybeWhen(
                      data: (mods) =>
                          mods.fold<int>(0, (sum, m) => sum + m.lessons.length),
                      orElse: () => 0,
                    );
                    final totalMins = modulesAsync.maybeWhen(
                      data: (mods) => mods.fold<int>(
                        0,
                        (sum, m) => sum + m.totalDurationMinutes,
                      ),
                      orElse: () => 0,
                    );

                    return AppCard(
                      margin: const EdgeInsets.only(bottom: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? AppColors.darkSurfaceContainerLow
                                            : AppColors.forestSoft,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: AppColors.primaryNavy
                                              .withValues(alpha: 0.15),
                                        ),
                                      ),
                                      child: Text(
                                        course.categoryName,
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.primaryNavy,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? AppColors.darkBackground
                                            : AppColors.warmCreamLight,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: isDark
                                              ? AppColors.darkBorder
                                              : AppColors.borderNeutral,
                                        ),
                                      ),
                                      child: Text(
                                        '${course.durationWeeks} WEEKS',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: isDark
                                              ? AppColors.darkTextSecondary
                                              : AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? AppColors.darkBackground
                                            : AppColors.warmCreamLight,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: isDark
                                              ? AppColors.darkBorder
                                              : AppColors.borderNeutral,
                                        ),
                                      ),
                                      child: Text(
                                        course.format.toUpperCase(),
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: isDark
                                              ? AppColors.accentOrangeLight
                                              : AppColors.accentOrange,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            course.title,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                              color: isDark
                                  ? AppColors.darkTextPrimary
                                  : AppColors.textPrimary,
                            ),
                          ),
                          if (course.instructorName != null) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(3.5),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? AppColors.darkSurfaceContainerLow
                                        : AppColors.forestSoft,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.person_outline_rounded,
                                    size: 13,
                                    color: AppColors.primaryNavy,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Lead Faculty: ${course.instructorName}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: isDark
                                        ? AppColors.darkTextSecondary
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 12),
                          Divider(
                            height: 1,
                            color: isDark
                                ? AppColors.darkBorder
                                : AppColors.borderSubtle,
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              _buildMetricChip(
                                icon: Icons.folder_open_rounded,
                                label: modulesAsync.maybeWhen(
                                  data: (m) => '${m.length} Modules',
                                  orElse: () => '0 Modules',
                                ),
                                isDark: isDark,
                              ),
                              const SizedBox(width: 8),
                              _buildMetricChip(
                                icon: Icons.checklist_rounded,
                                label: '$totalItems Items',
                                isDark: isDark,
                              ),
                              const SizedBox(width: 8),
                              _buildMetricChip(
                                icon: Icons.schedule_rounded,
                                label: '$totalMins Mins',
                                isDark: isDark,
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),

                // Modules Accordion List
                modulesAsync.when(
                  loading: () => const Center(
                    child: Padding(
                      padding: EdgeInsets.all(40),
                      child: CircularProgressIndicator(
                        color: AppColors.primaryNavy,
                      ),
                    ),
                  ),
                  error: (err, _) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Error loading curriculum: $err'),
                    ),
                  ),
                  data: (modules) {
                    if (modules.isEmpty) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 48,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppColors.darkSurface
                              : AppColors.cardWhite,
                          borderRadius: BorderRadius.circular(
                            AppConstants.radiusMedium,
                          ),
                          border: Border.all(
                            color: isDark
                                ? AppColors.darkBorder
                                : AppColors.borderNeutral,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Column(
                          children: [
                            Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: isDark
                                    ? AppColors.darkSurfaceContainerLow
                                    : AppColors.forestSoft,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: AppColors.primaryNavy.withValues(
                                    alpha: 0.15,
                                  ),
                                ),
                              ),
                              child: const Icon(
                                Icons.folder_open_rounded,
                                size: 30,
                                color: AppColors.primaryNavy,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Curriculum is empty',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                fontSize: 16,
                                color: isDark
                                    ? AppColors.darkTextPrimary
                                    : AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Tap "Add Module" to begin creating modules and attaching videos, PDFs, images, and learning materials.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppColors.textSecondary,
                                height: 1.4,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 18),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primaryNavy,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () {
                                AddModuleSheet.show(
                                  context,
                                  courseId: widget.courseId,
                                  nextOrderIndex: 1,
                                ).then((added) {
                                  if (added == true) {
                                    ref.invalidate(
                                      courseModulesProvider(widget.courseId),
                                    );
                                  }
                                });
                              },
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text(
                                'Add Module',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                      );
                    }

                    return ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: modules.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 16),
                      itemBuilder: (context, index) {
                        final mod = modules[index];

                        return AppCard(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Module Header
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? AppColors.darkSurfaceContainerLow
                                          : AppColors.forestSoft,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: AppColors.primaryNavy.withValues(
                                          alpha: 0.18,
                                        ),
                                      ),
                                    ),
                                    child: Text(
                                      'MODULE ${mod.orderIndex}',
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
                                      mod.title,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14.5,
                                        color: isDark
                                            ? Colors.white
                                            : AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  PopupMenuButton<String>(
                                    icon: Icon(
                                      Icons.more_vert_rounded,
                                      size: 18,
                                      color: isDark
                                          ? AppColors.darkTextSecondary
                                          : AppColors.textSecondary,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    onSelected: (val) {
                                      if (val == 'edit') {
                                        AddModuleSheet.show(
                                          context,
                                          courseId: widget.courseId,
                                          existingModule: mod,
                                        ).then(
                                          (_) => ref.invalidate(
                                            courseModulesProvider(
                                              widget.courseId,
                                            ),
                                          ),
                                        );
                                      } else if (val == 'delete') {
                                        _confirmDeleteModule(mod);
                                      } else if (val == 'add_lesson') {
                                        AddLessonSheet.show(
                                          context,
                                          moduleId: mod.id,
                                          nextOrderIndex:
                                              mod.lessons.length + 1,
                                        ).then(
                                          (_) => ref.invalidate(
                                            courseModulesProvider(
                                              widget.courseId,
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                    itemBuilder: (ctx) => [
                                      const PopupMenuItem(
                                        value: 'add_lesson',
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.add_circle_outline_rounded,
                                              size: 18,
                                              color: AppColors.primaryNavy,
                                            ),
                                            SizedBox(width: 8),
                                            Text(
                                              'Add Curriculum Item',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const PopupMenuItem(
                                        value: 'edit',
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.edit_outlined,
                                              size: 18,
                                              color: AppColors.textSecondary,
                                            ),
                                            SizedBox(width: 8),
                                            Text('Edit Module'),
                                          ],
                                        ),
                                      ),
                                      const PopupMenuItem(
                                        value: 'delete',
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.delete_outline_rounded,
                                              size: 18,
                                              color: AppColors.error,
                                            ),
                                            SizedBox(width: 8),
                                            Text(
                                              'Delete Module',
                                              style: TextStyle(
                                                color: AppColors.error,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),

                              if (mod.description != null &&
                                  mod.description!.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  mod.description!,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.4,
                                    color: isDark
                                        ? AppColors.darkTextSecondary
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ],

                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          '${mod.lessons.length} Items • ${mod.totalDurationMinutes} Mins',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: isDark
                                                ? AppColors.darkTextSecondary
                                                : AppColors.textSecondary,
                                          ),
                                        ),
                                        if (mod.videoCount > 0)
                                          _buildSmallCountPill(
                                            '${mod.videoCount} Videos',
                                            AppColors.primaryNavy,
                                          ),
                                        if (mod.pdfCount > 0)
                                          _buildSmallCountPill(
                                            '${mod.pdfCount} PDFs',
                                            const Color(0xFFDC2626),
                                          ),
                                        if (mod.imageCount > 0)
                                          _buildSmallCountPill(
                                            '${mod.imageCount} Images',
                                            const Color(0xFF7C3AED),
                                          ),
                                        if (mod.fileCount > 0)
                                          _buildSmallCountPill(
                                            '${mod.fileCount} Files',
                                            const Color(0xFF0284C7),
                                          ),
                                      ],
                                    ),
                                  ),
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      foregroundColor: AppColors.primaryNavy,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                    ),
                                    onPressed: () {
                                      AddLessonSheet.show(
                                        context,
                                        moduleId: mod.id,
                                        nextOrderIndex: mod.lessons.length + 1,
                                      ).then(
                                        (_) => ref.invalidate(
                                          courseModulesProvider(
                                            widget.courseId,
                                          ),
                                        ),
                                      );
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

                              const SizedBox(height: 10),
                              Divider(
                                height: 1,
                                color: isDark
                                    ? AppColors.darkBorder
                                    : AppColors.borderSubtle,
                              ),
                              const SizedBox(height: 12),

                              // Lessons / Activities List
                              if (mod.lessons.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  child: Center(
                                    child: Text(
                                      'No items in this module yet.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontStyle: FontStyle.italic,
                                        color: isDark
                                            ? AppColors.darkTextSecondary
                                            : AppColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                )
                              else
                                ListView.separated(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: mod.lessons.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(height: 8),
                                  itemBuilder: (context, lIdx) {
                                    final lesson = mod.lessons[lIdx];
                                    final typeColor = _getTypeColor(
                                      lesson.type,
                                    );

                                    return Material(
                                      color: Colors.transparent,
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(
                                          AppConstants.radiusMedium,
                                        ),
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
                                                ? AppColors
                                                      .darkSurfaceContainerLow
                                                : AppColors.surfaceWarmWhite,
                                            borderRadius: BorderRadius.circular(
                                              AppConstants.radiusMedium,
                                            ),
                                            border: Border.all(
                                              color: isDark
                                                  ? AppColors.darkBorder
                                                  : AppColors.borderNeutral,
                                            ),
                                          ),
                                          child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.center,
                                            children: [
                                              // Dynamic Thumbnail or Graphic
                                              _buildLessonLeading(
                                                lesson,
                                                isDark,
                                              ),

                                              const SizedBox(width: 12),

                                              // Title & Metadata
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      lesson.cleanDisplayTitle,
                                                      style: TextStyle(
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: isDark
                                                            ? Colors.white
                                                            : AppColors
                                                                  .textPrimary,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 4),
                                                    Wrap(
                                                      spacing: 6,
                                                      runSpacing: 4,
                                                      crossAxisAlignment:
                                                          WrapCrossAlignment
                                                              .center,
                                                      children: [
                                                        Container(
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 6,
                                                                vertical: 2,
                                                              ),
                                                          decoration: BoxDecoration(
                                                            color: typeColor
                                                                .withValues(
                                                                  alpha: 0.12,
                                                                ),
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  4,
                                                                ),
                                                          ),
                                                          child: Text(
                                                            lesson
                                                                .typeDisplayLabel
                                                                .toUpperCase(),
                                                            style: TextStyle(
                                                              fontSize: 9,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w800,
                                                              color: typeColor,
                                                            ),
                                                          ),
                                                        ),
                                                        if (lesson
                                                                .durationMinutes >
                                                            0) ...[
                                                          Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              Icon(
                                                                Icons
                                                                    .timer_outlined,
                                                                size: 11,
                                                                color: isDark
                                                                    ? AppColors
                                                                          .darkTextSecondary
                                                                    : AppColors
                                                                          .textSecondary,
                                                              ),
                                                              const SizedBox(
                                                                width: 2,
                                                              ),
                                                              Text(
                                                                '${lesson.durationMinutes}m',
                                                                style: TextStyle(
                                                                  fontSize:
                                                                      10.5,
                                                                  color: isDark
                                                                      ? AppColors
                                                                            .darkTextSecondary
                                                                      : AppColors
                                                                            .textSecondary,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ],
                                                        if (lesson.contentUrl !=
                                                                null &&
                                                            lesson
                                                                .contentUrl!
                                                                .isNotEmpty) ...[
                                                          Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              Icon(
                                                                lesson.isImage
                                                                    ? Icons
                                                                          .zoom_in_rounded
                                                                    : Icons
                                                                          .link_rounded,
                                                                size: 11,
                                                                color:
                                                                    typeColor,
                                                              ),
                                                              const SizedBox(
                                                                width: 2,
                                                              ),
                                                              Text(
                                                                lesson.isImage
                                                                    ? 'Preview'
                                                                    : (lesson.cleanFileName ??
                                                                          'Link'),
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style: TextStyle(
                                                                  fontSize:
                                                                      10.5,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                  color:
                                                                      typeColor,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ],
                                                      ],
                                                    ),
                                                  ],
                                                ),
                                              ),

                                              PopupMenuButton<String>(
                                                icon: Icon(
                                                  Icons.more_vert_rounded,
                                                  size: 16,
                                                  color: isDark
                                                      ? AppColors
                                                            .darkTextSecondary
                                                      : AppColors.textSecondary,
                                                ),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                ),
                                                onSelected: (val) {
                                                  if (val == 'view') {
                                                    if (lesson.isImage) {
                                                      _showImagePreviewDialog(
                                                        lesson,
                                                      );
                                                    } else {
                                                      _showContentDetailsDialog(
                                                        lesson,
                                                      );
                                                    }
                                                  } else if (val ==
                                                      'copy_link') {
                                                    if (lesson.contentUrl !=
                                                        null) {
                                                      Clipboard.setData(
                                                        ClipboardData(
                                                          text: lesson
                                                              .contentUrl!,
                                                        ),
                                                      );
                                                      ScaffoldMessenger.of(
                                                        context,
                                                      ).showSnackBar(
                                                        const SnackBar(
                                                          content: Text(
                                                            'Link copied to clipboard',
                                                          ),
                                                          duration: Duration(
                                                            seconds: 1,
                                                          ),
                                                        ),
                                                      );
                                                    }
                                                  } else if (val == 'edit') {
                                                    AddLessonSheet.show(
                                                      context,
                                                      moduleId: mod.id,
                                                      existingLesson: lesson,
                                                    ).then(
                                                      (_) => ref.invalidate(
                                                        courseModulesProvider(
                                                          widget.courseId,
                                                        ),
                                                      ),
                                                    );
                                                  } else if (val == 'delete') {
                                                    _confirmDeleteLesson(
                                                      lesson,
                                                    );
                                                  }
                                                },
                                                itemBuilder: (ctx) => [
                                                  if (lesson.contentUrl !=
                                                          null &&
                                                      lesson
                                                          .contentUrl!
                                                          .isNotEmpty) ...[
                                                    PopupMenuItem(
                                                      value: 'view',
                                                      child: Row(
                                                        children: [
                                                          Icon(
                                                            lesson.isImage
                                                                ? Icons
                                                                      .zoom_in_rounded
                                                                : Icons
                                                                      .visibility_outlined,
                                                            size: 16,
                                                            color: typeColor,
                                                          ),
                                                          const SizedBox(
                                                            width: 8,
                                                          ),
                                                          Text(
                                                            lesson.isImage
                                                                ? 'View Full Image'
                                                                : 'View Content',
                                                          ),
                                                        ],
                                                      ),
                                                    ),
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
                                                  const PopupMenuItem(
                                                    value: 'edit',
                                                    child: Row(
                                                      children: [
                                                        Icon(
                                                          Icons.edit_outlined,
                                                          size: 16,
                                                        ),
                                                        SizedBox(width: 8),
                                                        Text('Edit Item'),
                                                      ],
                                                    ),
                                                  ),
                                                  const PopupMenuItem(
                                                    value: 'delete',
                                                    child: Row(
                                                      children: [
                                                        Icon(
                                                          Icons
                                                              .delete_outline_rounded,
                                                          size: 16,
                                                          color:
                                                              AppColors.error,
                                                        ),
                                                        SizedBox(width: 8),
                                                        Text(
                                                          'Delete Item',
                                                          style: TextStyle(
                                                            color:
                                                                AppColors.error,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                          ),
                                                        ),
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
                                ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),

                const SizedBox(height: 24),

                // Course Recorded Videos Section
                _buildRecordedVideosSection(isDark, theme),

                const SizedBox(height: 24),

                // Course Assignments, Assessments & Exams Section
                _buildCourseTasksSection(isDark, theme),

                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRecordedVideosSection(bool isDark, ThemeData theme) {
    final videosAsync = ref.watch(
      courseRecordedVideosProvider(widget.courseId),
    );
    final count = videosAsync.value?.length ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Recorded Videos ($count)',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
            fontSize: 15.5,
            color: isDark ? Colors.white : AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 10),
        videosAsync.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => AppCard(
            child: Text(
              'Error loading recorded videos: $e',
              style: const TextStyle(fontSize: 12, color: AppColors.error),
            ),
          ),
          data: (videos) {
            if (videos.isEmpty) {
              return AppCard(
                child: Row(
                  children: [
                    const Icon(
                      Icons.ondemand_video_rounded,
                      color: AppColors.textMuted,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'No recorded videos uploaded for this course yet.',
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
              children: videos.map((video) {
                return AppCard(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: AppColors.forestSoft,
                          borderRadius: BorderRadius.circular(10),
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
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                                color: isDark
                                    ? Colors.white
                                    : AppColors.textPrimary,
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
                      IconButton(
                        tooltip: 'Delete Recorded Video',
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
                          color: AppColors.error,
                        ),
                        onPressed: () => _confirmDeleteRecordedVideo(video),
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

  void _confirmDeleteRecordedVideo(CourseRecordedVideoItem video) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.cardWhite,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Delete Recorded Video?',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Delete "${video.title}"? It will be permanently removed from this course across Admin, Instructor, and Student apps.',
          style: TextStyle(
            fontSize: 13,
            color: isDark
                ? AppColors.darkTextSecondary
                : AppColors.textSecondary,
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              try {
                await deleteCourseRecordedVideoRecord(
                  courseId: widget.courseId,
                  video: video,
                );
                ref.invalidate(courseRecordedVideosProvider(widget.courseId));
                ref.invalidate(courseModulesProvider(widget.courseId));
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Recorded video deleted successfully'),
                      backgroundColor: AppColors.primaryForest,
                    ),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Failed to delete recorded video: $e'),
                      backgroundColor: AppColors.error,
                    ),
                  );
                }
              }
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteCourseTask(CourseLinkedTask task) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.cardWhite,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete ${task.typeLabel}?',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Delete "${task.title}"? It will be removed from this course for instructors and students.',
          style: TextStyle(
            fontSize: 13,
            color: isDark
                ? AppColors.darkTextSecondary
                : AppColors.textSecondary,
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final ok = task.isAssignmentType
                  ? await ref
                        .read(assignmentNotifierProvider.notifier)
                        .deleteAssignment(task.id)
                  : await ref
                        .read(assessmentNotifierProvider.notifier)
                        .deleteAssessment(task.id);
              ref.invalidate(courseLinkedTasksProvider(widget.courseId));
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? '${task.typeLabel} deleted'
                          : 'Failed to delete ${task.typeLabel.toLowerCase()}',
                    ),
                    backgroundColor: ok
                        ? AppColors.primaryForest
                        : AppColors.error,
                  ),
                );
              }
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  Widget _buildCourseTasksSection(bool isDark, ThemeData theme) {
    final tasksAsync = ref.watch(courseLinkedTasksProvider(widget.courseId));
    final count = tasksAsync.value?.length ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              'Assignments & Assessments ($count)',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                fontSize: 15.5,
                color: isDark ? Colors.white : AppColors.textPrimary,
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton.icon(
                  onPressed: () async {
                    final added = await CreateAssignmentSheet.show(
                      context,
                      initialCourseId: widget.courseId,
                    );
                    if (added == true) {
                      ref.invalidate(
                        courseLinkedTasksProvider(widget.courseId),
                      );
                    }
                  },
                  icon: const Icon(Icons.assignment_add, size: 16),
                  label: const Text('Add Assignment'),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final added = await CreateAssessmentSheet.show(
                      context,
                      initialCourseId: widget.courseId,
                    );
                    if (added == true) {
                      ref.invalidate(
                        courseLinkedTasksProvider(widget.courseId),
                      );
                    }
                  },
                  icon: const Icon(Icons.quiz_outlined, size: 16),
                  label: const Text('Add Assessment'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        tasksAsync.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => AppCard(
            child: Text(
              'Error loading course tasks: $e',
              style: const TextStyle(fontSize: 12, color: AppColors.error),
            ),
          ),
          data: (tasks) {
            if (tasks.isEmpty) {
              return AppCard(
                child: Row(
                  children: [
                    const Icon(
                      Icons.assignment_outlined,
                      color: AppColors.textMuted,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'No assignments or assessments linked to this course yet. Items added by Instructors or Admins for this course appear here.',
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
              children: tasks.map((task) {
                return AppCard(
                  margin: const EdgeInsets.only(bottom: 10),
                  onTap: () {
                    if (task.isAssignmentType) {
                      context.push('/assignments/${task.id}');
                    } else {
                      context.push('/assessments/${task.id}/questions');
                    }
                  },
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: task.isAssignmentType
                              ? AppColors.accentOrange.withValues(alpha: 0.14)
                              : AppColors.forestSoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          task.isAssignmentType
                              ? Icons.assignment_rounded
                              : Icons.quiz_rounded,
                          size: 20,
                          color: task.isAssignmentType
                              ? AppColors.accentOrange
                              : AppColors.primaryNavy,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              task.title,
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                                color: isDark
                                    ? Colors.white
                                    : AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${task.typeLabel} • ${task.status.toUpperCase()} • ${task.totalMarks} pts • By ${task.createdBy}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              task.isAssignmentType
                                  ? '${task.submissionCount} submission(s)'
                                  : '${task.questionCount} questions • ${task.submissionCount} attempt(s)',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primaryNavy,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!task.isAssignmentType)
                        IconButton(
                          tooltip: 'Results & Analytics',
                          icon: const Icon(Icons.analytics_outlined, size: 19),
                          onPressed: () =>
                              context.push('/assessments/${task.id}/results'),
                        ),
                      IconButton(
                        tooltip: 'Delete ${task.typeLabel}',
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
                          color: AppColors.error,
                        ),
                        onPressed: () => _confirmDeleteCourseTask(task),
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

  Widget _buildMetricChip({
    required IconData icon,
    required String label,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.darkSurfaceContainerLow
            : AppColors.forestSoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: AppColors.primaryNavy.withValues(alpha: 0.12),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: AppColors.primaryNavy),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.primaryNavy,
            ),
          ),
        ],
      ),
    );
  }
}
