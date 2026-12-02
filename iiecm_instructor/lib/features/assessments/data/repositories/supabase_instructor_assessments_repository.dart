import 'dart:developer' as developer;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../../curriculum/domain/models/curriculum_models.dart';
import '../../domain/models/instructor_assessment_models.dart';

class SupabaseInstructorAssessmentsRepository {
  final SupabaseClient? _injectedClient;

  SupabaseInstructorAssessmentsRepository({SupabaseClient? client})
      : _injectedClient = client;

  SupabaseClient get _client => _injectedClient ?? AppSupabase.client;

  bool get _hasClient => _injectedClient != null || AppSupabase.isInitialized;

  /// Fetches courses belonging to the instructor's assigned categories.
  Future<List<CourseModel>> getAccessibleCourses(
    List<String> assignedCategoryIds,
  ) async {
    if (assignedCategoryIds.isEmpty || !_hasClient) return const [];
    try {
      final rows = await _client
          .from('courses')
          .select('*')
          .inFilter('category_id', assignedCategoryIds)
          .order('title', ascending: true);

      return rows
          .map((r) => CourseModel.fromJson(Map<String, dynamic>.from(r)))
          .toList();
    } catch (e) {
      developer.log('Error loading instructor courses: $e');
      rethrow;
    }
  }

  /// Fetches all assignments, assessments, and exams linked to [courseId].
  Future<List<InstructorAssessmentItem>> getAssessmentsForCourse(
    String courseId,
  ) async {
    return getAssessmentsForCourses([courseId]);
  }

  /// Fetches all assignments, assessments, and exams linked to any of [courseIds].
  Future<List<InstructorAssessmentItem>> getAssessmentsForCourses(
    List<String> courseIds,
  ) async {
    if (courseIds.isEmpty || !_hasClient) return const [];
    try {
      final links = await _client
          .from('assessment_course_assignments')
          .select('assessment_id, courses(id, title)')
          .inFilter('course_id', courseIds);

      if (links.isEmpty) return const [];

      final Map<String, List<InstructorCourseRef>> courseMap = {};
      for (final l in links) {
        final aId = l['assessment_id']?.toString() ?? '';
        if (aId.isEmpty) continue;
        final cObj = l['courses'];
        if (cObj is Map) {
          courseMap
              .putIfAbsent(aId, () => [])
              .add(InstructorCourseRef.fromJson(Map<String, dynamic>.from(cObj)));
        }
      }

      final ids = courseMap.keys.toList();
      if (ids.isEmpty) return const [];

      final rows = await _client
          .from('assessments')
          .select('*')
          .inFilter('id', ids)
          .order('created_at', ascending: false);

      final Map<String, int> qCounts = {};
      try {
        final qRows = await _client
            .from('assessment_questions')
            .select('assessment_id')
            .inFilter('assessment_id', ids);
        for (final q in qRows) {
          final aId = q['assessment_id']?.toString() ?? '';
          if (aId.isNotEmpty) qCounts[aId] = (qCounts[aId] ?? 0) + 1;
        }
      } catch (_) {}

      final Map<String, int> subCounts = {};
      try {
        final rRows = await _client
            .from('assessment_results')
            .select('assessment_id')
            .inFilter('assessment_id', ids);
        for (final r in rRows) {
          final aId = r['assessment_id']?.toString() ?? '';
          if (aId.isNotEmpty) subCounts[aId] = (subCounts[aId] ?? 0) + 1;
        }
      } catch (_) {}

      return rows.map((r) {
        final map = Map<String, dynamic>.from(r);
        final id = map['id']?.toString() ?? '';
        return InstructorAssessmentItem.fromJson(
          map,
          assignedCourses: courseMap[id] ?? const [],
          questionCount: qCounts[id] ?? 0,
          submissionCount: subCounts[id] ?? 0,
        );
      }).toList();
    } catch (e) {
      developer.log('Error loading course assessments: $e');
      rethrow;
    }
  }

