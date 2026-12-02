import 'dart:developer' as developer;
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';

/// Represents a media file selected from the instructor's device.
class PickedMediaFile {
  final String name;
  final String? path;
  final Uint8List? bytes;
  final int sizeBytes;

  const PickedMediaFile({
    required this.name,
    this.path,
    this.bytes,
    required this.sizeBytes,
  });
}

/// Service responsible for uploading and managing curriculum media assets in Supabase Storage for instructors.
class CurriculumStorageService {
  /// Candidate buckets searched or used in priority order
  static const List<String> candidateBuckets = [
    'curriculum',
    'course-materials',
    'materials',
    'resources',
    'documents',
    'recordings',
  ];

  /// Formats a byte length into a concise human-readable string.
  static String formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  /// Opens the platform file picker and resolves metadata / bytes safely.
  static Future<PickedMediaFile?> pickMedia({
    FileType type = FileType.any,
    List<String>? allowedExtensions,
  }) async {
    final file = await FilePicker.pickFile(
      type: type,
      allowedExtensions: allowedExtensions,
    );
    if (file == null) return null;

    Uint8List? bytes;
    final hasPath = !kIsWeb && file.path != null && file.path!.isNotEmpty;
    if (!hasPath) {
      try {
        bytes = await file.readAsBytes();
      } catch (_) {}
    }

    final length =
        file.lengthSync() ?? (await file.length()) ?? (bytes?.length ?? 0);

    return PickedMediaFile(
      name: file.name,
      path: file.path,
      bytes: bytes,
      sizeBytes: length,
    );
  }

  /// Uploads media file (via file path stream or bytes) to Supabase storage and returns the public URL.
  static Future<String> uploadMedia({
    Uint8List? bytes,
    String? filePath,
    required String fileName,
    String? mimeType,
    String storageFolder = 'lessons',
  }) async {
    if (!AppSupabase.isInitialized) {
      throw StateError(
        'Supabase Storage is not initialized. Please ensure network connectivity.',
      );
    }

    final hasFilePath = !kIsWeb && filePath != null && filePath.isNotEmpty;
    Uint8List? resolvedBytes = bytes;
    if (!hasFilePath && (resolvedBytes == null || resolvedBytes.isEmpty)) {
      if (filePath != null && filePath.isNotEmpty) {
        resolvedBytes = await File(filePath).readAsBytes();
      }
    }

    if (!hasFilePath && (resolvedBytes == null || resolvedBytes.isEmpty)) {
      throw ArgumentError('No file data available to upload.');
    }

    final contentType = mimeType ?? getMimeType(fileName);
    final sanitizedFileName = sanitizeFileName(fileName);
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final folder = storageFolder.trim().isEmpty ? 'lessons' : storageFolder.trim();
    final storagePath = '$folder/${timestamp}_$sanitizedFileName';

    final orderedBuckets = <String>[
      if (folder == 'recordings') 'recordings',
      ...candidateBuckets,
    ];
    try {
      final buckets = await AppSupabase.client.storage.listBuckets();
      for (final b in buckets) {
        if (b.id.isNotEmpty && !orderedBuckets.contains(b.id)) {
          orderedBuckets.add(b.id);
        }
      }
    } catch (_) {}

    final triedBuckets = orderedBuckets.toSet().toList();
    Object? lastError;

    for (final bucket in triedBuckets) {
      try {
        if (hasFilePath) {
          await AppSupabase.client.storage.from(bucket).upload(
            storagePath,
            File(filePath),
            fileOptions: FileOptions(
              contentType: contentType,
              upsert: true,
            ),
          );
        } else {
          await AppSupabase.client.storage.from(bucket).uploadBinary(
            storagePath,
            resolvedBytes!,
            fileOptions: FileOptions(
              contentType: contentType,
              upsert: true,
            ),
          );
        }

        final publicUrl = AppSupabase.client.storage
            .from(bucket)
            .getPublicUrl(storagePath);

        developer.log(
          'Media uploaded successfully to bucket [$bucket]: $publicUrl',
          name: 'CurriculumStorageService',
        );

        return publicUrl;
      } catch (e) {
        lastError = e;
        developer.log(
          'Failed uploading to bucket [$bucket]: $e. Trying next candidate...',
          name: 'CurriculumStorageService',
        );
      }
    }

    throw StateError(
      'Unable to upload media to Supabase Storage ($triedBuckets). Ensure migration 20261202000002 is pushed so the "curriculum" and "recordings" buckets exist. Details: $lastError',
    );
  }

