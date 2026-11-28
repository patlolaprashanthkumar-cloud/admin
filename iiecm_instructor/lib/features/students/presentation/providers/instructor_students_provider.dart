import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/enrolled_student_model.dart';
import '../../data/repositories/supabase_instructor_students_repository.dart';
import '../../../auth/presentation/providers/auth_provider.dart';

final instructorStudentsRepositoryProvider =
    Provider<SupabaseInstructorStudentsRepository>((ref) {
  return SupabaseInstructorStudentsRepository();
});

final enrolledStudentsProvider =
    FutureProvider<List<EnrolledStudentModel>>((ref) async {
  final authState = ref.watch(authNotifierProvider);
  final instructor = authState.asData?.value;
  if (instructor == null) return [];

  final repo = ref.watch(instructorStudentsRepositoryProvider);
  return repo.getEnrolledStudents(instructorId: instructor.id);
});
