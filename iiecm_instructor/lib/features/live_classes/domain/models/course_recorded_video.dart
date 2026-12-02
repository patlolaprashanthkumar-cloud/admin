class CourseRecordedVideo {
  final String id;
  final String courseId;
  final String? moduleId;
  final String? liveClassId;
  final String title;
  final String description;
  final String videoUrl;
  final int durationMinutes;
  final String uploaderName;
  final DateTime createdAt;

  const CourseRecordedVideo({
    required this.id,
    required this.courseId,
    this.moduleId,
    this.liveClassId,
    required this.title,
    this.description = '',
    required this.videoUrl,
    this.durationMinutes = 0,
    this.uploaderName = 'Faculty Member',
    required this.createdAt,
  });

  factory CourseRecordedVideo.fromJson(Map<String, dynamic> json) {
    return CourseRecordedVideo(
      id: json['id']?.toString() ?? '',
      courseId: json['course_id']?.toString() ?? '',
      moduleId: json['module_id']?.toString(),
      liveClassId: json['live_class_id']?.toString(),
      title: json['title']?.toString() ?? 'Recorded Video',
      description: json['description']?.toString() ?? '',
      videoUrl: json['video_url']?.toString() ?? '',
      durationMinutes: (json['duration_minutes'] as num?)?.toInt() ?? 0,
      uploaderName: json['uploader_name']?.toString() ?? 'Faculty Member',
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }
}
