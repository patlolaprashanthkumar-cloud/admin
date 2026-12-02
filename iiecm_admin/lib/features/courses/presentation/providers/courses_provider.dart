import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/network/supabase_client.dart';
import '../../data/repositories/supabase_course_repository.dart';
import '../../domain/models/course.dart';
import '../../domain/models/course_module.dart';
import '../../domain/repositories/course_repository.dart';

final courseRepositoryProvider = Provider<CourseRepository>((ref) {
  return SupabaseCourseRepository();
});

class CoursesState {
  final List<Course> courses;
  final bool isLoading;
  final String? errorMessage;
  final String selectedCategoryId; // 'all' or category UUID
  final String statusFilter; // 'all', 'published', 'draft', 'archived'
  final String searchQuery;

  const CoursesState({
    this.courses = const [],
    this.isLoading = false,
    this.errorMessage,
    this.selectedCategoryId = 'all',
    this.statusFilter = 'all',
    this.searchQuery = '',
  });

  List<Course> get filteredCourses {
    return courses.where((c) {
      final matchesCategory =
          selectedCategoryId == 'all' || c.categoryId == selectedCategoryId;
      final matchesStatus = statusFilter == 'all' || c.status == statusFilter;
      final matchesSearch =
          searchQuery.isEmpty ||
          c.title.toLowerCase().contains(searchQuery.toLowerCase()) ||
          c.description.toLowerCase().contains(searchQuery.toLowerCase()) ||
          c.categoryName.toLowerCase().contains(searchQuery.toLowerCase());
      return matchesCategory && matchesStatus && matchesSearch;
    }).toList();
  }

  CoursesState copyWith({
    List<Course>? courses,
    bool? isLoading,
    String? errorMessage,
    String? selectedCategoryId,
    String? statusFilter,
    String? searchQuery,
  }) {
    return CoursesState(
      courses: courses ?? this.courses,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
      selectedCategoryId: selectedCategoryId ?? this.selectedCategoryId,
      statusFilter: statusFilter ?? this.statusFilter,
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }
}

class CoursesNotifier extends StateNotifier<CoursesState> {
  final CourseRepository _repository;

  CoursesNotifier(this._repository) : super(const CoursesState()) {
    loadCourses();
  }

  Future<void> loadCourses() async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final items = await _repository.getCourses();
      state = state.copyWith(courses: items, isLoading: false);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  void setSelectedCategory(String categoryId) {
    state = state.copyWith(selectedCategoryId: categoryId);
  }

  void setStatusFilter(String status) {
    state = state.copyWith(statusFilter: status);
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  Future<bool> createCourse({
    required String title,
    required String description,
    required String categoryId,
    required String categoryName,
    String? instructorId,
    int durationWeeks = 8,
    double fee = 0.0,
    String format = 'hybrid',
    String status = 'draft',
  }) async {
    try {
      final created = await _repository.createCourse(
        title: title,
        description: description,
        categoryId: categoryId,
        categoryName: categoryName,
        instructorId: instructorId,
        durationWeeks: durationWeeks,
        fee: fee,
        format: format,
        status: status,
      );
      state = state.copyWith(courses: [created, ...state.courses]);
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: e.toString());
      return false;
    }
  }

  Future<bool> updateCourse(
    String id, {
    String? title,
    String? description,
    String? categoryId,
    String? categoryName,
    String? instructorId,
    int? durationWeeks,
    double? fee,
    String? format,
    String? status,
  }) async {
    try {
      final updated = await _repository.updateCourse(
        id,
        title: title,
        description: description,
        categoryId: categoryId,
        categoryName: categoryName,
        instructorId: instructorId,
        durationWeeks: durationWeeks,
        fee: fee,
        format: format,
        status: status,
      );
      state = state.copyWith(
        courses: state.courses.map((c) => c.id == id ? updated : c).toList(),
      );
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: e.toString());
      return false;
    }
  }

