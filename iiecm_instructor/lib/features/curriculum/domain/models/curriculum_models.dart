/// Models for Courses, Modules, and Lessons (Curriculum)
class CourseModel {
  final String id;
  final String title;
  final String description;
  final String? categoryId;
  final String categoryName;
  final String? instructorId;
  final int durationWeeks;
  final double fee;
  final String format;
  final String status;
  final int moduleCount;

  const CourseModel({
    required this.id,
    required this.title,
    required this.description,
    this.categoryId,
    required this.categoryName,
    this.instructorId,
    this.durationWeeks = 8,
    this.fee = 0.0,
    this.format = 'hybrid',
    this.status = 'published',
    this.moduleCount = 0,
  });

  factory CourseModel.fromJson(Map<String, dynamic> json, {int moduleCount = 0}) {
    return CourseModel(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Untitled Course',
      description: json['description']?.toString() ?? '',
      categoryId: json['category_id']?.toString(),
      categoryName: json['category_name']?.toString() ?? 'General',
      instructorId: json['instructor_id']?.toString(),
      durationWeeks: (json['duration_weeks'] as num?)?.toInt() ?? 8,
      fee: (json['fee'] as num?)?.toDouble() ?? 0.0,
      format: json['format']?.toString() ?? 'hybrid',
      status: json['status']?.toString() ?? 'published',
      moduleCount: moduleCount,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id.isNotEmpty) 'id': id,
      'title': title,
      'description': description,
      if (categoryId != null) 'category_id': categoryId,
      'category_name': categoryName,
      if (instructorId != null) 'instructor_id': instructorId,
      'duration_weeks': durationWeeks,
      'fee': fee,
      'format': format,
      'status': status,
    };
  }
}

class CourseModuleModel {
  final String id;
  final String courseId;
  final String title;
  final String? description;
  final int orderIndex;
  final int lessonCount;

  const CourseModuleModel({
    required this.id,
    required this.courseId,
    required this.title,
    this.description,
    this.orderIndex = 1,
    this.lessonCount = 0,
  });

  factory CourseModuleModel.fromJson(Map<String, dynamic> json, {int lessonCount = 0}) {
    return CourseModuleModel(
      id: json['id']?.toString() ?? '',
      courseId: json['course_id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Untitled Module',
      description: json['description']?.toString(),
      orderIndex: (json['order_index'] as num?)?.toInt() ?? 1,
      lessonCount: lessonCount,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id.isNotEmpty) 'id': id,
      'course_id': courseId,
      'title': title,
      if (description != null) 'description': description,
      'order_index': orderIndex,
    };
  }
}

class CourseLessonModel {
  final String id;
  final String moduleId;
  final String title;
  final int durationMinutes;
  final String type; // 'video' (recorded class), 'document', 'quiz'
  final int orderIndex;
  final String? contentUrl;
  final DateTime createdAt;

  const CourseLessonModel({
    required this.id,
    required this.moduleId,
    required this.title,
    this.durationMinutes = 0,
    this.type = 'video',
    this.orderIndex = 1,
    this.contentUrl,
    required this.createdAt,
  });

  /// Business constraint: Recorded video classes uploaded to a module cannot be edited or deleted by instructors!
  bool get isRecordedClass => type == 'video';

  factory CourseLessonModel.fromJson(Map<String, dynamic> json) {
    return CourseLessonModel(
      id: json['id']?.toString() ?? '',
      moduleId: json['module_id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Untitled Lesson',
      durationMinutes: (json['duration_minutes'] as num?)?.toInt() ?? 0,
      type: json['type']?.toString() ?? 'video',
      orderIndex: (json['order_index'] as num?)?.toInt() ?? 1,
      contentUrl: json['content_url']?.toString(),
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id.isNotEmpty) 'id': id,
      'module_id': moduleId,
      'title': title,
      'duration_minutes': durationMinutes,
      'type': type,
      'order_index': orderIndex,
      if (contentUrl != null) 'content_url': contentUrl,
    };
  }
}
