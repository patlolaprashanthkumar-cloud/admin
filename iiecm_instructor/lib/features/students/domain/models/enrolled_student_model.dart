/// Domain model for students enrolled in instructor-assigned courses and categories
class EnrolledStudentModel {
  final String id;
  final String studentCode;
  final String fullName;
  final String email;
  final String phone;
  final String courseId;
  final String courseTitle;
  final String categoryName;
  final DateTime enrolledAt;
  final String status;
  final String? qualification;
  final String? city;
  final String? educationLevel;

  const EnrolledStudentModel({
    required this.id,
    required this.studentCode,
    required this.fullName,
    required this.email,
    required this.phone,
    required this.courseId,
    required this.courseTitle,
    required this.categoryName,
    required this.enrolledAt,
    this.status = 'active',
    this.qualification,
    this.city,
    this.educationLevel,
  });

  factory EnrolledStudentModel.fromJson(Map<String, dynamic> json) {
    return EnrolledStudentModel(
      id: json['student_id']?.toString() ?? json['id']?.toString() ?? '',
      studentCode: json['student_code']?.toString() ?? 'STU-${json['id']?.toString().substring(0, 6) ?? ""}',
      fullName: json['full_name']?.toString() ?? 'Student',
      email: json['email']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      courseId: json['course_id']?.toString() ?? '',
      courseTitle: json['course_title']?.toString() ?? 'Enrolled Course',
      categoryName: json['category_name']?.toString() ?? 'Category',
      enrolledAt: json['enrolled_at'] != null
          ? DateTime.tryParse(json['enrolled_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
      status: json['status']?.toString() ?? 'active',
      qualification: json['qualification']?.toString(),
      city: json['city']?.toString(),
      educationLevel: json['education_level']?.toString(),
    );
  }
}
