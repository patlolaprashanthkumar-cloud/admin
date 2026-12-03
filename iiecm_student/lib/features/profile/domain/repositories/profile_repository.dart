import '../../../auth/domain/models/student_profile.dart';

/// Contract defining profile management and account security actions
abstract class ProfileRepository {
  /// Updates student's editable contact and emergency contact details in Supabase.
  /// Academic Credentials & Program fields remain registry-locked.
  Future<StudentProfile> updateProfile({
    required String userId,
    required String studentRecordId,
    required String fullName,
    required String phone,
    String? alternatePhone,
    String? permanentAddress,
    String? city,
    String? emergencyContactName,
    String? emergencyContactRelation,
    String? emergencyContactPhone,
  });

  /// Changes the authenticated student's password using Supabase Auth
  Future<void> changePassword({required String newPassword});
}
