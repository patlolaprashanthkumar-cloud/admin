import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../../core/network/supabase_client.dart';
import '../../../assessments/domain/models/student_assessment.dart';
import '../../../assignments/domain/models/student_assignment.dart';
import '../../../auth/domain/models/student_profile.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../data/repositories/supabase_courses_repository.dart';
import '../../domain/models/course_lesson.dart';
import '../../domain/models/course_module.dart';
import '../../domain/models/student_course.dart';
import '../../domain/repositories/courses_repository.dart';
import 'courses_state.dart';

/// Provider exposing the CoursesRepository contract
final coursesRepositoryProvider = Provider<CoursesRepository>((ref) {
  return SupabaseCoursesRepository();
});

/// Keeps Student course modules, recorded videos, and course tasks synchronized
/// in realtime so items deleted by Admin vanish immediately.
final Provider<void> studentCurriculumRealtimeSyncProvider = Provider<void>((ref) {
  if (!AppSupabase.isInitialized) return;
  final channel = AppSupabase.client
      .channel('student_curriculum_sync')
      .onPostgresChanges(
        event: sb.PostgresChangeEvent.all,
        schema: 'public',
        table: 'assessments',
        callback: (_) => ref.invalidate(courseTasksProvider),
      )
      .onPostgresChanges(
        event: sb.PostgresChangeEvent.all,
        schema: 'public',
        table: 'assessment_course_assignments',
        callback: (_) => ref.invalidate(courseTasksProvider),
      )
      .onPostgresChanges(
        event: sb.PostgresChangeEvent.all,
        schema: 'public',
        table: 'course_recorded_videos',
        callback: (_) => ref.invalidate(courseRecordedVideosProvider),
      )
      .onPostgresChanges(
        event: sb.PostgresChangeEvent.all,
        schema: 'public',
        table: 'live_classes',
        callback: (_) => ref.invalidate(courseRecordedVideosProvider),
      )
      .onPostgresChanges(
        event: sb.PostgresChangeEvent.all,
        schema: 'public',
        table: 'course_lessons',
        callback: (_) {
          ref.invalidate(courseRecordedVideosProvider);
          ref.invalidate(courseDetailProvider);
        },
      )
      .subscribe();

  ref.onDispose(() {
    try {
      AppSupabase.client.removeChannel(channel);
    } catch (_) {}
  });
});

/// StateNotifierProvider managing the enrolled courses list for the active student
final enrolledCoursesNotifierProvider =
    StateNotifierProvider<EnrolledCoursesNotifier, CoursesListState>((ref) {
      final repo = ref.watch(coursesRepositoryProvider);
      final authState = ref.watch(authNotifierProvider);
      return EnrolledCoursesNotifier(repo, authState.student);
    });

class EnrolledCoursesNotifier extends StateNotifier<CoursesListState> {
  final CoursesRepository _repository;
  final StudentProfile? _student;

  EnrolledCoursesNotifier(this._repository, this._student)
    : super(const CoursesListState()) {
    if (_student != null) {
      loadCourses();
    }
  }

  /// Loads enrolled courses for the authenticated student from Supabase
  Future<void> loadCourses() async {
    if (_student == null) {
      state = state.copyWith(
        status: CoursesListStatus.error,
        errorMessage: 'No authenticated student session found.',
      );
      return;
    }

    state = state.copyWith(status: CoursesListStatus.loading);

    try {
      final courses = await _repository.getEnrolledCourses(
        _student.studentRecordId,
      );
      state = state.copyWith(
        status: CoursesListStatus.loaded,
        courses: courses,
        errorMessage: null,
      );
    } catch (e, stack) {
      developer.log(
        'Failed to load enrolled courses for student ${_student.studentRecordId}: $e',
        name: 'EnrolledCoursesNotifier',
        error: e,
        stackTrace: stack,
      );
      state = state.copyWith(
        status: CoursesListStatus.error,
        errorMessage:
            'Unable to load your courses. Please check your network and retry.',
      );
    }
  }

  /// Sets the search filter query
  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  /// Selects or clears the active category filter
  void selectCategory(String? category) {
    if (category == null || category == 'All') {
      state = state.copyWith(clearCategory: true);
    } else {
      state = state.copyWith(selectedCategory: category);
    }
  }

  /// Pull-to-refresh
  Future<void> refresh() async {
    await loadCourses();
  }
}

