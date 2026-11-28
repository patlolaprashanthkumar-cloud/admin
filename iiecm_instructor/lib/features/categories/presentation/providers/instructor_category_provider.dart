import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/assigned_category.dart';
import '../../data/repositories/supabase_instructor_category_repository.dart';
import '../../../auth/presentation/providers/auth_provider.dart';

final instructorCategoryRepositoryProvider =
    Provider<SupabaseInstructorCategoryRepository>((ref) {
  return SupabaseInstructorCategoryRepository();
});

final assignedCategoriesProvider =
    FutureProvider<List<AssignedCategory>>((ref) async {
  final authState = ref.watch(authNotifierProvider);
  final instructor = authState.asData?.value;
  if (instructor == null) return [];

  final repo = ref.watch(instructorCategoryRepositoryProvider);
  return repo.getAssignedCategories(instructor.id);
});
