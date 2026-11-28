/// Domain model representing an authenticated instructor in the IIECM Portal
class InstructorUser {
  final String id;
  final String profileId;
  final String email;
  final String fullName;
  final String phone;
  final String specialization;
  final String qualifications;
  final String accountStatus;
  final String? bio;
  final int totalStudents;
  final int totalClasses;
  final double rating;
  final List<String> assignedCategoryIds;

  const InstructorUser({
    required this.id,
    required this.profileId,
    required this.email,
    required this.fullName,
    required this.phone,
    required this.specialization,
    required this.qualifications,
    required this.accountStatus,
    this.bio,
    this.totalStudents = 0,
    this.totalClasses = 0,
    this.rating = 0.0,
    this.assignedCategoryIds = const [],
  });

  bool get isActive => accountStatus == 'active';

  factory InstructorUser.fromJson(
    Map<String, dynamic> json, {
    List<String> assignedCategoryIds = const [],
  }) {
    return InstructorUser(
      id: json['id']?.toString() ?? '',
      profileId: json['profile_id']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      fullName: json['full_name']?.toString() ?? 'Faculty Member',
      phone: json['phone']?.toString() ?? '',
      specialization: json['specialization']?.toString() ?? 'General Medicine',
      qualifications: json['qualifications']?.toString() ?? 'N/A',
      accountStatus: json['account_status']?.toString() ?? 'active',
      bio: json['bio']?.toString(),
      totalStudents: (json['total_students'] as num?)?.toInt() ?? 0,
      totalClasses: (json['total_classes'] as num?)?.toInt() ?? 0,
      rating: (json['rating'] as num?)?.toDouble() ?? 0.0,
      assignedCategoryIds: assignedCategoryIds,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'profile_id': profileId,
      'email': email,
      'full_name': fullName,
      'phone': phone,
      'specialization': specialization,
      'qualifications': qualifications,
      'account_status': accountStatus,
      'bio': bio,
      'total_students': totalStudents,
      'total_classes': totalClasses,
      'rating': rating,
    };
  }
}