  /// Sanitizes raw file name for safe storage keys
  static String sanitizeFileName(String name) {
    var clean = name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    clean = clean.replaceFirst(RegExp(r'^\d{10,14}_'), '');
    clean = clean.replaceFirst(
      RegExp(r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}_'),
      '',
    );
    return clean;
  }

  /// Converts a file name or storage key into a clean, human-readable title.
  /// For example: "1732958400000_mechanical_ventilation.pdf" -> "Mechanical Ventilation"
  static String cleanTitleFromFileName(String rawName) {
    if (rawName.trim().isEmpty) return 'Curriculum Item';

    var name = rawName.trim();
    if (name.startsWith('http://') || name.startsWith('https://')) {
      try {
        final uri = Uri.parse(name);
        if (uri.pathSegments.isNotEmpty) {
          name = Uri.decodeComponent(uri.pathSegments.last);
        }
      } catch (_) {}
    }

    final queryIdx = name.indexOf('?');
    if (queryIdx != -1) {
      name = name.substring(0, queryIdx);
    }

    try {
      name = Uri.decodeComponent(name);
    } catch (_) {}

    name = name.replaceFirst(RegExp(r'^\d{10,14}_'), '');
    name = name.replaceFirst(
      RegExp(r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}_'),
      '',
    );

    final dotIdx = name.lastIndexOf('.');
    if (dotIdx != -1 && dotIdx > 0) {
      name = name.substring(0, dotIdx);
    }

    name = name.replaceAll(RegExp(r'[-_.]+'), ' ').trim();

    if (name.isEmpty) return 'Curriculum Item';

    final words = name.split(RegExp(r'\s+'));
    final capitalized = words.map((w) {
      if (w.isEmpty) return '';
      if (w.length <= 4 && w == w.toUpperCase() && RegExp(r'^[A-Z0-9]+$').hasMatch(w)) {
        return w;
      }
      return w[0].toUpperCase() + (w.length > 1 ? w.substring(1).toLowerCase() : '');
    }).join(' ');

    return capitalized.isNotEmpty ? capitalized : 'Curriculum Item';
  }

  /// Strips timestamps and UUIDs from raw filename to display a clean file name.
  /// For example: "1732958400000_mechanical_ventilation.pdf" -> "mechanical_ventilation.pdf"
  static String cleanFileName(String rawName) {
    if (rawName.trim().isEmpty) return '';

    var name = rawName.trim();
    if (name.startsWith('http://') || name.startsWith('https://')) {
      try {
        final uri = Uri.parse(name);
        if (uri.pathSegments.isNotEmpty) {
          name = Uri.decodeComponent(uri.pathSegments.last);
        }
      } catch (_) {}
    }

    final queryIdx = name.indexOf('?');
    if (queryIdx != -1) {
      name = name.substring(0, queryIdx);
    }

    try {
      name = Uri.decodeComponent(name);
    } catch (_) {}

    name = name.replaceFirst(RegExp(r'^\d{10,14}_'), '');
    name = name.replaceFirst(
      RegExp(r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}_'),
      '',
    );

    return name;
  }

  /// Inferred MIME type from filename extension
  static String getMimeType(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.svg')) return 'image/svg+xml';
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.wav')) return 'audio/wav';
    if (lower.endsWith('.doc')) return 'application/msword';
    if (lower.endsWith('.docx')) {
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    }
    if (lower.endsWith('.ppt')) return 'application/vnd.ms-powerpoint';
    if (lower.endsWith('.pptx')) {
      return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    }
    if (lower.endsWith('.xls')) return 'application/vnd.ms-excel';
    if (lower.endsWith('.xlsx')) {
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    }
    if (lower.endsWith('.zip')) return 'application/zip';
    return 'application/octet-stream';
  }
}