/// Family StateNotifierProvider managing the details and curriculum of a specific course
final courseDetailProvider =
    StateNotifierProvider.family<
      CourseDetailNotifier,
      CourseDetailState,
      String
    >((ref, courseId) {
      final repo = ref.watch(coursesRepositoryProvider);
      final authState = ref.watch(authNotifierProvider);
      final studentRecordId = authState.student?.studentRecordId ?? '';
      return CourseDetailNotifier(repo, courseId, studentRecordId);
    });

class CourseDetailNotifier extends StateNotifier<CourseDetailState> {
  final CoursesRepository _repository;
  final String _courseId;
  final String _studentRecordId;

  CourseDetailNotifier(this._repository, this._courseId, this._studentRecordId)
    : super(const CourseDetailState()) {
    loadCourseDetails();
  }

  /// Fetches course metadata and curriculum modules with lessons
  Future<void> loadCourseDetails() async {
    if (_courseId.isEmpty) {
      state = state.copyWith(
        status: CourseDetailStatus.error,
        errorMessage: 'Invalid course reference identifier.',
      );
      return;
    }

    state = state.copyWith(status: CourseDetailStatus.loading);

    try {
      // 1. Fetch course details with enrollment status
      final StudentCourse? course = await _repository.getCourseDetails(
        _courseId,
        _studentRecordId,
      );

      // 2. Fetch all modules and ordered lessons
      final List<CourseModule> modules = await _repository.getCourseModules(
        _courseId,
      );

      state = state.copyWith(
        status: CourseDetailStatus.loaded,
        course: course,
        modules: modules,
        errorMessage: null,
      );
    } catch (e, stack) {
      developer.log(
        'Failed to load details for course $_courseId: $e',
        name: 'CourseDetailNotifier',
        error: e,
        stackTrace: stack,
      );
      state = state.copyWith(
        status: CourseDetailStatus.error,
        errorMessage: 'Unable to load curriculum modules. Please check your connection and retry.',
      );
    }
  }

  /// Pull-to-refresh
  Future<void> refresh() async {
    await loadCourseDetails();
  }
}

class StudentCourseTasksBundle {
  final List<StudentAssignment> assignments;
  final List<StudentAssessment> assessments;

  const StudentCourseTasksBundle({
    this.assignments = const [],
    this.assessments = const [],
  });

  bool get isEmpty => assignments.isEmpty && assessments.isEmpty;
  int get totalCount => assignments.length + assessments.length;
}

