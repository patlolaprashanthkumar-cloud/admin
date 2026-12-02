import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../domain/models/course_recorded_video.dart';
import '../../domain/models/live_class_model.dart';
import '../../data/repositories/supabase_live_class_repository.dart';
import '../../../assessments/presentation/providers/instructor_assessments_provider.dart';
import '../../../auth/presentation/providers/auth_provider.dart';

final liveClassRepositoryProvider =
    Provider<SupabaseLiveClassRepository>((ref) {
  return SupabaseLiveClassRepository();
});

/// Keeps Instructor live classes and recorded videos synchronized when Admin deletes items.
final Provider<void> liveClassesRealtimeSyncProvider = Provider<void>((ref) {
  if (!AppSupabase.isInitialized) return;
  final channel = AppSupabase.client
      .channel('instructor_recordings_sync')
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'course_recorded_videos',
        callback: (_) {
          ref.invalidate(courseRecordedVideosProvider);
          ref.invalidate(instructorCourseRecordedVideosProvider);
        },
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'live_classes',
        callback: (_) {
          ref.invalidate(instructorLiveClassesProvider);
          ref.invalidate(courseRecordedVideosProvider);
          ref.invalidate(instructorCourseRecordedVideosProvider);
        },
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'course_lessons',
        callback: (_) {
          ref.invalidate(courseRecordedVideosProvider);
          ref.invalidate(instructorCourseRecordedVideosProvider);
        },
      )
      .subscribe();
  ref.onDispose(() {
    try {
      AppSupabase.client.removeChannel(channel);
    } catch (_) {}
  });
});

final FutureProvider<List<LiveClassModel>> instructorLiveClassesProvider =
    FutureProvider<List<LiveClassModel>>((ref) async {
  ref.watch(liveClassesRealtimeSyncProvider);
  final authState = ref.watch(authNotifierProvider);
  final instructor = authState.asData?.value;
  if (instructor == null) return [];

  final repo = ref.watch(liveClassRepositoryProvider);
  return repo.getLiveClasses(instructor.id);
});

final FutureProviderFamily<List<CourseRecordedVideo>, String>
    courseRecordedVideosProvider =
    FutureProvider.family<List<CourseRecordedVideo>, String>(
        (ref, courseId) async {
  ref.watch(liveClassesRealtimeSyncProvider);
  final repo = ref.watch(liveClassRepositoryProvider);
  return repo.getCourseRecordedVideos(courseId);
});

class InstructorRecordedVideoEntry {
  final CourseRecordedVideo video;
  final String courseTitle;

  const InstructorRecordedVideoEntry({
    required this.video,
    required this.courseTitle,
  });
}

final FutureProvider<List<InstructorRecordedVideoEntry>>
    instructorCourseRecordedVideosProvider =
    FutureProvider<List<InstructorRecordedVideoEntry>>((ref) async {
  ref.watch(liveClassesRealtimeSyncProvider);
  final courses = await ref.watch(instructorAccessibleCoursesProvider.future);
  if (courses.isEmpty) return const [];

  final titleMap = {for (final c in courses) c.id: c.title};
  final repo = ref.watch(liveClassRepositoryProvider);
  final videos = await repo.getCourseRecordedVideosForCourses(
    courses.map((c) => c.id).toList(),
  );

  return videos
      .map(
        (v) => InstructorRecordedVideoEntry(
          video: v,
          courseTitle: titleMap[v.courseId] ?? 'Course',
        ),
      )
      .toList();
});
