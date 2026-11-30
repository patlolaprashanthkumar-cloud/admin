import 'dart:developer' as developer;
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/utils/youtube_helper.dart';
import '../../data/services/curriculum_storage_service.dart';
import '../../domain/models/curriculum_models.dart';
import '../providers/curriculum_provider.dart';

/// Modal bottom sheet for instructors to add curriculum lessons and learning assets
///
/// Implements the IIECM Modern Academic design language with structured sections,
/// device media selection, real-time media previews (YouTube, PDFs, Clinical Images, File Attachments),
/// streamlined input decoration, and full keyboard responsiveness.
class AddLessonSheet extends ConsumerStatefulWidget {
  final String moduleId;
  final int nextOrderIndex;

  const AddLessonSheet({
    super.key,
    required this.moduleId,
    this.nextOrderIndex = 1,
  });

  static Future<bool?> show(
    BuildContext context, {
    required String moduleId,
    int nextOrderIndex = 1,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => AddLessonSheet(
        moduleId: moduleId,
        nextOrderIndex: nextOrderIndex,
      ),
    );
  }

  @override
  ConsumerState<AddLessonSheet> createState() => _AddLessonSheetState();
}

class _AddLessonSheetState extends ConsumerState<AddLessonSheet> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _titleController;
  late TextEditingController _durationController;
  late TextEditingController _contentUrlController;
  late TextEditingController _orderController;

  late String _type; // 'video', 'pdf', 'image', 'file', 'reading', 'quiz', 'assignment'
  String? _previewThumbnailUrl;
  String? _previewVideoId;
  bool _isSubmitting = false;

  PlatformFile? _selectedFile;
  Uint8List? _selectedFileBytes;
  int _selectedFileSize = 0;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController();
    _durationController = TextEditingController(text: '15');
    _contentUrlController = TextEditingController();
    _orderController = TextEditingController(
      text: widget.nextOrderIndex.toString(),
    );
    _type = 'video';

    _contentUrlController.addListener(_onUrlChanged);
    _updatePreview();
  }

  @override
  void dispose() {
    _contentUrlController.removeListener(_onUrlChanged);
    _titleController.dispose();
    _durationController.dispose();
    _contentUrlController.dispose();
    _orderController.dispose();
    super.dispose();
  }

  void _onUrlChanged() {
    final url = _contentUrlController.text.trim();
    if (url.isNotEmpty) {
      _autoDetectType(url);
    }
    _updatePreview();
  }

  void _autoDetectType(String url) {
    final lower = url.toLowerCase();

    // YouTube URLs -> Video
    if (YouTubeHelper.isValidYouTubeUrl(url)) {
      if (_type != 'video') {
        setState(() => _type = 'video');
      }
      return;
    }

    // Direct Video Extensions -> Video
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.m3u8')) {
      if (_type != 'video') {
        setState(() => _type = 'video');
      }
      return;
    }

    // PDF Documents -> PDF
    if (lower.endsWith('.pdf')) {
      if (_type != 'pdf') {
        setState(() => _type = 'pdf');
      }
      return;
    }

    // Image Extensions -> Image
    if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.svg')) {
      if (_type != 'image') {
        setState(() => _type = 'image');
      }
      return;
    }

    // Common Files/Archives/Office Documents -> File
    if (lower.endsWith('.zip') ||
        lower.endsWith('.rar') ||
        lower.endsWith('.doc') ||
        lower.endsWith('.docx') ||
        lower.endsWith('.ppt') ||
        lower.endsWith('.pptx') ||
        lower.endsWith('.xls') ||
        lower.endsWith('.xlsx') ||
        lower.endsWith('.csv') ||
        lower.endsWith('.tar') ||
        lower.endsWith('.gz')) {
      if (_type != 'file') {
        setState(() => _type = 'file');
      }
      return;
    }
  }

  void _autoDetectTypeFromExtension(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.avi')) {
      if (_type != 'video') setState(() => _type = 'video');
    } else if (lower.endsWith('.pdf')) {
      if (_type != 'pdf') setState(() => _type = 'pdf');
    } else if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.svg')) {
      if (_type != 'image') setState(() => _type = 'image');
    } else if (lower.endsWith('.zip') ||
        lower.endsWith('.rar') ||
        lower.endsWith('.doc') ||
        lower.endsWith('.docx') ||
        lower.endsWith('.ppt') ||
        lower.endsWith('.pptx') ||
        lower.endsWith('.xls') ||
        lower.endsWith('.xlsx')) {
      if (_type != 'file') setState(() => _type = 'file');
    }
  }

  void _clearSelectedFile() {
    setState(() {
      _selectedFile = null;
      _selectedFileBytes = null;
      _selectedFileSize = 0;
    });
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  Future<void> _pickDeviceMedia() async {
    try {
      FileType fileType;
      List<String>? allowedExtensions;

      switch (_type) {
        case 'video':
          fileType = FileType.video;
          break;
        case 'pdf':
          fileType = FileType.custom;
          allowedExtensions = ['pdf'];
          break;
        case 'image':
          fileType = FileType.image;
          break;
        case 'file':
        default:
          fileType = FileType.any;
          break;
      }

      final file = await FilePicker.pickFile(
        type: fileType,
        allowedExtensions: allowedExtensions,
      );

      if (file != null) {
        Uint8List? bytes;
        try {
          bytes = await file.readAsBytes();
        } catch (e) {
          if (file.path != null && file.path!.isNotEmpty) {
            try {
              bytes = await File(file.path!).readAsBytes();
            } catch (_) {}
          }
        }

        final length =
            file.lengthSync() ?? (await file.length()) ?? (bytes?.length ?? 0);

        setState(() {
          _selectedFile = file;
          _selectedFileBytes = bytes;
          _selectedFileSize = length;
        });

        _autoDetectTypeFromExtension(file.name);

        if (_titleController.text.trim().isEmpty) {
          final cleanTitle =
              CurriculumStorageService.cleanTitleFromFileName(file.name);
          _titleController.text = cleanTitle;
        }

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Selected "${CurriculumStorageService.cleanFileName(file.name)}" (${_formatFileSize(length)})',
              ),
              duration: const Duration(seconds: 2),
              backgroundColor: AppColors.primaryNavy,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error selecting file: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  void _updatePreview() {
    final url = _contentUrlController.text.trim();

    if (_type == 'video') {
      if (YouTubeHelper.isValidYouTubeUrl(url)) {
        setState(() {
          _previewVideoId = YouTubeHelper.extractVideoId(url);
          _previewThumbnailUrl = YouTubeHelper.getThumbnailUrl(url);
        });
      } else {
        if (_previewThumbnailUrl != null || _previewVideoId != null) {
          setState(() {
            _previewThumbnailUrl = null;
            _previewVideoId = null;
          });
        }
      }
    } else {
      if (_previewThumbnailUrl != null || _previewVideoId != null) {
        setState(() {
          _previewThumbnailUrl = null;
          _previewVideoId = null;
        });
      }
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text != null && text.isNotEmpty) {
      _contentUrlController.text = text;
      _onUrlChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Pasted link from clipboard'),
            duration: Duration(seconds: 1),
          ),
        );
      }
    }
  }

  String? _extractFileName(String url) {
    if (url.trim().isEmpty) return null;
    try {
      final uri = Uri.parse(url.trim());
      final segments = uri.pathSegments;
      if (segments.isNotEmpty && segments.last.isNotEmpty) {
        return Uri.decodeComponent(segments.last);
      }
    } catch (_) {}
    return null;
  }

  Future<void> _handleSubmit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSubmitting = true);
    try {
      final repo = ref.read(curriculumRepositoryProvider);
      final duration = int.tryParse(_durationController.text.trim()) ?? 0;
      final order = int.tryParse(_orderController.text.trim()) ?? 1;

      String? contentUrl = _contentUrlController.text.trim().isNotEmpty
          ? _contentUrlController.text.trim()
          : null;

      // If user selected a file from device, upload it to storage
      if (_selectedFile != null) {
        Uint8List? bytes = _selectedFileBytes;
        if (bytes == null &&
            _selectedFile!.path != null &&
            _selectedFile!.path!.isNotEmpty) {
          try {
            bytes = await File(_selectedFile!.path!).readAsBytes();
          } catch (e) {
            developer.log('Error reading file bytes: $e', name: 'AddLessonSheet');
          }
        }

        if (bytes != null && bytes.isNotEmpty) {
          contentUrl = await CurriculumStorageService.uploadMedia(
            bytes: bytes,
            fileName: _selectedFile!.name,
          );
        }
      }

      var finalTitle = _titleController.text.trim();
      if (finalTitle.isEmpty) {
        if (_selectedFile != null) {
          finalTitle =
              CurriculumStorageService.cleanTitleFromFileName(_selectedFile!.name);
        } else if (contentUrl != null) {
          finalTitle =
              CurriculumStorageService.cleanTitleFromFileName(contentUrl);
        } else {
          finalTitle = 'Curriculum Item';
        }
      }

      final lesson = CourseLessonModel(
        id: '',
        moduleId: widget.moduleId,
        title: finalTitle,
        durationMinutes: duration,
        type: _type,
        orderIndex: order,
        contentUrl: contentUrl,
        createdAt: DateTime.now(),
      );

      await repo.uploadLesson(lesson);

      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${lesson.typeDisplayLabel} added to module'),
          backgroundColor: AppColors.primaryNavy,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  IconData _getTypeIcon(String type) {
    switch (type.toLowerCase()) {
      case 'video':
        return Icons.play_circle_fill_rounded;
      case 'pdf':
        return Icons.picture_as_pdf_rounded;
      case 'image':
        return Icons.image_rounded;
      case 'file':
        return Icons.insert_drive_file_rounded;
      case 'reading':
        return Icons.menu_book_rounded;
      case 'quiz':
        return Icons.quiz_outlined;
      case 'assignment':
        return Icons.assignment_outlined;
      default:
        return Icons.attachment_rounded;
    }
  }

  Color _getTypeColor(String type) {
    switch (type.toLowerCase()) {
      case 'video':
        return AppColors.primaryNavy;
      case 'pdf':
        return const Color(0xFFDC2626);
      case 'image':
        return const Color(0xFF7C3AED);
      case 'file':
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

  InputDecoration _inputDecoration({
    required String labelText,
    String? hintText,
    IconData? prefixIcon,
    Widget? suffixIcon,
    required bool isDark,
  }) {
    return InputDecoration(
      labelText: labelText,
      hintText: hintText,
      prefixIcon: prefixIcon != null
          ? Icon(
              prefixIcon,
              size: 20,
              color: isDark ? AppColors.darkTextSecondary : AppColors.primaryNavy,
            )
          : null,
      suffixIcon: suffixIcon,
      isDense: true,
      filled: true,
      fillColor: isDark
          ? AppColors.darkSurfaceElevated
          : AppColors.warmCream.withValues(alpha: 0.35),
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
      ),
      hintStyle: TextStyle(
        fontSize: 12.5,
        color: isDark
            ? AppColors.darkTextSecondary.withValues(alpha: 0.6)
            : AppColors.textMuted,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(
          color: isDark ? AppColors.darkBorder : AppColors.border,
        ),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(
          color: isDark ? AppColors.darkBorder : AppColors.border,
        ),
      ),
      focusedBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
        borderSide: BorderSide(color: AppColors.primaryNavy, width: 1.5),
      ),
      errorBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
        borderSide: BorderSide(color: AppColors.error, width: 1.2),
      ),
      focusedErrorBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
        borderSide: BorderSide(color: AppColors.error, width: 1.5),
      ),
    );
  }

  Widget _buildSectionHeader({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool isDark,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurfaceElevated : AppColors.forestSoft,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: AppColors.primaryNavy.withValues(alpha: 0.12),
              ),
            ),
            child: Icon(icon, size: 15, color: AppColors.primaryNavy),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                    color: isDark ? Colors.white : AppColors.textPrimary,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDeviceMediaPicker(bool isDark) {
    if (_selectedFile != null) {
      final cleanName =
          CurriculumStorageService.cleanFileName(_selectedFile!.name);
      final sizeStr = _formatFileSize(_selectedFileSize);

      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurfaceElevated : AppColors.forestSoft,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: AppColors.primaryNavy.withValues(alpha: 0.35),
            width: 1.2,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.primaryNavy,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.check_circle_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cleanName,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  AppColors.primaryNavy.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              sizeStr,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primaryNavy,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Selected from device',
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
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  tooltip: 'Remove selected file',
                  onPressed: _clearSelectedFile,
                  color: isDark
                      ? AppColors.darkTextSecondary
                      : AppColors.textSecondary,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: _pickDeviceMedia,
                  icon: const Icon(Icons.sync_rounded, size: 14),
                  label: const Text(
                    'Change File',
                    style: TextStyle(fontSize: 11),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: AppColors.primaryNavy,
                    side: BorderSide(
                      color: AppColors.primaryNavy.withValues(alpha: 0.4),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return InkWell(
      onTap: _pickDeviceMedia,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: isDark
              ? AppColors.darkSurfaceElevated
              : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark ? AppColors.darkBorder : AppColors.border,
            width: 1.2,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.primaryNavy.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.folder_open_rounded,
                color: AppColors.primaryNavy,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Select File from Device',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Upload video, PDF, clinical image, or document directly',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark
                          ? AppColors.darkTextSecondary
                          : AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.primaryNavy,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.file_upload_outlined,
                    color: Colors.white,
                    size: 14,
                  ),
                  SizedBox(width: 4),
                  Text(
                    'Browse',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final mediaQuery = MediaQuery.of(context);
    final bottomInset = mediaQuery.viewInsets.bottom;
    final availableHeight = mediaQuery.size.height - mediaQuery.padding.top;
    final maxSheetHeight = availableHeight - bottomInset;
    final effectiveHeight = maxSheetHeight * 0.90;

    final typeColor = _getTypeColor(_type);
    final contentUrl = _contentUrlController.text.trim();
    final fileName = _extractFileName(contentUrl);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        height: effectiveHeight.clamp(
          320.0,
          mediaQuery.size.height > 900 ? 820.0 : 720.0,
        ),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurface : AppColors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 28,
              offset: const Offset(0, -6),
            ),
          ],
        ),
        child: Column(
          children: [
            // Modal Handle Bar
            Container(
              margin: const EdgeInsets.only(top: 10, bottom: 8),
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.darkBorder
                    : AppColors.border.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(2),
              ),
            ),

            // Header Section
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: typeColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: typeColor.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Icon(
                      _getTypeIcon(_type),
                      size: 20,
                      color: typeColor,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Add Curriculum Item',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: isDark ? Colors.white : AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'Attach lectures, clinical notes, media, or tasks to module',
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
                    icon: const Icon(Icons.close_rounded, size: 20),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.textSecondary,
                  ),
                ],
              ),
            ),

            const Divider(height: 1),

            // Scrollable Form Content
            Expanded(
              child: Form(
                key: _formKey,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  physics: const ClampingScrollPhysics(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // SECTION 1: Content Format Selection
                      _buildSectionHeader(
                        icon: Icons.category_outlined,
                        title: 'Content Format',
                        subtitle:
                            'Select the pedagogical type for this curriculum item',
                        isDark: isDark,
                      ),

                      // Format Grid Chips
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _buildTypeChip('video', 'Video Lecture', Icons.play_circle_fill_rounded, isDark),
                          _buildTypeChip('pdf', 'PDF Notes', Icons.picture_as_pdf_rounded, isDark),
                          _buildTypeChip('image', 'Clinical Image', Icons.image_rounded, isDark),
                          _buildTypeChip('file', 'File Attachment', Icons.insert_drive_file_rounded, isDark),
                          _buildTypeChip('reading', 'Reading', Icons.menu_book_rounded, isDark),
                          _buildTypeChip('quiz', 'Checkpoint Quiz', Icons.quiz_outlined, isDark),
                          _buildTypeChip('assignment', 'Case Report', Icons.assignment_outlined, isDark),
                        ],
                      ),
                      const SizedBox(height: 22),

                      // SECTION 2: Item Specifications
                      _buildSectionHeader(
                        icon: Icons.edit_note_rounded,
                        title: 'Item Specifications',
                        subtitle: 'Primary title, sequencing order and duration',
                        isDark: isDark,
                      ),

                      // Title Field
                      TextFormField(
                        controller: _titleController,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : AppColors.textPrimary,
                        ),
                        decoration: _inputDecoration(
                          labelText: 'Lesson Title *',
                          hintText: _getTitleHintForType(_type),
                          prefixIcon: Icons.title_rounded,
                          isDark: isDark,
                        ),
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) {
                            return 'Please enter a title for this lesson';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),

                      // Dual Row: Order Index & Duration
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _orderController,
                              keyboardType: TextInputType.number,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: isDark
                                    ? Colors.white
                                    : AppColors.textPrimary,
                              ),
                              decoration: _inputDecoration(
                                labelText: 'Display Order *',
                                hintText: '1',
                                prefixIcon: Icons.format_list_numbered_rounded,
                                isDark: isDark,
                              ),
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) {
                                  return 'Required';
                                }
                                if (int.tryParse(v) == null) {
                                  return 'Must be a number';
                                }
                                return null;
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: _durationController,
                              keyboardType: TextInputType.number,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: isDark
                                    ? Colors.white
                                    : AppColors.textPrimary,
                              ),
                              decoration: _inputDecoration(
                                labelText: 'Duration (Mins)',
                                hintText: '15',
                                prefixIcon: Icons.timer_outlined,
                                isDark: isDark,
                              ),
                              validator: (v) {
                                if (v != null && v.trim().isNotEmpty) {
                                  if (int.tryParse(v.trim()) == null) {
                                    return 'Must be integer';
                                  }
                                }
                                return null;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),

                      // SECTION 3: Device Media & Resource Link
                      _buildSectionHeader(
                        icon: Icons.cloud_upload_outlined,
                        title: 'Media & File Upload',
                        subtitle:
                            'Select from device storage or enter a resource link',
                        isDark: isDark,
                      ),

                      // Device Media Picker Widget
                      _buildDeviceMediaPicker(isDark),

                      const SizedBox(height: 14),

                      // OR Divider
                      Row(
                        children: [
                          Expanded(
                            child: Divider(
                              color: isDark
                                  ? AppColors.darkBorder
                                  : AppColors.border,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Text(
                              'OR ENTER WEB LINK',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                                color: isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Divider(
                              color: isDark
                                  ? AppColors.darkBorder
                                  : AppColors.border,
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 14),

                      // Content URL / File Link
                      TextFormField(
                        controller: _contentUrlController,
                        keyboardType: TextInputType.url,
                        style: TextStyle(
                          fontSize: 13,
                          color: isDark ? Colors.white : AppColors.textPrimary,
                        ),
                        decoration: _inputDecoration(
                          labelText: _getUrlLabelForType(_type),
                          hintText: _getUrlHintForType(_type),
                          prefixIcon: _getTypeIcon(_type),
                          isDark: isDark,
                          suffixIcon: IconButton(
                            icon: const Icon(
                              Icons.content_paste_rounded,
                              size: 18,
                            ),
                            tooltip: 'Paste link from clipboard',
                            color: AppColors.primaryNavy,
                            onPressed: _pasteFromClipboard,
                          ),
                        ),
                        validator: (v) {
                          // If device file is selected, URL is optional
                          if (_selectedFile != null) return null;

                          if ([
                            'video',
                            'pdf',
                            'image',
                            'file',
                          ].contains(_type)) {
                            if (v == null || v.trim().isEmpty) {
                              return 'Please select a file from device or enter a link';
                            }
                            final uri = Uri.tryParse(v.trim());
                            if (uri == null || !uri.hasScheme) {
                              return 'Please enter a valid link (e.g. https://...)';
                            }
                          }
                          return null;
                        },
                      ),

                      // REAL-TIME PREVIEWS FOR ALL SUPPORTED FILE TYPES
                      const SizedBox(height: 14),

                      // 1. YouTube Video Preview
                      if (_type == 'video' && _previewThumbnailUrl != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSurfaceElevated
                                : AppColors.forestSoft,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppColors.primaryNavy.withValues(
                                alpha: 0.25,
                              ),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.check_circle_rounded,
                                    size: 16,
                                    color: AppColors.primaryNavy,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Detected YouTube Video (ID: $_previewVideoId)',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.primaryNavy,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: AspectRatio(
                                  aspectRatio: 16 / 9,
                                  child: Image.network(
                                    _previewThumbnailUrl!,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Container(
                                      color: isDark
                                          ? AppColors.darkBackground
                                          : Colors.grey.shade300,
                                      child: const Center(
                                        child: Text(
                                          'Thumbnail unavailable',
                                          style: TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ]
                      // 2. Direct Video File Preview (MP4, WebM, etc.)
                      else if (_type == 'video' &&
                          contentUrl.isNotEmpty &&
                          _previewThumbnailUrl == null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSurfaceElevated
                                : AppColors.forestSoft,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppColors.primaryNavy.withValues(
                                alpha: 0.25,
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: AppColors.primaryNavy,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(
                                  Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 28,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Direct Video Stream / File Link',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.primaryNavy,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      fileName ?? contentUrl,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isDark
                                            ? AppColors.darkTextSecondary
                                            : AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ]
                      // 3. PDF Document Preview
                      else if (_type == 'pdf' && contentUrl.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSurfaceElevated
                                : const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0xFFDC2626).withValues(
                                alpha: 0.25,
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFDC2626),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(
                                  Icons.picture_as_pdf_rounded,
                                  color: Colors.white,
                                  size: 24,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'PDF Document Resource Linked',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFFDC2626),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      fileName ?? contentUrl,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isDark
                                            ? AppColors.darkTextSecondary
                                            : AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ]
                      // 4. Clinical Image Preview
                      else if (_type == 'image' && contentUrl.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSurfaceElevated
                                : const Color(0xFFF5F3FF),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0xFF7C3AED).withValues(
                                alpha: 0.25,
                              ),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.image_rounded,
                                    size: 16,
                                    color: Color(0xFF7C3AED),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Image Preview (${fileName ?? 'Direct Image'})',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF7C3AED),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: AspectRatio(
                                  aspectRatio: 16 / 9,
                                  child: Image.network(
                                    contentUrl,
                                    fit: BoxFit.contain,
                                    loadingBuilder: (ctx, child, progress) {
                                      if (progress == null) return child;
                                      return Container(
                                        color: isDark
                                            ? AppColors.darkBackground
                                            : Colors.grey.shade200,
                                        child: const Center(
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Color(0xFF7C3AED),
                                          ),
                                        ),
                                      );
                                    },
                                    errorBuilder: (_, _, _) => Container(
                                      color: isDark
                                          ? AppColors.darkBackground
                                          : Colors.grey.shade200,
                                      padding: const EdgeInsets.all(12),
                                      child: const Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.broken_image_rounded,
                                              color: Colors.grey,
                                              size: 28,
                                            ),
                                            SizedBox(height: 4),
                                            Text(
                                              'Image Preview Unavailable',
                                              style: TextStyle(
                                                fontSize: 11,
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
                            ],
                          ),
                        ),
                      ]
                      // 5. File / Attachment Preview
                      else if (_type == 'file' && contentUrl.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSurfaceElevated
                                : const Color(0xFFF0F9FF),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0xFF0284C7).withValues(
                                alpha: 0.25,
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0284C7),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(
                                  Icons.insert_drive_file_rounded,
                                  color: Colors.white,
                                  size: 24,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'File Attachment Linked',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0284C7),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      fileName ?? contentUrl,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isDark
                                            ? AppColors.darkTextSecondary
                                            : AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ]
                      // Informational Guide Banner
                      else ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSurfaceElevated
                                : AppColors.warmCream.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isDark
                                  ? AppColors.darkBorder
                                  : AppColors.border,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.info_outline_rounded,
                                size: 16,
                                color: AppColors.primaryNavy,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _getInfoTextForType(_type),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: isDark
                                        ? AppColors.darkTextSecondary
                                        : AppColors.textSecondary,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ),

            // Sticky Bottom Actions
            SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurface : AppColors.white,
                  border: Border(
                    top: BorderSide(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.borderSubtle,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _isSubmitting
                            ? null
                            : () => Navigator.of(context).pop(),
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
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: _isSubmitting ? null : _handleSubmit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: typeColor,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: _isSubmitting
                            ? const SizedBox(
                                height: 18,
                                width: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    Colors.white,
                                  ),
                                ),
                              )
                            : const Text(
                                'Add to Module',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTypeChip(
    String type,
    String label,
    IconData icon,
    bool isDark,
  ) {
    final isSelected = _type == type;
    final color = _getTypeColor(type);

    return InkWell(
      onTap: () {
        setState(() {
          _type = type;
        });
        _updatePreview();
      },
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? color
              : (isDark
                  ? AppColors.darkSurfaceElevated
                  : AppColors.warmCream.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? color
                : (isDark
                    ? AppColors.darkBorder
                    : AppColors.border),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected ? Colors.white : color,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected
                    ? Colors.white
                    : (isDark ? Colors.white : AppColors.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _getTitleHintForType(String type) {
    switch (type) {
      case 'video':
        return 'e.g. Ultrasound-Guided Vascular Access & Interpretation';
      case 'pdf':
        return 'e.g. Advanced Cardiac Life Support (ACLS) Reference Protocol';
      case 'image':
        return 'e.g. 12-Lead ECG STEMI Criteria & Localization Diagram';
      case 'file':
        return 'e.g. Ventilator Management Worksheet & Dataset';
      case 'reading':
        return 'e.g. Trauma Resuscitation Protocol - 2026 Guidelines';
      case 'quiz':
        return 'e.g. Rapid Sequence Intubation Checkpoint Assessment';
      case 'assignment':
        return 'e.g. Cricothyroidotomy Simulation Case Report';
      default:
        return 'e.g. Clinical Curriculum Material';
    }
  }

  String _getUrlLabelForType(String type) {
    switch (type) {
      case 'video':
        return 'Video URL (YouTube or Direct Video Stream)';
      case 'pdf':
        return 'PDF Document / Resource Link';
      case 'image':
        return 'Image URL (PNG, JPG, WebP, SVG)';
      case 'file':
        return 'File URL / Download Link (ZIP, DOC, Any)';
      case 'reading':
        return 'Reading URL / Clinical Article Link';
      case 'quiz':
        return 'Quiz URL / Assessment Link';
      case 'assignment':
        return 'Assignment URL / Resource Link';
      default:
        return 'Content URL / Resource Link';
    }
  }

  String _getUrlHintForType(String type) {
    switch (type) {
      case 'video':
        return 'https://www.youtube.com/watch?... or https://domain.com/video.mp4';
      case 'pdf':
        return 'https://domain.com/handbook.pdf or document link';
      case 'image':
        return 'https://domain.com/diagram.png or clinical image URL';
      case 'file':
        return 'https://domain.com/attachment.zip or document link';
      default:
        return 'https://...';
    }
  }

  String _getInfoTextForType(String type) {
    switch (type) {
      case 'video':
        return 'Select a video file from your device, or paste a YouTube / direct MP4 video link. Thumbnails are automatically generated.';
      case 'pdf':
        return 'Select a PDF from your device, or paste any public PDF document link. Trainees can view or download the PDF.';
      case 'image':
        return 'Select an image from your device (PNG, JPG, WebP, SVG), or paste an image URL. Full zoom previews are supported.';
      case 'file':
        return 'Select any file from your device (ZIP, DOCX, PPTX, XLSX), or enter a downloadable file link.';
      case 'reading':
        return 'Enter a link to a clinical guide, journal article, or reading reference.';
      case 'quiz':
        return 'Enter an assessment or interactive quiz URL.';
      case 'assignment':
        return 'Enter a practical clinical assignment or case submission resource URL.';
      default:
        return 'Select a file from your device or paste a valid content URL.';
    }
  }
}
