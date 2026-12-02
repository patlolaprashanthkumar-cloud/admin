import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../constants/app_constants.dart';
import '../../features/courses/data/services/curriculum_storage_service.dart';

class UploadedTaskAttachment {
  final String? url;
  final String? name;

  const UploadedTaskAttachment({this.url, this.name});

  bool get hasAttachment => url != null && url!.trim().isNotEmpty;
}

/// Reusable PDF, document, or media attachment uploader for Assignments & Assessments.
class TaskAttachmentPicker extends StatefulWidget {
  final String? initialUrl;
  final String? initialName;
  final ValueChanged<UploadedTaskAttachment> onChanged;

  const TaskAttachmentPicker({
    super.key,
    this.initialUrl,
    this.initialName,
    required this.onChanged,
  });

  @override
  State<TaskAttachmentPicker> createState() => _TaskAttachmentPickerState();
}

class _TaskAttachmentPickerState extends State<TaskAttachmentPicker> {
  String? _url;
  String? _name;
  bool _isUploading = false;
  String? _error;

  static const List<String> _allowedExtensions = [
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
  ];

  @override
  void initState() {
    super.initState();
    _url = widget.initialUrl;
    _name = widget.initialName;
  }

  Future<void> _pickAndUpload() async {
    setState(() {
      _error = null;
    });
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: _allowedExtensions,
      );
      if (file == null) return;

      setState(() => _isUploading = true);

      Uint8List? bytes;
      try {
        bytes = await file.readAsBytes();
      } catch (_) {}
      if (bytes == null && file.path != null && file.path!.isNotEmpty) {
        bytes = await File(file.path!).readAsBytes();
      }
      if (bytes == null || bytes.isEmpty) {
        throw StateError('Unable to read the selected file bytes.');
      }

      final uploadedUrl = await CurriculumStorageService.uploadMedia(
        bytes: bytes,
        fileName: file.name,
      );

      if (!mounted) return;
      setState(() {
        _url = uploadedUrl;
        _name = CurriculumStorageService.cleanFileName(file.name);
        _isUploading = false;
      });
      widget.onChanged(UploadedTaskAttachment(url: _url, name: _name));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _error = e.toString().replaceAll('Bad state: ', '');
      });
    }
  }

  void _clear() {
    setState(() {
      _url = null;
      _name = null;
      _error = null;
    });
    widget.onChanged(const UploadedTaskAttachment());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasFile = _url != null && _url!.trim().isNotEmpty;
    final displayName = (_name != null && _name!.trim().isNotEmpty)
        ? _name!
        : (hasFile
              ? CurriculumStorageService.cleanFileName(_url!)
              : 'PDF, Document, Image, Audio or Video');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Attachment (Optional PDF, Document, or Media)',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: isDark ? AppColors.darkTextPrimary : AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.warmCreamLight,
            borderRadius: BorderRadius.circular(AppConstants.radiusMedium),
            border: Border.all(
              color: hasFile
                  ? AppColors.primaryForest.withValues(alpha: 0.45)
                  : (isDark ? AppColors.darkBorder : AppColors.divider),
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: hasFile
                      ? AppColors.primaryForest.withValues(alpha: 0.12)
                      : AppColors.primaryNavy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: _isUploading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        hasFile
                            ? Icons.attach_file_rounded
                            : Icons.upload_file_rounded,
                        size: 20,
                        color: hasFile
                            ? AppColors.primaryForest
                            : AppColors.primaryNavy,
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isUploading ? 'Uploading file...' : displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: isDark
                            ? AppColors.darkTextPrimary
                            : AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasFile
                          ? 'Attached to task'
                          : 'Attach reference sheet, case PDF, slide deck, or video',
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
              if (hasFile && !_isUploading)
                IconButton(
                  tooltip: 'Remove attachment',
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: AppColors.error,
                  ),
                  onPressed: _clear,
                ),
              OutlinedButton.icon(
                onPressed: _isUploading ? null : _pickAndUpload,
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: Text(hasFile ? 'Replace' : 'Browse'),
              ),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Text(
            _error!,
            style: const TextStyle(fontSize: 11.5, color: AppColors.error),
          ),
        ],
      ],
    );
  }
}
