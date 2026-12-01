import 'dart:developer' as developer;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../domain/models/live_class_model.dart';
import '../../../curriculum/domain/models/curriculum_models.dart';

class SupabaseLiveClassRepository {
  final SupabaseClient _client;

  SupabaseLiveClassRepository({SupabaseClient? client})
      : _client = client ?? AppSupabase.client;

  /// Fetches all live classes for courses assigned to or taught by this instructor
  Future<List<LiveClassModel>> getLiveClasses(String instructorId) async {
    try {
      final rows = await _client
          .from('live_classes')
          .select('*')
          .eq('instructor_id', instructorId)
          .order('scheduled_at', ascending: false);

      return rows.map((r) => LiveClassModel.fromJson(r)).toList();
    } catch (e) {
      developer.log('Error fetching live classes: $e');
      rethrow;
    }
  }

  /// Schedules a new live session with meeting link and notifies enrolled students
  Future<LiveClassModel> scheduleLiveClass(LiveClassModel session) async {
    try {
      final res = await _client
          .from('live_classes')
          .insert(session.toJson())
          .select()
          .single();
      final created = LiveClassModel.fromJson(res);

      // Dispatch notification to enrolled students via secured RPC
      try {
        await _client.rpc(
          'dispatch_course_notification',
          params: {
            'p_course_id': created.courseId,
            'p_title': 'New Live Class: ${created.title}',
            'p_message':
                '${created.instructorName} scheduled a live session for ${created.courseName}. Join using the class link.',
            'p_type': 'class',
            'p_priority': 'high',
            'p_action_url': created.meetingLink,
            'p_include_instructor': false,
          },
        );
      } catch (e) {
        developer.log('Notification dispatch skipped: $e');
      }

      return created;
    } catch (e) {
      developer.log('Error scheduling live class: $e');
      rethrow;
    }
  }

  /// Updates the live meeting link for an upcoming or active session
  Future<void> updateMeetingLink(String sessionId, String meetingLink) async {
    try {
      await _client
          .from('live_classes')
          .update({
            'meeting_link': meetingLink.trim(),
            'status': 'upcoming',
          })
          .eq('id', sessionId);
    } catch (e) {
      developer.log('Error updating meeting link: $e');
      rethrow;
    }
  }

  /// Post-session workflow: Uploads recorded live session video and marks class completed.
  /// If [targetModuleId] is provided, also adds an immutable recorded class lesson into the module curriculum.
  Future<void> uploadSessionRecording({
    required String sessionId,
    required String recordingUrl,
    String? targetModuleId,
    String? sessionTitle,
    int? durationMinutes,
  }) async {
    try {
      // 1. Update the live class record with the recording URL and mark as completed
      final updated = await _client
          .from('live_classes')
          .update({
            'recording_url': recordingUrl.trim(),
            'status': 'completed',
          })
          .eq('id', sessionId)
          .select('course_id, title')
          .maybeSingle();

      // 2. If target module is selected, add recorded lesson to curriculum
      if (targetModuleId != null && targetModuleId.isNotEmpty) {
        final newLesson = CourseLessonModel(
          id: '',
          moduleId: targetModuleId,
          title: sessionTitle != null && sessionTitle.isNotEmpty
              ? 'Recorded: $sessionTitle'
              : 'Recorded Live Class',
          durationMinutes: durationMinutes ?? 60,
          type: 'video', // Recorded class type
          contentUrl: recordingUrl.trim(),
          createdAt: DateTime.now(),
        );

        await _client.from('course_lessons').insert(newLesson.toJson());
      }

      // 3. Notify enrolled students about published recording
      final courseId = updated?['course_id']?.toString();
      if (courseId != null && courseId.isNotEmpty) {
        final titleText = sessionTitle?.isNotEmpty == true
            ? sessionTitle!
            : (updated?['title']?.toString() ?? 'Live Session');
        try {
          await _client.rpc(
            'dispatch_course_notification',
            params: {
              'p_course_id': courseId,
              'p_title': 'Class Recording Available: $titleText',
              'p_message':
                  'The recorded video for "$titleText" has been uploaded and is ready to watch.',
              'p_type': 'course',
              'p_priority': 'medium',
              'p_action_url': '/courses/$courseId',
              'p_include_instructor': false,
            },
          );
        } catch (_) {}
      }
    } catch (e) {
      developer.log('Error uploading session recording: $e');
      rethrow;
    }
  }
}
