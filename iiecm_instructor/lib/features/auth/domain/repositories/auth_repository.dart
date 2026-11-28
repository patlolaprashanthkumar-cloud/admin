import '../models/instructor_user.dart';

abstract class AuthRepository {
  /// Currently authenticated user session
  Future<InstructorUser?> getCurrentInstructor();

  /// Sign in with official instructor credentials
  Future<InstructorUser> signInWithPassword({
    required String email,
    required String password,
  });

  /// Request password reset link (dispatched via institutional mail)
  Future<void> sendPasswordResetEmail(String email);

  /// Sign out current instructor session
  Future<void> signOut();

  /// Stream of authentication state changes
  Stream<bool> get authStateChanges;
}
