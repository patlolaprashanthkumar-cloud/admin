import 'dart:developer' as developer;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../domain/models/assigned_category.dart';

class SupabaseInstructorCategoryRepository {
  final SupabaseClient _client;

  SupabaseInstructorCategoryRepository({SupabaseClient? client})
      : _client = client ?? AppSupabase.client;

  /// Fetches all course categories assigned to this instructor (via junction or course mapping)
  Future<List<AssignedCategory>> getAssignedCategories(String instructorId) async {
    try {
      // 1. Fetch category IDs strictly from junction table
      final Set<String> categoryIds = {};
      try {
        final jRows = await _client
            .from('instructor_categories')
            .select('category_id')
            .eq('instructor_id', instructorId);
        for (final r in jRows) {
          final cId = r['category_id']?.toString();
          if (cId != null && cId.isNotEmpty) {
            categoryIds.add(cId);
          }
        }
      } catch (e) {
        developer.log('Error querying instructor_categories: $e');
      }

      if (categoryIds.isEmpty) {
        // Strict Security Scoping: If the administrator has not selected any category
        // for this instructor in instructor_categories, return an empty list.
        // The instructor must NOT see or access unassigned categories.
        return const <AssignedCategory>[];
      }

      // 3. Fetch detailed category rows
      final catRows = await _client
          .from('course_categories')
          .select('*')
          .inFilter('id', categoryIds.toList());

      final List<AssignedCategory> results = [];
      for (final cat in catRows) {
        final catId = cat['id'].toString();

        // Count courses in this category
        int courseCount = 0;
        try {
          final cCountRes = await _client
              .from('courses')
              .select('id')
              .eq('category_id', catId);
          courseCount = cCountRes.length;
        } catch (_) {}

        // Count enrolled students in this category
        int studentCount = 0;
        try {
          final sCountRes = await _client
              .from('student_categories')
              .select('student_id')
              .eq('category_id', catId);
          studentCount = sCountRes.length;
        } catch (_) {}

        results.add(
          AssignedCategory.fromJson(
            cat,
            courseCount: courseCount,
            studentCount: studentCount,
          ),
        );
      }

      return results;
    } catch (e) {
      developer.log('Error in getAssignedCategories: $e');
      rethrow;
    }
  }
}
