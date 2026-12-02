import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../features/courses/domain/models/course_lesson.dart';
import '../../features/courses/presentation/widgets/lesson_viewer_dialog.dart';

/// Displays an attached PDF, document, or media resource on Assignments & Assessments,
/// reusing [LessonViewerDialog] for in-app viewing and URL copying.
class TaskAttachmentBanner extends StatelessWidget {
  final String attachmentUrl;
  final String? attachmentName;
  final String contextLabel;

  const TaskAttachmentBanner({
    super.key,
    required this.attachmentUrl,
    this.attachmentName,
    this.contextLabel = 'Reference Attachment',
  });

  String _inferLessonType(String raw) {
    final lower = raw.toLowerCase();
    if (lower.endsWith('.pdf') || lower.contains('.pdf?')) return 'pdf';
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp')) {
      return 'image';
    }
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.mp3') ||
        lower.endsWith('.m4a')) {
      return 'video';
    }
    return 'file';
  }

  String _resolvedTitle() {
    if (attachmentName != null && attachmentName!.trim().isNotEmpty) {
      return attachmentName!.trim();
    }
    try {
      final uri = Uri.parse(attachmentUrl.trim());
      if (uri.pathSegments.isNotEmpty) {
        return Uri.decodeComponent(uri.pathSegments.last);
      }
    } catch (_) {}
    return 'Attached Reference File';
  }

  IconData _iconForType(String type) {
    switch (type) {
      case 'pdf':
        return Icons.picture_as_pdf_rounded;
      case 'image':
        return Icons.image_rounded;
      case 'video':
        return Icons.play_circle_fill_rounded;
      default:
        return Icons.attach_file_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cleanUrl = attachmentUrl.trim();
    if (cleanUrl.isEmpty) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final inferredType = _inferLessonType('$attachmentName $cleanUrl');
    final displayTitle = _resolvedTitle();

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceElevated : AppColors.forestSoft,
        borderRadius: BorderRadius.circular(AppConstants.radiusMd),
        border: Border.all(
          color: AppColors.primaryNavy.withValues(alpha: 0.2),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppColors.primaryNavy,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              _iconForType(inferredType),
              size: 18,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  contextLabel,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy File Link',
            icon: const Icon(Icons.copy_rounded, size: 17),
            color: isDark ? Colors.white : AppColors.primaryNavy,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: cleanUrl));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Attachment URL copied to clipboard'),
                ),
              );
            },
          ),
          FilledButton(
            onPressed: () {
              LessonViewerDialog.show(
                context,
                lesson: CourseLesson(
                  id: 'att_${cleanUrl.hashCode}',
                  moduleId: '',
                  title: displayTitle,
                  type: inferredType,
                  contentUrl: cleanUrl,
                  createdAt: DateTime.now(),
                ),
                moduleTitle: contextLabel,
              );
            },
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primaryNavy,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Open',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
