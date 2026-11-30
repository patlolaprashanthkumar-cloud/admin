import 'dart:developer' as developer;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../domain/models/curriculum_models.dart';

class SupabaseCurriculumRepository {
  final SupabaseClient _client;

  SupabaseCurriculumRepository({SupabaseClient? client})
      : _client = client ?? AppSupabase.client;

  /// Fetches all courses in a specific category, strictly scoped to instructor assignments
  Future<List<CourseModel>> getCoursesForCategory(
    String categoryId, {
    String? instructorId,
    List<String>? assignedCategoryIds,
  }) async {
    try {
      final bool hasCategoryAccess =
          assignedCategoryIds == null || assignedCategoryIds.contains(categoryId);

      var query = _client.from('courses').select('*').eq('category_id', categoryId);

      // If the instructor does not have access to this category:
      if (!hasCategoryAccess) {
        return const <CourseModel>[];
      }

      final rows = await query.order('created_at', ascending: false);

      final List<CourseModel> courses = [];
      for (final r in rows) {
        final cId = r['id'].toString();
        int moduleCount = 0;
        try {
          final mRes = await _client
              .from('course_modules')
              .select('id')
              .eq('course_id', cId);
          moduleCount = mRes.length;
        } catch (_) {}

        courses.add(CourseModel.fromJson(r, moduleCount: moduleCount));
      }
      return courses;
    } catch (e) {
      developer.log('Error in getCoursesForCategory: $e');
      rethrow;
    }
  }

  /// Creates a new course under the assigned category
  Future<CourseModel> createCourse(CourseModel course) async {
    try {
      final res = await _client
          .from('courses')
          .insert(course.toJson())
          .select()
          .single();
      return CourseModel.fromJson(res);
    } catch (e) {
      developer.log('Error creating course: $e');
      rethrow;
    }
  }

  /// Fetches all modules for a course
  Future<List<CourseModuleModel>> getModules(String courseId) async {
    try {
      final rows = await _client
          .from('course_modules')
          .select('*')
          .eq('course_id', courseId)
          .order('order_index', ascending: true);

      final List<CourseModuleModel> modules = [];
      for (final r in rows) {
        final mId = r['id'].toString();
        int lessonCount = 0;
        try {
          final lRes = await _client
              .from('course_lessons')
              .select('id')
              .eq('module_id', mId);
          lessonCount = lRes.length;
        } catch (_) {}

        modules.add(CourseModuleModel.fromJson(r, lessonCount: lessonCount));
      }
      return modules;
    } catch (e) {
      developer.log('Error in getModules: $e');
      rethrow;
    }
  }

  /// Adds a new module to a course
  Future<CourseModuleModel> createModule(CourseModuleModel module) async {
    try {
      final res = await _client
          .from('course_modules')
          .insert(module.toJson())
          .select()
          .single();
      return CourseModuleModel.fromJson(res);
    } catch (e) {
      developer.log('Error creating module: $e');
      rethrow;
    }
  }

  /// Fetches lessons within a module
  Future<List<CourseLessonModel>> getLessons(String moduleId) async {
    try {
      final rows = await _client
          .from('course_lessons')
          .select('*')
          .eq('module_id', moduleId)
          .order('order_index', ascending: true);

      return rows.map((r) => CourseLessonModel.fromJson(r)).toList();
    } catch (e) {
      developer.log('Error in getLessons: $e');
      rethrow;
    }
  }

  /// Uploads/inserts a new lesson into a module.
  /// (Instructors have permission to upload/insert recorded classes and materials)
  Future<CourseLessonModel> uploadLesson(CourseLessonModel lesson) async {
    try {
      final res = await _client
          .from('course_lessons')
          .insert(lesson.toJson())
          .select()
          .single();
      return CourseLessonModel.fromJson(res);
    } catch (e) {
      if (e.toString().contains('invalid input value for enum lesson_type')) {
        final fallbackJson = lesson.toJson();
        fallbackJson['type'] = 'reading';
        final res = await _client
            .from('course_lessons')
            .insert(fallbackJson)
            .select()
            .single();
        return CourseLessonModel.fromJson(res);
      }
      developer.log('Error uploading lesson: $e');
      rethrow;
    }
  }

  /// Updates a non-video lesson.
  /// STRICT RULE: Recorded video classes CANNOT be updated/edited by instructors!
  Future<CourseLessonModel> updateLesson(CourseLessonModel lesson) async {
    if (lesson.isRecordedClass) {
      throw Exception(
        'Institutional policy violation: Module recorded classes cannot be edited once uploaded. '
        'Only new recorded sessions may be uploaded.',
      );
    }

    try {
      final res = await _client
          .from('course_lessons')
          .update(lesson.toJson())
          .eq('id', lesson.id)
          .select()
          .single();
      return CourseLessonModel.fromJson(res);
    } catch (e) {
      developer.log('Error updating lesson: $e');
      rethrow;
    }
  }

  /// Deletes a non-video lesson.
  /// STRICT RULE: Recorded video classes CANNOT be deleted by instructors!
  Future<void> deleteLesson(CourseLessonModel lesson) async {
    if (lesson.isRecordedClass) {
      throw Exception(
        'Institutional policy violation: Module recorded classes cannot be deleted by instructors. '
        'Contact the Super Admin if archival is required.',
      );
    }

    try {
      await _client.from('course_lessons').delete().eq('id', lesson.id);
    } catch (e) {
      developer.log('Error deleting lesson: $e');
      rethrow;
    }
  }
}
