import 'dart:developer' as developer;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../domain/models/enrolled_student_model.dart';

class SupabaseInstructorStudentsRepository {
  final SupabaseClient _client;

  SupabaseInstructorStudentsRepository({SupabaseClient? client})
      : _client = client ?? AppSupabase.client;

  /// Retrieves students enrolled in courses taught by the instructor or in their assigned categories
  Future<List<EnrolledStudentModel>> getEnrolledStudents({
    required String instructorId,
    String? categoryId,
    String? courseId,
  }) async {
    try {
      // 1. Identify category IDs assigned to this instructor
      final Set<String> assignedCategoryIds = {};
      try {
        final jRows = await _client
            .from('instructor_categories')
            .select('category_id')
            .eq('instructor_id', instructorId);
        for (final r in jRows) {
          final cId = r['category_id']?.toString();
          if (cId != null && cId.isNotEmpty) {
            assignedCategoryIds.add(cId);
          }
        }
      } catch (e) {
        developer.log('Error querying instructor_categories for students: $e');
      }

      // If instructor has no assigned categories, enforce strict isolation: 0 access
      if (assignedCategoryIds.isEmpty) {
        return [];
      }

      // 2. Query courses assigned to this instructor within their assigned categories
      var coursesQuery = _client
          .from('courses')
          .select('id, title, category_id, category_name, instructor_id')
          .inFilter('category_id', assignedCategoryIds.toList());

      if (courseId != null && courseId.isNotEmpty) {
        coursesQuery = coursesQuery.eq('id', courseId);
      } else if (categoryId != null && categoryId.isNotEmpty) {
        coursesQuery = coursesQuery.eq('category_id', categoryId);
      }

      // Primary filter: Courses assigned to this instructor (instructor_id = instructorId)
      var courseRows = await coursesQuery.eq('instructor_id', instructorId);

      // Fallback: If no courses are specifically assigned via instructor_id,
      // load courses in the assigned categories
      if (courseRows.isEmpty && courseId == null) {
        courseRows = await _client
            .from('courses')
            .select('id, title, category_id, category_name, instructor_id')
            .inFilter('category_id', assignedCategoryIds.toList());
      }

      if (courseRows.isEmpty) return [];

      final Map<String, Map<String, dynamic>> courseMap = {};
      for (final c in courseRows) {
        courseMap[c['id'].toString()] = c;
      }

      final courseIdList = courseMap.keys.toList();

      // 3. Query enrollments for these courses
      final enrollmentRows = await _client
          .from('course_enrollments')
          .select('id, student_id, course_id, status, enrolled_at, students(*)')
          .inFilter('course_id', courseIdList)
          .order('enrolled_at', ascending: false);

      // Resilient student resolution: If embedded students is null for any row,
      // fetch student profiles by IDs directly from 'students'
      final missingStudentIds = <String>{};
      for (final e in enrollmentRows) {
        final stu = e['students'];
        if (stu == null && e['student_id'] != null) {
          missingStudentIds.add(e['student_id'].toString());
        }
      }

      final Map<String, Map<String, dynamic>> directStudentMap = {};
      if (missingStudentIds.isNotEmpty) {
        try {
          final sRows = await _client
              .from('students')
              .select('id, student_id, full_name, email, phone, qualification, city, education_level')
              .inFilter('id', missingStudentIds.toList());
          for (final s in sRows) {
            directStudentMap[s['id'].toString()] = s;
          }
        } catch (e) {
          developer.log('Direct students fallback query error: $e');
        }
      }

      final List<EnrolledStudentModel> list = [];
      for (final e in enrollmentRows) {
        Map<String, dynamic>? stuData;
        if (e['students'] is Map) {
          stuData = Map<String, dynamic>.from(e['students'] as Map);
        } else if (e['students'] is List && (e['students'] as List).isNotEmpty) {
          stuData = Map<String, dynamic>.from((e['students'] as List).first as Map);
        } else {
          final stuId = e['student_id']?.toString();
          if (stuId != null && directStudentMap.containsKey(stuId)) {
            stuData = directStudentMap[stuId];
          }
        }

        if (stuData == null) continue;

        final cData = courseMap[e['course_id']?.toString()] ?? {};

        list.add(
          EnrolledStudentModel(
            id: stuData['id']?.toString() ?? '',
            studentCode: stuData['student_id']?.toString() ?? 'STU-000',
            fullName: stuData['full_name']?.toString() ?? 'Enrolled Student',
            email: stuData['email']?.toString() ?? '',
            phone: stuData['phone']?.toString() ?? '',
            courseId: e['course_id']?.toString() ?? '',
            courseTitle: cData['title']?.toString() ?? 'Assigned Course',
            categoryName: cData['category_name']?.toString() ?? 'General Category',
            enrolledAt: DateTime.tryParse(e['enrolled_at']?.toString() ?? '') ?? DateTime.now(),
            status: e['status']?.toString() ?? 'active',
            qualification: stuData['qualification']?.toString(),
            city: stuData['city']?.toString(),
            educationLevel: stuData['education_level']?.toString(),
          ),
        );
      }

      return list;
    } catch (e) {
      developer.log('Error in getEnrolledStudents: $e');
      rethrow;
    }
  }
}
