import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../auth/presentation/providers/auth_provider.dart';
import '../../domain/models/curriculum_models.dart';
import '../../data/repositories/supabase_curriculum_repository.dart';

final curriculumRepositoryProvider =
    Provider<SupabaseCurriculumRepository>((ref) {
  return SupabaseCurriculumRepository();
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
final courseModulesProvider =
    FutureProvider.family<List<CourseModuleModel>, String>((ref, courseId) async {
  final repo = ref.watch(curriculumRepositoryProvider);
  return repo.getModules(courseId);
});

/// Fetches lessons for a specific module
final moduleLessonsProvider =
    FutureProvider.family<List<CourseLessonModel>, String>((ref, moduleId) async {
  final repo = ref.watch(curriculumRepositoryProvider);
  return repo.getLessons(moduleId);
});
