import '../../../../core/utils/youtube_helper.dart';

class CourseLesson {
  final String id;
  final String moduleId;
  final String title;
  final int durationMinutes;
  final String
  type; // 'video', 'pdf', 'image', 'file', 'reading', 'quiz', 'assignment'
  final int orderIndex;
  final String? contentUrl;
  final DateTime createdAt;

  const CourseLesson({
    required this.id,
    required this.moduleId,
    required this.title,
    this.durationMinutes = 0,
    this.type = 'video',
    this.orderIndex = 1,
    this.contentUrl,
    required this.createdAt,
  });

  bool get isVideo => type.toLowerCase() == 'video';
  bool get isPdf => type.toLowerCase() == 'pdf';
  bool get isImage => type.toLowerCase() == 'image';
  bool get isFile =>
      type.toLowerCase() == 'file' ||
      type.toLowerCase() == 'document' ||
      type.toLowerCase() == 'attachment';
  bool get isReading => type.toLowerCase() == 'reading';
  bool get isQuiz => type.toLowerCase() == 'quiz';
  bool get isAssignment => type.toLowerCase() == 'assignment';

  /// Extracts file extension from contentUrl if available (e.g. 'pdf', 'png', 'mp4', 'docx', 'zip')
  String? get fileExtension {
    if (contentUrl == null || contentUrl!.trim().isEmpty) return null;
    try {
      final uri = Uri.parse(contentUrl!.trim());
      final path = uri.path;
      final lastDot = path.lastIndexOf('.');
      if (lastDot != -1 && lastDot < path.length - 1) {
        final ext = path.substring(lastDot + 1).toLowerCase();
        if (ext.length <= 5 && RegExp(r'^[a-z0-9]+$').hasMatch(ext)) {
          return ext;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Extracts filename from contentUrl if available
  String? get fileName {
    if (contentUrl == null || contentUrl!.trim().isEmpty) return null;
    try {
      final uri = Uri.parse(contentUrl!.trim());
      final segments = uri.pathSegments;
      if (segments.isNotEmpty && segments.last.isNotEmpty) {
        return Uri.decodeComponent(segments.last);
      }
    } catch (_) {}
    return null;
  }

  /// Extracts clean filename from contentUrl, stripping timestamps and UUIDs
  String? get cleanFileName {
    final raw = fileName;
    if (raw == null || raw.trim().isEmpty) return null;

    var name = raw.trim();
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
    return name.isNotEmpty ? name : null;
  }

  /// Sanitized human-readable title without raw URL or storage links.
  /// If the title was set to a Supabase link or raw URL, it cleans it into a title.
  String get cleanDisplayTitle {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return 'Untitled Lesson';

    if (trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.contains('supabase.co/storage')) {
      return _cleanTitleFromRaw(trimmed);
    }

    if (RegExp(r'^\d{10,14}_').hasMatch(trimmed) ||
        RegExp(r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}_')
            .hasMatch(trimmed)) {
      return _cleanTitleFromRaw(trimmed);
    }

    return trimmed;
  }

  static String _cleanTitleFromRaw(String raw) {
    var name = raw.trim();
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
    if (name.isEmpty) return 'Curriculum Lesson';

    final words = name.split(RegExp(r'\s+'));
    final capitalized = words.map((w) {
      if (w.isEmpty) return '';
      if (w.length <= 4 && w == w.toUpperCase() && RegExp(r'^[A-Z0-9]+$').hasMatch(w)) {
        return w;
      }
      return w[0].toUpperCase() + (w.length > 1 ? w.substring(1).toLowerCase() : '');
    }).join(' ');

    return capitalized.isNotEmpty ? capitalized : 'Curriculum Lesson';
  }

  /// Formatted type display label for UI
  String get typeDisplayLabel {
    switch (type.toLowerCase()) {
      case 'video':
        return 'Video Lecture';
      case 'pdf':
        return 'PDF Document';
      case 'image':
        return 'Clinical Image';
      case 'file':
      case 'document':
      case 'attachment':
        return fileExtension != null
            ? '${fileExtension!.toUpperCase()} File'
            : 'File Attachment';
      case 'reading':
        return 'Clinical Reading';
      case 'quiz':
        return 'Checkpoint Quiz';
      case 'assignment':
        return 'Practical Task';
      default:
        return type.toUpperCase();
    }
  }

  /// If this is a video and contains a YouTube URL, extracts the YouTube thumbnail URL
  String? get videoThumbnailUrl {
    if (isVideo && contentUrl != null) {
      return YouTubeHelper.getThumbnailUrl(contentUrl);
    }
    return null;
  }

  /// Extracts the YouTube video ID if available
  String? get youtubeVideoId {
    if (isVideo && contentUrl != null) {
      return YouTubeHelper.extractVideoId(contentUrl);
    }
    return null;
  }

  factory CourseLesson.fromJson(Map<String, dynamic> json) {
    return CourseLesson(
      id: json['id']?.toString() ?? '',
      moduleId: json['module_id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Lesson',
      durationMinutes: json['duration_minutes'] is int
          ? json['duration_minutes'] as int
          : int.tryParse(json['duration_minutes']?.toString() ?? '0') ?? 0,
      type: json['type']?.toString() ?? 'video',
      orderIndex: json['order_index'] is int
          ? json['order_index'] as int
          : int.tryParse(json['order_index']?.toString() ?? '1') ?? 1,
      contentUrl: json['content_url']?.toString(),
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson({bool includeId = false}) {
    final map = <String, dynamic>{
      'module_id': moduleId,
      'title': title,
      'duration_minutes': durationMinutes,
      'type': type,
      'order_index': orderIndex,
      'content_url': contentUrl,
    };
    if (includeId && id.isNotEmpty) {
      map['id'] = id;
    }
    return map;
  }

  CourseLesson copyWith({
    String? id,
    String? moduleId,
    String? title,
    int? durationMinutes,
    String? type,
    int? orderIndex,
    String? contentUrl,
    DateTime? createdAt,
  }) {
    return CourseLesson(
      id: id ?? this.id,
      moduleId: moduleId ?? this.moduleId,
      title: title ?? this.title,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      type: type ?? this.type,
      orderIndex: orderIndex ?? this.orderIndex,
      contentUrl: contentUrl ?? this.contentUrl,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
