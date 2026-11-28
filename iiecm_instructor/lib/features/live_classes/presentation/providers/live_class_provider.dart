import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/live_class_model.dart';
import '../../data/repositories/supabase_live_class_repository.dart';
import '../../../auth/presentation/providers/auth_provider.dart';

final liveClassRepositoryProvider =
    Provider<SupabaseLiveClassRepository>((ref) {
  return SupabaseLiveClassRepository();
});

final instructorLiveClassesProvider =
    FutureProvider<List<LiveClassModel>>((ref) async {
  final authState = ref.watch(authNotifierProvider);
  final instructor = authState.asData?.value;
  if (instructor == null) return [];

  final repo = ref.watch(liveClassRepositoryProvider);
  return repo.getLiveClasses(instructor.id);
});