/// Loads all assignments, assessments, quizzes, and exams allocated to a specific enrolled course.
final FutureProviderFamily<StudentCourseTasksBundle, String> courseTasksProvider =
    FutureProvider.family<StudentCourseTasksBundle, String>((
      ref,
      courseId,
    ) async {
      ref.watch(studentCurriculumRealtimeSyncProvider);
      final studentRecordId =
          ref.watch(authNotifierProvider).student?.studentRecordId ?? '';
      if (!AppSupabase.isInitialized ||
          courseId.isEmpty ||
          studentRecordId.isEmpty) {
        return const StudentCourseTasksBundle();
      }

      final client = AppSupabase.client;

      // Verify student is enrolled in this course
      final enrollments = await client
          .from('course_enrollments')
          .select('id')
          .eq('student_id', studentRecordId)
          .eq('course_id', courseId)
          .limit(1);
      if (enrollments.isEmpty) {
        return const StudentCourseTasksBundle();
      }

      final courseRow = await client
          .from('courses')
          .select('title')
          .eq('id', courseId)
          .maybeSingle();
      final courseTitle = courseRow?['title']?.toString() ?? 'Course';

      final links = await client
          .from('assessment_course_assignments')
          .select('assessment_id')
          .eq('course_id', courseId);
      final ids = links
          .map((l) => l['assessment_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      if (ids.isEmpty) return const StudentCourseTasksBundle();

      final rows = await client
          .from('assessments')
          .select('*')
          .inFilter('id', ids)
          .inFilter('status', ['active', 'scheduled', 'completed'])
          .order('created_at', ascending: false);
      if (rows.isEmpty) return const StudentCourseTasksBundle();

      final Map<String, int> qCounts = {};
      try {
        final qRows = await client
            .from('assessment_questions')
            .select('assessment_id')
            .inFilter('assessment_id', ids);
        for (final q in qRows) {
          final aId = q['assessment_id']?.toString() ?? '';
          if (aId.isNotEmpty) qCounts[aId] = (qCounts[aId] ?? 0) + 1;
        }
      } catch (_) {}

      final Map<String, Map<String, dynamic>> resultMap = {};
      try {
        final resRows = await client
            .from('assessment_results')
            .select('*')
            .eq('student_id', studentRecordId)
            .inFilter('assessment_id', ids);
        for (final r in resRows) {
          final aId = r['assessment_id']?.toString() ?? '';
          if (aId.isNotEmpty) {
            resultMap[aId] = Map<String, dynamic>.from(r as Map);
          }
        }
      } catch (_) {}

      final assignments = <StudentAssignment>[];
      final assessments = <StudentAssessment>[];

      for (final raw in rows) {
        final map = Map<String, dynamic>.from(raw as Map);
        final aId = map['id']?.toString() ?? '';
        final type = (map['type']?.toString() ?? '').toLowerCase();
        if (type == 'assignment' || type == 'project') {
          assignments.add(
            StudentAssignment.fromData(
              assessmentJson: map,
              courseId: courseId,
              courseTitle: courseTitle,
              submissionJson: resultMap[aId],
            ),
          );
        } else {
          assessments.add(
            StudentAssessment.fromData(
              assessmentJson: map,
              courseId: courseId,
              courseTitle: courseTitle,
              questionCount: qCounts[aId] ?? 0,
              resultJson: resultMap[aId],
            ),
          );
        }
      }

      return StudentCourseTasksBundle(
        assignments: assignments,
        assessments: assessments,
      );
    });

/// Loads recorded videos for an enrolled course from course_recorded_videos,
/// live_classes recordings, and module video lessons (deduplicated by URL).
final FutureProviderFamily<List<CourseLesson>, String> courseRecordedVideosProvider =
    FutureProvider.family<List<CourseLesson>, String>((ref, courseId) async {
      ref.watch(studentCurriculumRealtimeSyncProvider);
      final studentRecordId =
          ref.watch(authNotifierProvider).student?.studentRecordId ?? '';
      if (!AppSupabase.isInitialized ||
          courseId.isEmpty ||
          studentRecordId.isEmpty) {
        return const [];
      }

      final client = AppSupabase.client;

      final enrollments = await client
          .from('course_enrollments')
          .select('id')
          .eq('student_id', studentRecordId)
          .eq('course_id', courseId)
          .limit(1);
      if (enrollments.isEmpty) return const [];

      final videos = <CourseLesson>[];
      final seenUrls = <String>{};

      try {
        final rows = await client
            .from('course_recorded_videos')
            .select('*')
            .eq('course_id', courseId)
            .order('created_at', ascending: false);
        for (var i = 0; i < rows.length; i++) {
          final r = Map<String, dynamic>.from(rows[i] as Map);
          final url = r['video_url']?.toString().trim() ?? '';
          if (url.isNotEmpty && seenUrls.add(url)) {
            videos.add(
              CourseLesson(
                id: r['id']?.toString() ?? 'rec_$i',
                moduleId: r['module_id']?.toString() ?? '',
                title: r['title']?.toString() ?? 'Recorded Video',
                durationMinutes: (r['duration_minutes'] as num?)?.toInt() ?? 0,
                type: 'video',
                orderIndex: i + 1,
                contentUrl: url,
                createdAt: r['created_at'] != null
                    ? DateTime.tryParse(r['created_at'].toString()) ??
                        DateTime.now()
                    : DateTime.now(),
              ),
            );
          }
        }
      } catch (_) {}

      try {
        final liveRows = await client
            .from('live_classes')
            .select('*')
            .eq('course_id', courseId)
            .not('recording_url', 'is', null)
            .order('scheduled_at', ascending: false);
        for (final raw in liveRows) {
          final r = Map<String, dynamic>.from(raw as Map);
          final url = r['recording_url']?.toString().trim() ?? '';
          if (url.isNotEmpty && seenUrls.add(url)) {
            videos.add(
              CourseLesson(
                id: 'live_${r['id']}',
                moduleId: '',
                title: r['title']?.toString() ?? 'Recorded Live Session',
                durationMinutes: (r['duration_minutes'] as num?)?.toInt() ?? 0,
                type: 'video',
                orderIndex: videos.length + 1,
                contentUrl: url,
                createdAt: r['scheduled_at'] != null
                    ? DateTime.tryParse(r['scheduled_at'].toString()) ??
                        DateTime.now()
                    : DateTime.now(),
              ),
            );
          }
        }
      } catch (_) {}

      return videos;
    });
