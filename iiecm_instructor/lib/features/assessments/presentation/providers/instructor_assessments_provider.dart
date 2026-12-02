import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../curriculum/domain/models/curriculum_models.dart';
import '../../data/repositories/supabase_instructor_assessments_repository.dart';
import '../../domain/models/instructor_assessment_models.dart';

final instructorAssessmentsRepositoryProvider =
    Provider<SupabaseInstructorAssessmentsRepository>((ref) {
  return SupabaseInstructorAssessmentsRepository();
});

/// Broadcasts Realtime invalidation events whenever Admin adds, edits, or deletes
/// assignments or assessments so Instructor views update immediately.
final Provider<void> assessmentsRealtimeSyncProvider = Provider<void>((ref) {
  if (!AppSupabase.isInitialized) return;
  final channel = AppSupabase.client
      .channel('instructor_assessments_sync')
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'assessments',
        callback: (_) {
          ref.invalidate(instructorAllAssessmentsProvider);
          ref.invalidate(courseAssessmentsProvider);
        },
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'assessment_course_assignments',
        callback: (_) {
          ref.invalidate(instructorAllAssessmentsProvider);
          ref.invalidate(courseAssessmentsProvider);
        },
      )
      .subscribe();
  ref.onDispose(() {
    try {
      AppSupabase.client.removeChannel(channel);
    } catch (_) {}
  });
});

final instructorAccessibleCoursesProvider =
    FutureProvider<List<CourseModel>>((ref) async {
  final instructor = ref.watch(authNotifierProvider).asData?.value;
  if (instructor == null) return const [];
  final repo = ref.watch(instructorAssessmentsRepositoryProvider);
  return repo.getAccessibleCourses(instructor.assignedCategoryIds);
});

final FutureProviderFamily<List<InstructorAssessmentItem>, String>
    courseAssessmentsProvider =
    FutureProvider.family<List<InstructorAssessmentItem>, String>(
        (ref, courseId) async {
  ref.watch(assessmentsRealtimeSyncProvider);
  final repo = ref.watch(instructorAssessmentsRepositoryProvider);
  return repo.getAssessmentsForCourse(courseId);
});

final FutureProvider<List<InstructorAssessmentItem>>
    instructorAllAssessmentsProvider =
    FutureProvider<List<InstructorAssessmentItem>>((ref) async {
  ref.watch(assessmentsRealtimeSyncProvider);
  final courses = await ref.watch(instructorAccessibleCoursesProvider.future);
  if (courses.isEmpty) return const [];
  final repo = ref.watch(instructorAssessmentsRepositoryProvider);
  return repo.getAssessmentsForCourses(courses.map((c) => c.id).toList());
});

final assessmentQuestionsProvider =
    FutureProvider.family<List<InstructorQuestion>, String>(
        (ref, assessmentId) async {
  final repo = ref.watch(instructorAssessmentsRepositoryProvider);
  return repo.getQuestions(assessmentId);
});

final assessmentSubmissionsProvider =
    FutureProvider.family<List<InstructorSubmissionItem>, String>(
        (ref, assessmentId) async {
  final repo = ref.watch(instructorAssessmentsRepositoryProvider);
  return repo.getSubmissions(assessmentId);
});