  /// Creates an assignment, assessment, quiz, or exam linked to [courseId],
  /// optionally creating initial questions, and notifies enrolled students.
  Future<InstructorAssessmentItem> createCourseAssessment({
    required InstructorAssessmentItem item,
    required String courseId,
    String? courseTitle,
    List<InstructorQuestion> initialQuestions = const [],
  }) async {
    try {
      final inserted = await _client
          .from('assessments')
          .insert(item.toJson())
          .select('*')
          .single();

      final newId = inserted['id'].toString();

      await _client.from('assessment_course_assignments').insert({
        'assessment_id': newId,
        'course_id': courseId,
      });

      for (var i = 0; i < initialQuestions.length; i++) {
        await addQuestion(newId, initialQuestions[i], i + 1);
      }

      if (item.status == 'active' || item.status == 'scheduled') {
        final route = item.isAssignmentType
            ? '/assignments/$newId'
            : '/assessments/$newId';
        final label = item.typeLabel;
        try {
          await _client.rpc(
            'dispatch_course_notification',
            params: {
              'p_course_id': courseId,
              'p_title': 'New $label: ${item.title}',
              'p_message':
                  'A new ${label.toLowerCase()} has been added to ${courseTitle ?? "your enrolled course"}.',
              'p_type': 'course',
              'p_priority': 'high',
              'p_action_url': route,
              'p_include_instructor': false,
            },
          );
        } catch (e) {
          developer.log('Assessment notification dispatch skipped: $e');
        }
      }

      return InstructorAssessmentItem.fromJson(
        Map<String, dynamic>.from(inserted),
        assignedCourses: [
          InstructorCourseRef(id: courseId, title: courseTitle ?? 'Course'),
        ],
        questionCount: initialQuestions.length,
      );
    } catch (e) {
      developer.log('Error creating course assessment: $e');
      rethrow;
    }
  }

  Future<void> updateStatus(String assessmentId, String status) async {
    await _client
        .from('assessments')
        .update({'status': status})
        .eq('id', assessmentId);
  }

  Future<List<InstructorQuestion>> getQuestions(String assessmentId) async {
    final rows = await _client
        .from('assessment_questions')
        .select('order_index, questions(*)')
        .eq('assessment_id', assessmentId)
        .order('order_index', ascending: true);

    final questions = <InstructorQuestion>[];
    for (final r in rows) {
      final q = r['questions'];
      if (q is Map) {
        questions.add(
          InstructorQuestion.fromJson(
            Map<String, dynamic>.from(q),
            orderIndex: (r['order_index'] as num?)?.toInt() ??
                (questions.length + 1),
          ),
        );
      }
    }
    return questions;
  }

  Future<InstructorQuestion> addQuestion(
    String assessmentId,
    InstructorQuestion question,
    int orderIndex,
  ) async {
    final qRow = await _client
        .from('questions')
        .insert(question.toJson())
        .select('*')
        .single();

    final qId = qRow['id'].toString();
    await _client.from('assessment_questions').insert({
      'assessment_id': assessmentId,
      'question_id': qId,
      'order_index': orderIndex,
    });

    return InstructorQuestion.fromJson(
      Map<String, dynamic>.from(qRow),
      orderIndex: orderIndex,
    );
  }

  Future<List<InstructorSubmissionItem>> getSubmissions(
    String assessmentId,
  ) async {
    final rows = await _client
        .from('assessment_results')
        .select('*')
        .eq('assessment_id', assessmentId)
        .order('completed_at', ascending: false);

    return rows
        .map(
          (r) => InstructorSubmissionItem.fromJson(
            Map<String, dynamic>.from(r),
          ),
        )
        .toList();
  }

  Future<void> gradeSubmission({
    required String submissionId,
    required double score,
    required double totalMarks,
    required bool passed,
    String? existingSubmissionText,
    String? feedback,
  }) async {
    final pct = totalMarks > 0
        ? ((score / totalMarks) * 100).clamp(0.0, 100.0)
        : 0.0;

    final answersPayload = <String, dynamic>{
      if (existingSubmissionText != null && existingSubmissionText.isNotEmpty)
        'text': existingSubmissionText,
      if (feedback != null && feedback.trim().isNotEmpty)
        'feedback': feedback.trim(),
    };

    await _client.from('assessment_results').update({
      'score': score,
      'percentage': pct,
      'passed': passed,
      if (answersPayload.isNotEmpty) 'answers': answersPayload,
    }).eq('id', submissionId);
  }
}
