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

  /// Schedules a new live session with meeting link
  Future<LiveClassModel> scheduleLiveClass(LiveClassModel session) async {
    try {
      final res = await _client
          .from('live_classes')
          .insert(session.toJson())
          .select()
          .single();
      return LiveClassModel.fromJson(res);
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
      await _client
          .from('live_classes')
          .update({
            'recording_url': recordingUrl.trim(),
            'status': 'completed',
          })
          .eq('id', sessionId);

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
    } catch (e) {
      developer.log('Error uploading session recording: $e');
      rethrow;
    }
  }
}
