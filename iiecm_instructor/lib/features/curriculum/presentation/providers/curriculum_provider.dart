import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../domain/models/curriculum_models.dart';
import '../../data/repositories/supabase_curriculum_repository.dart';

final curriculumRepositoryProvider =
    Provider<SupabaseCurriculumRepository>((ref) {
  return SupabaseCurriculumRepository();
});

final Provider<void> curriculumRealtimeSyncProvider = Provider<void>((ref) {
  if (!AppSupabase.isInitialized) return;
  final channel = AppSupabase.client
      .channel('instructor_curriculum_sync')
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'course_lessons',
        callback: (_) {
          ref.invalidate(moduleLessonsProvider);
          ref.invalidate(courseModulesProvider);
        },
      )
      .subscribe();
  ref.onDispose(() {
    try {
      AppSupabase.client.removeChannel(channel);
    } catch (_) {}
  });
});

/// Fetches courses for a specific category with instructor permission isolation
final categoryCoursesProvider =
    FutureProvider.family<List<CourseModel>, String>((ref, categoryId) async {
  final authState = ref.watch(authNotifierProvider);
  final instructor = authState.asData?.value;
  if (instructor == null) return const [];

  final repo = ref.watch(curriculumRepositoryProvider);
  return repo.getCoursesForCategory(
    categoryId,
    instructorId: instructor.id,
    assignedCategoryIds: instructor.assignedCategoryIds,
  );
});

/// Fetches modules for a specific course
final FutureProviderFamily<List<CourseModuleModel>, String> courseModulesProvider =
    FutureProvider.family<List<CourseModuleModel>, String>((ref, courseId) async {
  ref.watch(curriculumRealtimeSyncProvider);
  final repo = ref.watch(curriculumRepositoryProvider);
  return repo.getModules(courseId);
});

/// Fetches lessons for a specific module
final FutureProviderFamily<List<CourseLessonModel>, String> moduleLessonsProvider =
    FutureProvider.family<List<CourseLessonModel>, String>((ref, moduleId) async {
  ref.watch(curriculumRealtimeSyncProvider);
  final repo = ref.watch(curriculumRepositoryProvider);
  return repo.getLessons(moduleId);
});
