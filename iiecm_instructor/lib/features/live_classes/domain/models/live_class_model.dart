/// Domain model for Live Sessions and Post-Session Recording uploads
class LiveClassModel {
  final String id;
  final String title;
  final String courseId;
  final String courseName;
  final String instructorId;
  final String instructorName;
  final DateTime scheduledAt;
  final int durationMinutes;
  final String status; // 'upcoming', 'live', 'completed', 'cancelled'
  final String? meetingLink;
  final String? recordingUrl;

  const LiveClassModel({
    required this.id,
    required this.title,
    required this.courseId,
    required this.courseName,
    required this.instructorId,
    required this.instructorName,
    required this.scheduledAt,
    this.durationMinutes = 60,
    this.status = 'upcoming',
    this.meetingLink,
    this.recordingUrl,
  });

  bool get isUpcoming => status == 'upcoming' && scheduledAt.isAfter(DateTime.now());
  bool get isLive => status == 'live';
  bool get isCompleted => status == 'completed' || scheduledAt.isBefore(DateTime.now());
  bool get hasRecording => recordingUrl != null && recordingUrl!.trim().isNotEmpty;

  factory LiveClassModel.fromJson(Map<String, dynamic> json) {
    return LiveClassModel(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Live Clinical Session',
      courseId: json['course_id']?.toString() ?? '',
      courseName: json['course_name']?.toString() ?? 'Enrolled Course',
      instructorId: json['instructor_id']?.toString() ?? '',
      instructorName: json['instructor_name']?.toString() ?? 'Faculty Member',
      scheduledAt: json['scheduled_at'] != null
          ? DateTime.tryParse(json['scheduled_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
      durationMinutes: (json['duration_minutes'] as num?)?.toInt() ?? 60,
      status: json['status']?.toString() ?? 'upcoming',
      meetingLink: json['meeting_link']?.toString(),
      recordingUrl: json['recording_url']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id.isNotEmpty) 'id': id,
      'title': title,
      'course_id': courseId,
      'course_name': courseName,
      'instructor_id': instructorId,
      'instructor_name': instructorName,
      'scheduled_at': scheduledAt.toIso8601String(),
      'duration_minutes': durationMinutes,
      'status': status,
      if (meetingLink != null) 'meeting_link': meetingLink,
      if (recordingUrl != null) 'recording_url': recordingUrl,
    };
  }
}
