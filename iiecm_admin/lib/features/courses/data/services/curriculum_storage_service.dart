import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';

/// Service responsible for uploading and managing curriculum media assets in Supabase Storage.
class CurriculumStorageService {
  /// Buckets searched or used in priority order
  static const List<String> candidateBuckets = [
    'curriculum',
    'course-materials',
    'materials',
    'resources',
    'documents',
  ];

  /// Uploads media file bytes to Supabase storage and returns the public URL.
  static Future<String> uploadMedia({
    required Uint8List bytes,
    required String fileName,
    String? mimeType,
  }) async {
    if (!AppSupabase.isInitialized) {
      throw StateError(
        'Supabase Storage is not initialized. Please ensure network connectivity.',
      );
    }

    final contentType = mimeType ?? getMimeType(fileName);
    final sanitizedFileName = sanitizeFileName(fileName);
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final storagePath = 'lessons/${timestamp}_$sanitizedFileName';

    Object? lastError;

    for (final bucket in candidateBuckets) {
      try {
        await AppSupabase.client.storage.from(bucket).uploadBinary(
          storagePath,
          bytes,
          fileOptions: FileOptions(
            contentType: contentType,
            upsert: true,
          ),
        );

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
      'Failed to upload media to storage buckets ($candidateBuckets): $lastError',
    );
  }

  /// Sanitizes raw file name for safe storage keys
  static String sanitizeFileName(String name) {
    var clean = name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    // Strip leading timestamp if user re-picks a previously named file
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
    // If it's a URL, extract path segment
    if (name.startsWith('http://') || name.startsWith('https://')) {
      try {
        final uri = Uri.parse(name);
        if (uri.pathSegments.isNotEmpty) {
          name = Uri.decodeComponent(uri.pathSegments.last);
        }
      } catch (_) {}
    }

    // Strip URL query parameters if any
    final queryIdx = name.indexOf('?');
    if (queryIdx != -1) {
      name = name.substring(0, queryIdx);
    }

    // Decode URI component
    try {
      name = Uri.decodeComponent(name);
    } catch (_) {}

    // Strip timestamp prefix
    name = name.replaceFirst(RegExp(r'^\d{10,14}_'), '');
    // Strip UUID prefix
    name = name.replaceFirst(
      RegExp(r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}_'),
      '',
    );

    // Strip common extensions
    final dotIdx = name.lastIndexOf('.');
    if (dotIdx != -1 && dotIdx > 0) {
      name = name.substring(0, dotIdx);
    }

    // Replace delimiters with spaces
    name = name.replaceAll(RegExp(r'[-_.]+'), ' ').trim();

    if (name.isEmpty) return 'Curriculum Item';

    // Capitalize words
    final words = name.split(RegExp(r'\s+'));
    final capitalized = words.map((w) {
      if (w.isEmpty) return '';
      // If word is all caps and short (e.g. ECG, CPR, ACLS, CT, MRI, ICU), keep it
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

    // Strip timestamp prefix
    name = name.replaceFirst(RegExp(r'^\d{10,14}_'), '');
    // Strip UUID prefix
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