  Future<bool> deleteCourse(String id) async {
    try {
      await _repository.deleteCourse(id);
      state = state.copyWith(
        courses: state.courses.where((c) => c.id != id).toList(),
        errorMessage: null,
      );
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: e.toString());
      return false;
    }
  }
}

final coursesNotifierProvider =
    StateNotifierProvider<CoursesNotifier, CoursesState>((ref) {
      final repo = ref.watch(courseRepositoryProvider);
      return CoursesNotifier(repo);
    });

final courseDetailProvider = FutureProvider.family<Course?, String>((
  ref,
  id,
) async {
  final repo = ref.watch(courseRepositoryProvider);
  return repo.getCourseById(id);
});

final courseModulesProvider = FutureProvider.family<List<CourseModule>, String>(
  (ref, courseId) async {
    final repo = ref.watch(courseRepositoryProvider);
    return repo.getModules(courseId);
  },
);

class CourseLinkedTask {
  final String id;
  final String title;
  final String type; // 'assignment', 'project', 'mcq', 'quiz', 'exam'
  final String status;
  final int totalMarks;
  final int passingMarks;
  final int durationMinutes;
  final String createdBy;
  final DateTime? scheduledAt;
  final int questionCount;
  final int submissionCount;

  const CourseLinkedTask({
    required this.id,
    required this.title,
    required this.type,
    required this.status,
    required this.totalMarks,
    required this.passingMarks,
    required this.durationMinutes,
    required this.createdBy,
    this.scheduledAt,
    this.questionCount = 0,
    this.submissionCount = 0,
  });

  bool get isAssignmentType => type == 'assignment' || type == 'project';

  String get typeLabel => isAssignmentType ? 'Assignment' : 'Assessment';
}

final courseLinkedTasksProvider =
    FutureProvider.family<List<CourseLinkedTask>, String>((
      ref,
      courseId,
    ) async {
      if (!AppSupabase.isInitialized || courseId.isEmpty) return const [];
      final client = AppSupabase.client;

      final links = await client
          .from('assessment_course_assignments')
          .select('assessment_id')
          .eq('course_id', courseId);
      final ids = links
          .map((l) => l['assessment_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      if (ids.isEmpty) return const [];

      final rows = await client
          .from('assessments')
          .select('*')
          .inFilter('id', ids)
          .order('created_at', ascending: false);

      final Map<String, int> qCounts = {};
      try {
        final qRows = await client
            .from('assessment_questions')
            .select('assessment_id')
            .inFilter('assessment_id', ids);
        for (final q in qRows) {
          final id = q['assessment_id']?.toString() ?? '';
          if (id.isNotEmpty) qCounts[id] = (qCounts[id] ?? 0) + 1;
        }
      } catch (_) {}

      final Map<String, int> subCounts = {};
      try {
        final rRows = await client
            .from('assessment_results')
            .select('assessment_id')
            .inFilter('assessment_id', ids);
        for (final r in rRows) {
          final id = r['assessment_id']?.toString() ?? '';
          if (id.isNotEmpty) subCounts[id] = (subCounts[id] ?? 0) + 1;
        }
      } catch (_) {}

      return rows.map((r) {
        final m = Map<String, dynamic>.from(r as Map);
        final id = m['id']?.toString() ?? '';
        return CourseLinkedTask(
          id: id,
          title: m['title']?.toString() ?? 'Untitled',
          type: m['type']?.toString() ?? 'assignment',
          status: m['status']?.toString() ?? 'active',
          totalMarks: (m['total_marks'] as num?)?.toInt() ?? 100,
          passingMarks: (m['passing_marks'] as num?)?.toInt() ?? 40,
          durationMinutes: (m['duration_minutes'] as num?)?.toInt() ?? 60,
          createdBy: m['created_by']?.toString() ?? 'Staff',
          scheduledAt: m['scheduled_at'] != null
              ? DateTime.tryParse(m['scheduled_at'].toString())
              : null,
          questionCount: qCounts[id] ?? 0,
          submissionCount: subCounts[id] ?? 0,
        );
      }).toList();
    });

class CourseRecordedVideoItem {
  final String id;
  final String title;
  final String videoUrl;
  final int durationMinutes;
  final String uploaderName;
  final DateTime createdAt;

  const CourseRecordedVideoItem({
    required this.id,
    required this.title,
    required this.videoUrl,
    this.durationMinutes = 0,
    this.uploaderName = 'Faculty Member',
    required this.createdAt,
  });
}

final courseRecordedVideosProvider =
    FutureProvider.family<List<CourseRecordedVideoItem>, String>((
      ref,
      courseId,
    ) async {
      if (!AppSupabase.isInitialized || courseId.isEmpty) return const [];
      final client = AppSupabase.client;
      final items = <CourseRecordedVideoItem>[];
      final seenUrls = <String>{};

      try {
        final rows = await client
            .from('course_recorded_videos')
            .select('*')
            .eq('course_id', courseId)
            .order('created_at', ascending: false);
        for (final raw in rows) {
          final m = Map<String, dynamic>.from(raw as Map);
          final url = m['video_url']?.toString().trim() ?? '';
          if (url.isNotEmpty && seenUrls.add(url)) {
            items.add(
              CourseRecordedVideoItem(
                id: m['id']?.toString() ?? '',
                title: m['title']?.toString() ?? 'Recorded Video',
                videoUrl: url,
                durationMinutes: (m['duration_minutes'] as num?)?.toInt() ?? 0,
                uploaderName:
                    m['uploader_name']?.toString() ?? 'Faculty Member',
                createdAt: m['created_at'] != null
                    ? DateTime.tryParse(m['created_at'].toString()) ??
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
          final m = Map<String, dynamic>.from(raw as Map);
          final url = m['recording_url']?.toString().trim() ?? '';
          if (url.isNotEmpty && seenUrls.add(url)) {
            items.add(
              CourseRecordedVideoItem(
                id: 'live_${m['id']}',
                title: m['title']?.toString() ?? 'Recorded Live Session',
                videoUrl: url,
                durationMinutes: (m['duration_minutes'] as num?)?.toInt() ?? 0,
                uploaderName:
                    m['instructor_name']?.toString() ?? 'Faculty Member',
                createdAt: m['scheduled_at'] != null
                    ? DateTime.tryParse(m['scheduled_at'].toString()) ??
                        DateTime.now()
                    : DateTime.now(),
              ),
            );
          }
        }
      } catch (_) {}

      return items;
    });

/// Deletes a course recorded video (standalone and/or linked live class recording)
/// so it no longer appears in Admin, Instructor, or Student apps.
Future<void> deleteCourseRecordedVideoRecord({
  required String courseId,
  required CourseRecordedVideoItem video,
}) async {
  if (!AppSupabase.isInitialized) return;
  final client = AppSupabase.client;

  if (video.id.startsWith('live_')) {
    final liveClassId = video.id.substring(5);
    await client
        .from('live_classes')
        .update({'recording_url': null})
        .eq('id', liveClassId);
    await client
        .from('course_recorded_videos')
        .delete()
        .eq('live_class_id', liveClassId);
  } else if (video.id.isNotEmpty) {
    await client.from('course_recorded_videos').delete().eq('id', video.id);
  }

  if (video.videoUrl.isNotEmpty) {
    await client
        .from('course_recorded_videos')
        .delete()
        .eq('course_id', courseId)
        .eq('video_url', video.videoUrl);
    await client
        .from('live_classes')
        .update({'recording_url': null})
        .eq('course_id', courseId)
        .eq('recording_url', video.videoUrl);
    try {
      final modules = await client
          .from('course_modules')
          .select('id')
          .eq('course_id', courseId);
      final modIds = modules
          .map((m) => (m as Map)['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
      if (modIds.isNotEmpty) {
        await client
            .from('course_lessons')
            .delete()
            .inFilter('module_id', modIds)
            .eq('content_type', 'video')
            .eq('video_url', video.videoUrl);
      }
    } catch (_) {}
  }
}
